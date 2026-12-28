# What delete-guard.pl and env-guard.pl share: paths, git, projects, the reader
# of shell commands and the owner's lines. Loaded in a BEGIN block, so the
# variables below are set before the code of the guard runs.
use strict;
use warnings;
use Cwd ();

our $win = $^O eq 'cygwin' || $^O eq 'msys';
our $fold = $win || $^O eq 'darwin'; # letter case does not matter
our $home = $ENV{HOME} // '';
our $inbox = $ENV{LODESTAR_INBOX} // "$home/.lodestar";
our $state = "$inbox/delete-guard";
our $named = 0; # the call names one of the guard's files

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

# --- other programs ------------------------------------------------------------
our $git_failed = 0;
our $child; # the program that capture waits for
sub capture { # output and exit code; its errors are not shown
  my @cmd = @_;
  my $pid = open(my $h, '-|');
  return ('', 127) unless defined $pid;
  if (!$pid) { open STDERR, '>', '/dev/null'; open STDIN, '<', '/dev/null'; exec { $cmd[0] } @cmd or exit 127 }
  $child = $pid; local $/; my $o = <$h>; close $h; undef $child;
  $o //= ''; return ($o, $? >> 8 || $? & 127);
}
sub git { my $dir = shift; my ($o, $rc) = capture('git', '-C', $dir, '-c', 'core.fsmonitor=false', '-c', 'core.quotepath=off', @_); $o =~ s/\r\n/\n/g; wantarray ? ($o, $rc) : $o }

# --- projects (DG1) --------------------------------------------------------------
# project <folder>: the keys that can be in the list: its repository, or itself.
our %project_of;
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

# --- reading a shell command -----------------------------------------------------
# read_shell <text>: a list of simple commands. Each has words, redirects,
# heredocs, its source text and its place. Dies on what it cannot split.
# A word: v value without quotes, m the same with quoted characters as \1,
# dyn holds a variable or substitution, sub holds a substitution, holes the
# places in v where they stood.
{
  package Reader;
  sub new { my ($c, $s) = @_; bless { s => $s, p => 0, out => [], depth => 0, docs => [], pipe => 0 }, $c }
  sub at { substr($_[0]{s}, $_[0]{p}, $_[1] // 1) }
  sub run { my $o = shift; $o->list(''); die "unbalanced\n" if $o->{p} < length $o->{s}; die "no end of heredoc\n" if @{$o->{docs}}; $o->{out} }
  sub nested { # commands of a substitution written as text of its own
    my ($o, $text) = @_;
    my $r = (ref $o)->new($text); $r->{depth} = $o->{depth} + 1; $r->run;
    push @{$o->{out}}, @{$r->{out}};
  }
  sub scan { # substitutions inside a heredoc, "${...}" or arithmetic
    my ($o, $text) = @_;
    my $r = (ref $o)->new($text); $r->{depth} = $o->{depth} + 1; my $w = { v => '', m => '' };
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
  sub holes { my $w = shift; my $t = $w->{v}; substr($t, $_, 0) = "\2" for reverse @{$w->{holes} // []}; $t } # v with \2 for each
  sub dollar { my ($o, $w) = @_; my $at = length $w->{v}; $o->dollar_at($w); push @{$w->{holes}}, $at if length $w->{v} == $at }
  sub dollar_at { # at $ or `; adds to the word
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
    } elsif (substr($o->{s}, $o->{p}, 300) =~ /^\$(\w+|[\@*#?!\$-])/) { $o->{p} += length $&; $w->{dyn} = 1 }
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
    lead => !$o->{begun}++ && substr($o->{s}, 0, $o->{p}) =~ /^(?:\s|\\\n|#[^\n]*\n)*+\z/ ? 1 : 0 } } # lead: only blanks and comments stand before it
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
      if ($o->{cmd} && @{$o->{cmd}{words}}) { # fast: plain words and variables after the first word
        pos($o->{s}) = $o->{p}; my $ws = $o->{cmd}{words};
        while ($o->{s} =~ /\G[ \t]*(?:([\w.\/:,+%-]+)|(\$\w+))(?=[\s;&|])/gc) { push @$ws, defined $1 ? { v => $1, m => $1, from => $-[1] } : { v => '', m => '', dyn => 1, holes => [0], from => $-[2], src => $2 } }
        if (pos($o->{s}) != $o->{p}) { $o->{p} = pos $o->{s}; next }
      }
      my $c = $o->at;
      if ($c =~ /[ \t\r]/) { $o->{p}++; next }
      if ($o->at(2) eq "\\\n") { $o->{p} += 2; next }
      if ($c eq "\n") {
        $o->finish("\n"); $o->newline; next;
      }
      if ($c eq '#') { my $e = index($o->{s}, "\n", $o->{p}); $o->{p} = $e < 0 ? length $o->{s} : $e; next }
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
      if (substr($o->{s}, $o->{p}, 80) =~ /^(\d*|\{\w+\}|&)(<<<|<<-|<<|<>|<&|<|>>|>\||>&|>)/ && !($1 eq '' && $o->at(2) =~ /^[<>]\($/) && !($1 eq '&' && substr($2, 0, 1) ne '>')) {
        my ($fd, $op) = ($1, $2); $o->start; my $cmd = $o->{cmd}; $o->{p} += length "$fd$op";
        $o->{p} += $o->at eq '\\' ? 2 : 1 while $o->at =~ /[ \t]/ || $o->at(2) eq "\\\n";
        my $w = $o->word; $o->{cmd} = $cmd;
        if ($op eq '<<' || $op eq '<<-') { my $d = { end => $w->{v}, quoted => ($w->{q} || $w->{m} =~ /\x01/) ? 1 : 0, dash => $op eq '<<-', body => '' }; push @{$o->{docs}}, $d; push @{$cmd->{docs}}, $d }
        elsif ($op eq '<<<') { push @{$cmd->{docs}}, { body => $w->{v}, hole => holes($w) } }
        elsif ($op =~ /^>/) { push @{$cmd->{redirs}}, { op => $op, w => $w } unless $op eq '>&' && $w->{v} =~ /^(\d+-?|-)$/ }
        else { push @{$cmd->{ins}}, { op => $op, w => $w } unless $op eq '<&' } # < and <>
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

# --- the words of a command ------------------------------------------------------
# tail_of <word>: the literal file name after a variable folder, "bash.exe" in "$X/bin/bash.exe"
sub tail_of { my $w = shift; return unless defined $w->{v}; my $h = Reader::holes($w); !$w->{glob} && $h =~ /\x02/ && $h =~ m{/([\w.+ -]+)$} ? $1 : undef }
# In a call that names the guard's files a program is known by that name too (EX6).
sub name_of { my $w = shift; my $n = $w->{v}; if ($w->{dyn}) { $n = $named ? tail_of($w) // '' : '' } $n =~ s{\\}{/}g if $win; $n =~ s{.*/}{}; $n =~ s/\.exe$//i; $win ? lc $n : $n }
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
    last if $c && $w[0]{dyn} && $w[0]{v} !~ /^-/; # the text of -c
    my $x = shift @w; next if $x->{dyn}; my $v = $x->{v}; last if $v eq '--';
    if ($v =~ /^--/) { shift @w if $v =~ /^--(rcfile|init-file)$/; next }
    $c = 1 if $v =~ /^-\w*c/; $s = 1 if $v =~ /^-\w*s/; shift @w for 1 .. ($v =~ tr/oO//);
  }
  return ($c, $s, @w);
}

# --- the owner's lines ------------------------------------------------------------
sub plain { # small letters without accents, so every spelling is one
  require Encode; require Unicode::Normalize; my $t = lc Encode::decode('UTF-8', $_[0]); $t = Unicode::Normalize::NFD($t); $t =~ s/\p{Mn}//g; $t =~ s/\x{111}/d/g; Encode::encode('UTF-8', $t);
}
# owner_lines <message>: its short lines that the owner typed as such, not quoted and not code
sub owner_lines {
  my @out; my $fence = '';
  for my $line (split /\n/, $_[0]) {
    next if $fence eq '' && $line =~ /^(    |\t)/; # a code block
    $line =~ s/^\s+|\s+$//g;
    if ($fence ne '') { my $c = substr $fence, 0, 1; $fence = '' if $line =~ /^\Q$c\E+$/ && length $line >= length $fence; next }
    if ($line =~ /^(`{3,}|~{3,})/) { $fence = $1; next }
    next if $line =~ /^>/ || length $line > 60;
    push @out, $line;
  }
  return @out;
}
1;
