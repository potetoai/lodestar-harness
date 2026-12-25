#!/usr/bin/env perl
# The reader behind delete-guard.sh. It lets few, literal forms pass and blocks
# the rest; whatever it cannot read is blocked too. "DG" numbers are the
# criteria in plans/active/scratch-cleanup.md, section 4.
use strict;
use warnings;
use Cwd ();

my ($self_dir) = $0 =~ m{^(.*)/}; $self_dir = '.' unless defined $self_dir;
my $win = $^O eq 'cygwin' || $^O eq 'msys';
my $fold = $win || $^O eq 'darwin'; # letter case does not matter
my $home = $ENV{HOME} // '';
my $inbox = $ENV{LODESTAR_INBOX} // "$home/.lodestar";
my $state = "$inbox/delete-guard";
delete @ENV{grep { /^GIT_/ } keys %ENV};
$ENV{GIT_OPTIONAL_LOCKS} = 0;

# --- paths ---------------------------------------------------------------------
sub posix { my $p = shift; $p =~ s{\\}{/}g, $p =~ s{^([A-Za-z]):(?=/|$)}{'/' . lc $1}e if $win; $p }
sub there { my $p = shift; -e $p || -l $p }
sub slurp { my $f = shift; open(my $h, '<', $f) or return; local $/; my $t = <$h>; $t //= ''; $t =~ s/\r\n/\n/g; $t }
# real <path>: links in it followed; what is not there yet is added as it is.
sub real {
  my ($p, $keep_last) = @_;
  my $rest = '';
  $p =~ s{(?<=.)/+$}{};
  if ($keep_last && !($win && $p =~ m{^/[A-Za-z]$}) && $p =~ m{^(.*?)/+([^/]+)$}) { ($p, $rest) = ($1 eq '' ? '/' : $1, "/$2") }
  while (!-d $p && !-e $p) {
    last unless $p =~ m{^(.*?)/+([^/]+)$};
    ($p, $rest) = ($1 eq '' ? '/' : $1, "/$2$rest");
  }
  my $r = Cwd::realpath($p) // $p;
  if ($win) {
    my $w = Cygwin::posix_to_win_path($r); $w = Win32::GetLongPathName($w) || $w;
    $r = $w; $r =~ s{\\}{/}g; $r =~ s{/$}{};
  }
  $r = '' if $r eq '/';
  return $r . $rest;
}
sub key { my $k = real(@_); $fold ? lc $k : $k }
sub in_or_is { my ($k, $dir) = @_; $k eq $dir || index($k, "$dir/") == 0 } # both keys
my @roots;
sub load_roots {
  my %seen;
  my @r = split /\n/, slurp("$inbox/scratch-roots.txt") // '';
  push @r, $ENV{LODESTAR_SCRATCH_ROOT} if $ENV{LODESTAR_SCRATCH_ROOT};
  @roots = grep { !$seen{$_}++ } map { key(posix($_)) } grep { /\S/ } @r;
}
# records <path>: "in" when it is or lies in a record of the guard or of scratch, "holds" when they lie in it
sub records {
  my $k = key($_[0]); my $k2 = key($_[0], 1);
  for my $r (key($state), key("$inbox/scratch-roots.txt"), map { ("$_/trash", "$_/ledger.jsonl") } @roots) {
    return 'in' if in_or_is($k, $r) || in_or_is($k2, $r) || $k =~ /^\Q$r\E\.new$/;
    return 'holds' if in_or_is($r, $k);
  }
  return '';
}

# --- other programs ------------------------------------------------------------
my $git_failed = 0;
sub capture { # output and exit code; its errors are not shown
  my @cmd = @_;
  my $pid = open(my $h, '-|');
  return ('', 127) unless defined $pid;
  if (!$pid) { open STDERR, '>', '/dev/null'; open STDIN, '<', '/dev/null'; exec { $cmd[0] } @cmd or exit 127 }
  local $/; my $o = <$h>; close $h;
  $o //= ''; return ($o, $? >> 8 || $? & 127);
}
sub git { my $dir = shift; my ($o, $rc) = capture('git', '-C', $dir, '-c', 'core.fsmonitor=false', '-c', 'core.quotepath=off', @_); $o =~ s/\r\n/\n/g; wantarray ? ($o, $rc) : $o }
my %scratch_answer;
sub scratch { # scratch <kind:path>...: asks scratch.sh once for all of them
  my @ask = grep { !$scratch_answer{$_} } @_;
  if (@ask) {
    my ($o) = capture('bash', "$self_dir/scratch.sh", 'check', $main::session || 'unknown', @ask);
    my @l = split /\n/, $o;
    for (@ask) { my ($yes, $text) = split /\t/, shift(@l) // "no\tthe scratch ledger cannot be read", 2; $text //= ''; $text =~ s/\r$//; $scratch_answer{$_} = [$yes, $text] }
  }
  return @{$scratch_answer{$_[0]}};
}

# --- projects (DG1) --------------------------------------------------------------
# project <folder>: the keys that can be in the list: its repository, or itself.
my %project_of;
sub by_hand { # what git calls the common folder, read from the files when git fails
  my $d = shift; my $c = "$d/.git";
  if (!-d $c) {
    return '' unless (slurp($c) // '') =~ /^gitdir: *(\S.*?)\s*$/; $c = posix($1); $c = "$d/$c" unless $c =~ m{^/};
    if (defined(my $x = slurp("$c/commondir"))) { $x =~ s/\s+$//; $x = posix($x); $c = $x =~ m{^/} ? $x : "$c/$x" } else { $c =~ s{/worktrees/[^/]+/*$}{} }
  }
  return 'git ' . key($c);
}
sub project {
  my $dir = shift;
  return $project_of{$dir} if $project_of{$dir};
  my $k = key($dir); my $d = $k; my $repo;
  while (1) {
    if (there("$d/.git")) { $repo = 1; last }
    last unless $d =~ s{/[^/]*$}{};
  }
  my $id = "dir $k";
  if ($repo) {
    my ($o, $rc) = git($d eq '' ? '/' : "$d/", 'rev-parse', '--git-common-dir'); chomp $o;
    if ($rc || $o eq '') { $git_failed = 1; $id = by_hand($d) }
    else { $o = posix($o); $o = "$d/$o" unless $o =~ m{^/}; $id = 'git ' . key($o) }
  }
  return $project_of{$dir} = $id;
}
sub on_list { grep { /\S/ } split /\n/, slurp("$state/on.txt") // '' }
sub is_on {
  my $dir = shift; my @on = on_list(); return 0 unless @on;
  my $k = key($dir);
  for (@on) { return 1 if /^dir (.*)/ && in_or_is($k, $1) }
  my $id = project($dir);
  return 1 if $id eq ''; # git cannot say, so it may be on
  return scalar grep { $_ eq $id } @on;
}
sub put { # write a file of the state folder whole
  my ($file, $text) = @_;
  my ($d) = $file =~ m{^(.*)/}; my $up = ''; for (split m{/}, $d) { $up .= "$_/"; mkdir $up unless -d $up }
  open(my $h, '>', "$file.new.$$") or die "cannot write $file\n";
  print $h $text; close $h or die "cannot write $file\n"; rename "$file.new.$$", $file or die "cannot write $file\n";
}
sub turn_on { my $id = project(shift); die "git cannot read this project\n" if $id eq ''; my @on = on_list(); put("$state/on.txt", join('', map { "$_\n" } @on, grep { my $x = $_; !grep { $_ eq $x } @on } $id)) }
sub turn_off {
  my $dir = shift; my ($id, $k) = (project($dir), key($dir));
  put("$state/on.txt", join '', map { "$_\n" } grep { $_ ne $id && !(/^dir (.*)/ && in_or_is($k, $1)) } on_list());
}

# --- reading a shell command -----------------------------------------------------
# read_shell <text>: a list of simple commands. Each has words, redirects,
# heredocs, its source text and its place. Dies on what it cannot split.
# A word: v value without quotes, m the same with quoted characters as \1,
# dyn holds a variable or substitution, sub holds a substitution.
{
  package Reader;
  sub new { my ($c, $s) = @_; bless { s => $s, p => 0, out => [], depth => 0, docs => [], pipe => 0 }, $c }
  sub at { substr($_[0]{s}, $_[0]{p}, $_[1] // 1) }
  sub run { my $o = shift; $o->list(''); die "unbalanced\n" if $o->{p} < length $o->{s}; die "no end of heredoc\n" if @{$o->{docs}}; $o->{out} }
  sub nested { # commands of a substitution written as text of its own
    my ($o, $text) = @_;
    my $r = Reader->new($text); $r->{depth} = $o->{depth} + 1; $r->run;
    push @{$o->{out}}, @{$r->{out}};
  }
  sub scan { # substitutions inside a heredoc, "${...}" or arithmetic
    my ($o, $text) = @_;
    my $r = Reader->new($text); $r->{depth} = $o->{depth} + 1; my $w = { v => '', m => '' };
    while ($r->{p} < length $text) {
      my $c = $r->at;
      if ($c eq '\\') { $r->{p} += 2 } elsif ($c eq '$' && $r->at(2) eq '$(' || $c eq '`') { $r->dollar($w) } else { $r->{p}++ }
    }
    push @{$o->{out}}, @{$r->{out}};
  }
  sub balanced { # from an opening mark at p to its end; returns the inside
    my ($o, $a, $b) = @_; my $n = 0; my $from = $o->{p};
    while ($o->{p} < length $o->{s}) {
      my $c = $o->at; $o->{p}++;
      if ($c eq '\\') { $o->{p}++ }
      elsif ($c eq "'" && $b ne '}') { $o->{p} = 1 + index($o->{s}, "'", $o->{p}); die "open quote\n" unless $o->{p} }
      elsif ($c eq $a) { $n++ }
      elsif ($c eq $b) { return substr($o->{s}, $from + 1, $o->{p} - $from - 2) unless --$n }
    }
    die "unbalanced $a\n";
  }
  sub dollar { # at $ or `; adds to the word
    my ($o, $w) = @_; my $c = $o->at;
    if ($c eq '`') {
      my $t = ''; $o->{p}++;
      while (1) {
        die "open backtick\n" if $o->{p} >= length $o->{s};
        my $d = $o->at; $o->{p}++;
        last if $d eq '`';
        if ($d eq '\\') { my $e = $o->at; $o->{p}++; $t .= $e =~ /[\$`\\]/ ? $e : "\\$e" } else { $t .= $d }
      }
      $w->{dyn} = $w->{sub} = 1; $o->nested($t);
    } elsif ($o->at(3) eq '$((' && substr($o->{s}, $o->{p}) =~ /^\$\(\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)\)/) {
      my $t = $&; $o->{p} += length $t; $w->{dyn} = 1; $o->scan(substr($t, 3)) if substr($t, 3) =~ /\$\(|`/;
    } elsif ($o->at(2) eq '$(') {
      $o->{p} += 2; $w->{dyn} = $w->{sub} = 1; $o->inner(')');
    } elsif ($o->at(2) eq '${') {
      $o->{p}++; my $t = $o->balanced('{', '}'); $w->{dyn} = 1; $w->{sub} = 1, $o->scan($t) if $t =~ /\$\(|`/;
    } elsif (substr($o->{s}, $o->{p}) =~ /^\$(\w+|[\@*#?!\$-])/) { $o->{p} += length $&; $w->{dyn} = 1 }
    else { $o->{p}++; $w->{v} .= '$'; $w->{m} .= '$' }
  }
  sub inner { # a list in ( ) or $( ), read in place
    my ($o, $close) = @_;
    my ($cmd, $pipe) = @$o{'cmd', 'pipe'}; $o->{depth}++; $o->{pipe} = 0; $o->{cmd} = undef;
    $o->list($close); $o->{p}++; $o->{depth}--; @$o{'cmd', 'pipe'} = ($cmd, $pipe);
  }
  sub word {
    my $o = shift; my $w = { v => '', m => '', from => $o->{p} };
    while ($o->{p} < length $o->{s}) {
      my $c = $o->at;
      if ($c =~ /[\s;&|]/) { last }
      elsif ($c =~ /[<>]/) {
        last unless $o->at(2) =~ /^[<>]\($/;
        $o->{p} += 2; $w->{dyn} = $w->{sub} = 1; $o->inner(')');
      }
      elsif ($c eq '(') {
        if ($w->{m} =~ /^\w+\+?=$/ || $w->{m} =~ /[\@?*+!]$/) { my $t = $o->balanced('(', ')'); $w->{dyn} = 1; $w->{sub} = 1, $o->scan($t) if $t =~ /\$\(|`/ }
        else { last }
      }
      elsif ($c eq ')') { last }
      elsif ($c eq '\\') { my $d = substr($o->{s}, $o->{p} + 1, 1); $o->{p} += 2; next if $d eq "\n"; $w->{v} .= $d; $w->{m} .= "\1"; $w->{q} = 1 unless $d =~ /\w/ }
      elsif ($c eq "'" || $o->at(2) eq "\$'") {
        my $ansi = $c eq '$'; my $from = $o->{p} + ($ansi ? 2 : 1); my $e = $from;
        while (1) { die "open quote\n" if $e >= length $o->{s}; my $d = substr($o->{s}, $e, 1); last if $d eq "'"; $e += $ansi && $d eq '\\' ? 2 : 1 }
        my $t = substr($o->{s}, $from, $e - $from); $w->{dyn} = 1 if $ansi && $t =~ /\\/;
        $w->{v} .= $t; $w->{m} .= "\1" x length $t; $w->{q} = 1; $o->{p} = $e + 1;
      }
      elsif ($c eq '"' || $o->at(2) eq '$"') {
        $o->{p} += $c eq '"' ? 1 : 2; $w->{q} = 1;
        while (1) {
          die "open quote\n" if $o->{p} >= length $o->{s};
          my $d = $o->at;
          if ($d eq '"') { $o->{p}++; last }
          if ($d eq '\\') { my $e = substr($o->{s}, $o->{p} + 1, 1); $o->{p} += 2; next if $e eq "\n"; my $t = $e =~ /[\$`"\\]/ ? $e : "\\$e"; $w->{v} .= $t; $w->{m} .= "\1" x length $t }
          elsif ($d eq '$' || $d eq '`') { $o->dollar($w) }
          elsif (substr($o->{s}, $o->{p}, 4000) =~ /^[^"\\\$`]+/) { $w->{v} .= $&; $w->{m} .= "\1" x length $&; $o->{p} += length $& }
        }
      }
      elsif ($c eq '$' || $c eq '`') { $o->dollar($w) }
      else { substr($o->{s}, $o->{p}, 4000) =~ /^[^\s;&|<>()\\'"\$`]+/ or die "cannot read\n"; $w->{v} .= $&; $w->{m} .= $&; $o->{p} += length $& }
    }
    $w->{glob} = 1 if $w->{m} =~ /[*?\[]/;
    $w->{brace} = 1 if $w->{m} =~ /\{[^{}]*(,|\.\.)/;
    return $w;
  }
  sub start { my $o = shift; $o->{cmd} //= { words => [], redirs => [], docs => [], from => $o->{p}, depth => $o->{depth}, pipe => $o->{pipe},
    lead => substr($o->{s}, 0, $o->{p}) =~ /^(?:\s|\\\n|#[^\n]*\n)*+\z/ ? 1 : 0 } } # lead: only blanks and comments stand before it
  sub finish {
    my ($o, $op) = @_; my $c = delete $o->{cmd};
    if ($c) {
      $c->{op} = $op; $c->{raw} = substr($o->{s}, $c->{from}, $o->{p} - $c->{from}); $c->{raw} =~ s/\s+$//;
      push @{$o->{out}}, $c;
    }
    $o->{pipe} = $op =~ /^\|&?$/ ? ($c // 1) : 0;
  }
  sub newline { # at a line break: the bodies of the heredocs of this line follow
    my $o = shift; $o->{p}++;
    for my $d (splice @{$o->{docs}}) {
      my $body = '';
      while (1) {
        die "no end of heredoc\n" if $o->{p} >= length $o->{s};
        my $e = index($o->{s}, "\n", $o->{p}); $e = length $o->{s} if $e < 0;
        my $line = substr($o->{s}, $o->{p}, $e - $o->{p}); $o->{p} = $e + 1 > length $o->{s} ? length $o->{s} : $e + 1;
        my $l = $line; $l =~ s/^\t+// if $d->{dash};
        last if $l eq $d->{end};
        $body .= "$l\n";
      }
      $d->{body} = $body; $o->scan($body) unless $d->{quoted};
    }
  }
  sub list {
    my ($o, $close) = @_;
    my $words = sub { $o->{cmd} ? scalar @{$o->{cmd}{words}} : 0 };
    while (1) {
      if ($o->{p} >= length $o->{s}) { die "no closing $close\n" if $close ne ''; $o->finish(''); return }
      my $c = $o->at;
      if ($c =~ /[ \t\r]/) { $o->{p}++; next }
      if ($o->at(2) eq "\\\n") { $o->{p} += 2; next }
      if ($c eq "\n") {
        $o->finish("\n"); $o->newline; next;
      }
      if ($c eq '#') { substr($o->{s}, $o->{p}) =~ /^[^\n]*/; $o->{p} += length $&; next }
      if ($c eq ')') { die "unbalanced )\n" if $close ne ')'; $o->finish(')'); return }
      if ($o->at(2) eq ';;' ) { $o->finish(';'); return if $close eq 'esac'; die "unexpected ;;\n" }
      if ($o->at(2) =~ /^(&&|\|\||\|&)$/) { $o->finish($o->at(2)); $o->{p} += 2; next }
      if ($c eq ';' || $c eq '|' || $c eq '&' && $o->at(2) ne '&>') { $o->finish($c); $o->{p}++; next }
      if ($c eq '(') {
        if ($words->() == 1 && $o->{cmd}{words}[0]{m} eq 'for' && $o->at(2) eq '((') { my $t = $o->balanced('(', ')'); $o->scan($t) if $t =~ /\$\(|`/; next }
        if ($words->()) { substr($o->{s}, $o->{p}) =~ /^\(\s*\)/ or die "unexpected (\n"; $o->{p} += length $&; $o->{cmd} = undef; $o->{func} = 1; next }
        if ($o->at(2) eq '((' && substr($o->{s}, $o->{p}) =~ /^\(\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)\)/) { $o->{p} += length $&; $o->scan($&) if $& =~ /\$\(|`/; next }
        $o->{p}++; my $keep = $o->{pipe}; $o->inner(')'); $o->{pipe} = $keep; next;
      }
      if (substr($o->{s}, $o->{p}, 80) =~ /^(\d*|\{\w+\}|&)(<<<|<<-|<<|<>|<&|<|>>|>\||>&|>)/ && !($1 eq '' && $o->at(2) =~ /^[<>]\($/) && !($1 eq '&' && $2 !~ /^>/)) {
        my ($fd, $op) = ($1, $2); $o->start; my $cmd = $o->{cmd}; $o->{p} += length "$fd$op";
        substr($o->{s}, $o->{p}) =~ /^(?:[ \t]|\\\n)*/; $o->{p} += length $&;
        my $w = $o->word; $o->{cmd} = $cmd;
        if ($op eq '<<' || $op eq '<<-') { my $d = { end => $w->{v}, quoted => ($w->{q} || $w->{m} =~ /\x01/) ? 1 : 0, dash => $op eq '<<-', body => '' }; push @{$o->{docs}}, $d; push @{$cmd->{docs}}, $d }
        elsif ($op eq '<<<') { push @{$cmd->{docs}}, { body => $w->{v} } }
        elsif ($op =~ /^>/) { push @{$cmd->{redirs}}, { op => $op, w => $w } unless $op eq '>&' && $w->{v} =~ /^(\d+-?|-)$/ }
        next;
      }
      $o->start; my $cmd = $o->{cmd}; my $w = $o->word; $o->{cmd} = $cmd;
      die "cannot read\n" if $o->{p} == $w->{from};
      if (!@{$cmd->{words}} && !$w->{q}) { # reserved words
        my $v = $w->{m};
        if ($v =~ /^(then|elif|else|do|if|while|until|\{|!)$/) { $o->{depth}++ if $v =~ /^(if|while|until|\{)$/; $cmd->{redirs} && @{$cmd->{redirs}} or $o->{cmd} = undef; $o->{func} = 0; next }
        if ($v eq 'function') { substr($o->{s}, $o->{p}) =~ /^[ \t]+[^\s(){}<>;&|]+(?:[ \t]*\([ \t]*\))?/ or die "function without a name\n"; $o->{p} += length $&; $o->{cmd} = undef; next }
        if ($v eq 'time') { substr($o->{s}, $o->{p}) =~ /^(?:[ \t]+-p(?=\s))?/; $o->{p} += length $&; @{$cmd->{redirs}} or $o->{cmd} = undef; next }
        if ($v =~ /^(fi|done|\})$/) { $o->{depth}--; $o->{cmd} = undef; next }
        if ($v eq 'esac' && $close eq 'esac') { $o->{cmd} = undef; $o->{esac} = 1; return }
        if ($v eq '[[') { substr($o->{s}, $o->{p}) =~ /^.*?\s\]\]/s or die "open [[\n"; my $t = $&; $o->{p} += length $t; $o->scan($t) if $t =~ /\$\(|`/ }
        if ($v eq 'for' || $v eq 'select') { $o->{depth}++ }
        if ($v eq 'case') { $o->{cmd} = undef; $o->case; next }
      }
      push @{$cmd->{words}}, $w;
    }
  }
  sub blank { my $o = shift; while (substr($o->{s}, $o->{p}) =~ /^(?:[ \t\r\n]+|\\\n|#[^\n]*)/) { $o->{p} += length $& } }
  sub case {
    my $o = shift; $o->blank; $o->word; $o->blank; my $in = $o->word; die "case without in\n" unless $in->{v} eq 'in';
    $o->{depth}++;
    while (1) {
      $o->blank; $o->{p}++ if $o->at eq '(';
      if (substr($o->{s}, $o->{p}) =~ /^esac\b/) { $o->{p} += 4; last }
      while (1) { $o->blank; my $from = $o->{p}; $o->word; $o->blank; if ($o->at eq ')') { $o->{p}++; last } if ($o->at eq '|') { $o->{p}++; next } die "case pattern\n" }
      $o->{esac} = 0; $o->list('esac'); last if $o->{esac};
      substr($o->{s}, $o->{p}) =~ /^;;&?/; $o->{p} += length $&;
    }
    $o->{depth}--;
  }
}

# --- judging -------------------------------------------------------------------
my ($cwd, $replay, $saved_ok, $dry, $depends) = ('', 0, 0, 0, 0);
our ($session, $own_why, $project_dir, $git_env, $led) = ('', '', '', 0, 0);
our ($mode, $base, $first, $wrote_elsewhere, $raw) = ('', undef, 0, 0, '');
my (@bad, %want);
# In the modes "text" and "remote" the command is only looked at for covered
# forms: every one counts, wherever it points.
sub bad { my ($form, $why, $hint) = @_; push @bad, { form => $form, why => $why, hint => $hint // '', raw => $raw } }
sub only_first { return 1 if $first; bad($_[0], 'its check counts only for the first command of a call, because an earlier one can change the files', 'Give it a call of its own (one command per call).'); 0 }

# path_of <word>: its full path, or undef and why it is not a literal one.
sub path_of {
  my ($w, $glob_ok) = @_;
  my ($v, $m) = ($w->{v}, $w->{m});
  return (undef, 'a variable or substitution, not a literal path') if $w->{dyn};
  return (undef, 'a brace, not a literal path') if $w->{brace};
  $v =~ s{\\}{/}g if $win;
  return (undef, 'an empty path, not a literal one') if $v eq '';
  return (undef, 'a path with .., not a literal one') if $v =~ m{(^|/)\.\.(/|$)};
  if ($w->{glob}) { return (undef, 'a wildcard, not a literal path') unless $glob_ok && $m !~ m{[*?\[].*/} }
  if ($m =~ m{^~}) { return (undef, 'a path with ~, not a literal one') unless $m =~ m{^~(/|$)}; $v =~ s/^~/$home/ }
  $v = posix($v);
  if ($v !~ m{^/}) {
    return (undef, 'a relative path after a folder change, so not a literal one') unless defined $base;
    $v = "$base/$v";
  }
  return ($v, '');
}
# own <kind> <path>: scratch.sh says it is own scratch, and of this project.
sub own {
  my ($kind, $path) = @_;
  if ($replay) { return $path =~ m{scratch-area/active/[^/]+/} || $kind eq 'i' && $path =~ m{scratch-area/active/} ? 1 : 0 }
  my $k = key($path, 1);
  return 0 unless grep { index($k, "$_/active/") == 0 } @roots;
  my $ask = "$kind:" . $path;
  if ($dry) { $want{$ask} = 1; return 1 }
  my ($yes, $text) = scratch($ask);
  $main::own_why = $yes eq 'yes' ? '' : $text;
  return 0 unless $yes eq 'yes';
  my $of = posix($text);
  if ($text ne '' && -d $of && (project($of) eq project($cwd) || project($of) eq project($main::project_dir)) && project($of) ne '') { return 1 }
  $main::own_why = 'the scratch folder of another project'; return 0;
}
# own_word <word> <f|t>: for rm; a wildcard is allowed in the last part.
sub own_word {
  my ($w, $kind) = @_;
  my ($p, $why) = path_of($w, 1); return (0, $why) unless defined $p;
  if ($w->{glob}) { return (0, 'a wildcard, not a literal path') unless $p =~ m{^(.+)/[^/]+$}; $p = $1; $kind = $kind eq 't' ? 'G' : 'g' }
  $main::own_why = '';
  return (1, '') if own($kind, $p);
  return (0, $main::own_why || ($w->{glob} ? 'a wildcard outside own scratch, not a literal path' : ''));
}
sub gone { my $p = shift; return $depends = 1 if $replay; return 1 if $dry; my ($up) = $p =~ m{^(.*)/[^/]+/*$}; !there($p) && defined $up && -d ($up eq '' ? '/' : $up) }
# saved <path>: its content on disk is the content in the current commit.
sub saved {
  my $p = shift; return $depends = 1 if $replay; return 1 if $dry;
  return 0 if -l $p || !-f $p;
  my ($d, $n) = $p =~ m{^(.*)/([^/]+)$} or return 0;
  my ($a, $rc) = git("$d/", 'rev-parse', '-q', '--verify', "HEAD:./$n"); return 0 if $rc || $a !~ /^[0-9a-f]{40,}$/;
  my ($b, $rc2) = git("$d/", 'hash-object', '--', $n); return !$rc2 && $a eq $b;
}

my $LITERAL = 'Write every path out in full.';
sub do_rm {
  my @a = @_; my ($rec, @t, $end);
  for my $w (@a) {
    if (!$end && $w->{v} eq '--' && !$w->{dyn}) { $end = 1; next }
    if (!$end && !$w->{dyn} && $w->{v} =~ /^-./) { return if $w->{v} =~ /^--(help|version)$/; $rec = 1 if $w->{v} =~ /^-[a-zA-Z]*[rR]/ && $w->{v} !~ /^--/ || $w->{v} =~ /^--rec/; next }
    push @t, $w;
  }
  return bad('rm', 'a delete') if $mode;
  for my $w (@t) {
    my ($ok, $why) = own_word($w, $rec ? 't' : 'f'); next if $ok;
    my ($p) = path_of($w);
    if (defined $p) {
      if (records($p)) { return bad('rm', 'it holds the records of the guard or of the scratch folders') }
      my $loose = !$rec && !$w->{glob} && (gone($p) || $saved_ok && saved($p));
      next if $loose && $first;
      return only_first('rm') if $loose;
      $why ||= 'it is not in a scratch folder of this session';
    }
    return bad('rm', "$w->{v}: $why", $why =~ /literal/ ? $LITERAL : '');
  }
}
# replaces <path>: what writing there would lose: '' nothing, else why.
sub replaces { my $p = shift; return '' if $dry; if ($replay) { $depends = 1; return '' } return '' unless there($p); return '' if saved($p); 'it would replace ' . $p }
sub tree_replaces { # copying the folder $from over the folder $to
  my ($from, $to) = @_; my @todo = (''); my $n = 0;
  while (defined(my $rel = shift @todo)) {
    opendir(my $h, "$from$rel") or return "it cannot read $from$rel";
    for (readdir $h) {
      next if /^\.\.?$/; return 'the folder is too large to check' if ++$n > 5000;
      my $r = "$rel/$_"; next unless there("$to$r");
      if (-d "$from$r" && !-l "$from$r" && -d "$to$r") { push @todo, $r; next }
      my $why = replaces("$to$r"); return $why if $why;
    }
  }
  return '';
}
my $KEEP = 'Use mv -n or cp -n, or a new name.';
sub do_copy {
  my ($name, @a) = @_; my ($n, $f, $dir, $notdir, $parents, %last, @o, $end);
  for (my $i = 0; $i < @a; $i++) {
    my $w = $a[$i]; my $v = $w->{v};
    if ($end || $w->{dyn} || $v !~ /^-./) { push @o, $w; next }
    if ($v eq '--') { $end = 1 }
    elsif ($v =~ /^--(help|version)$/) { return }
    elsif ($v =~ /^--t[a-z-]*(?:=(.*))?$/s) { $dir = defined $1 ? { v => $1, m => $1 } : $a[++$i] }
    elsif ($v =~ /^--no-c/) { $n = 1 } elsif ($v =~ /^--fo/) { $f = 1 } elsif ($v =~ /^--no-t/) { $notdir = 1 } elsif ($v =~ /^--pa/) { $parents = 1 }
    elsif ($v eq '-S' || $v eq '--suffix') { $i++ }
    elsif ($v =~ /^-[a-zA-Z]+$/) { $n = 1 if $v =~ /n/; $f = 1 if $v =~ /f/; $notdir = 1 if $v =~ /T/; $dir = $a[++$i] if $v =~ /t$/ }
    elsif ($v =~ /^-t(.+)/s) { $dir = { v => $1, m => $1 } }
  }
  return bad($name, 'it can overwrite a file') if $mode;
  my $to = $dir // (@o > 1 || @o && ($o[-1]{dyn} || $o[-1]{brace} || $o[-1]{glob}) ? pop @o : return);
  my ($p, $why) = path_of($to);
  my @own_src = $name eq 'mv' && defined $p && !$replay ? grep { my ($ok) = own_word($_, 't'); !$ok } @o : ();
  if ($name eq 'mv') {
    return bad('mv', "$to->{v}: $why", $LITERAL) unless defined $p;
    for (@o) { my ($s) = path_of($_, 1); return bad('mv', 'it moves the records of the guard or of the scratch folders') if defined $s && records($s) && !own('f', $s) }
    if (@own_src && grep { in_or_is(key($p), $_) } @roots) { return bad('mv', 'only own scratch may be moved into a scratch folder; for other files ask the owner with a list') }
    if ($win && !$dry && !$replay) {
      for (@o) {
        my ($s) = path_of($_); next unless defined $s; $s =~ s{/+$}{};
        next unless -l $s || -d $s; my ($yes) = -l $s ? 'no' : scratch("plain:$s");
        return bad('mv', "$_->{v} is a link or junction, and moving one can empty its target") if $yes ne 'yes';
      }
    }
  }
  if (defined $p) {
    my $rec = records($p); return bad($name, 'it changes the records of the guard or of the scratch folders') if $rec eq 'in';
    return if own('i', $p) && !@own_src;
  }
  $wrote_elsewhere = 1;
  return if $n && !$f;
  return bad($name, 'with --parents the guard cannot tell which files it replaces', $KEEP) if $parents;
  return bad($name, "$to->{v}: $why", "$LITERAL $KEEP") unless defined $p;
  for my $w (@o) {
    my ($s, $no) = path_of($w); return bad($name, "$w->{v}: $no", "$LITERAL $KEEP") unless defined $s;
    $s =~ s{/+$}{}; my ($last) = $s =~ m{([^/]+)$};
    return bad($name, "two sources are called $last, and one can replace the other", $KEEP) if defined $last && $last ne '.' && $last{$fold ? lc $last : $last}++;
    next if $dry || $replay;
    my $merge = $name eq 'cp' && -d $s;
    my $into = -d $p && !$notdir ? (($last // '.') eq '.' ? $p : "$p/$last") : $p;
    my $r = $merge && -d $into ? tree_replaces($s, $into) : $name eq 'mv' && -d $s && -d $into ? '' : replaces($into);
    return bad($name, "$r, which is not saved in git", $KEEP) if $r;
  }
  $depends = 1 if $replay;
  only_first($name);
}
sub do_ln {
  my @a = @_; my ($f, $nd, $dir, @o);
  for (my $i = 0; $i < @a; $i++) {
    my $v = $a[$i]{v};
    if ($a[$i]{dyn} || $v !~ /^-./) { push @o, $a[$i] }
    elsif ($v =~ /^--force/) { $f = 1 } elsif ($v =~ /^--no-/) { $nd = 1 }
    elsif ($v =~ /^--t[a-z-]*(?:=(.*))?$/s) { $dir = defined $1 ? { v => $1, m => $1 } : $a[++$i] }
    elsif ($v =~ /^-[a-zA-Z]+$/) { $f = 1 if $v =~ /f/; $nd = 1 if $v =~ /[nT]/; $dir = $a[++$i] if $v =~ /t$/ }
  }
  return bad('ln', 'it can replace a file') if $mode;
  return if !@o;
  my $to = $dir // (@o > 1 || $o[-1]{dyn} || $o[-1]{brace} || $o[-1]{glob} ? pop @o : { v => '.', m => '.' }); my ($p, $why) = path_of($to);
  if ($f) {
    return bad('ln -f', "$to->{v}: $why", $LITERAL) unless defined $p;
    my $ok = own('f', $p) || own('i', $p) && -d $p;
    if ($ok && -d $p && !$dry && !($nd && -l $p)) { for (@o) { my ($n) = $_->{v} =~ m{([^/]+)/*$}; $ok &&= defined $n && !$_->{dyn} && own('f', "$p/$n") } }
    return bad('ln -f', 'the link it makes is not in a scratch folder of this session') unless $ok;
  } else { $wrote_elsewhere = 1 unless defined $p && own('i', $p) }
}
sub do_write { # a redirect or a file of tee
  my ($form, $w, $append) = @_;
  my ($p, $why) = path_of($w);
  if (!defined $p) { return if $w->{dyn}; return if $append; return bad($form, "$w->{v}: $why", $LITERAL) }
  return if $p =~ m{^/dev/(null|stdout|stderr|tty|fd/\d+|tcp/.*|udp/.*)$};
  return if own('w', $p);
  return bad($form, 'it changes the records of the guard or of the scratch folders') if records($p) eq 'in';
  return if $append;
  my $new = $replay ? ($depends = 1) : $dry || !there($p) || -f $p && !-l $p && -z _ || -d $p;
  return if $new && !$wrote_elsewhere;
  if ($first && $new || saved($p)) { return if $first; return only_first($form) }
  bad($form, $new ? "$w->{v}: an earlier mv, cp or ln in this call may have put a file there" : "it would replace $w->{v}, which is not saved in git", $new ? 'Give it a call of its own.' : 'Append with >>, or write to a new name.');
}

# --- git -----------------------------------------------------------------------
my $STASH = 'Save the work first: git stash push -u, or a commit.';
sub overwritten { # files the commit has, git does not track now, and the disk has
  my ($d, $rev) = @_; return () if $dry; if ($replay) { $depends = 1; return () }
  my ($top, $rc) = git($d, 'rev-parse', '--show-toplevel'); chomp $top; return ('(git cannot read the repository)') if $rc || $top eq '';
  my ($o, $rc2) = git($d, 'diff-index', '--cached', '-R', '--no-renames', '--diff-filter=A', '--name-only', '-z', $rev, '--');
  return ("(git cannot read $rev)") if $rc2;
  my %seen; $top = posix($top);
  return grep { !$seen{$_}++ } grep { defined } map {
    my $f = $_; my $hit;
    if (there("$top/$f")) { $hit = $f }
    else { my $u = $f; while ($u =~ s{/[^/]+$}{}) { if (there("$top/$u")) { $hit = $u unless -d "$top/$u"; last } } }
    $hit } split /\0/, $o;
}
sub names { my @n = @_; join(', ', @n > 5 ? (@n[0 .. 4], '...') : @n) }
sub rev_ok { my ($d, $r) = @_; return 1 if $dry || $replay; return 0 if $r =~ /^-/; my (undef, $rc) = git($d, 'rev-parse', '-q', '--verify', "$r^{commit}"); !$rc }
sub dirty { my ($d, @a) = @_; return '' if $dry; if ($replay) { $depends = 1; return '' } my ($o, $rc) = git($d, 'status', '--porcelain', (grep { /^--untracked/ } @a) ? () : '--untracked-files=normal', @a); $rc ? '?? (git cannot read the repository)' : $o }
sub no_overwrite {
  my ($form, $d, $rev) = @_;
  my @o = overwritten($d, $rev) or return 1;
  bad($form, "git would overwrite files it does not track now: " . names(@o), 'Move them away with mv -n first.'); 0;
}
sub do_git {
  my @a = @_; my ($d, $known) = ($base, defined $base); my $env = $main::git_env;
  while (@a && ($a[0]{dyn} || $a[0]{v} =~ /^-/)) {
    my $w = shift @a;
    if (!$w->{dyn} && $w->{v} eq '-C') { my ($p) = path_of(shift(@a) // return); if (defined $p) { $d = $p; $known = 1 } else { $known = 0 } }
    elsif ($w->{v} eq '-c') { shift @a }
    elsif ($w->{dyn} || $w->{v} =~ /^--(git-dir|work-tree|namespace)/) { shift @a if $w->{v} =~ /^--(git-dir|work-tree|namespace)$/; $known = 0 }
  }
  my $sub = shift @a or return; $sub = $sub->{v}; $known = 0 if $env;
  local $base = $known ? $d : undef;
  my $has = sub { my $re = shift; for (@a) { last if $_->{v} eq '--'; return 1 if !$_->{dyn} && $_->{v} =~ $re } 0 };
  my $gate = sub { # first command, and a repository with a name
    my $form = shift; return 0 if $mode eq 'remote'; return bad($form, 'it can drop work that is not in git'), 0 if $mode;
    return 0 unless only_first($form);
    return 1 if $known && ($dry || $replay || -d $d);
    bad($form, 'the guard cannot tell which repository this is', 'Name it with a literal git -C <path>.'); 0;
  };
  if ($sub eq 'clean') {
    my ($go, $look);
    for (my $i = 0; $i < @a; $i++) {
      my $v = $a[$i]{v}; last if $v eq '--'; next if $a[$i]{dyn};
      if ($v =~ /^--f/) { $go = 1 } elsif ($v =~ /^--d/) { $look = 1 } elsif ($v =~ /^--exclude$/) { $i++ }
      elsif ($v =~ /^-([a-zA-Z]+)(.*)/s) { my ($l, $e) = split /e/, $1, 2; $go = 1 if $l =~ /f/; $look = 1 if $l =~ /n/; $i++ if defined $e && $e eq '' && $2 eq '' }
    }
    bad('git clean', 'it deletes files that are not in git') if $go && !$look; return;
  }
  if ($sub eq 'rm') {
    return if $has->(qr/^(--cached|--dry-run|-[a-z]*n[a-z]*)$/);
    return bad('git rm', 'it deletes files') if $mode || $has->(qr/^(--force|-[a-z]*f)/);
    return if $saved_ok;
    return bad('git rm', 'deleting a file needs the approval of the owner, also when git holds it');
  }
  if ($sub eq 'stash') { bad("git stash $a[0]{v}", 'the stashed work is lost') if @a && $a[0]{v} =~ /^(drop|clear)$/; return }
  if ($sub eq 'worktree') {
    return unless @a && $a[0]{v} eq 'remove'; shift @a;
    return bad('git worktree remove', 'with a force flag it deletes uncommitted work') if $has->(qr/^(-f+|--force)$/);
    $gate->('git worktree remove') or return;
    my ($w) = grep { $_->{dyn} || $_->{v} !~ /^-/ } @a; return unless $w;
    my ($p, $why) = path_of($w); return bad('git worktree remove', "$w->{v}: $why", $LITERAL) unless defined $p;
    return bad('git worktree remove', "$w->{v} is not a folder") unless $dry || $replay || -d $p;
    my @i = map { /^\?\? \(git/ ? 'git cannot read it' : /^(?:!!|\?\?) (.*)/ ? $1 : () } split /\n/, dirty($p, '--ignored');
    bad('git worktree remove', 'it would delete files git does not hold: ' . names(@i), 'Move what is needed away with mv -n.') if @i;
    return;
  }
  my $all_clean = sub { my ($form, @s) = @_; my $o = dirty($d, @s); return 1 if $o eq ''; bad($form, 'there is work that is not in git: ' . names(map { substr $_, 3 } split /\n/, $o), $STASH); 0 };
  if ($sub eq 'reset') {
    return unless $has->(qr/^--hard$/); $gate->('git reset --hard') or return;
    $all_clean->('git reset --hard') or return;
    my ($r) = grep { $_->{dyn} || $_->{v} !~ /^-/ } @a; return unless $r;
    return bad('git reset --hard', "$r->{v}: not a literal commit", 'Write the commit out.') if $r->{dyn};
    no_overwrite('git reset --hard', $d, $r->{v}); return;
  }
  if ($sub =~ /^(merge|rebase|cherry-pick|pull)$/) {
    my $form = "git $sub"; return if $has->(qr/^--(abort|continue|skip|quit|help)$/);
    $gate->($form) or return; my @r;
    for (my $i = 0; $i < @a; $i++) {
      my $w = $a[$i];
      if (!$w->{dyn} && $w->{v} =~ /^-/) {
        if ($w->{v} eq '--onto') { push @r, $a[++$i] if $a[$i + 1]; next }
        $i++ if $w->{v} =~ /^(-m|-F|-s|-X|-x|--exec|--strategy|--strategy-option|--message|--file|--into-name|--cleanup)$/ && !($sub eq 'cherry-pick' && $w->{v} eq '-x'); next;
      }
      push @r, $w;
    }
    for (@r) { return bad($form, "$_->{v}: not a literal commit", 'Write the branch or commit out.') if $_->{dyn} }
    my @rev = map { my $v = $_->{v}; $v =~ s/^.*\.\.\.?(?=.)//; $v } @r;
    if ($sub eq 'pull') {
      @rev = @rev > 1 ? map { my $b = $_; $b =~ s/^\+//; $b =~ s/:.*//; "refs/remotes/$rev[0]/$b" } @rev[1 .. $#rev] : ('@{u}');
      return if $rev[0] eq '@{u}' && !rev_ok($d, '@{u}');
    } elsif (!@rev) { return if $sub eq 'cherry-pick' || !rev_ok($d, '@{u}'); @rev = ('@{u}') }
    for (@rev) {
      return bad($form, "git does not know $_ here", 'Run git fetch first, in a call of its own.') unless rev_ok($d, $_);
      no_overwrite($form, $d, $_) or return;
    }
    return;
  }
  return unless $sub =~ /^(checkout|switch|restore)$/;
  my $form = "git $sub"; my ($create, $force, $side, $staged, $work, $source, @before, @after, $dashes);
  for (my $i = 0; $i < @a; $i++) {
    my $w = $a[$i]; my $v = $w->{v};
    if ($dashes) { push @after, $w; next }
    if ($w->{dyn} || $v !~ /^-./) { push @before, $w; next }
    if ($v eq '--') { $dashes = 1; next }
    if ($sub eq 'restore') {
      if ($v =~ /^--source=(.*)/s) { $source = { v => $1, m => $1 } } elsif ($v eq '-s' || $v eq '--source') { $source = $a[++$i] }
      elsif ($v =~ /^--staged$|^-[A-Za-z]*S/) { $staged = 1 } $work = 1 if $v =~ /^--worktree$|^-[A-Za-z]*W/;
    } else {
      if ($v =~ /^(-b|-B|-c|-C|--orphan|--create|--force-create)$/) { $create = 1; $i++; next }
      $force = 1 if $v =~ /^(-[a-zA-Z]*f[a-zA-Z]*|--force|--discard-changes)$/;
    }
    $side = 1 if $v =~ /^--(ours|theirs)$/;
    return if $v eq '--help';
  }
  return if $sub eq 'restore' && $staged && !$work;
  return if $create && !@before && !$force;
  return unless @before || @after || $force || $source;
  $gate->($form) or return;
  my ($rev, @paths);
  if ($sub eq 'restore') { $rev = $source; @paths = (@before, @after) }
  elsif ($sub eq 'switch' || $create) { $rev = $before[0] }
  elsif ($dashes) { $rev = $before[0]; @paths = @after }
  elsif (@before) {
    my $w = $before[0]; return bad($form, "$w->{v}: not literal", 'Write the branch or the path out.') if $w->{dyn};
    my ($p) = path_of($w);
    if ($replay || $dry ? $w->{v} ne '.' && @before == 1 : rev_ok($d, $w->{v}) && !(@before == 1 && defined $p && there($p))) { ($rev, @paths) = @before }
    elsif (!$replay && !$dry && @before == 1 && !(defined $p && there($p)) && $w->{v} !~ m{[*?\[]|^\.\.?(/|$)}) {
      my @remote = split /\n/, scalar git($d, 'for-each-ref', '--format=%(refname)', "refs/remotes/*/$w->{v}");
      if (@remote) { $rev = { v => $remote[0], m => $remote[0] } } else { @paths = @before }
    } else { @paths = @before }
  }
  if ($rev) {
    return bad($form, "$rev->{v}: not a literal commit", 'Write the branch or commit out.') if $rev->{dyn};
    $rev = $rev->{v} eq '-' ? '@{-1}' : $rev->{v};
    if (!rev_ok($d, $rev) && $sub eq 'switch') { my ($r) = split /\n/, scalar git($d, 'for-each-ref', '--format=%(refname)', "refs/remotes/*/$rev"); $rev = $r if $r }
    return bad($form, "git does not know $rev here", 'Run git fetch first, in a call of its own.') unless rev_ok($d, $rev);
  }
  if ($force && !@paths) { $all_clean->("$form with a force flag") or return }
  for my $w (@paths) {
    my ($p, $why) = path_of($w); return bad($form, "$w->{v}: $why", $LITERAL) unless defined $p;
    return bad($form, "$w->{v}: not a plain path", $LITERAL) if $w->{v} =~ /^:/;
    next if $dry; if ($replay) { $depends = 1; next }
    next if !there($p);
    if (-d $p && !-l $p) {
      $all_clean->($form, '--untracked-files=no', '--', $p) or return;
      if ($rev) { $all_clean->($form) or return }
    } elsif ($side) {
      my ($o) = git($d, 'ls-files', '-u', '--', $p); next if $o ne '' || saved($p);
      return bad($form, "$w->{v} has changes that are not in git", $STASH);
    } elsif (!saved($p)) { return bad($form, "$w->{v} has changes that are not in git", $STASH) }
  }
  no_overwrite($form, $d, $rev) if defined $rev;
}

# --- text for another program -----------------------------------------------------
my $WORDS = qr/(?<![\w.\$-])(?:rm|mv|cp|ln|tee|unlink|shred|truncate)(?![\w-])/;
my $REMOTE = qr/(?<![\w.\$-])(?:rm|unlink|shred|truncate)(?![\w-])|\s-delete\b/;
my $CODE = qr/rmtree|os\.remove|os\.unlink|\.unlink\(|rmSync|unlinkSync|\.rm\(|fs\.unlink\(|rmdirSync/;
my $PWSH = qr/(?:^|[;|&({\n=])\s*(?:remove-item|ri|rm|rmdir|rd|del|erase|clear-content|clc|move-item|mi|move|mv|copy-item|cpi|copy|cp|set-content|sc|out-file|tee-object|tee)(?![\w-])|(?:\.|::)delete\s*\(|(?:^|[;|&({\n=])\s*(?:new-item|ni)\b[^;|\n]*\s-f(?:o(?:r(?:ce?)?)?)?(?![\w])/i;
my $CMD = qr/(?<![\w.\$-])(?:del|erase|move|copy|(?:rd|rmdir)\b[^&|]*\/s)(?![\w-])/i;
# In a text for cmd they count only where a command starts.
my $CMD_START = qr/(?:^|[&|(\n]|\b(?:do|else)\s|\b(?:if|start)\s(?:[^&|\n]*\s)?|\/[ckr]\s)\s*["'\@]*(?:call\s+)?(?:(?:del|erase|move|copy)(?![\w-])|(?:rd|rmdir)\b[^&|]*\/s(?![\w-]))/i;
sub looks { # covered forms in a shell text, in mode "text" or "remote"
  my ($text, $m) = @_;
  my @keep = @bad; my ($c) = do { local ($mode, $raw) = ($m, $raw); my $l = eval { Reader->new($text)->run }; $l ? do { judge($l); scalar(@bad) > @keep } : $text =~ /\bgit\b.*\b(clean|reset|checkout|restore|switch|stash|worktree|rm)\b|\s-delete\b/s };
  @bad = @keep; $c;
}
sub text { # text <form> <language> <text>
  my ($form, $lang, $t) = @_;
  my $hit = $lang eq 'code' ? $t =~ $CODE : $lang eq 'cmd' ? $t =~ $CMD_START || $t =~ $WORDS || looks($t, 'text')
    : $lang eq 'pwsh' ? pwsh_hit($t) || $t =~ $WORDS : $lang eq 'remote' ? $t =~ $REMOTE || looks($t, 'remote') : $t =~ $WORDS || looks($t, 'text');
  return unless $hit;
  return bad($form, 'it deletes on another machine or in a container', 'The owner runs such a delete; give them the exact command.') if $lang eq 'remote';
  bad($form, 'it hands another program text that can delete or overwrite, and the guard does not read that');
}
sub inner_code { # the code in each $( ) of a PowerShell string; an open one counts to the end
  my $s = shift; my @c;
  while ((my $i = index $s, '$(') >= 0) {
    $s = substr $s, $i + 1; if ($s =~ /^(\((?:[^()]++|(?1))*\))/) { push @c, substr($1, 1, -1); $s = substr $s, length $1 } else { push @c, substr($s, 1); last }
  }
  return @c;
}
sub pwsh_hit {
  my $t = shift; my $in = $t =~ /(?<![\w-])(cmd|powershell|pwsh|wsl|bash|sh|python3?|node)(\.exe)?\s/i;
  return 1 if $in && ($t =~ $CMD || $t =~ $CODE || $t =~ $WORDS || $t =~ /remove-item/i);
  # Strings, escapes and comments go in one pass, so none of them can hide code behind another.
  my $q = '';
  while ($t =~ /\G(?:(\@'[ \t]*\n.*?\n'\@|'(?:[^']|'')*')|(\@"[ \t]*\n.*?\n"\@|"(?:[^"`\$]++|`.|""|\$(\((?:[^()]++|(?3))*+\))|\$)*+")|`(.)|<#.*?#>|(?<![^\s;(){}|&])#[^\n]*|([^'"`#<\@]+|.))/gs) {
    if (defined $1) { $q .= "'q'"; return 1 if $in && looks(substr($1, 1, -1), 'text') }
    elsif (defined $2) { my $s = substr $2, 1, -1; my $sub = join ' ; ', inner_code($s); $q .= "'q'" . ($sub ne '' ? " ( $sub ) 'q'" : ''); return 1 if $in && looks($s, 'text') }
    elsif (defined $4) { $q .= $4 =~ /\w/ ? $4 : $4 eq "\n" ? ' ' : 'q' }
    elsif (defined $5) { $q .= $5 }
    else { $q .= ' ' }
  }
  return 1 if $q =~ $PWSH;
  (my $r = $q) =~ s/(?:\d|\*)?>>?\s*(?:\$null|&\d)//gi; $r =~ s/>>//g; $r =~ s/[-=]>//g; return 1 if $r =~ />/;
  for (split /[;|&\n{}()]+/, $q) { s{\\}{/}g; return 1 if /\S/ && /\b(git|robocopy|rsync|unlink|shred|truncate|find|xargs|docker|ssh|adb)\b/ && looks($_, 'text') }
  return 0;
}

# --- one simple command -------------------------------------------------------------
my %SHELL = map { $_ => 1 } qw(bash sh zsh dash ksh);
sub name_of { my $w = shift; return '' if $w->{dyn}; my $n = $w->{v}; $n =~ s{\\}{/}g if $win; $n =~ s{.*/}{}; $n =~ s/\.exe$//i; $win ? lc $n : $n }
sub rest { join ' ', map { $_->{v} } @_ }
sub unwrap { # drops what runs another program: sudo, env, nohup, ...
  my @w = @_; $main::git_env = 0;
  my %arg = (sudo => 'ugpChrtTDR', doas => 'uC', env => 'uCS', exec => 'a', nice => 'n', ionice => 'cnp', timeout => 'ks', stdbuf => 'ioe', time => 'fo');
  while (@w) {
    if ($w[0]{m} =~ /^[A-Za-z_]\w*(\[[^\]]*\])?\+?=/) { $main::git_env = 1 if $w[0]{m} =~ /^GIT_/; shift @w; next }
    my $n = name_of($w[0]);
    last unless $n =~ /^(sudo|doas|env|command|builtin|nohup|time|timeout|exec|nice|ionice|stdbuf|setsid|winpty|caffeinate|chronic)$/;
    return () if $n eq 'command' && @w > 1 && $w[1]{v} =~ /^-[vV]/;
    shift @w; my $takes = $arg{$n} // '';
    while (@w && $w[0]{v} =~ /^-/ && !$w[0]{dyn}) { my $v = shift(@w)->{v}; last if $v eq '--'; shift @w if $takes ne '' && $v =~ /^-[a-zA-Z]*[$takes]$/ }
    shift @w if $n eq 'timeout';
  }
  return @w;
}
sub after_flags { # after_flags <letters that take a value> <words>
  my ($takes, @w) = @_;
  while (@w && $w[0]{v} =~ /^-./) { my $v = shift(@w)->{v}; last if $v eq '--'; shift @w if $v =~ /^-[$takes]$/ }
  return @w;
}
sub shell_args { # what follows the flags of a shell; before it: is there a -c, is there a -s
  my @w = @_; my ($c, $s) = (0, 0);
  while (@w && ($w[0]{dyn} || $w[0]{v} =~ /^[-+]./)) {
    my $x = shift @w; next if $x->{dyn}; my $v = $x->{v}; last if $v eq '--';
    if ($v =~ /^--/) { shift @w if $v =~ /^--(rcfile|init-file)$/; next }
    $c = 1 if $v =~ /^-\w*c/; $s = 1 if $v =~ /^-\w*s/; shift @w for 1 .. ($v =~ tr/oO//);
  }
  return ($c, $s, @w);
}
sub covered_words { my @w = @_; my @keep = @bad; { local ($mode, $raw) = ('text', $raw); run_words({ words => \@w, redirs => [], docs => [] }, @w) } my $hit = @bad > @keep; @bad = @keep; $hit }
sub run_words { # the program and its arguments; $c carries heredocs and the pipe
  my ($c, @w) = @_; @w = unwrap(@w); return unless @w;
  my $n = name_of($w[0]); my @a = @w[1 .. $#w];
  my $stdin = sub { my @t = map { $_->{body} } @{$c->{docs}}; my $p = $c->{pipe}; while (ref $p) { push @t, map({ $_->{body} } @{$p->{docs}}), rest(@{$p->{words}}); $p = $p->{pipe} } join "\n", @t };
  return if $mode eq 'remote' && $n =~ /^(mv|cp|ln|tee)$/;
  return do_rm(@a) if $n eq 'rm';
  return do_copy($n, @a) if $n eq 'mv' || $n eq 'cp';
  return do_ln(@a) if $n eq 'ln';
  if ($n eq 'tee') { my $ap = grep { $_->{v} =~ /^(-[a-z]*a[a-z]*|--append)$/ } @a; return bad('tee', 'it can overwrite a file') if $mode && !$ap; return if $mode; for (@a) { next if !$_->{dyn} && $_->{v} =~ /^-/; do_write('tee', $_, $ap) } return }
  return bad($n, 'it destroys a file') if $n =~ /^(unlink|shred|truncate)$/;
  if ($n eq 'find') {
    for my $i (0 .. $#a) {
      return bad('find -delete', 'it deletes what it finds') if $a[$i]{v} eq '-delete';
      return bad("find $a[$i]{v}", 'it runs a command that can delete or overwrite') if $a[$i]{v} =~ /^-(exec|execdir|ok|okdir)$/ && covered_words(@a[$i + 1 .. $#a]);
    }
    return;
  }
  if ($n eq 'xargs' || $n eq 'parallel') {
    my @r = after_flags($n eq 'xargs' ? 'InLPsdEa' : 'jNnIaSX', @a);
    return bad($n, 'it runs a command that can delete or overwrite') if covered_words(@r) || $n eq 'parallel' && rest(@r) =~ $WORDS;
    return;
  }
  return do { bad('rsync --delete', 'it deletes files at the target') if grep { $_->{v} =~ /^--del/ } @a } if $n eq 'rsync';
  return do { bad('robocopy', 'this flag deletes files') if grep { $_->{v} =~ m{^/+(mir|purge|move|mov)$}i } @a } if $n eq 'robocopy';
  return do_git(@a) if $n eq 'git';
  my ($has_c, $has_s, @s) = $SHELL{$n} ? shell_args(@a) : (0, 0);
  my ($script) = $SHELL{$n} ? @s : $w[0]{v} =~ m{(scratch|delete-guard)\.sh$} ? ($w[0]) : ();
  if ($script && !$script->{dyn} && $script->{v} =~ m{(^|[/\\])(scratch|delete-guard)\.sh$} && !$has_c) {
    return if $2 eq 'delete-guard'; my $i = 0; $i++ while $i < @w && $w[$i] != $script;
    my @r = @w[$i + 1 .. $#w]; return unless @r && $r[0]{v} eq 'run';
    shift @r while @r && $r[0]{v} ne '--'; shift @r; local $first = 0; return run_words($c, @r);
  }
  if ($SHELL{$n}) {
    return @s ? text("$n -c", 'shell', $s[0]{v}) : undef if $has_c;
    return text($n, 'shell', $stdin->()) if $has_s || !@s || $s[0]{v} =~ m{^-?$|^/dev/(stdin|fd/0)$};
    return;
  }
  return text('eval', 'shell', rest(@a)) if $n eq 'eval';
  if ($n eq 'trap') { return @a ? text('trap', 'shell', $a[0]{v}) : undef }
  if ($n eq 'cmd') { shift @a while @a && $a[0]{v} =~ m{^//?[a-z](:\w+)?$}i; if (@a && $a[0]{v} =~ m{^//?[a-z]\s+(?=\S)}i) { $a[0] = { %{$a[0]}, v => $' } } }
  return text('cmd', 'cmd', rest(@a) . "\n" . $stdin->()) if $n eq 'cmd';
  return text($n, 'pwsh', join(' ', map { my $v = $_->{v}; $v =~ /^-(c|command)$/i ? "\n" : $v } @a) . "\n" . $stdin->()) if $n =~ /^(powershell|pwsh)$/;
  return text('wsl', 'shell', rest(@a) . "\n" . $stdin->()) if $n eq 'wsl';
  if ($n =~ /^(python[\d.]*|py|node|nodejs)$/) {
    my $t = $stdin->(); for my $i (0 .. $#a) { $t .= "\n$a[$i + 1]{v}" if $a[$i]{v} =~ /^-[a-zA-Z]*[cep]$|^--(eval|print)$/ && $a[$i + 1] }
    return text($n, 'code', $t);
  }
  if ($n eq 'ssh') { my @r = after_flags('BbcDEeFIiJLlmOopQRSWw', @a); shift @r; return text('ssh', 'remote', rest(@r) . "\n" . $stdin->()) }
  if ($n eq 'adb') { my ($i) = grep { $a[$_]{v} eq 'shell' } 0 .. $#a; return defined $i ? text('adb shell', 'remote', rest(@a[$i + 1 .. $#a])) : undef }
  if ($n =~ /^((docker|podman)(-compose)?|kubectl)$/) {
    my ($i) = grep { $a[$_]{v} =~ /^(exec|run)$/ } 0 .. $#a; return unless defined $i;
    my @r = @a[$i + 1 .. $#a]; my $t = $stdin->();
    for my $j (0 .. $#r) { return bad("$n $a[$i]{v}", 'it can delete or overwrite in a container', 'The owner runs such a delete; give them the exact command.') if $SHELL{name_of($r[$j])} && covered_words(@r[$j .. $#r]) }
    return text("$n $a[$i]{v}", 'remote', rest(@r) . "\n$t");
  }
  return if $n =~ /^(echo|printf|grep|egrep|fgrep|rg|man|which|type|help|whatis|tldr|pgrep|pkill|test|\[|\[\[)$/;
  # rm as the subcommand of another program is not our rm.
  for my $i (0 .. $#a) {
    next unless $a[$i]{m} eq 'rm';
    next if $n =~ /^(npm|pnpm|yarn|bun|brew|conda|cargo|gh|kubectl|aws|gsutil|gcloud|az|vercel|supabase|wrangler|fly|flyctl|heroku|nvm|pip|uv|poetry|composer|dvc|hg|svn|claude|codex|docker-compose|helm|minikube|deno|orca|apt|apk)$/ && $i < 3;
    return bad('rm', "the guard cannot tell what $n does with rm");
  }
}
sub judge { # judge <commands of read_shell>
  my $list = shift; my $n = 0;
  local ($first, $wrote_elsewhere) = (0, 0); local $base = $base;
  for my $c (@$list) {
    local $raw = $mode ? $raw : $c->{raw};
    my @w = @{$c->{words}}; my $name = @w ? name_of((unwrap(@w))[0] // { dyn => 1 }) : '';
    if ($name =~ /^(cd|chdir|pushd|popd)$/) {
      my @a = grep { $_->{v} ne '--' } @w[1 .. $#w]; my $lead = $n++ == 0 && !$led && $c->{lead} && $c->{depth} == 0 && $name eq 'cd' && $c->{op} =~ /^(&&|;|\n)\z/ && @a == 1 && !@{$c->{redirs}} && !@{$c->{docs}} && $w[0]{v} eq 'cd';
      $lead &&= !$ENV{CDPATH} || $a[0]{v} =~ m{^(\.?/|\.$|~|[A-Za-z]:)}; # CDPATH can send a relative cd elsewhere
      my $p; ($p) = path_of($a[0]) if $lead; $base = defined $p && ($replay || -d $p && -x _) ? $p : undef; # after ; a cd that fails would leave the rest in the old folder
      $n = 0, $led = 1 if $lead; next;
    }
    $first = $n++ == 0 && $c->{depth} == 0 && !$c->{pipe} && !grep { $_->{sub} } @w;
    run_words($c, @w) if @w;
    $base = undef if $name eq 'eval'; # it can change the folder
    next if $mode;
    do_write($_->{op} =~ />>/ ? '>>' : '>', $_->{w}, $_->{op} eq '>>') for @{$c->{redirs}};
  }
}
# read_call <tool> <text>: fills @bad. Two passes, so scratch.sh is asked once.
sub read_call {
  my ($tool, $t) = @_; @bad = (); $raw = $t; $depends = 0; $mode = ''; $t =~ s/\r\n/\n/g;
  if ($tool eq 'PowerShell') { bad('PowerShell', 'a form that can delete or overwrite; the guard reads none in PowerShell', 'Use the Bash tool, or the Write tool for a file.') if pwsh_hit($t); return }
  my $list = eval { Reader->new($t)->run };
  if (!$list) { bad('unreadable', 'the guard cannot split this command (an open quote?), and it holds a word that can delete or overwrite'); return }
  $list = [@$list]; $base = $cwd;
  if (!$replay) { $dry = 1; $main::led = 0; judge($list); $dry = 0; @bad = (); $base = $cwd; scratch(sort keys %want) if %want }
  $main::led = 0; judge($list);
}

# --- the hook ---------------------------------------------------------------------
sub hook {
  my $in = do { local $/; <STDIN> } // ''; $in =~ s/\r\n/\n/g;
  my ($event, $tool, $dir, $sess, $file, $text) = split /\x1f/, $in, 6; exit 1 unless defined $text && $tool ne '';
  $session = $sess; $cwd = posix($dir ne '' ? $dir : Cwd::getcwd());
  $main::project_dir = $ENV{CLAUDE_PROJECT_DIR} ? posix($ENV{CLAUDE_PROJECT_DIR}) : $cwd;
  if (!is_on($main::project_dir) && !is_on($cwd)) { print 'PASS'; return }
  exit 1 if $git_failed;
  load_roots();
  $saved_ok = (slurp("$state/saved-in-git") // '') =~ /^yes/;
  if ($tool =~ /^(Edit|Write|NotebookEdit)$/) {
    $file = posix($file); $file = "$cwd/$file" unless $file =~ m{^/}; $raw = "$tool $file";
    bad($tool, 'it changes the records of the guard or of the scratch folders, and only their scripts do that') if records($file) eq 'in';
  } else { read_call($tool, $text) }
  exit 1 if $git_failed;
  if (!@bad) { print 'PASS'; return }
  my $m = "BLOCKLodestar delete guard: nothing was run.\n"; my %seen; my $n = 0;
  for my $b (@bad) {
    (my $r = $b->{raw}) =~ s/\s+/ /g; $r = substr($r, 0, 200) . ' ...' if length $r > 200;
    my $l = "- blocked: $r\n  why: $b->{why}\n" . ($b->{hint} ne '' ? "  instead: $b->{hint}\n" : ''); next if $seen{$l}++ || ++$n > 3; $m .= $l;
  }
  print "${m}Ways forward: put test and temporary files in a scratch folder (scratch.sh new, done); literal paths; one command per call. To delete other files, write a list (full path, tab, reason per line), run: bash $self_dir/delete-guard.sh ask <file>, and show the owner what it prints.";
}

# --- approval lists -------------------------------------------------------------------
sub list_file { "$state/lists/$_[0]" }
sub read_list { # status, time, items
  my $t = slurp(list_file($_[0])) // return; my ($head, @l) = split /\n/, $t; my ($s, $at) = split /\t/, $head;
  return { status => $s, time => $at, items => [map { my @f = split /\t/, $_, 7; { path => $f[0], kind => $f[1], size => $f[2], mtime => $f[3], count => $f[4], digest => $f[5], reason => $f[6] } } @l] };
}
sub write_list { my ($c, $l) = @_; put(list_file($c), join '', "$l->{status}\t$l->{time}\n", map { join("\t", @$_{qw(path kind size mtime count digest reason)}) . "\n" } @{$l->{items}}) }
sub too_old { my $l = shift; ($l->{time} // '') !~ /^\d+$/ || $l->{time} > time + 60 || time - $l->{time} >= 604800 }
# look <path>: kind, size, time, number of files and a digest of all of them; or why not.
sub look {
  my $p = shift; my @s = lstat $p or return { why => 'is not there' };
  return { why => 'is a link or junction' } if -l _;
  return { kind => 'file', size => $s[7], mtime => $s[9], count => 1, digest => '-' } if -f _;
  return { why => 'is not a file or folder' } unless -d _;
  require Digest::MD5; my $md = Digest::MD5->new; my ($size, $n, @todo) = (0, 0, '');
  while (defined(my $rel = shift @todo)) {
    opendir(my $h, "$p$rel") or return { why => "cannot be read: $p$rel" };
    for (sort readdir $h) {
      next if /^\.\.?$/; my $r = "$rel/$_"; my @f = lstat "$p$r" or return { why => "cannot be read: $p$r" };
      return { why => 'holds a .git' } if lc $_ eq '.git';
      return { why => "holds another drive or file system: $p$r" } if $f[0] != $s[0];
      if (-l _) { $n++; $md->add("$r\0link\0" . (readlink("$p$r") // '') . "\0") } elsif (-d _) { push @todo, $r; $md->add("$r\0folder\0") }
      else { $n++; $size += $f[7]; $md->add("$r\0$f[7]\0$f[9]\0") }
    }
  }
  return { kind => 'folder', size => $size, mtime => '-', count => $n, digest => $md->hexdigest };
}
sub root_for { # the scratch root an item goes to, as scratch.sh picks it
  my $p = shift; return posix($ENV{LODESTAR_SCRATCH_ROOT}) if $ENV{LODESTAR_SCRATCH_ROOT};
  my $r = "$home/.lodestar/scratch-area"; return $r unless $win;
  my ($a, $b) = map { lc substr(real($_), 0, 1) } $p, $r; return $a eq $b ? $r : "/$a/.lodestar/scratch-area";
}
sub device { my $p = shift; while (!-e $p) { last unless $p =~ s{/[^/]*$}{}; $p = '/' if $p eq '' } (stat $p)[0] // -1 }
sub refuse { # why an item cannot be on a list, else ''
  my ($p, $look) = @_; my @why; my $k = key($p, 1); my $deep = key($p);
  push @why, 'is a drive' if $k eq '' || $k =~ m{^[a-z]:$}i || $k =~ m{^/[a-z]$} && $win;
  for ($home, $ENV{USERPROFILE} ? posix($ENV{USERPROFILE}) : ()) { if (in_or_is(key($_), $k) || $k eq '') { push @why, 'is or holds the home folder'; last } }
  push @why, 'is in or is a .git' if $k =~ m{/\.git(/|$)}i;
  push @why, 'is the top folder of a project' if there("$p/.git") || grep { /^dir (.*)/ && $1 eq $k } on_list();
  for (@roots) { if (in_or_is($k, $_) || in_or_is($_, $k) || in_or_is($deep, $_)) { push @why, 'is, holds or lies in a scratch root'; last } }
  my $st = key($state); push @why, 'is, holds or lies in the state of the guard' if in_or_is($k, $st) || in_or_is($st, $k);
  push @why, $look->{why} if $look->{why};
  if (!@why) {
    if ($look->{kind} eq 'folder') {
      my ($yes, $why) = scratch("plain:$p"); push @why, 'is a link or junction' if $yes ne 'yes';
      if (!@why) { ($yes, $why) = scratch("work:$p"); push @why, "holds $why" if $yes ne 'yes' }
    }
    push @why, 'is on another drive or file system than its scratch root' if device($p) != device(root_for($p));
  }
  return join '; ', @why;
}
sub show { my $p = real($_[0], 1); $p }
sub human { my $n = shift; $n < 1024 ? "$n B" : $n < 1048576 ? sprintf('%.1f KB', $n / 1024) : sprintf('%.1f MB', $n / 1048576) }
sub in_git {
  my ($p, $look) = @_; my ($d, $n) = $p =~ m{^(.*)/([^/]+)$}; $d = "$d/";
  if ($look->{kind} eq 'file') { return 'saved in git' if saved($p); my ($o, $rc) = git($d, 'ls-files', '--', $n); return !$rc && $o ne '' ? 'changed since the last commit' : 'not in git' }
  my ($t, $rc) = git($d, 'ls-files', '--', $n); return 'not in git' if $rc || $t eq '';
  my ($o) = git($d, 'status', '--porcelain', '--ignored', '--', $n); return $o eq '' ? 'saved in git' : 'partly not in git';
}
sub ask {
  my $file = shift // die "usage: delete-guard.sh ask <file>\n"; my $t = slurp(posix($file)) // die "cannot read $file\n"; load_roots();
  my (@items, @err, %seen); my $n = 0;
  for (split /\n/, $t) {
    next unless /\S/; $n++; my ($p, $reason) = split /\t/, $_, 2; $reason //= ''; $reason =~ s/[[:cntrl:]]+/ /g; $reason =~ s/^\s+|\s+$//g;
    my $say = sub { push @err, "item $n, $p: $_[0]" };
    if ($reason eq '') { $say->('has no reason'); next }
    if ($p =~ /[\$`*?{}]/ || $p =~ m{(^|[/\\])\.\.([/\\]|$)}) { $say->('is not literal (a full path without variables, wildcards or ..)'); next }
    my $q = posix($p); if ($q !~ m{^/} || $q =~ /[[:cntrl:]]/) { $say->('is not a full path'); next }
    $q =~ s{(?<=.)/+$}{}; my $k = key($q, 1); if ($seen{$k}) { $say->("is there twice, see item $seen{$k}"); next }
    for (sort keys %seen) { $say->("is inside item $seen{$_}, or holds it") if in_or_is($k, $_) || in_or_is($_, $k) }
    $seen{$k} = $n; my $l = look($q); my $why = refuse($q, $l); if ($why ne '') { $say->($why); next }
    push @items, { %$l, path => $q, reason => $reason };
  }
  push @err, 'the list is empty' unless $n;
  if (@err) { print STDERR "delete-guard.sh: no code was made.\n", map { "- $_\n" } @err; exit 1 }
  my @c = split //, 'abcdefghjkmnpqrstuvwxyz23456789'; my $code;
  do { open(my $h, '<:raw', '/dev/urandom') or die "no random numbers\n"; read $h, my $b, 32; $code = join '', map { $c[ord($_) % @c] } split //, substr($b, 0, 6) } while -e list_file($code);
  write_list($code, { status => 'open', time => time, items => \@items }); $n = 0;
  print "Delete list $code. Approved items go to the trash and can be restored for 7 days.\n";
  for (@items) { $n++; printf "%3d. %s\n     %s, %s, %d %s, %s. Reason: %s\n", $n, show($_->{path}), $_->{kind}, human($_->{size}), $_->{count}, $_->{count} == 1 ? 'file' : 'files', in_git($_->{path}, $_), $_->{reason} }
  print "Show the owner this whole list. To approve all of it, the owner types this, alone on a line: xóa $code (or in English: delete $code)\nThen run: bash $self_dir/delete-guard.sh move $code\n";
}
sub move_list {
  my $code = shift // ''; die "usage: delete-guard.sh move <code>\n" unless $code =~ /^[a-z0-9]+$/; load_roots();
  my $l = read_list($code) // die "unknown code $code; nothing was moved\n";
  die "the list $code was used already; nothing was moved\n" if $l->{status} eq 'used';
  die "the list $code is older than 7 days; nothing was moved. Make a new one with ask\n" if too_old($l);
  die "the owner has not approved $code; nothing was moved. The owner types: xóa $code (or: delete $code)\n" if $l->{status} ne 'approved';
  my @changed;
  for my $i (@{$l->{items}}) {
    my $now = look($i->{path}); my $why = refuse($i->{path}, $now);
    $why ||= 'changed since the list was made' if grep { ($now->{$_} // '') ne $i->{$_} } qw(kind size mtime count digest);
    push @changed, show($i->{path}) . ": $why" if $why;
  }
  if (@changed) { print STDERR "delete-guard.sh: nothing was moved. Make a new list with ask.\n", map { "- $_\n" } @changed; exit 1 }
  $l->{status} = 'used'; write_list($code, $l);
  my (%by, @fail, @done); push @{$by{root_for($_->{path})}}, $_ for @{$l->{items}};
  for my $root (sort keys %by) {
    my @it = @{$by{$root}}; my ($o, $rc) = do { local $ENV{LODESTAR_SCRATCH_ROOT} = $root; capture('bash', "$self_dir/scratch.sh", 'new', 'approved-delete') };
    $o =~ s/[\r\n]+$//; my $dir = posix($o);
    if ($rc || !-d $dir) { push @fail, map { show($_->{path}) . ': no scratch folder could be made' } @it; next }
    my ($id) = $dir =~ m{([^/]+)$}; my $n = 0; my @moved;
    $_->{to} = sprintf('%d-%s', ++$n, $_->{path} =~ m{([^/]+)$}) for @it;
    if (open(my $h, '>', "$dir/lodestar-delete-list.txt")) { print $h "Approved with the code $code. Name here, original path, reason:\n", map { "$_->{to}\t" . show($_->{path}) . "\t$_->{reason}\n" } @it; close $h }
    else { push @fail, map { show($_->{path}) . ': the list of original paths could not be written; it stays where it was' } @it; next }
    for (@it) {
      if (!there("$dir/$_->{to}") && rename $_->{path}, "$dir/$_->{to}") { push @moved, $_ }
      else { push @fail, show($_->{path}) . ": could not be moved ($!); it stays where it was" }
    }
    if (open(my $h, '>>', "$state/moves.log")) { my @t = localtime; printf $h "%04d-%02d-%02d %02d:%02d\t%s\t%s\t%s\t%s\n", $t[5] + 1900, $t[4] + 1, @t[3, 2, 1], show($_->{path}), $_->{reason}, $code, $id for @moved; close $h }
    (undef, $rc) = capture('bash', "$self_dir/scratch.sh", 'done', $id);
    push @done, "in the trash for 7 days: $id (" . join(', ', map { show($_->{path}) } @moved) . ")\n  to bring it back: bash $self_dir/scratch.sh restore $id" if @moved && !$rc;
    push @fail, "the folder $id holds " . join(', ', map { show($_->{path}) } @moved) . ', but could not go to the trash; run scratch.sh done ' . $id if $rc;
  }
  print map { "$_\n" } @done; print STDERR "delete-guard.sh: not all was moved.\n", map { "- $_\n" } @fail if @fail; exit(@fail ? 1 : 0);
}

# --- the owner's lines (DG1, DG11) --------------------------------------------------------
sub plain { # small letters without accents, so every spelling is one
  require Encode; require Unicode::Normalize; my $t = lc Encode::decode('UTF-8', $_[0]); $t = Unicode::Normalize::NFD($t); $t =~ s/\p{Mn}//g; $t =~ s/\x{111}/d/g; Encode::encode('UTF-8', $t);
}
sub prompt {
  my $in = do { local $/; <STDIN> } // ''; $in =~ s/\r//g; my (undef, undef, $dir, undef, undef, $text) = split /\x1f/, $in, 6; return unless defined $text;
  return if $text =~ /<(cross-session-message|agent-message|teammate-message|task-notification)([\s>]|$)/;
  my $pasted = $text =~ /Delete list [a-z0-9]{6}\b/i; # what ask printed, so the owner may only be asking about it
  my $proj = posix($ENV{CLAUDE_PROJECT_DIR} || $dir || Cwd::getcwd()); my $fence = '';
  for my $line (split /\n/, $text) {
    next if $fence eq '' && $line =~ /^(    |\t)/; # a code block
    $line =~ s/^\s+|\s+$//g;
    if ($fence ne '') { my $c = substr $fence, 0, 1; $fence = '' if $line =~ /^\Q$c\E+$/ && length $line >= length $fence; next }
    if ($line =~ /^(`{3,}|~{3,})/) { $fence = $1; next }
    next if $line =~ /^>/ || length $line > 60;
    my $l = plain($line);
    if ($l =~ /^(bat chot xoa|delete guard on)$/) { turn_on($proj); print "Lodestar: the owner turned the delete guard on in this project.\n" }
    elsif ($l =~ /^(tat chot xoa|delete guard off)$/) { turn_off($proj); print "Lodestar: the owner turned the delete guard off in this project.\n" }
    elsif ($pasted && $l =~ /^(?:xoa|delete)\s+[a-z0-9]{6}$/) { print "Lodestar: nothing was approved, because the message also holds the list. The owner types the code in a message of its own.\n" }
    elsif ($l =~ /^(?:xoa|delete)\s+([a-z0-9]{6})$/) {
      my $code = $1; my $list = read_list($code);
      if (!$list) { print "Lodestar: $code is an unknown code (no list has it), so nothing was approved.\n" }
      elsif ($list->{status} eq 'used') { print "Lodestar: the list $code was used already, so nothing was approved. Make a new one with ask.\n" }
      elsif (too_old($list)) { print "Lodestar: the list $code is older than 7 days, so nothing was approved. Make a new one with ask.\n" }
      else { $list->{status} = 'approved'; write_list($code, $list); print "Lodestar: the owner approved the delete list $code. Run: bash $self_dir/delete-guard.sh move $code\n" }
    }
  }
}

# --- replay (DG15) ---------------------------------------------------------------------
sub replay {
  my @dirs = @_ or die "usage: delete-guard.sh replay <folder>...\n"; $replay = $saved_ok = 1; my ($all, $block, $dep, %form, %seen) = (0, 0, 0);
  my @t = gmtime(time - 14 * 86400); my $since = sprintf '%04d-%02d-%02dT%02d:%02d:%02d', $t[5] + 1900, $t[4] + 1, @t[3, 2, 1, 0];
  my ($files) = capture('find', @dirs, '-name', '*.jsonl', '-type', 'f', '-mtime', '-15', '-print0');
  my @files = split /\0/, $files; # not Encode'd: names stay bytes
  while (my @some = splice @files, 0, 40) {
    my ($o) = capture('jq', '-Rrj', '--arg', 'since', $since, 'select(contains("\"tool_use\"")) | fromjson? | select(type == "object" and (.timestamp // "") >= $since) | . as $r
      | .message.content | arrays | .[] | objects | select(.type == "tool_use" and .name == "Bash" and (.input.command | type) == "string")
      | [.id // "", $r.cwd // "/", .input.command] | join("\u001f") + "\u001e"', @some);
    for (split /\x1e/, $o) {
      my ($id, $dir, $c) = split /\x1f/, $_, 3; next if !defined $c || $id ne '' && $seen{$id}++;
      $all++; $cwd = posix($dir); eval { local $SIG{__WARN__} = sub { }; read_call('Bash', $c); 1 } or do { @bad = ({ form => 'unreadable' }) };
      if (@bad) { $block++; $form{$bad[0]{form}}++ } elsif ($depends) { $dep++ }
    }
  }
  print "Bash commands of the last 14 days: $all\nblocked: $block\nchecked against the disk, pass or block: $dep\nblocked per form:\n";
  printf "  %-24s %d\n", $_, $form{$_} for sort { $form{$b} <=> $form{$a} || $a cmp $b } keys %form;
}

my $command = shift // '';
eval {
  if ($command eq 'hook') { hook() }
  elsif ($command eq 'prompt') { prompt() }
  elsif ($command eq 'on') { turn_on(Cwd::getcwd()); print "The delete guard is on in this project. Only the owner turns it off, by typing: tắt chốt xóa (delete guard off)\n" }
  elsif ($command eq 'off') { die "only the owner turns the guard off, by typing: tắt chốt xóa (delete guard off)\n" }
  elsif ($command eq 'ask') { ask(@ARGV) }
  elsif ($command eq 'move') { move_list(@ARGV) }
  elsif ($command eq 'replay') { replay(@ARGV) }
  else { die "usage: delete-guard.sh on | ask <file> | move <code> | replay <folder>...\n" }
  1;
} or do { print STDERR "delete-guard.sh: $@"; exit 1 };
