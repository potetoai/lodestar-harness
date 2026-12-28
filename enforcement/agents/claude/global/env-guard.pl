#!/usr/bin/env perl
# The reader behind env-guard.sh: does a call print, copy or replace a file that
# holds keys? "EG" numbers are the criteria in plans/active/env-guard.md.
#   env-guard.pl hook   the hook input (JSON) on stdin; prints PASS, BLOCK<text>
#                       or NOTE<text>. Prints nothing when it cannot read the call:
#                       then the fallback of env-guard.sh decides.
#   env-guard.pl session  the session start: says when the guard is off
#   env-guard.pl names|add|copy ...   the helpers, in env-files.pl
# No message, error or log holds content of a secret file or the command text.
#
# Where to add: on('<program>', sub { my ($c, @args) = @_; ... }) adds a check
# for a program in every shell; ps_on(...) for a PowerShell command; $tool{<Tool>}
# for a tool; $helper{<word>} for a command of env-guard.sh. All checks of a
# program run; each calls block(...) when the call must not run.
use strict;
use warnings;
use Cwd ();
use File::Glob ();

my ($self_dir) = $0 =~ m{^(.*)/}; $self_dir = '.' unless defined $self_dir;
BEGIN { my ($d) = $0 =~ m{^(.*)/}; $d = '.' unless defined $d; $d = "./$d" unless $d =~ m{^(?:/|\\|[A-Za-z]:)}; require "$d/guard-lib.pl" }
our ($win, $fold, $home, $inbox); # guard-lib.pl
my $own_state = "$inbox/env-guard"; # $state of guard-lib.pl is the folder of the delete guard, which is_on reads
delete @ENV{grep { /^GIT_/ } keys %ENV};
$ENV{GIT_OPTIONAL_LOCKS} = 0;
$ENV{MSYS2_ARG_CONV_EXCL} = '*'; # git gets its words as they are, so paths go to it as C:/...

our ($cwd, $remote, $shell, $found) = ('', 0, 'sh', 0); # $remote: another machine or container; $found: judging what find or xargs hands on
my $unknown = "\2"; # stands for a part of a path that only the shell knows
my (%on, %ps_on, %tool, %helper);
sub on { my ($names, $do) = @_; push @{$on{$_}}, $do for split ' ', $names }
sub ps_on { my ($names, $do) = @_; push @{$ps_on{$_}}, $do for split ' ', $names }

# --- JSON ----------------------------------------------------------------------------
# json <text>: strings as bytes, objects and arrays as references. Dies on anything else.
my %json_esc = (n => "\n", t => "\t", r => "\r", b => "\b", f => "\f", '"' => '"', '\\' => '\\', '/' => '/');
sub utf8_bytes { my $c = chr $_[0]; utf8::encode($c); $c }
sub json_string { # after the opening quote; $_[0] is the text
  my $out = '';
  while (1) {
    if ($_[0] =~ /\G([^"\\]{1,30000})/gc) { $out .= $1 }
    elsif ($_[0] =~ /\G"/gc) { return $out }
    elsif ($_[0] =~ /\G\\u[dD]([89abAB][0-9a-fA-F]{2})\\u[dD]([c-fC-F][0-9a-fA-F]{2})/gc) { $out .= utf8_bytes(0x10000 + ((hex("d$1") - 0xd800) << 10) + hex("d$2") - 0xdc00) }
    elsif ($_[0] =~ /\G\\u([0-9a-fA-F]{4})/gc) { my $n = hex $1; $out .= $n >= 0xd800 && $n < 0xe000 ? '?' : utf8_bytes($n) }
    elsif ($_[0] =~ /\G\\(["\\\/bfnrt])/gc) { $out .= $json_esc{$1} }
    else { die "JSON\n" }
  }
}
sub json_value {
  $_[0] =~ /\G\s+/gc;
  if ($_[0] =~ /\G"/gc) { return json_string($_[0]) }
  if ($_[0] =~ /\G\{\s*/gc) {
    my %h; return \%h if $_[0] =~ /\G\}/gc;
    while (1) {
      $_[0] =~ /\G\s*"/gc or die "JSON\n"; my $k = json_string($_[0]); $_[0] =~ /\G\s*:/gc or die "JSON\n";
      $h{$k} = json_value($_[0]); next if $_[0] =~ /\G\s*,/gc; return \%h if $_[0] =~ /\G\s*\}/gc; die "JSON\n";
    }
  }
  if ($_[0] =~ /\G\[\s*/gc) {
    my @a; return \@a if $_[0] =~ /\G\]/gc;
    while (1) { push @a, json_value($_[0]); next if $_[0] =~ /\G\s*,/gc; return \@a if $_[0] =~ /\G\s*\]/gc; die "JSON\n" }
  }
  return $1 eq 'true' ? 1 : $1 eq 'false' ? 0 : undef if $_[0] =~ /\G(true|false|null)/gc;
  return $1 if $_[0] =~ /\G(-?\d[\d.eE+-]*)/gc;
  die "JSON\n";
}
sub json { my $t = shift; pos($t) = 0; my $v = json_value($t); $t =~ /\G\s*\z/gc or die "JSON\n"; $v }

# --- secret files (section 2) ----------------------------------------------------------
# full <path as given>: absolute, with / and without . and .. ; $unknown stays in it
sub full {
  my $p = shift; $p =~ s{\\}{/}g;
  $p =~ s{^//[?.]/(UNC/)?}{$1 ? '//' : ''}ie; $p =~ s{^//(?:localhost|127\.0\.0\.1)/([A-Za-z])\$(?=/|$)}{$1:}i;
  $p =~ s{::\$DATA$}{}i;
  if ($win) { $p =~ s{^/cygdrive/([A-Za-z])(?=/|$)}{/\l$1}i; $p =~ s{([^/. ])[. ]+$}{$1}; $p = posix($p) }
  $p = "$cwd/$p" unless $p =~ m{^/} || $p =~ /^\Q$unknown\E/;
  $p =~ s{(?<=.)/{2,}}{/}g; $p =~ s{/\.(?=/|$)}{}g; 1 while $p =~ s{/(?!\.\./)[^/]+/\.\.(?=/|$)}{}; $p =~ s{(?<=.)/$}{};
  return $p eq '' ? '/' : $p;
}
# kind <full path>: env, key, pem (the content decides) or '', by the name alone
sub kind {
  my $p = lc shift; $p =~ s{\\}{/}g; my ($dir, $n) = $p =~ m{^(.*/)?([^/]*)$};
  $dir = '' unless defined $dir;
  return '' if !defined $n || $n eq '' || $dir =~ m{(?:^|/)(?:node_modules|\.venv|\.git)/};
  return '' if $n =~ /\.(?:example|sample|template|pub)$/ || $n =~ /^(?:process|import\.meta)\.env$/;
  return 'env' if $n =~ /^\.env(?:\..+)?$/s || $n =~ /.\.env$/s || $n eq '.envrc' || $n =~ /^\.dev\.vars(?:\..+)?$/s;
  return 'key' if $n =~ /\.(?:key|p8|p12|pfx|jks|keystore)$/ || $n =~ /^(?:id_(?:rsa|dsa|ecdsa|ed25519)|\.pgpass|\.git-credentials|\.netrc|service-account.*\.json)$/s;
  return 'key' if $n eq 'credentials' && $dir =~ m{(?:^|/)\.aws/$};
  return $n =~ /\.pem$/ ? 'pem' : '';
}
sub on_fail_list { my $n = lc shift; $n =~ s{.*/}{}s; $n =~ /^(?:\.env(?:\.local|\..+\.local)?|\.dev\.vars(?:\..+)?)$/s } # EG15
sub holds_private_key { my $f = shift; open(my $h, '<:raw', $f) or return 1; read($h, my $t, 1048576); ($t // '') =~ /PRIVATE KEY/ }
# is_public <real path>: tracked and as committed; "changed" when only the content differs
sub is_public {
  my $r = shift; my ($dir, $n) = $r =~ m{^(.*)/([^/]+)$} or return ''; return '' if on_fail_list($n); $dir = '/' if $dir eq '';
  $dir .= '/' if $dir =~ /^[A-Za-z]:$/;
  my ($have, $rc) = git($dir, 'rev-parse', '-q', '--verify', "HEAD:./$n"); return '' if $rc || $have !~ /^[0-9a-f]{40,}/;
  my ($is, $rc2) = git($dir, 'hash-object', '--', "./$n"); return '' if $rc2;
  return $is eq $have ? 'public' : 'changed';
}
# is_off <real path>: the owner switched the guard off for the repository of the file (EG11).
# off.txt holds the lines "git <key>" that by_hand gives.
sub off_list { grep { /\S/ } split /\n/, slurp("$own_state/off.txt") // '' }
sub repo_of { my $d = shift; while ($d =~ s{/[^/]*$}{}) { return by_hand($d) if there("$d/.git") } '' } # of a real path
sub is_off { my $f = shift; my @off = off_list() or return 0; my $id = repo_of($f); return scalar grep { $id ne '' && $_ eq $id } @off }
# secret <full path>: undef, or { path, kind, exists, changed }. On another machine
# and in a folder that only the shell knows, the name decides and the file exists.
my %secret;
sub secret {
  my $p = shift; my $k = "$remote $p"; return $secret{$k} if exists $secret{$k};
  my $blind = $remote || index($p, $unknown) >= 0; my $kind = kind($p); my $there = $blind || there($p); my $changed = 0;
  if (!$blind && $there) {
    return $secret{$k} = undef if -d $p;
    if ($kind || -l $p || $p =~ m{/credentials$}i || $p =~ /~\d/) {
      my $r = real($p); $kind ||= kind($r);
      if ($kind eq 'pem' && !holds_private_key($p)) { $kind = '' }
      if ($kind eq 'env') { my $is = is_public($r); $kind = '' if $is eq 'public'; $changed = 1 if $is eq 'changed' }
      $kind = '' if $kind && is_off($r);
    }
  } elsif (!$blind && $kind) { $kind = '' if is_off($p) }
  return $secret{$k} = $kind ? { path => $p, kind => $kind, exists => $there ? 1 : 0, changed => $changed } : undef;
}

# --- the answer (EG10) -------------------------------------------------------------------
my (@bad, %said, $note, $about_guard, $switches); # $about_guard: the call names the guard or its state; $switches: it could switch it (EG11)
sub shown { my $p = shift; $p =~ s/\Q$unknown\E+/.../g; $p =~ s{^\.\.\./}{} if $p =~ m{^\.\.\./[^/]+$}; $p =~ s/[^\w.\/~: \x80-\xff-]/?/g; substr $p, 0, 200 }
# block <what: read|replace|append|load|any text> <secret>: the call must not run
sub block { my ($what, $s) = @_; push @bad, [$what, $s] unless $said{"$what $s->{path}"}++ }
my %why = (
  read => 'this call would print, copy or send it',
  replace => 'this call would replace or change it, and its keys would be lost',
  append => 'its last line has no line break, or cannot be checked, so the new line would join it',
  append_ps => 'PowerShell may add the text in another encoding, or join it to the last line',
  load => 'this call loads it and also prints variables or traces the shell' );
sub answer {
  if ($switches) { print "BLOCKLodestar env guard: nothing was run. This call could switch the env guard or change its state. Only a line that the owner types switches it. Ask the owner if it must be off.\n"; return }
  if (!@bad) { print defined $note ? "NOTE$note" : 'PASS'; return }
  my $g = "bash $self_dir/env-guard.sh"; my (@l, %do);
  for (@bad[0 .. ($#bad > 4 ? 4 : $#bad)]) {
    my ($what, $s) = @$_; my $f = shown($s->{path});
    push @l, "- $f holds keys: " . ($why{$what} // $what) . '.';
    push @l, '  git tracks it, but it differs from the commit, so it counts as secret until the commit.' if $s->{changed};
    if ($what eq 'read' && $s->{kind} eq 'env') { $do{1} = "To see which names it has, without values: $g names \"$f\"" }
    elsif ($what eq 'read') { $do{1} = 'Use the key through the program that signs in with it (ssh -i, curl --key). If you need something from it, ask the owner.' }
    elsif ($what eq 'load') { $do{3} = 'Load it and run the program in one call, without env, printenv, set, export -p, echo of a variable, or set -x.' }
    elsif ($s->{kind} eq 'env') { $do{2} = "To add a variable: $g add \"$f\" <NAME>  (or >> when the file ends in a line break). To change or replace it, ask the owner." }
    else { $do{2} = 'Write to a new file, or ask the owner to change it.' }
  }
  print "BLOCKLodestar env guard: nothing was run.\n", map({ "$_\n" } @l), map { "$do{$_}\n" } sort keys %do;
}

# --- words and paths ------------------------------------------------------------------------
# A word as Reader makes it; hsrc holds the source text of each hole.
{
  package EnvReader;
  our @ISA = ('Reader');
  sub dollar {
    my ($o, $w) = @_; my ($from, $n) = ($o->{p}, scalar @{$w->{holes} // []}); $o->SUPER::dollar($w);
    push @{$w->{hsrc}}, substr($o->{s}, $from, $o->{p} - $from) if @{$w->{holes} // []} > $n;
  }
}
sub mk { my $v = shift; { v => $v, m => "\1" x length $v, q => 1 } } # a word that is this text
sub cut { # cut <word> <n>: the word without its first n characters
  my ($w, $n) = @_; my %c = (%$w, v => substr($w->{v}, $n), m => substr($w->{m}, $n)); my $h = $w->{holes} // []; my $s = sources($w);
  my @i = grep { $h->[$_] >= $n } 0 .. $#$h; $c{holes} = [map { $h->[$_] - $n } @i]; $c{hsrc} = [@$s[@i]]; return \%c;
}
sub sources { my $w = shift; $w->{hsrc} // (defined $w->{src} ? [$w->{src}] : [map { $unknown } @{$w->{holes} // []}]) }
sub filled { # the text of a word with <what> put in each hole
  my ($w, $what) = @_; my $t = $w->{v}; my ($h, $s) = ($w->{holes} // [], sources($w));
  substr($t, $h->[$_], 0) = $what->($s->[$_] // $unknown) for reverse 0 .. $#$h; return $t;
}
sub text_of { filled($_[0], sub { $_[0] }) } # as the shell would read it again
sub known { # what a hole holds, when that is plain
  my $s = shift; return $unknown if $remote; return $inbox if $s =~ /^\$(?:LODESTAR_INBOX$|\{LODESTAR_INBOX\b|env:LODESTAR_INBOX$)/i;
  return $home if $s =~ /^\$(?:HOME|\{HOME\}|env:HOME|env:USERPROFILE)$/i; return $cwd if $s =~ /^(?:\$(?:PWD|\{PWD\}|\(pwd\))|`pwd`)$/i; $unknown;
}
sub quoted { my $t = shift; $t =~ s/([\\*?\[\]{}~,])/\\$1/g; $t }
sub braces { my $s = shift; $s =~ /^((?:\\.|[^\\])*?)\{((?:\\.|[^\\{},])*(?:,(?:\\.|[^\\{},])*)+)\}(.*)$/s or return $s; my ($a, $b, $c) = ($1, $2, $3); my @p = ('');
  while ($b =~ /\G(?:(\\.|[^\\,])|(,))/gs) { if (defined $2) { push @p, '' } else { $p[-1] .= $1 } } map { braces("$a$_$c") } @p }
# could <pattern>: may a wildcard name nobody can look up be a secret file? Only when it says something of the name.
sub could {
  my $n = shift; $n =~ s{.*/}{}s; (my $plain = $n) =~ s/\[[^\]]*\]|[*?]//g; return '' if length $plain < 2;
  my $re = join '', map { $_ eq '*' ? '.*' : $_ eq '?' ? '.' : /^\[/ ? do { (my $x = $_) =~ s/^\[!/[^/; $x } : quotemeta } $n =~ /(\[[^\]]+\]|.)/gs; $re = eval { qr/^$re$/i } or return '';
  for (qw(.env .env.local .env.production prod.env .envrc .dev.vars server.key id_rsa id_ed25519 server.pem .pgpass .netrc app.p12)) { return $_ if $_ =~ $re } '';
}
# paths <word>: the full paths it stands for; wildcards are looked up on the disk
sub paths {
  my $w = shift; my @out;
  for my $x ($w, @{$w->{more} // []}) {
    my ($v, $m) = @$x{'v', 'm'}; my ($h, $s) = ($x->{holes} // [], sources($x)); my ($pat, $i) = ('', 0);
    for my $at (0 .. length $v) {
      while ($i < @$h && $h->[$i] == $at) { $pat .= quoted(known($s->[$i++] // $unknown)) }
      last if $at == length $v; my $c = substr $v, $at, 1; $pat .= substr($m, $at, 1) eq "\1" ? quoted($c) : $c eq '\\' ? '/' : $c;
    }
    $pat = ($remote ? $unknown : quoted($home)) . substr $pat, 1 if $pat =~ m{^~(?:/|$)};
    for my $p ($x->{brace} ? braces($pat) : $pat) {
      (my $plain = $p) =~ s/\\(.)/$1/gs; next if $plain eq '';
      if (!$x->{glob} || $p !~ /(?<!\\)(?:\\\\)*[*?\[]/) { push @out, full($plain); next }
      my $q = $p; $q = quoted($cwd) . "/$q" unless $q =~ m{^/|^[A-Za-z]:|^\Q$unknown\E}; my @hit;
      if (!$remote && index($q, $unknown) < 0) {
        $q =~ s{^([A-Za-z]):(?=/)}{/\l$1} if $win;
        @hit = File::Glob::bsd_glob($q, File::Glob::GLOB_QUOTE() | ($fold ? File::Glob::GLOB_NOCASE() : 0));
      }
      if (@hit) { push @out, map { full($_) } @hit } elsif ((my $n = could($p)) ne '') { my ($d) = $plain =~ m{^(.*/)}; push @out, full(($d // '') . $n) }
    }
  }
  return @out;
}
sub secrets { grep { $_ } map { secret($_) } map { paths($_) } @_ }
sub reads { block('read', $_) for secrets(@_) }
sub replaces { block('replace', $_) for grep { $_->{exists} } secrets(@_) }
sub ends_well { my $p = shift; return 0 if $remote || index($p, $unknown) >= 0; return 1 if -z $p; open(my $h, '<:raw', $p) or return 0; seek $h, -1, 2; read($h, my $c, 1); ($c // '') eq "\n" }
sub appends { block('append', $_) for grep { $_->{exists} && !ends_well($_->{path}) } secrets(@_) }
# copied_to <target word> <source words>: the files a copy or move would write
sub copied_to {
  my ($to, @from) = @_; my @names = map { my $n = $_; $n =~ s{.*/}{}s; $n } map { paths($_) } @from;
  for my $d (paths($to)) {
    my $dir = $to->{v} =~ m{[/\\]$} || !$remote && -d $d;
    for my $p ($dir ? map { "$d/$_" } @names : $d) { my $s = secret($p); block('replace', $s) if $s && $s->{exists} }
  }
}
# opts <short> <long> <words>: ({ flag => [value words] }, the other words). <short>
# holds the letters that take a value; those after ":" only take one that is
# attached; a "+" in front stops at the first word that is no flag. <long>: the
# names of long flags whose value is the next word.
my $none = mk('');
sub opts {
  my ($short, $long, @w) = @_; my $stop = $short =~ s/^\+//; my ($sep, $att) = split /:/, $short, 2; $att //= ''; my (%o, @rest);
  while (@w) {
    my $w = shift @w; my $v = $w->{v}; my $lead = @{$w->{holes} // []} && $w->{holes}[0] == 0;
    if ($lead || $v !~ /^-./s) { push @rest, $w; if ($stop) { push @rest, @w; last } next }
    if ($v eq '--') { push @rest, @w; last }
    if ($v =~ /^--([\w-]+)(=?)/) { my $n = $1; push @{$o{$n}}, $2 ? cut($w, length $&) : " $long " =~ / \Q$n\E / && @w ? shift @w : $none; next }
    for my $i (1 .. length($v) - 1) {
      my $f = substr $v, $i, 1; my $more = $i + 1 < length $v || grep { $_ > $i } @{$w->{holes} // []};
      if (index($sep, $f) >= 0) { push @{$o{$f}}, $more ? cut($w, $i + 1) : @w ? shift @w : $none; last }
      push @{$o{$f}}, $none; last if index($att, $f) >= 0;
    }
  }
  return (\%o, @rest);
}
sub vals { my $o = shift; map { @{$o->{$_} // []} } @_ }
# in_code <text>: a quoted string in inline code that is the path of a secret file
sub in_code {
  my $t = shift; my @at; push @at, $-[0] while $t =~ /['"`]/g;
  for my $i (0 .. $#at - 1) {
    my $n = $at[$i + 1] - $at[$i] - 1; next if $n < 3 || $n > 1000; my $s = substr $t, $at[$i] + 1, $n;
    $s =~ s/\$\{[^{}]*\}|#\{[^{}]*\}|\$\w+/$unknown/g; $s =~ s/^\s*[<>+|]*\s*//; $s =~ s/\\\\/\//g; $s =~ s{^file:/*(?=/)}{};
    next if $s =~ /[\n()\[\]{};,=+]/ || $s =~ m{(?:^|\s)[^/\\]*\s[^/\\]*$}; my $x = secret(full($s)); block('read', $x) if $x;
  }
}

# --- a list of commands --------------------------------------------------------------------
my (@loaded, $prints); # EG5: files that "source" loads, and whether a command of the call prints variables
sub judge_text { judge_list(EnvReader->new($_[0])->run) }
sub judge_list { # in order; a "cd" holds for what follows at its depth or deeper
  my $list = shift; local $cwd = $cwd; my @at = ([-1, $cwd]);
  for my $c (@$list) {
    pop @at while @at > 1 && $at[-1][0] > $c->{depth}; $cwd = $at[-1][1];
    judge_command($c); push @at, [$c->{depth}, $cwd] if $cwd ne $at[-1][1];
  }
}
sub judge_command {
  my $c = shift; reads(map { $_->{w} } @{$c->{ins} // []});
  for my $r (@{$c->{redirs}}) {
    $switches = 1 if $about_guard && grep { is_state($_) } paths($r->{w});
    if ($shell eq 'ps') { block($r->{op} eq '>>' ? 'append_ps' : 'replace', $_) for grep { $_->{exists} } secrets($r->{w}) }
    elsif ($r->{op} eq '>>') { appends($r->{w}) } else { replaces($r->{w}) }
  }
  judge_words($c, @{$c->{words}});
}
sub judge_words { # a program and its arguments; $c carries heredocs and the pipe
  my ($c, @w) = @_; return unless @w; guard_words($c, @w) if $about_guard;
  if ($shell eq 'ps') { my $do = $ps_on{lc $w[0]{v}}; if ($do) { shift @w; $_->($c, @w) for @$do; return } }
  $prints = 1 if $shell ne 'ps' && bare_env(@w);
  @w = unwrap(@w) or return; my $n = name_of(shift @w);
  if ($n =~ /^(?:npx|bunx)$/) { (undef, @w) = opts('+pc', 'package', @w); $n = @w ? name_of(shift @w) : '' }
  elsif ($n =~ /^(?:pnpm|yarn|npm)$/ && @w > 1 && $w[0]{v} =~ /^(?:exec|dlx|x)$/) { (undef, @w) = opts('+', '', @w[1 .. $#w]); $n = @w ? name_of(shift @w) : '' }
  $_->($c, @w) for @{$on{$n} // []};
}
sub bare_env { # "env" with no program after it lists the variables
  my @w = @_;
  while (@w) { my $n = name_of(shift @w); if ($n eq 'env') { my (undef, @r) = opts('+uCS', 'unset chdir', @w); return !grep { $_->{m} !~ /^\w+=/ } @r } return 0 unless $n =~ /^(?:sudo|command|exec|time|nohup)$/ } 0;
}
sub elsewhere { my $do = shift; local ($remote, $cwd, $shell) = (1, $unknown, 'sh'); $do->() } # on another machine or in a container

# --- programs that read or write files (EG2, EG3) -----------------------------------------------
on('cat tac nl less more strings base64 xxd od hexdump hd rev uniq comm paste cmp', sub { my ($c, @w) = @_; my (undef, @f) = opts('', '', @w); reads(@f) });
on('bat batcat', sub { my ($c, @w) = @_; my (undef, @f) = opts('lHr', 'language highlight-line line-range theme style', @w); reads(@f) });
on('head tail', sub { my ($c, @w) = @_; my (undef, @f) = opts('nc', 'lines bytes', @w); reads(@f) });
on('cut', sub { my ($c, @w) = @_; my (undef, @f) = opts('dfbc', 'delimiter fields', @w); reads(@f) });
on('diff', sub { my ($c, @w) = @_; my (undef, @f) = opts('xXIULWC', 'exclude label', @w); reads(@f) });
on('sort', sub { my ($c, @w) = @_; my ($o, @f) = opts('kotTS', 'key output field-separator', @w); reads(@f); replaces(vals($o, 'o', 'output')) });
my $grep_long = 'regexp file max-count context after-context before-context include exclude exclude-dir color';
my $rg_long = 'regexp file max-count context after-context before-context glob iglob type type-not replace max-depth maxdepth threads sort sortr color colors encoding ignore-file max-columns max-filesize engine type-add pre path-separator context-separator';
# grep_words <name> <words>: (flags, the words that are files). The pattern is no file.
sub grep_words {
  my ($n, @w) = @_; my ($o, @f) = $n eq 'rg' ? opts('efmABCgtTrjMEd', $rg_long, @w) : opts('efmABCdD', $grep_long, @w);
  shift @f unless vals($o, qw(e f regexp file)) || $o->{files} || $o->{'type-list'}; return ($o, @f);
}
for my $n (qw(grep egrep fgrep rg)) {
  on($n, sub {
    my ($c, @w) = @_; my ($o, @f) = grep_words($n, @w); return if $o->{files};
    return if $found && grep { $o->{$_} } qw(l L c q files-with-matches files-without-match count quiet silent);
    reads(@f, vals($o, 'f', 'file'));
  });
}
on('findstr', sub {
  my ($c, @w) = @_; my ($has, @f) = 0;
  for (@w) { if ($_->{v} =~ m{^//?([a-z]+)(:?)}i) { my ($f, $len) = (lc $1, length $&); if ($2 && $f =~ /^[cg]$/) { $has = 1; reads(cut($_, $len)) if $f eq 'g' } } else { push @f, $_ } }
  shift @f unless $has; reads(@f);
});
on('sed gsed', sub {
  my ($c, @w) = @_; my ($o, @f) = opts('efl:i', 'expression file line-length', @w); my @code = vals($o, 'e', 'expression');
  push @code, shift @f if @f && !@code && !vals($o, 'f', 'file'); in_code(filled($_, sub { $unknown })) for @code;
  if ($o->{i} || $o->{'in-place'}) { replaces(@f) } else { reads(@f) }
});
on('awk gawk mawk nawk', sub {
  my ($c, @w) = @_; my ($o, @f) = opts('+Fvf', 'file assign field-separator', @w);
  in_code(filled(shift @f, sub { $unknown })) if @f && !vals($o, 'f', 'file'); reads(@f);
});
on('jq', sub {
  my ($c, @w) = @_; my @keep;
  while (@w) { # flags with two values
    my $w = shift @w; if ($w->{v} =~ /^--(arg|argjson|slurpfile|rawfile)$/) { my $file = $1 =~ /file$/; shift @w; my $x = shift @w; reads($x) if $file && $x; next } push @keep, $w;
  }
  my ($o, @f) = opts('fL', 'from-file indent', @keep); in_code(filled(shift @f, sub { $unknown })) if @f && !vals($o, 'f', 'from-file'); reads(@f);
});
on('yq', sub {
  my ($c, @w) = @_; my ($o, @f) = opts('opI', 'output-format input-format indent from-file', @w); shift @f if @f && $f[0]{v} =~ /^(?:e|ea|eval|eval-all)$/;
  in_code(filled(shift @f, sub { $unknown })) if @f > 1 || @f && !secrets($f[0]); if ($o->{i} || $o->{inplace}) { replaces(@f) } else { reads(@f) }
});
sub copy_words { my ($o, @f) = @_; my ($to) = vals($o, 't', 'target-directory'); $to = $to ? { %$to, v => "$to->{v}/", m => "$to->{m}/" } : @f > 1 ? pop @f : undef; ($to, @f) }
on('cp mv', sub {
  my ($c, @w) = @_; my ($o, @f) = opts('tS', 'target-directory suffix', @w); (my $to, @f) = copy_words($o, @f);
  reads(@f); copied_to($to, @f) if $to && !$o->{n} && !$o->{'no-clobber'};
});
on('tee', sub { my ($c, @w) = @_; my ($o, @f) = opts('', '', @w); if ($o->{a} || $o->{append}) { appends(@f) } else { replaces(@f) } });
on('truncate', sub { my ($c, @w) = @_; my (undef, @f) = opts('sr', 'size reference', @w); replaces(@f) });
on('vercel vc', sub {
  my ($c, @w) = @_; my (undef, @f) = opts('AQtS', 'environment git-branch token scope cwd local-config global-config', @w);
  replaces($f[2] // mk('.env.local')) if @f > 1 && $f[0]{v} eq 'env' && $f[1]{v} eq 'pull';
});
on('curl', sub {
  my ($c, @w) = @_; my ($o, @url) = opts('AbcCdDeEFhHKmoPQrtTuUwxXyYz', 'data data-ascii data-binary data-raw data-urlencode json form upload-file output header request key cert cacert user url', @w);
  for (vals($o, qw(d data data-ascii data-binary json H header))) { reads(cut($_, 1)) if $_->{v} =~ /^\@/ }
  for (vals($o, 'data-urlencode')) { reads(cut($_, length $&)) if $_->{v} =~ /^[^=\@]*\@/ }
  for (vals($o, 'F', 'form')) { if ($_->{v} =~ /^[^=]*=[\@<]/) { my $x = cut($_, length $&); if ($x->{v} =~ /;/) { my $n = $-[0]; $x = { %$x, v => substr($x->{v}, 0, $n), m => substr($x->{m}, 0, $n) } } reads($x) } }
  reads(vals($o, 'T', 'upload-file')); replaces(vals($o, 'o', 'output'));
  if ($o->{O} || $o->{'remote-name'}) { for (@url) { replaces(mk($1)) if $_->{v} =~ m{/([^/?#]+)(?:[?#].*)?$} } }
});
on('wget', sub {
  my ($c, @w) = @_; my ($o) = opts('aoeiBtOTwQPUlADIXGR', 'output-document post-file body-file output-file', @w);
  replaces(vals($o, 'O', 'output-document')); reads(vals($o, 'post-file', 'body-file'));
});
on('scp', sub {
  my ($c, @w) = @_; my (undef, @f) = opts('cDFiJloPSX', '', @w); my $to = @f > 1 ? pop @f : undef; my $far = qr{^(?:scp://|[^/\\:]{2,}:)};
  for my $w (@f) { if ($w->{v} =~ $far) { my $x = cut($w, length $&); elsewhere(sub { reads($x) }) } else { reads($w) } }
  return unless $to; if ($to->{v} =~ $far) { my $x = cut($to, length $&); elsewhere(sub { replaces($x) }) if $x->{v} ne '' } else { copied_to($to, @f) }
});

# --- git -------------------------------------------------------------------------------
# git_words <words after git>: (the folder it works in, the command, its words)
sub git_words {
  my ($o, @r) = opts('+Cc', 'git-dir work-tree namespace config-env', @_); my $dir = $cwd;
  for (vals($o, 'C')) { local $cwd = $dir; ($dir) = (paths($_), $unknown) } my $n = @r ? (shift @r)->{v} : ''; return ($dir, $n, @r);
}
on('git', sub {
  my ($c, @w) = @_; (my $dir, my $sub, @w) = git_words(@w); local $cwd = $dir;
  if ($sub eq 'diff' && grep { $_->{v} eq '--no-index' } @w) { my (undef, @f) = opts('USGOl', '', @w); reads(@f) }
  if ($sub eq 'show') { # <rev>:<file>, from the top of the repository
    for my $w (@w) {
      next unless $w->{v} =~ /^[^-:][^:]*:(?=.)/s || @{$w->{holes} // []} && $w->{v} =~ /^:(?=.)/; my $f = cut($w, length $&); my $top = $cwd;
      if ($f->{v} !~ m{^\.\.?/}) { my $d = $cwd; while ($d ne '') { if (there("$d/.git")) { $top = $d; last } last unless $d =~ s{/[^/]*$}{} } }
      local $cwd = $top; reads($f);
    }
  }
});

# --- programs that run other commands ------------------------------------------------------
on('bash sh zsh dash ksh', sub {
  my ($c, @w) = @_;
  for (@w) { last unless $_->{v} =~ /^[-+]./; $prints = 1 if $_->{v} =~ /^-[a-zA-Z]*[xv]/ || $_->{v} eq '--verbose' }
  for (0 .. $#w - 1) { $prints = 1 if $w[$_]{v} =~ /^-\w*o$/ && $w[$_ + 1]{v} =~ /^(?:xtrace|verbose)$/ }
  my ($has, $s, @a) = shell_args(@w);
  if ($has) {
    my $t = text_of(shift @a // return); shift @a; my @p = map { my $x = text_of($_); $x =~ s/'/'\\''/g; "'$x'" } @a;
    if (@p) { $t =~ s/"?\$\{?([1-9])\}?"?/$p[$1 - 1] \/\/ "''"/ge; $t =~ s/"?\$[\@*]"?/@p/g }
    local $shell = 'sh'; judge_text($t);
  } elsif ($s || !@a) { local $shell = 'sh'; judge_text($_->{body}) for @{$c->{docs} // []} }
});
on('eval', sub { my ($c, @w) = @_; judge_text(join ' ', map { text_of($_) } @w) });
on('ssh', sub {
  my ($c, @w) = @_; my $f = '+BbcDEeFIiJLlmOopQRSWw'; (undef, my $host, @w) = opts($f, '', @w); return unless $host; (undef, @w) = opts($f, '', @w);
  my @t = @w ? join(' ', map { text_of($_) } @w) : map { $_->{body} } @{$c->{docs} // []}; elsewhere(sub { judge_text($_) for @t });
});
on('docker podman docker-compose kubectl', sub {
  my ($c, @w) = @_; my $f = 'user workdir env env-file detach-keys index container namespace context file project-name project-directory host profile';
  (undef, @w) = opts('+fpHcnl', $f, @w); (undef, @w) = opts('+fp', $f, @w[1 .. $#w]) if @w && $w[0]{v} =~ /^(?:compose|container)$/;
  return unless @w && $w[0]{v} eq 'exec'; (undef, undef, @w) = opts('+uwecn', $f, @w[1 .. $#w]); shift @w if @w && $w[0]{v} eq '--'; elsewhere(sub { judge_words($c, @w) });
});
on('cmd', sub {
  my ($c, @w) = @_; while (@w && $w[0]{v} =~ m{^//?([a-z])}i) { my $x = lc $1; shift @w; last if $x =~ /[ck]/ } return unless @w;
  judge_cmd(@w == 1 ? text_of($w[0]) : join ' ', map { my $t = text_of($_); $t =~ /\s/ ? "\"$t\"" : $t } @w);
});
on('pwsh powershell', sub {
  my ($c, @w) = @_; my $is_text;
  while (@w && $w[0]{v} =~ /^[-\/](\w+)/) {
    my $f = lc $1; shift @w; if ($f =~ /^c(?:o|om|omm|omma|omman|ommand)?$/) { $is_text = 1; last } return if $f =~ /^(?:f|file|e|ec|encodedcommand)$/;
    shift @w if $f =~ /^(?:ex|ep|executionpolicy|w|windowstyle|version|v|wd|workingdirectory|o|outputformat|inputformat|configurationname|custompipename|settingsfile)$/;
  }
  if (@w && $w[0]{v} eq '-' || !@w) { judge_ps($_->{body}) for @{$c->{docs} // []} } else { judge_ps(join ' ', map { text_of($_) } @w) }
});

# find: the same search with -print0 where it would run a program.
my %find_arg = map { $_ => 1 } qw(name iname path ipath wholename iwholename regex iregex regextype type xtype maxdepth mindepth mtime mmin ctime cmin atime amin newer size perm user group links inum);
my %find_bare = map { $_ => 1 } qw(o a or and not empty true false readable writable executable follow xdev mount daystart nouser nogroup);
# find_words <words after find>: { hits => paths it hands on, run => the word lists of -exec }
sub find_words {
  my @w = @_; my (@roots, @lead, @expr, @run, @names, $print, $cannot); my $r = {};
  while (@w && $w[0]{v} =~ /^-[HLP]$/) { push @lead, (shift @w)->{v} }
  push @roots, paths(shift @w) while @w && $w[0]{v} !~ /^(?:-|[(!]$)/; @roots = ($cwd) unless @roots;
  while (@w) {
    my $w = shift @w; my $v = $w->{v}; my $f = $v =~ /^--?(.+)/ ? $1 : '';
    if ($v =~ /^[()!]$/) { push @expr, $v }
    elsif ($f =~ /^(?:exec|execdir|ok|okdir)$/) { my @x; while (@w) { my $x = shift @w; last if $x->{v} eq ';' || $x->{v} eq '+' && @x && $x[-1]{v} eq '{}'; push @x, $x } push @run, \@x; push @expr, '-print0' }
    elsif ($f =~ /^(?:print|print0)$/) { $print = 1; push @expr, '-print0' }
    elsif ($f eq 'prune') { push @expr, '-prune' } elsif ($f eq 'depth') { }
    elsif ($f eq 'delete') { $r->{delete} = 1; push @expr, '-print0' }
    elsif ($f eq 'ls') { push @expr, '-true' }
    elsif ($find_arg{$f} && @w) { my $a = shift @w; push @names, $a->{v} if $f =~ /^(?:i?name|i?path|i?wholename)$/; $cannot = 1 if $a->{dyn}; push @expr, $v, $a->{v} }
    elsif ($find_bare{$f}) { push @expr, $v } else { $cannot = 1 }
  }
  $r->{run} = \@run; my $gone = $remote || grep { index($_, $unknown) >= 0 || !there($_) } @roots;
  if (!$cannot && !$gone) {
    @expr = (@expr ? ('(', @expr, ')') : (), '-print0') unless @run || $print || $r->{delete};
    my ($o, $rc) = capture('find', @lead, @roots, '(', '-name', 'node_modules', '-o', '-name', '.git', '-o', '-name', '.venv', ')', '-prune', '-o', '(', @expr, ')');
    $r->{hits} = [split /\0/, $o]; $gone = 1 if $rc && $o eq ''; # find failed
  }
  if ($cannot || $gone) { $r->{hits} = [map { my $n = $_; $n = could($n) if $n =~ /[*?\[]/; $n =~ s{.*/}{}s; $n eq '' ? () : "$roots[0]/$n" } @names] }
  return $r;
}
# hand_on <command> <paths> <words> <place>: judge the words with each secret path in the place, or after them
sub hand_on {
  my ($c, $hits, $words, $place) = @_; my $n = 0; local $found = 1; my %c = (%$c, docs => [], pipe => 0);
  for my $p (@$hits) {
    next unless kind($p) && secret($p); last if ++$n > 5; my $put = 0; my @w;
    for (@$words) { if ($place ne '' && index($_->{v}, $place) >= 0) { my $v = $_->{v}; $v =~ s/\Q$place\E/$p/g; push @w, mk($v); $put = 1 } else { push @w, $_ } }
    push @w, mk($p) if !$put && $place eq ''; judge_words(\%c, @w);
  }
}
on('find', sub {
  my ($c, @w) = @_; return unless grep { $_->{v} =~ /^-(?:exec|ok)/ } @w; my $r = find_words(@w); my @hits = map { full($_) } @{$r->{hits}};
  for (@{$r->{run}}) { judge_words({ %$c, docs => [], pipe => 0 }, @$_); hand_on($c, \@hits, $_, '{}') }
});
# piped <command>: the paths that a command of a pipe prints, as far as that is known.
# Add the programs that list files here.
sub piped {
  my $c = shift; return () unless ref $c && @{$c->{words}}; my @w = unwrap(@{$c->{words}}) or return (); my $n = name_of(shift @w);
  return map { full($_) } @{find_words(@w)->{hits}} if $n eq 'find';
  if ($n =~ /^(?:echo|printf|ls)$/) { my (undef, @f) = opts('', '', @w); return map { my $w = $_; map { paths(/\S/ ? { %$w, v => $_, m => $w->{glob} ? $_ : "\1" x length $_, holes => [] } : ()) } @{$w->{holes} // []} ? () : split /[\s\0]+/, $w->{v} } @f }
  if ($n =~ /^(?:sort|uniq|head|tail|tr|cat|tee)$/) { return piped($c->{pipe}) }
  if ($n =~ /^e?grep$/) {
    my ($o, @f) = opts('efmABC', $grep_long, @w); my ($e) = (vals($o, 'e', 'regexp'), @f); return () unless $e; my $t = $e->{v}; my $i = $o->{i} ? '(?i)' : '';
    $t =~ s/\\([|()+?{}])/\x01$1/g, $t =~ s/(?<!\x01)([|()+?{}])/\\$1/g, $t =~ s/\x01//g unless $n eq 'egrep' || $o->{E} || $o->{P};
    my $re = eval { qr/$i$t/ } or return piped($c->{pipe}); return grep { (/$re/ ? 1 : 0) != ($o->{v} ? 1 : 0) } piped($c->{pipe});
  }
  return ();
}
on('xargs', sub {
  my ($c, @w) = @_; my ($o, @r) = opts('+ILnPdsEa:i', 'replace max-args max-procs delimiter arg-file', @w); return unless @r;
  my ($at) = map { $_->{v} } vals($o, 'I', 'replace'); $at = '{}' if $o->{i} || defined $at && $at eq ''; reads(vals($o, 'a', 'arg-file'));
  judge_words({ %$c, pipe => 0 }, @r); hand_on($c, [piped($c->{pipe})], \@r, $at // '');
});

# --- inline code ----------------------------------------------------------------------------
my %code_flag = (node => qr/^(?:-(?:e|p|pe)$|--(?:eval|print)(?:=|$))/, python => qr/^-[A-Za-z]*c$/, perl => qr/^-[nplawsSi0-7.]*[eE]/, ruby => qr/^-[nplawsi0-7.]*e/, php => qr/^-[rBRE]$/, deno => qr/^eval$/);
my %code_value = (node => qr/^(?:-r|-C|--require|--import|--env-file|--env-file-if-exists|--loader|--conditions)$/, python => qr/^-[WX]$/, perl => qr/^-I$/, ruby => qr/^-[rI]$/, php => qr/^-[dc]$/, deno => qr/^\0/);
sub interpreter {
  my ($kind, $c, @w) = @_; my ($code, $edit, $script) = (0, 0, 0); my @f;
  while (@w) {
    my $w = shift @w; my $v = $w->{v};
    if (!$script && $v =~ $code_flag{$kind}) {
      $code = 1; my $n = $+[0]; $edit = 1 if $kind =~ /^(?:perl|ruby)$/ && substr($v, 0, $n) =~ /i/;
      my $t = $n < length $v || $v =~ /=$/ ? cut($w, $n) : shift @w; in_code(filled($t, sub { $unknown })) if $t; next;
    }
    if ($v =~ $code_value{$kind}) { shift @w; next }
    if ($v =~ /^-./) { return if $kind eq 'python' && $v eq '-m'; $edit = 1 if $kind =~ /^(?:perl|ruby)$/ && $v =~ /^-[a-z0-7]*i/; next }
    if ($v eq '-') { $code = 1; next }
    $script = 1 unless $code; push @f, $w;
  }
  return if $script && !$code; in_code($_->{hole} // $_->{body}) for @{$c->{docs} // []}; if ($edit) { replaces(@f) } else { reads(@f) }
}
on('node nodejs bun', sub { interpreter('node', @_) });
on('python python2 python3 py ' . join(' ', map { "python3.$_" } 6 .. 20), sub { interpreter('python', @_) });
on($_, do { my $n = $_; sub { interpreter($n, @_) } }) for qw(perl ruby php deno);

# --- where the shell is, and its variables (EG5) ------------------------------------------------
sub go { my $w = shift; my $was = $cwd; ($cwd) = !$w ? $home : $w->{v} eq '-' ? $unknown : (paths($w), $unknown); $cwd = $unknown if $remote && $cwd !~ m{^/} }
on('cd pushd', sub { my ($c, @w) = @_; my (undef, @f) = opts('', '', @w); go($f[0]) });
on('popd', sub { $cwd = $unknown });
on('source .', sub { my ($c, @w) = @_; push @loaded, secrets($w[0]) if @w });
on('printenv', sub { $prints = 1 });
on('set', sub {
  my ($c, @w) = @_; $prints = 1 if !@w && $shell eq 'sh';
  for my $i (0 .. $#w) { my $v = $w[$i]{v}; last if $v eq '--' || $v !~ /^[-+]/ && !($i && $w[$i - 1]{v} =~ /^[-+]\w*o$/); $prints = 1 if $v =~ /^-[a-zA-Z]*[xv]/ || $v =~ /^(?:xtrace|verbose)$/ && $w[$i - 1]{v} =~ /^-/ }
});
on('export declare typeset readonly local', sub { my ($c, @w) = @_; $prints = 1 if !grep({ $_->{v} !~ /^-/ || @{$_->{holes} // []} } @w) || grep { $_->{v} =~ /^-[a-zA-Z]*p/ } @w });
on('echo printf print', sub { my ($c, @w) = @_; for (@w) { $prints = 1 if grep { /^\$(?!\((?!\()|[?#]$|\{[?#]\}$)/ } @{sources($_)} } });

# --- cmd ---------------------------------------------------------------------------------------
sub judge_cmd { # its words split at blanks, "..." keeps them; there is no escape but ^
  my $t = shift; my (@list, $c); my $new = sub { $c = { words => [], redirs => [], ins => [], docs => [], depth => 0, pipe => 0 }; push @list, $c }; $new->(); my $to;
  while ($t =~ /\G(?:(\s+)|(&&?|\|\|?|[()])|(\d?>>?|<)(?:&\d)?|((?:"[^"]*"?|\^.|[^\s&|()<>"^])+)|(.))/gcs) {
    if (defined $2) { $new->() } elsif (defined $3) { $to = $3 } elsif (defined $4) {
      my $v = $4; $v =~ s/["^]//g; my $w = { v => $v, m => $v }; $w->{glob} = 1 if $v =~ /[*?]/;
      if (!defined $to) { push @{$c->{words}}, $w } elsif ($to eq '<') { push @{$c->{ins}}, { op => '<', w => $w } } else { $to =~ s/^\d//; push @{$c->{redirs}}, { op => $to, w => $w } } undef $to;
    }
  }
  local $shell = 'cmd'; judge_list(\@list);
}
on('type', sub { my ($c, @w) = @_; reads(@w) if $shell eq 'cmd' });
on('copy move', sub { my ($c, @w) = @_; return unless $shell eq 'cmd'; my @f = grep { $_->{v} !~ m{^/-?[a-z]$}i } @w; my $to = @f > 1 ? pop @f : undef; reads(@f); copied_to($to, @f) if $to });
on('chdir', sub { my ($c, @w) = @_; go($w[-1]) if @w && $shell eq 'cmd' });

# --- PowerShell -------------------------------------------------------------------------------------
# The same lists of commands as Reader makes. ( ) and { } are read as lists of
# their own, one deeper and before the command they stand in. A word after a comma
# goes to {more} of the word before it.
{
  package PsReader;
  sub new { my ($c, $s) = @_; bless { s => $s, out => [], depth => 0 }, $c }
  sub run { my $o = shift; pos($o->{s}) = 0; $o->list(''); $o->{out} }
  sub fresh { my ($o, $pipe) = @_; { words => [], redirs => [], ins => [], docs => [], depth => $o->{depth}, pipe => $pipe // 0 } }
  sub inner { my ($o, $close, $of) = @_; $o->{depth}++; $o->list($close, $of); $o->{depth}-- }
  sub list {
    my ($o, $close, $of) = @_; my $c = $o->fresh; $c->{method} = $of if defined $of; my $comma = 0; my $end = -1;
    my $done = sub { my $pipe = shift; my $w = $c->{words}; splice @$w, 0, 2 while @$w > 1 && $w->[1]{m} =~ /^[-+*\/%]?=$/; shift @$w if @$w && $w->[0]{m} =~ /^(?:return|throw)$/i; push @{$o->{out}}, $c if @$w || @{$c->{redirs}}; $c = $o->fresh($pipe ? $c : 0); $comma = 0 };
    for ($o->{s}) {
      while (1) {
        if (/\G\z/gc) { die "open $close\n" if $close ne ''; $done->(0); return }
        if (/\G(?:[ \t\r]+|`\r?\n)/gc) { next }
        if (/\G<#.*?#>/gcs || /\G#[^\n]*/gc) { next }
        if (/\G(?:\n|;|&&|\|\|)/gc) { $done->(0); next }
        if (/\G\|/gc) { $done->(1); next }
        if (/\G&/gc) { $done->(0) if @{$c->{words}}; next }
        if (/\G,/gc) { $comma = 1; next }
        if (/\G([)}])/gc) { my $x = $1; if ($x eq $close) { $done->(0); return } die "unbalanced\n" }
        if (/\G[\$\@]?\(/gc) {
          my $w = $c->{words}; my $m = @$w && $end == $-[0] && $w->[-1]{m} =~ /(?:::|\.)(\w+)$/ ? lc $1 : undef; my $keep = pos; $o->inner(')', $m);
          push @$w, { v => '', m => '', dyn => 1, holes => [0], hsrc => ['$()'] } unless defined $m; next;
        }
        if (/\G\@?\{/gc) {
          $o->inner('}'); my $w = $c->{words}; if (@$w && $w->[0]{m} =~ /^(?:if|else|elseif|while|foreach|for|do|try|catch|finally|switch|function|param|begin|process|end)$/i) { $done->(0) } else { push @$w, { v => '', m => '', block => 1 } } next;
        }
        if (/\G[\d*]?(>>?)(&\d)?[ \t]*/gc) { my ($op, $dup) = ($1, $2); next if defined $dup; push @{$c->{redirs}}, { op => $op, w => $o->word }; next }
        my $w = $o->word; $end = pos;
        if ($comma && @{$c->{words}}) { push @{$c->{words}[-1]{more}}, $w } else { push @{$c->{words}}, $w } $comma = 0;
      }
    }
  }
  sub hole { my ($w, $src) = @_; $w->{dyn} = 1; push @{$w->{holes}}, length $w->{v}; push @{$w->{hsrc}}, $src }
  sub quoted { my ($w, $t) = @_; $w->{v} .= $t; $w->{m} .= "\1" x length $t; $w->{q} = 1 }
  sub word {
    my $o = shift; my $w = { v => '', m => '' }; my $var = qr/\$(?:\{[^}]*\}|(?:\w+:)?\w+|[\$?^])/;
    for ($o->{s}) {
      my $from = pos;
      while (1) {
        if (/\G\@'[ \t]*\r?\n(.*?)\r?\n'\@/gcs || /\G\@"[ \t]*\r?\n(.*?)\r?\n"\@/gcs) { quoted($w, $1) }
        elsif (/\G'((?:[^']|'')*)'/gc) { my $t = $1; $t =~ s/''/'/g; quoted($w, $t) }
        elsif (/\G"/gc) {
          $w->{q} = 1;
          while (1) {
            if (/\G([^"`\$]+)/gc) { quoted($w, $1) } elsif (/\G""/gc) { quoted($w, '"') } elsif (/\G"/gc) { last }
            elsif (/\G`(.)/gcs) { quoted($w, $1) } elsif (/\G\$\(/gc) { $o->inner(')'); hole($w, '$()') } elsif (/\G$var/gc) { hole($w, $&) }
            elsif (/\G\$/gc) { quoted($w, '$') } else { die "open quote\n" }
          }
        }
        elsif (/\G`(.)/gcs) { quoted($w, $1) }
        elsif ($w->{v} eq '' && @{$w->{holes} // []} == 1 && /\G(?==)/gc) { last }
        elsif ($w->{v} eq '' && !$w->{holes} && /\G=/gc) { $w->{v} = $w->{m} = '='; last }
        elsif (/\G$var/gc) { hole($w, $&) }
        elsif (/\G([^\s;|&(){},<>'"`\$]+|\$|<)/gc) { $w->{v} .= $1; $w->{m} .= $1 }
        else { last }
      }
      die "cannot read\n" if pos == $from;
    }
    $w->{glob} = 1 if $w->{m} =~ /[*?\[]/; return $w;
  }
}
sub judge_ps { local $shell = 'ps'; judge_list([map { ps_method($_) ? () : $_ } @{PsReader->new($_[0])->run}]) }
# ps_method <list in the ( ) of a .NET call>: [IO.File]::ReadAllText('...')
sub ps_method {
  my $c = shift; my $m = $c->{method} // return 0; my ($w) = @{$c->{words}} or return 1; my @more = @{$w->{more} // []}; my $one = { %$w, more => [] };
  if ($m =~ /^(?:readall\w*|readlines\w*|open|openread|opentext|new)$/) { reads($one) }
  elsif ($m =~ /^(?:copy|move|replace)$/ && $w->{v} ne '' && @more) { reads($one); copied_to($more[0], $one) }
  elsif ($m =~ /^(?:writeall\w*|create|createtext|openwrite)$/) { replaces($one) }
  elsif ($m =~ /^appendall/) { appends($one) }
  return 1;
}
# ps_args <words>: ({ parameter => value word }, the other words). A shortened name is found by its start.
my @ps_switch = qw(raw force append noclobber recurse wait quiet list simplematch casesensitive allmatches notmatch passthru nonewline asbytestream confirm whatif verbose usebasicparsing hidden file directory name:switch);
my @ps_value = qw(path literalpath lp pspath filepath destination value encoding pattern filter include exclude totalcount tail head first last delimiter readcount stream itemtype type name inputobject width context variable outfile infile uri method body headers target);
sub ps_args {
  my @w = @_; my (%o, @f);
  while (@w) {
    my $w = shift @w; if ($w->{m} !~ /^-([A-Za-z]\w*)(:?)/) { push @f, $w; next } my ($n, $colon) = (lc $1, $2); my $len = length $&;
    if (!grep { $_ eq $n } @ps_switch, @ps_value) { my @hit = grep { index($_, $n) == 0 } @ps_value, @ps_switch; $n = $hit[0] if @hit }
    if ($colon) { $o{$n} = $len < length $w->{v} ? cut($w, $len) : shift(@w) // $none } elsif (grep { $_ eq $n } @ps_switch) { $o{$n} = $none } else { $o{$n} = shift(@w) // $none }
  }
  return (\%o, @f);
}
sub ps_path { my $o = shift; grep { $_ } @$o{qw(path literalpath lp pspath filepath)} }
sub ps_piped { # the files a pipe hands on: '.env' | gc, Get-ChildItem .env | gc
  my $c = $_[0]{pipe}; return () unless ref $c && @{$c->{words}}; my ($w, @r) = @{$c->{words}};
  return $w if $w->{q}; return () unless $w->{v} =~ /^(?:get-childitem|gci|ls|dir|get-item|gi|resolve-path)$/i; my ($o, @f) = ps_args(@r); my @p = (ps_path($o), @f);
  my ($n) = grep { $_ } @$o{qw(filter include)}; if ($n) { my ($d) = @p; return $d ? { %$n, v => "$d->{v}/$n->{v}", m => "$d->{m}/$n->{m}", glob => 1 } : $n } return @p;
}
ps_on('get-content gc type cat format-hex fhx', sub { my ($c, @w) = @_; my ($o, @f) = ps_args(@w); @f = (ps_path($o), @f); reads(@f ? @f : ps_piped($c)) });
ps_on('select-string sls', sub { my ($c, @w) = @_; my ($o, @f) = ps_args(@w); shift @f unless $o->{pattern}; @f = (ps_path($o), @f); reads(@f ? @f : ps_piped($c)) });
ps_on('copy-item cpi cp copy move-item mi mv move', sub {
  my ($c, @w) = @_; my ($o, @f) = ps_args(@w); my @from = ps_path($o); @from = @f ? shift @f : ps_piped($c) unless @from; my $to = $o->{destination} // shift @f;
  reads(@from); copied_to($to, @from) if $to;
});
ps_on('set-content sc clear-content clc', sub { my ($c, @w) = @_; my ($o, @f) = ps_args(@w); my @p = ps_path($o); replaces(@p ? @p : $f[0] // ()) });
ps_on('add-content ac', sub { my ($c, @w) = @_; my ($o, @f) = ps_args(@w); my @p = ps_path($o); appends(@p ? @p : $f[0] // ()) });
ps_on('out-file tee-object tee', sub {
  my ($c, @w) = @_; my ($o, @f) = ps_args(@w); my @p = ps_path($o); return if $o->{noclobber}; block($o->{append} ? 'append_ps' : 'replace', $_) for grep { $_->{exists} } secrets(@p ? @p : $f[0] // ());
});
ps_on('new-item ni', sub {
  my ($c, @w) = @_; my ($o, @f) = ps_args(@w); return unless $o->{force}; my ($p) = (ps_path($o), @f); my $n = $o->{name};
  $p = $p ? { %$p, v => "$p->{v}/$n->{v}", m => "$p->{m}/$n->{m}" } : $n if $n; replaces($p) if $p;
});
ps_on('invoke-webrequest iwr invoke-restmethod irm', sub { my ($c, @w) = @_; my ($o) = ps_args(@w); replaces($o->{outfile}) if $o->{outfile}; reads($o->{infile}) if $o->{infile} });
ps_on('set-location sl cd chdir push-location pushd', sub { my ($c, @w) = @_; my ($o, @f) = ps_args(@w); go((ps_path($o), @f)[0]) });
ps_on('invoke-expression iex', sub { my ($c, @w) = @_; my (undef, @f) = ps_args(@w); judge_ps(text_of($_)) for @f });

# --- the switch (EG11) ----------------------------------------------------------------------------
# switch_lines <text>: "on" or "off" for each line that switches the guard
sub switch_lines { map { my $l = plain($_); $l =~ /^(?:tat khoa env|env guard off)$/ ? 'off' : $l =~ /^(?:bat khoa env|env guard on)$/ ? 'on' : () } owner_lines($_[0]) }
sub session_dir { my $in = shift; real(posix($ENV{CLAUDE_PROJECT_DIR} || $in->{cwd} || Cwd::getcwd())) }
sub owner_prompt {
  my $in = shift; my $t = $in->{prompt} // ''; $t =~ s/\r//g;
  return if $t =~ /<(?:cross-session-message|agent-message|teammate-message|task-notification)(?:[\s>]|$)/;
  $t =~ s{<pasted_content\b.*(?:</pasted_content[^>]*>|\z)}{}s; # not typed
  my @do = switch_lines($t) or return; my $id = repo_of(session_dir($in) . '/x');
  if ($id eq '') { print "Lodestar: the env guard was not switched: this folder is in no git repository, and files there are always guarded.\n"; return }
  my $off = $do[-1] eq 'off'; my @l = grep { $_ ne $id } off_list(); push @l, $id if $off;
  if (!eval { put("$own_state/off.txt", join '', map { "$_\n" } @l); 1 }) { print "Lodestar: the env guard was NOT switched: its state cannot be written.\n"; return }
  print 'Lodestar: the owner turned the env guard ', ($off ? 'off' : 'on'), " in this repository, with all its worktrees.\n";
}
$helper{session} = sub { # the session start
  my $in = eval { json(do { local $/; <STDIN> } // '') }; $in = {} unless ref $in eq 'HASH';
  print "Lodestar: the env guard is OFF in this repository, because the owner turned it off. No call that prints, copies or replaces a file with keys is stopped here, so keep their content out of the session yourself. The owner turns it on by typing: bật khóa env (or: env guard on)\n" if is_off(session_dir($in) . '/x');
};
# is_state <full path>: the folder with the state of the guard, or in it
sub is_state {
  my $p = shift; return 0 if $remote;
  return $p =~ m{(?:^|/)\.lodestar/env-guard(?:/|$)|(?:^|/)off\.txt$}i if $p =~ /[%$unknown]/; # only the shell knows the folder
  return in_or_is(key($p), key(posix($own_state)));
}
# What may name the state: programs that only read or list, and those whose text is judged by itself.
my %state_reader = map { $_ => 1 } qw(ls cat head tail less more stat test [ [[ file wc grep egrep fgrep rg diff cmp echo printf cd pushd realpath readlink dirname basename du tree cksum md5sum sha256sum jq for case git gh
  bash sh zsh dash ksh eval ssh docker podman pwsh powershell cmd get-content gc type get-childitem gci dir get-item gi test-path resolve-path select-string sls set-location sl write-output write-host);
my $state_text = qr{env-guard['"`/\\,\s]+off\.txt|\.lodestar['"`/\\,\s]+env-guard(?!\.)}i;
sub guard_words { # a program and its words, in a call that names the guard
  my ($c, @w) = @_; return if $remote; @w = unwrap(@w) or return; @w = map { ($_, @{$_->{more} // []}) } @w;
  for my $i (0 .. $#w - 1) { # the hook reads the owner's lines, so an agent does not feed it
    next unless $w[$i + 1]{v} eq 'hook'; my $n = $w[$i]{v}; $switches = 1 if $n =~ m{(?:^|[/\\])env-guard\.(?:sh|pl)$}i || $n eq '' && $w[$i]{dyn};
  }
  my $n = lc name_of(my $first = shift @w);
  if ($n eq 'xargs') { my (undef, @r) = opts('+ILnPdsEa:i', 'replace max-args max-procs delimiter arg-file', @w); guard_words($c, @r, map({ mk($_) } piped($c->{pipe})), ref $c->{pipe} ? @{$c->{pipe}{words}} : ()) if @r; return }
  if ($n =~ /^(?:claude|orca|tmux)$/) { # the line of the owner, sent by an agent to a session
    my @t = map { text_of($_) } @w; push @t, map { $_->{body} } @{$c->{docs} // []}; push @t, map { text_of($_) } @{$c->{pipe}{words}} if ref $c->{pipe};
    s/\\n/\n/g for @t; $switches = 1 if grep { switch_lines($_) } @t; return;
  }
  if ($n =~ /^(?:node|nodejs|bun|deno|perl|ruby|php|py|python[\d.]*)$/) { $switches = 1 if grep { $_ =~ $state_text } map({ text_of($_) } @w), map { $_->{body} } @{$c->{docs} // []} }
  return if $state_reader{$n} || $n eq 'find' && !grep { $_->{v} =~ /^-(?:delete|exec|ok|fprint|fls)/ } @w;
  my $takes = $n =~ /^(?:rm|rmdir|rd|del|erase|ri|remove-item)$/; my @p;
  for my $w (@w) {
    next if length $w->{v} > 1000 || $w->{v} =~ /\n/; my @x = paths($w); push @x, paths(cut($w, length $&)) if $w->{v} =~ /^[\w-]+=/;
    for my $p (@x) { $switches = 1 if is_state($p) || $takes && $p !~ /[%$unknown]/ && -d $p && -e $own_state && in_or_is(key(posix($own_state)), key($p)) } push @p, \@x;
  }
  if ($n =~ /^(?:cp|mv|ln|copy|move|copy-item|move-item|cpi|mi|robocopy|rsync)$/ && @p > 1) { # a folder "env-guard" put in the place of the state
    my @names = map { m{([^/]+)/?$} ? $1 : () } map { @$_ } @p; for my $d (map { @$_ } @p) { $switches = 1 if grep { is_state("$d/$_") } grep { lc eq 'env-guard' } @names }
  }
}

# --- the tools ------------------------------------------------------------------------------------
$tool{Read} = sub { my $s = secret(full($_[0]{file_path} // '')); block('read', $s) if $s };
$tool{Edit} = sub { my $s = secret(full($_[0]{file_path} // '')); block('replace', $s) if $s };
$tool{Write} = sub { my $s = secret(full($_[0]{file_path} // '')); block('replace', $s) if $s && $s->{exists} };
$tool{Bash} = $tool{Monitor} = sub { judge_text($_[0]{command} // '') };
$tool{PowerShell} = sub { judge_ps($_[0]{command} // '') };

sub hook {
  my $in = json(do { local $/; <STDIN> } // ''); return owner_prompt($in) if ($in->{hook_event_name} // '') eq 'UserPromptSubmit'; my $do = $tool{$in->{tool_name} // ''} or return print 'PASS';
  $cwd = posix($in->{cwd} || Cwd::getcwd()); $home = posix($home); my $i = $in->{tool_input};
  if (ref $i eq 'HASH') {
    (my $t = $i->{command} // '') =~ s/['"`\\]//g; $about_guard = 1 if $t =~ /env.?guard|lodestar|off\.txt|kh\S{1,12} env/i || $t ne '' && is_state($cwd);
    $switches = 1 if ($in->{tool_name} // '') =~ /^(?:Edit|Write)$/ && is_state(full($i->{file_path} // ''));
  }
  $do->(ref $i eq 'HASH' ? $i : {}, $in);
  if ($prints) { block('load', $_) for @loaded }
  answer();
}
$helper{hook} = \&hook;

binmode STDOUT;
my $command = shift // '';
eval {
  if ($command =~ /^(?:names|add|copy)$/) {
    $SIG{__WARN__} = sub { }; $cwd = posix(Cwd::getcwd()); $home = posix($home);
    our %file_helper; require(($self_dir =~ m{^(?:/|\\|[A-Za-z]:)} ? '' : './') . "$self_dir/env-files.pl"); $helper{$command} = $file_helper{$command};
  }
  my $do = $helper{$command} or die "usage: env-guard.sh names <file> | add <file> <NAME> | copy --from|--to <worktree>. Only a line that the owner types switches the guard\n"; $do->(@ARGV); 1;
} or do { my $e = $@; $e = "this failed\n" if $e =~ / line \d+\.$/; print STDERR "env-guard.sh: ", ($command eq 'hook' ? "this call cannot be read\n" : $e); exit 1 };
