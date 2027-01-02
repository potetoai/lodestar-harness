#!/usr/bin/env perl
# The reader behind env-guard.sh: does a call print, copy or replace a file that
# holds keys? "EG" numbers are the criteria in plans/completed/env-guard.md.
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
my $session_cwd = ''; # where the session is; $cwd follows each cd
my $unknown = "\2"; # stands for a part of a path that only the shell knows
my (%on, %ps_on, %tool, %helper);
sub on { my ($names, $do) = @_; push @{$on{$_}}, $do for split ' ', $names }
sub ps_on { my ($names, $do) = @_; push @{$ps_on{$_}}, $do for split ' ', $names }

# A call that takes too long: env-guard.sh waits 10 seconds and then decides by
# itself. Nothing may go on after that, so the program that runs is stopped too.
our $child; # guard-lib.pl
sub time_limit { $SIG{ALRM} = sub { kill 'KILL', $child if $child; exit 1 }; alarm 9 }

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
my %untracked; # real paths that secret_in found to be not tracked
# is_public <real path>: tracked and as committed; "changed" when only the content differs
sub is_public {
  my $r = shift; my ($dir, $n) = $r =~ m{^(.*)/([^/]+)$} or return ''; return '' if on_fail_list($n); return '' if $untracked{$r}; $dir = '/' if $dir eq '';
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
# block <what: a key of %why, or a text> <secret> [hint]: the call must not run. {} as the
# secret: no file is known, the text is the whole line. The hint is the way out.
sub block { my ($what, $s, $hint) = @_; push @bad, [$what, $s, $hint, !$remote && index($s->{path} // '', $unknown) >= 0] unless $said{"$what " . ($s->{path} // '')}++ }
my %why = (
  read => 'this call would print, copy or send it',
  replace => 'this call would replace or change it, and its keys would be lost',
  append => 'its last line has no line break, or cannot be checked, so the new line would join it',
  append_ps => 'PowerShell may add the text in another encoding, or join it to the last line',
  shown => 'git would print its content here',
  search => 'this search would print its lines',
  lose => 'this call would delete it, and its keys would be lost',
  compose => 'docker compose would print its values here',
  load => 'this call loads it and also prints variables or traces the shell' );
sub answer {
  if ($switches) { print "BLOCKLodestar env guard: nothing was run. This call could switch the env guard or change its state. Only a line that the owner types switches it. Ask the owner if it must be off.\n"; return }
  if (!@bad) { print defined $note ? "NOTE$note" : 'PASS'; return }
  my $g = "bash $self_dir/env-guard.sh"; my (@l, %do);
  for (@bad[0 .. ($#bad > 4 ? 4 : $#bad)]) {
    my ($what, $s, $hint, $lost) = @$_; $do{0} //= $hint if defined $hint; if (!defined $s->{path}) { push @l, "- $what."; next } my $f = shown($s->{path});
    push @l, "- $f holds keys: " . ($why{$what} // $what) . '.';
    push @l, '  The folder is not known to the guard (a part of the path is in a variable or a command); write the path out, then it can look.' if $lost;
    push @l, '  git tracks it, but it differs from the commit, so it counts as secret until the commit.' if $s->{changed};
    if ($what eq 'compose') { $do{0} //= 'Use a form that prints no values: docker compose config -q, or --services.' }
    elsif ($what eq 'lose') { $do{2} = 'Move it to a safe place first when it is still needed, or ask the owner to delete it.' }
    elsif ($what =~ /^(?:shown|search)$/) { }
    elsif ($what eq 'read' && $s->{kind} eq 'env') { $do{1} = "To see which names it has, without values: $g names \"$f\"" }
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
      if (!@hit || $shell ne 'sh') { (my $dot = $q) =~ s{(?<=/)(?=[*?\[][^/]*$)}{.}; push @hit, grep { !m{/\.\.?$} } File::Glob::bsd_glob($dot, File::Glob::GLOB_QUOTE() | ($fold ? File::Glob::GLOB_NOCASE() : 0)) if $shell ne 'sh' && !$remote && $dot ne $q && index($q, $unknown) < 0 } # there * takes names with a dot in front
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
# in_code <text>: a quoted string in inline code that is the path of a secret file. The name of
# a key file without a slash ('menu.key') is mostly a field or a text: it counts when the file exists.
sub in_code {
  my $t = shift; my @at; push @at, $-[0] while $t =~ /['"`]/g;
  for my $i (0 .. $#at - 1) {
    my $n = $at[$i + 1] - $at[$i] - 1; next if $n < 3 || $n > 1000; my $s = substr $t, $at[$i] + 1, $n;
    $s =~ s/\$\{[^{}]*\}|#\{[^{}]*\}|\$\w+/$unknown/g; $s =~ s/^\s*[<>+|]*\s*//; $s =~ s/\\\\/\//g; $s =~ s{^file:/*(?=/)}{};
    next if $s =~ /[\n()\[\]{};,=+]/ || $s =~ m{(?:^|\s)[^/\\]*\s[^/\\]*$}; my $x = secret(full($s)) or next;
    block('read', $x) if $x->{kind} eq 'env' || $x->{exists} || $s =~ m{[/\\]};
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
  if ($n =~ /^(?:uv|poetry|pipenv|pdm|rye)$/) { # <tool> run <program>
    my $long = 'directory project config-file color cache-dir'; (undef, @w) = opts('+CP', $long, @w); return unless @w && $w[0]{v} eq 'run';
    (undef, @w) = opts('+pPCw', "$long with with-editable with-requirements extra group only-group no-group package python env-file index index-url default-index extra-index-url find-links", @w[1 .. $#w]);
    return judge_words($c, @w);
  }
  if ($n =~ /^(?:pnpm|yarn)$/) { my (undef, @r) = opts('+CF', 'filter dir cwd', @w); @w = @r if @r && $r[0]{v} =~ /^(?:exec|dlx|x)$/; return judge_words($c, @r) if @r && $r[0]{v} =~ /^(?:vercel|vc|tsx|ts-node|node)$/ }
  if ($n eq 'bun' && @w && $w[0]{v} eq 'x') { $n = 'bunx'; shift @w }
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
  my ($c, @w) = @_; my $f = 'user workdir env env-file detach-keys index container namespace context file project-name project-directory host profile kubeconfig cluster pod-running-timeout';
  if (name_of((unwrap(@{$c->{words}}))[0] // $none) eq 'kubectl') { # its flags may stand on both sides of the pod; the command follows "--"
    my ($exec, $at); for (0 .. $#w) { $exec = 1 if $w[$_]{v} eq 'exec'; if ($w[$_]{v} eq '--') { $at = $_; last } }
    if ($exec && defined $at) { return elsewhere(sub { judge_words($c, @w[$at + 1 .. $#w]) }) }
  }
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
  my ($c, $hits, $words, $place) = @_; my ($n, $dirs) = (0, 0); local $found = 1; my ($run) = map { name_of($_) } grep { defined } (unwrap(@$words))[0]; my $deep = ($run // '') =~ /^(?:rm|rg|[ef]?grep)$/; my %c = (%$c, docs => [], pipe => 0);
  for my $p (@$hits) {
    if ($deep && -d $p) { last if ++$dirs > 20 } else { next unless kind($p) && secret($p); last if ++$n > 5 } my $put = 0; my @w;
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
  if ($n eq 'git') { # the files git ls-files prints
    my ($dir, $sub, @r) = git_words(@w); return () if $remote || $sub ne 'ls-files' || index($dir, $unknown) >= 0 || !-d $dir; my ($o, @f) = opts('xX', 'exclude exclude-from exclude-per-directory', @r); local $cwd = $dir;
    my ($t) = git(real($dir) . '/', 'ls-files', '-z', (map { "-$_" } grep { $o->{$_} } qw(c o i m d)), (map { "--$_" } grep { $o->{$_} } qw(cached others ignored modified deleted exclude-standard)), map({ ('-x', (in_shell($_))[1]) } vals($o, 'x', 'exclude')), '--', map { my ($b, @t) = in_shell($_); @t } @f);
    return map { full($_) } split /\0/, $t;
  }
  if ($n =~ /^(?:rg|[ef]?grep)$/) { # names: rg --files, grep -rl
    my ($o, @s) = search_of($n, $c, @w); my @p = map { $_->{path} } @s; return @p if $o->{files};
    if (grep { $o->{$_} } qw(l files-with-matches)) {
      my @e = vals($o, 'e', 'regexp'); @e = (opts('efmABCdDgtTrjME', $n eq 'rg' ? $rg_long : $grep_long, @w))[1] unless @e; return @p if !@p || !defined $e[0] || vals($o, 'f', 'file');
      my ($t, $rc) = capture('grep', '-l', '--null', (map { "-$_" } grep { $o->{$_} } qw(i w x)), $n eq 'rg' || $o->{P} ? '-P' : $n eq 'fgrep' || $o->{F} ? '-F' : $n eq 'egrep' || $o->{E} ? '-E' : (), map({ ('-e', $_->{v}) } @e), '--', @p); return $rc > 1 ? @p : split /\0/, $t;
    }
  }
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
my %code_value = (node => qr/^(?:-r|-C|--require|--import|--env-file|--env-file-if-exists|--loader|--conditions|-P|-O|--project|--compiler-options|--compilerOptions|--tsconfig)$/, python => qr/^-[WX]$/, perl => qr/^-I$/, ruby => qr/^-[rI]$/, php => qr/^-[dc]$/, deno => qr/^\0/);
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
on('node nodejs bun tsx ts-node ts-node-esm', sub { interpreter('node', @_) });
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
    my $done = sub { my $pipe = shift; my $w = $c->{words}; splice @$w, 0, 2 while @$w > 1 && $w->[1]{m} =~ /^[-+*\/%]?=$/; splice @$w, 0, 2 if @$w > 1 && $w->[1]{m} =~ /^in$/i && @{$w->[0]{holes} // []}; shift @$w if @$w && $w->[0]{m} =~ /^(?:return|throw)$/i; push @{$o->{out}}, $c if @$w || @{$c->{redirs}}; $c = $o->fresh($pipe ? $c : 0); $comma = 0 };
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
          my $w = $c->{words}; my $m = @$w && $end == $-[0] && $w->[-1]{m} =~ /(?:::|\.)(\w+)$/ ? lc $1 : undef; my $from = @{$o->{out}}; $o->inner(')', $m);
          my @in = grep { $_->{depth} == $o->{depth} + 1 } @{$o->{out}}[$from .. $#{$o->{out}}]; my $path = @in == 1 && !$in[0]{pipe} && !@{$in[0]{redirs}} ? main::ps_value($in[0]) : undef;
          if (defined $m) { $w->[-1] = $path if $path; next }
          $path //= { v => '', m => '', dyn => 1, holes => [0], hsrc => ['$()'] }; /\G(?:\.\w+)+(?![\w(])/gc; # (...).FullName
          if ($comma && @$w) { push @{$w->[-1]{more}}, $path } else { push @$w, $path } $comma = 0; next;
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
        elsif (/\G\$PWD\.(?:Path|ProviderPath)\b/gci) { hole($w, '$PWD') }
        elsif (/\G$var/gc) { hole($w, $&) }
        elsif (/\G([^\s;|&(){},<>'"`\$]+|\$|<)/gc) { $w->{v} .= $1; $w->{m} .= $1 }
        else { last }
      }
      die "cannot read\n" if pos == $from;
    }
    $w->{glob} = 1 if $w->{m} =~ /[*?\[]/; return $w;
  }
}
# ps_value <the command in ( )>: the word for the path it gives, or undef when that
# is not known: (Join-Path $PWD '.env'), (Resolve-Path .env), ('a' + 'b'), [IO.Path]::Combine(...)
sub ps_value {
  my $c = shift; my ($w, @r) = @{$c->{words}} or return undef; my $n = lc $w->{v};
  if (defined $c->{method}) { return $c->{method} eq 'combine' ? ps_glue('/', $w, @{$w->{more} // []}) : $c->{method} eq 'getfullpath' ? $w : undef }
  return { v => '', m => '', dyn => 1, q => 1, holes => [0], hsrc => ['$PWD'] } if !@r && $n =~ /^(?:get-location|gl|pwd)$/;
  if ($n =~ /^(?:join-path|resolve-path|rvpa|convert-path|cvpa|get-item|gi|get-childitem|gci|ls|dir)$/) {
    my ($o, @f) = ps_args(ps_rec(@r)); my ($p) = (ps_path($o), @f); return undef unless $p; if ($n ne 'join-path') { return $o->{recurse} || $o->{filter} || $o->{include} ? undef : { %$p, q => 1 } }
    my ($child) = map { $o->{$_} } grep { /^child/ } keys %$o; my ($add) = map { $o->{$_} } grep { /^addit/ } keys %$o;
    my @part = (ps_path($o), @f); splice @part, 1, 0, $child if $child; return ps_glue('/', @part, $add ? ($add, @{$add->{more} // []}) : ());
  }
  return $w if !@r && ($w->{q} || $w->{holes});
  return ps_glue('', @{$c->{words}}[grep { !($_ % 2) } 0 .. @r]) if !(@r % 2) && @r && !grep { $_ % 2 && $c->{words}[$_]{m} ne '+' } 0 .. @r;
  return undef;
}
sub ps_glue { # one word out of several
  my ($sep, @w) = @_; my %g = (v => '', m => '', q => 1, holes => [], hsrc => []);
  for my $w (@w) {
    if ($g{v} ne '' || @{$g{holes}}) { $g{v} .= $sep; $g{m} .= $sep } my $at = length $g{v};
    push @{$g{holes}}, map { $_ + $at } @{$w->{holes} // []}; push @{$g{hsrc}}, @{sources($w)}; $g{v} .= $w->{v}; $g{m} .= $w->{m}; $g{glob} ||= $w->{glob};
  }
  $g{dyn} = 1 if @{$g{holes}}; $g{more} = $w[-1]{more} if @w && $w[-1]{more} && @w == 2; return \%g;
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
  return $w if $w->{q}; return ps_piped($c) if $w->{v} =~ /^(?:sort-object|sort|select-object|select)$/i; return () unless $w->{v} =~ /^(?:get-childitem|gci|ls|dir|get-item|gi|resolve-path)$/i; my ($o, @f) = ps_args(ps_rec(@r)); my @p = (ps_path($o), @f);
  if (!$remote && $w->{v} =~ /^(?:get-childitem|gci|ls|dir)$/i) { # the files in the folders it lists
    my $deep = $o->{recurse} || $o->{depth}; my @g = map { ($_->{v}, map { $_->{v} } @{$_->{more} // []}) } grep { $_ } @$o{qw(filter include)}; push @g, map { "!$_->{v}" } map { ($_, @{$_->{more} // []}) } grep { $_ } $o->{exclude}; my (@dirs, @files);
    for my $x (@p ? map({ ($_, @{$_->{more} // []}) } @p) : mk($cwd)) { my $one = { %$x, more => [] }; my @d = grep { index($_, $unknown) < 0 && -d $_ } paths($one); if (@d) { push @dirs, @d } else { push @files, $one; if ($deep) { my ($b, $t) = in_shell($one); my ($d, $l) = $b ? () : full($t) =~ m{^(.*)/([^/]*)$}; push @dirs, $d and push @g, $l if defined $l } } }
    return (@files, map { mk($_->{path}) } searched({ hidden => $win || $o->{force}, ignored => 1, globs => \@g, $deep ? () : (depth => 1) }, @dirs));
  }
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

# --- secret files in a folder -------------------------------------------------------------------
# top_of <full path>: the top of the checkout it lies in, or ''
sub top_of { my $d = shift; while ($d ne '') { return $d if there("$d/.git"); $d =~ s{/[^/]*$}{} or last } '' }
my @tree_names = map { ('-o', '-iname', $_) } qw(.env .env.* ?*.env .envrc .dev.vars .dev.vars.* *.key *.p8 *.p12 *.pfx *.jks *.keystore *.pem id_rsa id_dsa id_ecdsa id_ed25519 .pgpass .git-credentials .netrc credentials service-account*.json);
shift @tree_names;
# tree <options> <folders>: [path, folder] of each file in them whose name is one of a
# secret file. Options: depth, follow (links to folders too).
sub tree {
  my ($o, @roots) = @_; my (%seen, @out); @roots = grep { !$seen{$_}++ && index($_, $unknown) < 0 && -d $_ && !m{/(?:node_modules|\.venv|\.git)(?:/|$)}i } @roots;
  return () if $remote || !@roots;
  my ($t) = capture('find', $o->{follow} ? '-L' : '-H', @roots, defined $o->{depth} ? ('-maxdepth', $o->{depth}) : (),
    '(', '-name', 'node_modules', '-o', '-name', '.venv', '-o', '-name', '.git', ')', '-prune', '-o', '(', @tree_names, ')', '!', '-type', 'd', '-print0');
  my %done; for my $p (split /\0/, $t) { my ($r) = grep { index($p, $_ eq '/' ? '/' : "$_/") == 0 } @roots; push @out, [$p, $r // $cwd] if kind($p) && !$done{$p}++ }
  return @out;
}
# secret_in <n> <paths>: the first <n> that are secret. One git call finds those that
# git does not track, so that not every file needs its own.
sub secret_in {
  my ($max, @p) = @_; my (%by, @out);
  for (@p) { push @{$by{top_of($_)}}, $_ if kind($_) eq 'env' && !on_fail_list($_) }
  for my $top (grep { $_ ne '' && @{$by{$_}} > 1 } keys %by) {
    my @f = @{$by{$top}}; $#f = 299 if @f > 300; my ($o, $rc) = git(real($top) . '/', '--literal-pathspecs', 'ls-files', '-z', '--', map { substr $_, 1 + length $top } @f);
    next if $rc; my %has = map { lc $_ => 1 } split /\0/, $o; $has{lc substr $_, 1 + length $top} or $untracked{real($_)} = 1 for @f;
  }
  for (@p) { my $s = secret($_); push @out, $s if $s && $s->{exists}; last if @out >= $max } return @out;
}
sub glob_re { # a pattern of rg, grep or PowerShell without braces
  my ($p, $any_case) = @_; my $re = '';
  while ($p =~ m{\G(?:(\*\*/)|(\*\*)|(\*)|(\?)|\[([!^]?)(\]?[^\]]*)\]|\\(.)|(.))}gs) {
    $re .= defined $1 ? '(?:.*/)?' : defined $2 ? '.*' : defined $3 ? '[^/]*' : defined $4 ? '[^/]' : defined $6 ? '[' . ($5 ne '' ? '^' : '') . ($6 =~ s/([\\\[\]])/\\$1/gr) . ']' : quotemeta($7 // $8);
  }
  return eval { $any_case ? qr/^$re$/i : qr/^$re$/ } // qr/(?!)/;
}
# glob_hits <pattern> <path> <folder searched> <also the folders above the file> <any case>
sub glob_hits {
  my ($pat, $p, $root, $dirs, $any_case) = @_; my $only_dir = $pat =~ s{(?<=.)/$}{}; my $flat = $pat !~ m{/}; $pat =~ s{^(?:\./|/)}{};
  my $rel = substr $p, 1 + length $root; my $from = $flat || index($p, "$cwd/") != 0 ? $rel : substr $p, 1 + length $cwd; my @part = split m{/}, $from;
  for my $re (map { glob_re($_, $any_case) } braces($pat)) {
    for my $i ($dirs ? (0 .. $#part) : $#part) { next if $only_dir && $i == $#part; return 1 if ($flat ? $part[$i] : join '/', @part[0 .. $i]) =~ $re }
  }
  return 0;
}
# searched <options> <folders>: the secret files a recursive search of them reads.
# Options: those of tree; globs (list; "!" in front leaves out); hidden and ignored
# (reads those too); types (of rg).
sub searched {
  my ($o, @roots) = @_; my (@take, %by); my @g = @{$o->{globs} // []}; my $only = grep { !/^!/ } @g;
  for my $x (tree($o, @roots)) {
    my ($p, $root) = @$x; my $is = $only ? 'out' : 'plain';
    for my $g (@g) { my $not = $g =~ /^!(.*)/s; $is = $not ? 'out' : 'named' if glob_hits($not ? $1 : $g, $p, $root, $not, !$not) }
    next if $is eq 'out' || $o->{types} && !grep { of_type($_, $p) } @{$o->{types}};
    if ($is eq 'plain' && !$o->{hidden}) { next if substr($p, length $root) =~ m{/\.} }
    push @take, $p; my $top = $is eq 'plain' && !$o->{ignored} ? top_of($p) : ''; push @{$by{$top}}, [$p, $root] if $top ne '';
  }
  my %gone;
  for my $top (keys %by) { # what an ignore rule leaves out, unless the search starts in an ignored folder
    my @x = @{$by{$top}}; $#x = 299 if @x > 300; my %root = map { $_->[1] => 1 } @x; my $cut = 1 + length $top;
    for my $file ('', '.ignore', '.rgignore') {
      next if $file ne '' && !-f "$top/$file"; my $r = real($top);
      my ($t) = git("$r/", $file ne '' ? ('-c', "core.excludesFile=$r/$file") : (), 'check-ignore', '--no-index', '--', map { substr $_, $cut } (map { $_->[0] } @x), grep { length $_ >= $cut } keys %root);
      my %hit = map { ("$top/$_" => 1) } split /\n/, $t; $hit{$_->[0]} && !$hit{$_->[1]} and $gone{$_->[0]} = 1 for @x;
    }
  }
  return secret_in(8, grep { !$gone{$_} } @take);
}
sub of_type { my ($t, $p) = @_; $t eq 'all' || $t eq 'json' && $p =~ /\.json$/i || $t eq 'sh' && $p =~ m{(?:/|\.)env$}i } # types of rg that hold names of secret files
sub base { my $n = shift; $n =~ s{.*/}{}s; $n }
sub each_name { my ($form, @s) = @_; my %seen; join ' ', map { sprintf $form, $_ } grep { !$seen{$_}++ } map { shown(base($_->{path})) } @s }

# --- git output (EG2), git clean and worktree (EG3), git grep (EG4) ---------------------------------
my $git_keep = qr/^(?:-(?:\d+|[iEFPRmcgawb]|n\d+|[SG].+)|--(?:cached|staged|merge-base|all|branches|tags|remotes|glob|exclude|since|until|after|before|author|committer|grep|invert-grep|all-match|basic-regexp|extended-regexp|fixed-strings|perl-regexp|regexp-ignore-case|pickaxe-all|pickaxe-regex|diff-filter|find-object|first-parent|merges|no-merges|max-count|skip|reverse|not|follow|cc|diff-merges|no-diff-merges|remerge-diff|min-parents|max-parents|no-min-parents|no-max-parents|full-history|full-diff|dense|sparse|simplify-merges|simplify-by-decoration|ancestry-path|left-only|right-only|left-right|cherry-pick|cherry-mark|cherry|reflog|walk-reflogs|root|text|include-untracked|only-untracked)(?:=.*)?)$/s;
my %git_value = map { $_ => 1 } qw(-n -S -G -O -l -L --glob --exclude --since --until --after --before --author --committer --grep --diff-filter --find-object --max-count --skip --output --src-prefix --dst-prefix --line-prefix --ws-error-highlight --anchored --inter-hunk-context --diff-algorithm --skip-to --rotate-to --output-indicator-new --output-indicator-old --output-indicator-context);
# in_shell <word>: (the texts a program gets for it, 1 when a part of it is not known)
sub in_shell { my $w = shift; my $blind = 0; my $t = filled($w, sub { my $k = known($_[0]); $blind = 1 if $k eq $unknown; $k }); return (0, $t) unless $w->{brace}; my @b = braces($t); return ($blind, @b) }
on('git', sub {
  my ($c, @w) = @_; return if $remote; (my $dir, my $sub, @w) = git_words(@w); my @cmd = ($sub);
  if ($sub eq 'stash') { return unless @w && $w[0]{v} =~ /^(?:show|list)$/; push @cmd, (shift @w)->{v} } elsif ($sub !~ /^(?:diff|show|log)$/) { return }
  return if grep { $_->{v} eq '--no-index' } @w; my $stash_show = @cmd > 1 && $cmd[1] eq 'show';
  my ($patch, $short, $blind, $dropped, $cached, $dashes, $quiet, @keep, @revs, @files) = (0) x 7;
  while (@w) {
    my $w = shift @w; my ($b, @t) = in_shell($w); $b = 1 if grep { index($_, $unknown) >= 0 } @t; my $v = $t[0] // '';
    if ($dashes) { $blind ||= $b; push @files, @t; next } if ($v eq '--') { $dashes = 1; next }
    if (@t > 1 && grep { /^-/ } @t) { $note //= 'a flag of git is written inside { }'; return } # never handed to git: --output writes a file
    if ($v !~ /^-./s) { $blind ||= $b; push @revs, @t; next }
    if ($v =~ /^(?:-p|-U\d*|--patch.*|--unified.*|--word-diff.*|--color-words.*|--cc|--binary|--check|--remerge-diff)$/s || $v eq '-u' && !$stash_show || $v eq '-c' && $sub ne 'diff') { $patch = 1; $quiet = 0; next unless $v =~ $git_keep }
    elsif ($v =~ /^(?:-s|--no-patch|--quiet)$/) { $quiet = 1; next }
    elsif ($v =~ /^--(?:(?:stat|dirstat)(?:[=,].*)?|numstat|shortstat|name-only|name-status|summary|compact-summary|raw)$/ || $v =~ /^-X/) { $short = 1; next }
    if ($v =~ /^-L(.*)/s) { my $x = $1 ne '' ? $1 : @w ? (in_shell(shift @w))[1] : ''; local $cwd = $dir; reads(mk($1)) if $x =~ /:([^:]+)$/; return }
    my $keep = $v =~ $git_keep || $v eq '-n' || $v =~ /^-[SG]$/ || $stash_show && $v eq '-u'; $cached = 1 if $v =~ /^--(?:cached|staged)$/;
    my @x = $v; if ($git_value{$v} && @w) { my ($b2, $t) = in_shell(shift @w); push @x, $t; $blind ||= $b2 if $keep; if ($keep && $t =~ /^-/) { $note //= 'a flag of git has another flag as its value'; return } }
    if ($keep) { $blind ||= $b; push @keep, @x } elsif ($v !~ /^--(?:oneline|graph|no-pager|color|format|pretty|abbrev|decorate|date)/) { $dropped = 1 }
  }
  return if $quiet || !($patch || !$short && $sub =~ /^(?:diff|show)$/);
  if ($sub eq 'show' && @revs) { # <rev>:<file> prints a file; the check above looks at those with a revision
    for (@revs) { if (m{^:(?:[0-3]:)?([^/].*)}s) { local $cwd = top_of($dir) || $dir; reads(mk($1)) } } @revs = grep { !/:/ || m{^:/} || /\^\{/ } @revs or return;
  }
  if ($blind || index($dir, $unknown) >= 0) { $note //= 'it is not known which files git would print (a part of the command is in a variable)'; return }
  return unless -d $dir; my $top = top_of($dir); my @there = grep { local $cwd = $dir; there(full($_)) } @revs;
  if ($sub eq 'diff' && (@revs + @files) == 2) { # two files, one of them outside: git compares them without the repository
    my @f = map { local $cwd = $dir; full($_) } @revs, @files; if ($top eq '' || grep { there($_) && index("$_/", "$top/") != 0 } @f) { reads(map { mk($_) } @f); return }
  }
  return if $top eq '';
  my ($o, $rc) = git(real($dir) . '/', @cmd, '--name-only', '-z', '--no-renames', '--no-ext-diff', $sub eq 'diff' || $stash_show ? () : '--format=', @keep, @revs, $dashes ? ('--', @files) : ());
  if ($rc) { $note //= 'git could not say which files it would print' if $dropped || $rc !~ /^(?:128|129)$/; return }
  my %seen; my @n = grep { $_ ne '' && !$seen{$_}++ && kind("$top/$_") } split /[\0\n]+/, $o or return; my $revs = $dashes ? @revs : @revs - @there; my $two = $revs > 1 || grep { /\.\./ } @revs;
  my $any = $sub eq 'stash' || $sub eq 'diff' && ($cached || !$revs); my %head; # $any: what is listed is no committed content
  my @ask = grep { kind("$top/$_") eq 'env' && !on_fail_list($_) } @n; $#ask = 299 if @ask > 300;
  if (!$any && @ask) { my ($t) = git(real($top) . '/', '--literal-pathspecs', 'ls-tree', '-r', '-z', '--name-only', 'HEAD', '--', @ask); $head{$_} = 1 for split /\0/, $t }
  my @bad;
  for my $n (@n) {
    my $p = "$top/$n"; my $kind = kind($p); my $s = $sub eq 'diff' && !$two && there($p) ? secret($p) : undef;
    next if is_off(real($p)) || $kind eq 'pem' && -f $p && !holds_private_key($p) || !$s && !$any && $head{$n}; push @bad, $s // { path => $p, kind => $kind, exists => 1, changed => 0 };
  }
  return unless @bad; my $in = $dir eq $top; my $not = join ' ', map { "'" . ($in ? ':!' : ':/!') . shown(substr $_->{path}, 1 + length $top) . "'" } @bad > 20 ? @bad[0 .. 19] : @bad;
  block('shown', $_, "To see the rest, add this at the end: -- " . ($in ? '.' : ':/') . " $not   (or use --stat or --name-only)") for @bad;
});

my $left; # EG3: 1 where the delete guard is on, so deletes are left to it
sub left_alone { $left //= is_on($ENV{CLAUDE_PROJECT_DIR} ? posix($ENV{CLAUDE_PROJECT_DIR}) : $session_cwd) || is_on($session_cwd) ? 1 : 0 }
# saved <full path>: the main worktree has an identical copy, outside the folders in @gone
our @gone;
sub saved {
  my $p = shift; my $top = top_of($p); return 0 if $top eq '' || -d "$top/.git"; (my $main = by_hand($top)) =~ s/^git // or return 0; $main =~ s{/\.git$}{} or return 0;
  my $copy = $main . substr $p, length $top; return 0 unless -f $copy; my $k = key($copy); return 0 if $k eq key($p) || grep { in_or_is($k, key($_)) } @gone;
  my ($a, $b) = map { my $f = $_; my $t; if (open my $h, '<:raw', $f) { local $/; $t = <$h> } $t } $p, $copy; return defined $a && defined $b && $a eq $b;
}
# deletes <with folders> <full paths>
sub deletes {
  my ($deep, @p) = @_; return if !@p || left_alone(); my @dirs = grep { !$remote && index($_, $unknown) < 0 && -d $_ } @p; my %dir = map { $_ => 1 } @dirs;
  for (grep { !$dir{$_} } @p) { my $s = secret($_); block('lose', $s) if $s && $s->{exists} } return unless $deep; local @gone = (@gone, @dirs);
  my @in = map { $_->[0] } tree({}, grep { $shell ne 'sh' || !-l $_ } @dirs); block('lose', $_) for secret_in(5, grep { !saved($_) } @in);
}
on('rm', sub { my ($c, @w) = @_; return if $shell eq 'cmd'; my ($o, @f) = opts('', '', @w); deletes(scalar(grep { /^(?:r|R|rec.*)$/ } keys %$o), map { paths($_) } @f) });
on('unlink shred', sub { my ($c, @w) = @_; my (undef, @f) = opts('ns', 'iterations size random-source', @w); deletes(0, map { paths($_) } @f) });
on('del erase rd rmdir', sub {
  my ($c, @w) = @_; return unless $shell eq 'cmd'; my $n = name_of($c->{words}[0] // $none); my ($deep, @f) = 0;
  for (@w) { if ($_->{v} =~ m{^//?([a-z])(?::.*)?$}i) { $deep = 1 if lc $1 eq 's' } else { push @f, $_ } } my @p = map { paths($_) } @f;
  if ($deep && $n =~ /^(?:del|erase)$/) { deletes(0, map { my ($d, $l) = m{^(.*)/([^/]*)$}; -d $_ ? map({ $_->[0] } tree({}, $_)) : map { $_->[0] } grep { glob_hits($l, @$_, 0, 1) } tree({}, $d) } @p) } deletes($deep, @p);
});
sub ps_rec { map { $_->{m} =~ /^-(?:r|re|rec|recu|recur|recurs|recurse|s)$/i ? { v => '-recurse', m => '-recurse' } : $_ } @_ } # -r is -Recurse for commands that have it
ps_on('remove-item ri rm del erase rd rmdir', sub {
  my ($c, @w) = @_; my ($o, @f) = ps_args(ps_rec(@w)); return if $o->{whatif}; @f = (ps_path($o), @f); @f = ps_piped($c) unless @f; my @p = map { paths($_) } @f;
  if (my ($n) = grep { $_ } @$o{qw(include filter)}) { @p = map { $_->[0] } grep { my $x = $_; grep { glob_hits($_->{v}, @$x, 0, 1) } $n, @{$n->{more} // []} } tree($o->{recurse} ? {} : { depth => 1 }, map { m{^(.*)/[^/]*[*?][^/]*$} ? $1 : $_ } @p) }
  deletes($o->{recurse} ? 1 : 0, @p);
});
on('find', sub {
  my ($c, @w) = @_; return unless grep { $_->{v} =~ /^--?delete$/ } @w; deletes(0, grep { kind($_) } map { full($_) } @{find_words(@w)->{hits}});
});
on('git', sub {
  my ($c, @w) = @_; return if $remote; (my $dir, my $sub, @w) = git_words(@w); return unless $sub =~ /^(?:clean|worktree)$/ && index($dir, $unknown) < 0 && -d $dir; local $cwd = $dir;
  if ($sub eq 'worktree') {
    return unless @w && (shift @w)->{v} eq 'remove'; my (undef, @f) = opts('', '', @w); return unless @f; my ($p) = paths($f[0]); return unless defined $p;
    if (!-d $p) { my ($t) = git(real($dir) . '/', 'worktree', 'list', '--porcelain'); my $n = $f[0]{v}; $n =~ s{\\}{/}g; ($p) = map { posix($_) } grep { m{(?:^|/)\Q$n\E$} } $t =~ /^worktree (.+)$/mg; return unless defined $p }
    deletes(1, $p); return;
  }
  my ($o, @f) = opts('e', 'exclude', @w); return if $o->{n} || $o->{'dry-run'} || !($o->{x} || $o->{X}) || left_alone(); local $ENV{LC_ALL} = 'C';
  my ($t, $rc) = git(real($dir) . '/', 'clean', '-n', (map { $o->{$_} ? "-$_" : () } qw(d x X)), @{$o->{f} // []} > 1 ? '-ff' : (), map({ ('-e', (in_shell($_))[1]) } vals($o, 'e', 'exclude')), '--', map { my ($b, @t) = in_shell($_); @t } @f);
  if ($rc) { $note //= 'git could not say what it would delete' if $rc !~ /^(?:128|129)$/; return }
  my @p = map { my $n = $_; if ($n =~ s/^"(.*)"$/$1/) { $n =~ s/\\([0-7]{3})/chr oct $1/ge; $n =~ s/\\(.)/$1/g } full($n) } $t =~ /^Would remove (.+)$/mg;
  my @s = secret_in(8, (grep { !-d $_ } @p), map { $_->[0] } tree({}, grep { -d $_ } @p)); block('lose', $_, 'To clean the rest, leave them out: add ' . each_name("-e '%s'", @s)) for @s;
});
on('git', sub {
  my ($c, @w) = @_; return if $remote; (my $dir, my $sub, @w) = git_words(@w); return unless $sub eq 'grep' && index($dir, $unknown) < 0 && -d $dir;
  my ($o, @f) = opts('efmABC:O', 'max-depth max-count threads context after-context before-context', @w); my $all = $o->{'no-index'}; return unless $all || $o->{untracked};
  return if grep { $o->{$_} } qw(l L c q name-only files-with-matches files-without-match count quiet); shift @f unless $o->{e} || $o->{f}; local $cwd = $dir;
  my $rules = $o->{'exclude-standard'} || !$all && !$o->{'no-exclude-standard'}; my @s;
  my ($t, $rc) = git(real($dir) . '/', 'ls-files', '-z', '-o', $all ? '-c' : (), $rules ? '--exclude-standard' : (), '-x', 'node_modules', '-x', '.venv', '--', map { my ($b, @t) = in_shell($_); @t } @f);
  if (!$rc) { @s = secret_in(8, grep { kind($_) } map { full($_) } split /\0/, $t) }
  else { my @p = grep { $_->{v} !~ /^:/ } @f; @s = secret_in(8, map { $_->[0] } tree({}, @p ? map { paths($_) } @p : $cwd)) }
  block('search', $_, 'Leave them out: add at the end  -- . ' . join ' ', map { my $p = $_->{path}; "':!" . shown(index($p, "$cwd/") == 0 ? substr $p, 1 + length $cwd : $p) . "'" } @s) for @s;
});

# --- searches (EG4) -----------------------------------------------------------------------------------
# search_of <name> <command> <words>: (flags, the secret files that a search of folders reads)
sub search_of {
  my ($n, $c, @w) = @_; my ($o, @f) = grep_words($n, @w); return ($o) if $remote; my $given = @f; my @r = grep { index($_, $unknown) < 0 && -d $_ } map { paths($_) } @f; my %s;
  my $text = sub { map { filled($_, \&known) } @_ };
  if ($n eq 'rg') {
    return ($o) if !$given && ($c->{pipe} && !$o->{files} || @{$c->{ins} // []} || @{$c->{docs} // []}) || $o->{'type-list'}; my $u = @{$o->{u} // []} + @{$o->{unrestricted} // []};
    $s{ignored} = $u || grep { $o->{$_} } qw(no-ignore no-ignore-vcs); $s{hidden} = $u > 1 || $o->{'.'} || $o->{hidden}; $s{follow} = $o->{L} || $o->{follow};
    $s{globs} = [$text->(vals($o, qw(g glob iglob)))]; my @t = $text->(vals($o, 't', 'type')); $s{types} = \@t if @t; my ($d) = $text->(vals($o, qw(d max-depth maxdepth))); $s{depth} = $d if defined $d && $d =~ /^\d+$/;
  } else {
    return ($o) unless grep({ $o->{$_} } qw(r R recursive dereference-recursive)) || grep { $_->{v} eq 'recurse' } vals($o, 'd', 'directories');
    $s{hidden} = $s{ignored} = 1; $s{follow} = $o->{R} || $o->{'dereference-recursive'}; my @no = $text->(vals($o, 'exclude-dir')); s{(?<=.)/+$}{} for @no;
    @r = grep { my $d = base($_); !grep { $d =~ glob_re($_) } @no } @r; $s{globs} = [$text->(vals($o, 'include')), (map { "!$_" } grep { !m{/} } $text->(vals($o, 'exclude'))), map { "!$_/" } @no];
  }
  @r = ($cwd) unless $given; return ($o, @r ? searched(\%s, @r) : ());
}
for my $n (qw(grep egrep fgrep rg)) {
  on($n, sub {
    my ($c, @w) = @_; my ($o) = grep_words($n, @w); return if grep { $o->{$_} } qw(l L c q files files-with-matches files-without-match count count-matches quiet silent);
    (undef, my @s) = search_of($n, $c, @w);
    block('search', $_, 'Leave them out: add ' . each_name($n eq 'rg' ? "-g '!%s'" : "--exclude='%s'", @s) . ' (or print only names with -l)') for @s;
  });
}
# findstr takes its own wildcards, also below the folder with /s, and they match names with a dot in front
on('findstr', sub {
  my ($c, @w) = @_; return if $remote; my ($has, $deep, @f) = (0, 0);
  for (@w) { if ($_->{v} =~ m{^//?([a-z]+)(:?)}i) { my $f = lc $1; if ($2) { $has = 1 if $f =~ /^[cg]$/ } else { return if $f =~ /m/; $deep = 1 if $f =~ /s/ } } else { push @f, $_ } }
  shift @f unless $has; my @s;
  for my $w (@f) { my ($b, $t) = in_shell($w); next if $b; my $p = full($t); my ($d, $l) = $p =~ m{^(.*)/([^/]*)$} or next; next unless $deep || $l =~ /[*?]/; push @s, map { $_->[0] } grep { glob_hits($l, @$_, 0, 1) } tree($deep ? {} : { depth => 1 }, $d) }
  block('search', $_, 'Search a folder or a kind of file without them, or print only names with /m.') for secret_in(8, @s);
});
$tool{Grep} = sub {
  my $i = shift; return unless ($i->{output_mode} // '') eq 'content'; my $p = full($i->{path} // $cwd); if (!-d $p) { my $s = secret($p); block('read', $s) if $s; return }
  my @g = grep { /\S/ } ($i->{glob} // '') =~ /((?:\{[^}]*\}|[^\s,{])+|\{)/g; my @s = searched({ hidden => 1, globs => \@g, ($i->{type} // '') ne '' ? (types => [$i->{type}]) : () }, $p);
  my ($x) = map { shown(base($_->{path})) } @s; block('search', $_, "Leave it out with the option glob (\"!$x\"), or use output_mode files_with_matches.") for @s;
};

# --- docker compose config (EG6) ------------------------------------------------------------------------
# compose_file <file> <project folder> <seen>: blocks what env_file: names in it; 0 when that cannot be decided
sub compose_file {
  my ($f, $dir, $seen) = @_; return 1 if $seen->{$f}++ || !-f $f; my $t = slurp($f) // return 0; my ($own) = $f =~ m{^(.*)/}; my ($ok, $in, $deep) = (1, '', 0);
  my $take = sub {
    my ($what, $v) = @_; $v =~ s/\s+#.*//; $v =~ s/^\s*-\s+//; return if $v =~ /^\s*(?:required|format|project_directory)\s*:/; $v =~ s/^\s*(?:path|file)\s*:\s*//; $v =~ s/^\s+|\s+$//g;
    for my $x (split /\s*,\s*/, $v =~ s/^\[(.*)\]$/$1/r) {
      $x =~ s/^(["'])(.*)\1$/$2/; next if $x eq '' || $x =~ /^[|>~]?$/; if ($x =~ /[\$\{\}*&]/) { $ok = 0; next }
      for my $d ($own, $dir) { local $cwd = $d; my $p = full($x); if ($what eq 'env_file') { my $s = secret($p); block('compose', $s) if $s && $s->{exists} } elsif (-f $p) { $ok = 0 unless compose_file($p, $dir, $seen) } }
    }
  };
  for (split /\n/, $t) {
    next if /^\s*(?:#|$)/; my ($pad) = /^(\s*)/; my $n = length $pad;
    if ($in ne '') { if ($n > $deep || $n == $deep && /^\s*-\s/) { $take->($in, $_); next } $in = '' }
    if (/^\s*(?:-\s+)?["']?(env_file|include|extends)["']?\s*:\s*(.*)$/) { my ($k, $v) = ($1, $2); if ($v =~ /^(?:#.*)?$/) { ($in, $deep) = ($k, $n) } elsif ($k ne 'extends' || $v =~ /file/) { $take->($k, $v) } }
    elsif (/\benv_file\b["']?\s*:/) { $ok = 0 } # written in one line with other keys
  }
  return $ok;
}
on('docker podman docker-compose podman-compose', sub {
  my ($c, @w) = @_; my $long = 'context host log-level config file project-name project-directory profile env-file ansi progress parallel';
  if (name_of((unwrap(@{$c->{words}}))[0] // $none) !~ /-compose$/) { my (undef, @r) = opts('+cHl', $long, @w); return unless @r && $r[0]{v} eq 'compose'; shift @r; @w = @r }
  my ($o, @r) = opts('+fpc', $long, @w); return unless @r && $r[0]{v} =~ /^(?:config|convert)$/; shift @r; my ($p) = opts('o', 'format output hash', @r);
  return if grep { $p->{$_} } qw(q quiet services volumes images profiles networks models hash help h);
  my $unsure = sub { block('It cannot be decided whether docker compose config would print the values of an environment file', {}, 'Use a form that prints no values: docker compose config -q, or --services.') };
  return $unsure->() if $remote || index($cwd, $unknown) >= 0 || grep { $_->{m} =~ /^COMPOSE_(?:FILE|ENV_FILES|PROJECT_DIRECTORY)=/ } @{$c->{words}};
  my @given = map { paths($_) } vals($o, 'f', 'file'); my @env = map { paths($_) } vals($o, 'env-file'); my ($dir) = map { paths($_) } vals($o, 'project-directory');
  push @given, map { full($_) } split /[;:](?![\\\/])/, $ENV{COMPOSE_FILE} if !@given && $ENV{COMPOSE_FILE}; push @env, map { full($_) } split /,/, $ENV{COMPOSE_ENV_FILES} if !@env && $ENV{COMPOSE_ENV_FILES};
  return $unsure->() if grep { index($_, $unknown) >= 0 || m{/-$} } @given, @env, $dir // ();
  if (!@given) {
    my $d = $dir // $cwd;
    while (1) { @given = grep { -f $_ } map { ("$d/$_.yaml", "$d/$_.yml") } qw(compose docker-compose compose.override docker-compose.override); last if @given || $d !~ s{/[^/]*$}{} || $d eq '' }
  }
  if (!defined $dir) { ($dir) = @given ? $given[0] =~ m{^(.*)/} : $cwd } my %own = map { s{/[^/]*$}{}r => 1 } @given;
  @env = map { "$_/.env" } keys %{{ %own, $dir => 1, $cwd => 1 }} unless @env; for (@env) { my $s = secret($_); block('compose', $s) if $s && $s->{exists} }
  my $ok = 1; my %seen; compose_file($_, $dir, \%seen) or $ok = 0 for @given; $unsure->() unless $ok || @bad;
});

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
  time_limit(); my $in = json(do { local $/; <STDIN> } // ''); return owner_prompt($in) if ($in->{hook_event_name} // '') eq 'UserPromptSubmit'; my $do = $tool{$in->{tool_name} // ''} or return print 'PASS';
  $cwd = posix($in->{cwd} || Cwd::getcwd()); $session_cwd = $cwd; $home = posix($home); my $i = $in->{tool_input};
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
