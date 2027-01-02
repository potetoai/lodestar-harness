# The weekly scratch report, loaded by delete-guard.pl, whose path, git and shell
# readers it uses. It lists files and deletes nothing. "LR" numbers are the
# criteria in plans/completed/scratch-cleanup.md, section 5.
use strict;
use warnings;
use POSIX ();

my $win = $^O eq 'cygwin' || $^O eq 'msys';
my $fold = $win || $^O eq 'darwin';
my ($self_dir) = $0 =~ m{^(.*)/}; $self_dir = '.' unless defined $self_dir;
my $home = posix($ENV{HOME} // '');
my $inbox = posix($ENV{LODESTAR_INBOX} // "$home/.lodestar");
my $file = "$inbox/scratch-report"; # .txt the report, .show its start for the next session, .log, .lock, .part*
sub limit { my ($n, $or) = @_; my $v = $ENV{$n} // ''; $v =~ /^[1-9]\d{0,5}$/ ? $v : $or }
my $readers = limit('LODESTAR_REPORT_READERS', 6);
my $read_limit = limit('LODESTAR_REPORT_READ_LIMIT', 300);
my $project_limit = limit('LODESTAR_REPORT_PROJECT_LIMIT', 60);
my $day = 86400;
my ($started, $since) = (time, 0);
my %gap; # kind => lines, named at the top of the report (LR15)
my %KINDS = (
  project => 'projects that could not be read', profile => 'session folders that could not be read', file => 'record files that could not be read',
  damaged => 'damaged records', limit => 'time limits reached while reading the records', ledger => 'scratch ledgers that could not be read' );
my @KIND_ORDER = qw(limit project profile file ledger damaged);
sub gap { my ($kind, $text, $n) = @_; push @{$gap{$kind}}, [$text, $n // 1] }
sub gap_count { my $n = 0; $n += $_->[1] for @{$gap{$_[0]} // []}; $n }

# on_signal <what to do>: a signal that nohup or the shell turned off stays off
sub on_signal { for (qw(INT TERM HUP)) { $SIG{$_} = $_[0] unless ($SIG{$_} // '') eq 'IGNORE' } }

# --- small helpers ----------------------------------------------------------------
sub shown { # a path for people: no control characters, no marks that turn the text around
  my $t = shift; my $hex = sub { join '', map { sprintf '\\x%02x', ord } split //, $_[0] };
  $t =~ s/(\xc2[\x80-\x9f]|\xe2\x80[\x8e\x8f\xa8-\xae]|\xe2\x81[\xa6-\xa9]|[\x00-\x1f\x7f])/$hex->($1)/ge; $t;
}
sub coded { my $t = shift; $t =~ s/([%\t\r\n])/sprintf '%%%02x', ord $1/ge; $t }
sub decoded { my $t = shift; $t =~ s/%([0-9a-f]{2})/chr hex $1/ge; $t }
sub local_day { my @t = localtime $_[0]; sprintf '%04d-%02d-%02d', $t[5] + 1900, $t[4] + 1, $t[3] }
sub size_of { my $n = shift; $n < 1024 ? "$n B" : $n < 1048576 ? sprintf('%.1f KB', $n / 1024) : $n < 1073741824 ? sprintf('%.1f MB', $n / 1048576) : sprintf('%.1f GB', $n / 1073741824) }
sub inside { my ($k, @dirs) = @_; for (@dirs) { return 1 if in_or_is($k, $_) } 0 }
sub put_file { # whole or not at all
  my ($f, $text) = @_; open(my $h, '>', "$f.new") or die "cannot write $f.new: $!\n";
  print {$h} $text or die "cannot write $f.new: $!\n"; close $h or die "cannot write $f.new: $!\n";
  rename "$f.new", $f or die "cannot write $f: $!\n";
}
sub header { # what the last good report says of itself
  my $t = slurp("$file.txt") // return; my %h;
  $t =~ /^id: (\S+), started: (\d+), next period from: (\d+),/m or return; @h{qw(id started next)} = ($1, $2, $3); \%h;
}

# --- the lock -----------------------------------------------------------------------
my $mine = '';
sub longest { # the longest run LR15 allows; a run at work also touches its lock at every step
  my $n = () = (slurp("$inbox/projects.txt") // '') =~ /\S.*/g; $read_limit + $project_limit * ($n + 1) + 600;
}
sub lock_state { my @s = stat "$file.lock" or return ''; time - $s[9] > longest() ? 'left over' : 'at work' }
sub take_lock {
  for (1, 2) {
    if (sysopen(my $h, "$file.lock", Fcntl::O_CREAT() | Fcntl::O_EXCL() | Fcntl::O_WRONLY())) { $mine = "$$ $started"; print {$h} "$mine\n"; close $h; return 1 }
    return 0 unless lock_state() eq 'left over';
    my $old = "$file.lock.$$"; rename "$file.lock", $old or next;
    my @s = stat $old; # another start may have taken it over just before: then give it back
    if (@s && time - $s[9] <= longest()) { link($old, "$file.lock"); unlink $old; return 0 }
    unlink $old;
  }
  return 0;
}
sub alive { utime undef, undef, "$file.lock" if $mine ne '' }
sub drop_lock { return if $mine eq ''; my $t = slurp("$file.lock") // ''; unlink "$file.lock" if $t eq "$mine\n"; $mine = '' }

# --- JSON ----------------------------------------------------------------------------
# json <line>: the value; a string is a reference to its raw text. Undef when it is damaged.
# The records are large and JSON::PP is slow, so this reads only what is needed.
sub json_string { # behind the opening quote; returns the raw text
  my $s = shift; my $from = pos $$s;
  1 while $$s =~ /\G(?:[^"\\]++|\\.){1,5000}+/gcs;
  my $to = pos($$s) // $from; $$s =~ /\G"/gc or die "string\n"; return substr $$s, $from, $to - $from;
}
sub json_value {
  my $s = shift;
  if ($$s =~ /\G\s*"/gc) { my $t = json_string($s); return \$t }
  if ($$s =~ /\G\s*\{/gc) {
    my %h; return \%h if $$s =~ /\G\s*\}/gc;
    while (1) { $$s =~ /\G\s*"/gc or die "key\n"; my $k = json_string($s); $$s =~ /\G\s*:/gc or die "colon\n"; $h{$k} = json_value($s); next if $$s =~ /\G\s*,/gc; $$s =~ /\G\s*\}/gc or die "object\n"; return \%h }
  }
  if ($$s =~ /\G\s*\[/gc) {
    my @a; return \@a if $$s =~ /\G\s*\]/gc;
    while (1) { push @a, json_value($s); next if $$s =~ /\G\s*,/gc; $$s =~ /\G\s*\]/gc or die "list\n"; return \@a }
  }
  $$s =~ /\G\s*(-?\d[\d.eE+-]*|true|false|null)/gc or die "value\n"; return $1;
}
sub json { my $s = \$_[0]; pos($$s) = 0; my $v = eval { my $x = json_value($s); $$s =~ /\G\s*\z/gc or die "rest\n"; $x }; $v }
my %ESC = (n => "\n", t => "\t", r => "\r", b => "\b", f => "\f");
sub utf8_of { my $c = chr hex $_[0]; utf8::encode($c); $c }
sub json_text { # the text of a JSON string, in bytes
  my $r = shift; return unless ref $r eq 'SCALAR'; my $t = $$r; return $t if index($t, '\\') < 0;
  $t =~ s/\\(?:u([dD][89abAB]..)\\u([dD][c-fC-F]..)|u([0-9a-fA-F]{4})|(.))/defined $1 ? utf8_of(sprintf '%x', 0x10000 + ((hex($1) - 0xD800) << 10) + hex($2) - 0xDC00) : defined $3 ? utf8_of($3) : $ESC{$4} \/\/ $4/gse;
  return $t;
}

# --- the session records (LR10, LR11) ---------------------------------------------------
my @profiles; # keys: files in them are not listed
sub orca_base {
  my $b = $win ? $ENV{APPDATA} // '' : $^O eq 'darwin' ? "$home/Library/Application Support" : $ENV{XDG_CONFIG_HOME} || "$home/.config";
  return $b eq '' ? '' : posix($b) . '/orca/claude-profiles';
}
sub record_files { # [path, size] of every record file that changed in the period
  my (@found, %seen); my @tops = ("$home/.claude"); push @tops, posix($ENV{CLAUDE_CONFIG_DIR}) if ($ENV{CLAUDE_CONFIG_DIR} // '') ne '';
  my $orca = orca_base(); push @profiles, map { key($_) } @tops;
  if ($orca ne '' && -d $orca) {
    push @profiles, key($orca);
    if (opendir my $d, $orca) { my @homes = map { "$orca/$_/home" } sort grep { !/^\.\.?$/ } readdir $d; push @profiles, map { key($_) } grep { -d } @homes; push @tops, @homes }
    else { gap('profile', shown(real($orca))) }
  }
  # A folder below a real one is real too, so only links are looked up.
  my @todo = map { ["$_/projects", undef] } @tops;
  while (my $x = shift @todo) {
    my ($dir, $k) = @$x; next if !defined $k && !-l $dir && !-e $dir;
    $k //= key($dir); next if $seen{$k}++;
    opendir(my $d, $dir) or do { gap('profile', shown(real($dir))); next };
    for my $n (sort grep { $_ ne '.' && $_ ne '..' } readdir $d) {
      my $p = "$dir/$n"; my $link = -l $p;
      if (-d $p) { push @todo, [$p, $link ? undef : "$k/" . ($fold ? lc $n : $n)] }
      elsif ($n =~ /\.jsonl$/) { my @s = stat $p; next unless @s && $s[9] >= $since; my $f = $link ? key($p) : "$k/" . ($fold ? lc $n : $n); push @found, [$p, $s[7]] unless $seen{$f}++ }
    }
  }
  return @found;
}
# targets <command>: full literal paths behind ">", and how many others (not a device)
sub targets {
  my $list = eval { Reader->new($_[0])->run } or return (undef); my (@full, $other); $other = 0;
  for my $c (@$list) {
    for my $r (@{$c->{redirs}}) {
      next unless $r->{op} =~ /^>[|&]?$/; my $w = $r->{w}; my $v = $w->{v};
      if ($w->{dyn} || $w->{glob} || $w->{brace}) { $other++; next }
      next if $v =~ m{^/dev/} || $v =~ /^(?:nul|\d*|-)$/i;
      $v = "$home/$1" if $w->{m} =~ m{^~/} && $v =~ m{^~/(.*)}s;
      my $p = posix($v); if ($p =~ m{^/}) { push @full, $p } else { $other++ }
    }
  }
  return ($other, @full);
}
# read_records <file> <from> <deadline> <out>: lines "<kind> TAB <values>". 0 when the time is over.
sub read_records {
  my ($path, $from, $deadline, $out) = @_; my (%call, $bad, $n, $broken); $bad = $n = 0;
  open(my $h, '<:raw', $path) or do { print {$out} "file\t", coded($path), "\n"; return 1 };
  while (defined(my $l = <$h>)) {
    if (!(++$n % 50) && time >= $deadline) { print {$out} "damaged\t", coded($path), "\t$bad\n" if $bad; return 0 }
    if ($broken) { $bad++; $broken = 0 } # it was not the last line
    next if $l !~ /\S/;
    if ($l !~ /^\s*\{/ || $l !~ /\}\s*\z/) { $broken = 1; next }
    my $tool = index($l, '"tool_use"') >= 0 && (index($l, '"Write"') >= 0 || index($l, '"Bash"') >= 0 && (index($l, '>') >= 0 || index($l, '\u003e') >= 0));
    next unless $tool || index($l, '"toolUseResult"') >= 0 && index($l, '"create"') >= 0;
    my $r = json($l); if (ref $r ne 'HASH') { $broken = 1; next }
    my $time = json_text($r->{timestamp}); next if defined $time && $time lt $from;
    my $m = $r->{message}; my $content = ref $m eq 'HASH' ? $m->{content} : undef; next unless ref $content eq 'ARRAY';
    for my $c (@$content) {
      next unless ref $c eq 'HASH'; my $type = json_text($c->{type}) // '';
      if ($type eq 'tool_use') {
        my ($name, $id, $in) = (json_text($c->{name}) // '', json_text($c->{id}) // '', $c->{input}); next unless ref $in eq 'HASH';
        if ($name eq 'Write') { my $f = json_text($in->{file_path}); $call{$id} = $f if defined $f }
        elsif ($name eq 'Bash') {
          my $cmd = json_text($in->{command}); next unless defined $cmd && index($cmd, '>') >= 0; $cmd =~ s/\r\n/\n/g;
          my ($other, @full) = targets($cmd); print {$out} "arrow\t", coded($_), "\n" for @full;
          print {$out} defined $other ? $other ? "other\t" . coded($id) . "\t$other\n" : '' : "unread\t" . coded($id) . "\t1\n";
        }
      } elsif ($type eq 'tool_result') {
        my $f = delete $call{json_text($c->{tool_use_id}) // ''}; my $x = $r->{toolUseResult};
        print {$out} "made\t", coded($f), "\n" if defined $f && ref $x eq 'HASH' && (json_text($x->{type}) // '') eq 'create';
      }
    }
  }
  print {$out} "file\t", coded($path), "\n" if $h->error;
  print {$out} "damaged\t", coded($path), "\t$bad\n" if $bad;
  return 1;
}
# records <files>: reads them side by side, every reader into a file of its own.
sub collect {
  my @files = sort { $b->[1] <=> $a->[1] || $a->[0] cmp $b->[0] } @_; my $deadline = time + $read_limit;
  my $n = @files < $readers ? scalar @files : $readers; return ({}, {}, 0, 0) unless $n;
  my (@share, @load); for my $f (@files) { my ($i) = sort { ($load[$a] // 0) <=> ($load[$b] // 0) || $a <=> $b } 0 .. $n - 1; push @{$share[$i]}, $f->[0]; $load[$i] += $f->[1] + 1 }
  my @t = gmtime $since; my $from = sprintf '%04d-%02d-%02dT%02d:%02d:%02d', $t[5] + 1900, $t[4] + 1, @t[3, 2, 1, 0];
  my %pid;
  for my $i (0 .. $n - 1) {
    my $pid = fork; die "cannot start a reader: $!\n" unless defined $pid;
    if (!$pid) {
      on_signal('DEFAULT');
      my $ok = eval {
        local $SIG{__WARN__} = sub { }; open(my $out, '>:raw', "$file.part$i") or die; my $left = @{$share[$i]};
        for my $f (@{$share[$i]}) { last if time >= $deadline || !read_records($f, $from, $deadline, $out); $left-- }
        print {$out} "end\t$left\n"; close $out or die; 1 };
      POSIX::_exit($ok ? 0 : 1);
    }
    $pid{$pid} = $i;
  }
  while (%pid) {
    for my $p (keys %pid) { delete $pid{$p} if waitpid($p, POSIX::WNOHANG()) }
    last if time > $deadline + 5; alive(); select undef, undef, undef, 0.05 if %pid;
  }
  for my $p (keys %pid) { kill 'KILL', $p; waitpid $p, 0 }
  my (%made, %arrow, %other, %unread, %damaged, $left); $left = 0;
  for my $i (0 .. $n - 1) {
    my $end; my $t = slurp("$file.part$i") // ''; $t =~ s/[^\n]+\z//; # a reader that was stopped leaves half a line
    for (split /\n/, $t) {
      my ($kind, $v, $x) = split /\t/, $_; $v = decoded($v // '');
      if ($kind eq 'made') { $made{$v} = 1 } elsif ($kind eq 'arrow') { $arrow{$v} = 1 } elsif ($kind eq 'other') { $other{$v} = $x } elsif ($kind eq 'unread') { $unread{$v} = 1 }
      elsif ($kind eq 'file') { gap('file', shown(real($v))) } elsif ($kind eq 'damaged') { gap('damaged', shown(real($v)), $x) } elsif ($kind eq 'end') { $end = 1; $left += $v }
    }
    $left += @{$share[$i]} unless $end; unlink "$file.part$i";
  }
  gap('limit', "the records were not read to the end within $read_limit seconds or a reader failed: about $left of " . @files . ' files are missing') if $left;
  my $others = 0; $others += $_ for values %other;
  return (\%made, \%arrow, $others, scalar keys %unread);
}

# --- git, with a time limit that needs no other program -------------------------------------
# git_until <deadline> <folder> <arguments>: the output, or undef; $why says why.
# git leaves out a folder that it cannot open and still ends well: $closed counts them.
my ($why, $closed) = ('', 0);
sub git_until {
  my ($deadline, $dir, @args) = @_; alive(); $why = "it took more than $project_limit seconds"; return if time >= $deadline;
  my @cmd = ('git', '-C', $dir, '-c', 'core.fsmonitor=false', '-c', 'core.untrackedCache=false', '-c', 'core.quotepath=off', @args);
  my $pid = open(my $h, '-|'); if (!defined $pid) { $why = 'git cannot be started'; return }
  if (!$pid) { setpgrp(0, 0); on_signal('DEFAULT'); @ENV{qw(LC_ALL LANGUAGE)} = ('C', 'C'); open STDERR, '>', "$file.giterr"; open STDIN, '<', '/dev/null'; { no warnings; exec { $cmd[0] } @cmd } POSIX::_exit(127) }
  my ($o, $done) = ('', 0);
  while (time < $deadline) {
    my $bits = ''; vec($bits, fileno $h, 1) = 1; next unless select($bits, undef, undef, 0.5) > 0;
    my $n = sysread $h, $o, 1048576, length $o; if (!$n) { $done = 1; last }
  }
  my $rc;
  while ($done) { if (waitpid($pid, POSIX::WNOHANG())) { $rc = $?; last } last if time >= $deadline; select undef, undef, undef, 0.01 }
  if (!defined $rc) { kill 'KILL', -$pid; kill 'KILL', $pid; waitpid $pid, 0; { local $?; close $h } return }
  { local ($?, $!); close $h } if ($rc) { $why = 'git cannot read it'; return }
  $closed = () = (slurp("$file.giterr") // '') =~ /could not open directory/g; return $o;
}

# --- repositories (LR11, LR12) ----------------------------------------------------------------
my (%top_of, %deadline, %failed, %project, %root_name, %status);
sub top_of { # the key of the repository or worktree that holds this real folder, else ''
  my $d = shift; my @way; my $k;
  while (1) {
    my $x = $fold ? lc $d : $d; if (defined $top_of{$x}) { $k = $top_of{$x}; last } push @way, $x;
    if ($d ne '' && there("$d/.git")) { $k = $x; $root_name{$k} = $d; last }
    $d =~ s{/[^/]*$}{} or do { $k = ''; last };
  }
  $top_of{$_} = $k for @way; return $k;
}
sub fail { my ($top, $name) = @_; gap('project', shown($name) . ": $why") unless $failed{$top}++ }
sub scan_project { # the files of a worktree that git neither tracks nor ignores, changed in the period
  my ($top, $deadline, $name, $add) = @_;
  my $o = git_until($deadline, $root_name{$top}, 'ls-files', '-z', '--others', '--exclude-standard');
  return fail($top, $name) unless defined $o;
  gap('project', shown($name) . ": git cannot open $closed of its folders") if $closed;
  my $n = 0;
  for my $rel (split /\0/, $o) {
    if (!(++$n % 200) && time >= $deadline) { $why = "it took more than $project_limit seconds"; return fail($top, $name) }
    next if $rel =~ m{/$} || $rel =~ m{(?:^|/)\.ai/}; my $p = "$root_name{$top}/$rel"; next if inside($fold ? lc $p : $p, @profiles); my @s = lstat $p; next unless @s && (-f _ || -l _) && $s[9] >= $since;
    $add->('work', $p, $top, \@s);
  }
}
sub scan_projects {
  my $add = shift; my ($gone, %repo) = (0); my $own = real("$self_dir/../../../..");
  my %entry; for (grep { /\S/ } split(/\n/, slurp("$inbox/projects.txt") // '')) { s/^\s+|\s+$//g; my $p = posix($_); $entry{key($p)} //= $p }
  for my $k (sort keys %entry) {
    my $top = -d $entry{$k} ? top_of(real($entry{$k})) : ''; if ($top eq '') { $gone++; next }
    $repo{$top} = 1;
  }
  my $mine = top_of($own); $repo{$mine} = 1 if $mine ne ''; my %seen;
  for my $top (sort keys %repo) {
    my $id = by_hand($root_name{$top}) || $top; next if $seen{$id}++;
    my $deadline = time + $project_limit; my $name = $root_name{$top}; $project{$top} = 1; $deadline{$top} = $deadline;
    my $o = git_until($deadline, $name, 'worktree', 'list', '--porcelain'); if (!defined $o) { fail($top, $name); next }
    my %tree = map { $_ => 1 } $top, grep { $repo{$_} && (by_hand($root_name{$_}) || $_) eq $id } keys %repo;
    for ($o =~ /^worktree (.*?)\r?$/mg) { my $r = real(posix($_)); next unless -d $r && there("$r/.git"); $tree{top_of($r)} = 1 }
    for my $t (sort keys %tree) { $project{$t} = 1; scan_project($t, $deadline, $root_name{$t}, $add) }
  }
  return $gone;
}
# ask_git <repository> <real paths>: per path "work" (not tracked, not ignored), "ignored" or "tracked"
sub ask_git {
  my ($top, @paths) = @_; my %is; my $dir = $root_name{$top}; return if $failed{$top}; my $deadline = time + $project_limit;
  my %rel = map { substr($_, length($dir) + 1) => $_ } @paths; my @rel = sort keys %rel;
  while (my @some = splice @rel, 0, 100) {
    my %k = map { ($fold ? lc : $_) => $rel{$_} } @some; $is{$rel{$_}} = 'tracked' for @some;
    for (['ignored', '--ignored'], ['work']) {
      my ($kind, @flag) = @$_; my $o = git_until($deadline, $dir, '--literal-pathspecs', 'ls-files', '-z', '--others', @flag, '--exclude-standard', '--', @some);
      if (!defined $o) { fail($top, $dir); return }
      for (split /\0/, $o) { my $p = $k{$fold ? lc : $_}; $is{$p} = $kind if defined $p }
    }
  }
  return \%is;
}

# --- the report -----------------------------------------------------------------------------------
my @LISTS = ( [made => 'Made by an agent'], [written => 'Written by an agent, may have been there before'],
  [work => 'Not committed yet, may be work in progress'], [scratch => 'Scratch folders left over (active for more than 7 days)'] );
sub scratch_left {
  my ($add, @roots) = @_;
  for my $root (@roots) {
    my $f = "$root/ledger.jsonl"; next unless there($f); my $t = slurp($f); if (!defined $t) { gap('ledger', shown($f)); next }
    for (split /\n/, $t) {
      next unless /\S/; my $r = json($_); if (ref $r ne 'HASH') { gap('ledger', shown($f) . ': a damaged line'); next }
      my ($id, $state, $made) = (json_text($r->{id}) // '', json_text($r->{state}) // '', $r->{created} // ''); next unless $state eq 'active' && $made =~ /^\d+$/ && $made < $started - 7 * $day;
      next if $id !~ /^[\w.-]+$/ || !-d "$root/active/$id"; my $p = json_text($r->{project}) // ''; $p = $p eq '' ? '' : top_of(real(posix($p)));
      $add->('scratch', "$root/active/$id", $p, [(0) x 9, $made]);
    }
  }
}
sub build {
  my $last = header(); my $week = $started - 7 * $day; $since = $last ? $last->{next} : $week;
  $since = $week if $since > $week; $since = $started - 30 * $day if $since < $started - 30 * $day;
  my (%item, %have, %total); # list => project => [name, text]
  my $add = sub {
    my ($list, $path, $top, $s) = @_; my $k = $fold ? lc $path : $path; return if $have{$k}++;
    push @{$item{$list}{$top}}, [$path, $list eq 'scratch' ? local_day($s->[9]) : size_of($s->[7]) . ', ' . local_day($s->[9])]; $total{$list}++;
  };
  my %root; my @roots = grep { !$root{$fold ? lc : $_}++ } map { real(posix($_)) } grep { /\S/ } split(/\n/, slurp("$inbox/scratch-roots.txt") // ''), $ENV{LODESTAR_SCRATCH_ROOT} // '';
  my @root_keys = keys %root;
  my ($made, $arrow, $other, $unread) = collect(record_files());
  print "records read, $started\n";
  my $gone = scan_projects($add);
  my (%named, %by_top); # each file once; Write says more than ">"
  for ([made => $made], [written => $arrow]) {
    my ($list, $paths) = @$_;
    for my $raw (sort keys %$paths) {
      my $p = posix($raw); next if $p !~ m{^/} || !-f $p; $p = real($p); my $k = $fold ? lc $p : $p;
      next if $named{$k} || inside($k, @root_keys, @profiles) || !-f $p; $named{$k} = $list;
      my ($dir) = $p =~ m{^(.*)/}; my $top = top_of($dir); next if $project{$top} && substr($p, length $root_name{$top}) =~ m{/\.ai/};
      push @{$by_top{$top}}, $p;
    }
  }
  for my $top (sort keys %by_top) {
    my $is = $top eq '' ? {} : ask_git($top, @{$by_top{$top}}) // next;
    for my $p (@{$by_top{$top}}) {
      my $git = $is->{$p} // ''; next if $git eq 'tracked'; my @s = stat $p or next;
      $add->($git eq 'work' ? 'work' : $named{$fold ? lc $p : $p}, $p, $top, \@s);
    }
  }
  scratch_left($add, @roots);

  # LR17: the start of the report is what a session sees, and says what is missing.
  my $records_ok = !grep { $gap{$_} } qw(limit profile file damaged); my $gaps = grep { $gap{$_} } @KIND_ORDER; my $items = 0; $items += $_ for values %total;
  my $id = "$started-$$"; my $next = $records_ok ? $started : $last ? $last->{next} : $since;
  my @head = ('Lodestar scratch report of ' . local_day($started) . ', files since ' . local_day($since) . '. It is a list; nothing was deleted.');
  my @totals = map { '  ' . lcfirst($_->[1]) . ': ' . ($total{$_->[0]} // 0) } @LISTS;
  push @totals, "  targets of > that are relative or hold a variable (not listed): $other" if $other;
  push @totals, "  commands whose > could not be read (not listed): $unread" if $unread;
  push @totals, "  folders of projects.txt that are gone or not git: $gone" if $gone;
  my (@detail, %used); my $room = 40;
  for (@LISTS) {
    my ($list, $title) = @$_; my $by = $item{$list} or next; push @detail, '', "$title:";
    for my $top (sort { ($a eq '') <=> ($b eq '') || $a cmp $b } keys %$by) {
      my @i = sort { $a->[0] cmp $b->[0] } @{$by->{$top}}; push @detail, '  ' . ($top eq '' ? 'no project' : shown($root_name{$top})) . ':';
      my $left = $room - ($used{$top} // 0); my @show = @i > $left ? @i[0 .. $left - 1] : @i; $used{$top} += @show;
      push @detail, map { '    ' . shown($_->[0]) . "  ($_->[1])" } @show; push @detail, '    and ' . (@i - @show) . ' more' if @i > @show;
    }
  }
  my @named; for my $kind (@KIND_ORDER) { push @named, map { "  $KINDS{$kind}: $_->[0]" . ($_->[1] > 1 ? " ($_->[1])" : '') } sort { $a->[0] cmp $b->[0] } @{$gap{$kind} // []} }
  my $none = $items ? () : $gaps ? 'No item in the part that could be read.' : 'Nothing found.';
  my $text = join "\n", @head, "id: $id, started: $started, next period from: $next, written at " . POSIX::strftime('%H:%M', localtime), (@named ? ('Not everything could be read:', @named) : ()), 'Totals:', @totals, $none // (), @detail, '';

  my $where = shown(real("$inbox")) . '/scratch-report.txt'; unlink "$file.show";
  if ($items || $gaps) {
    my @kinds = map { "  $KINDS{$_}: " . gap_count($_) } grep { $gap{$_} } @KIND_ORDER;
    my @say = (@head, @totals, (@kinds ? ('Not everything could be read:', @kinds) : ()));
    my @end = ("Whole file: $where", 'Tell the owner. Delete nothing without their word. Put no path or project name of it', 'in a commit, a PR or a tracked file.');
    my $free = 28 - @say - @end; my @lines = grep { $_ ne '' && !/^    and \d+ more$/ } @detail; my @some = splice @lines, 0, $free;
    pop @some while @some && $some[-1] !~ /^    /; my $shown = grep { /^    / } @some;
    put_file("$file.show", join "\n", $id, @say, @some, ($items > $shown ? '  and ' . ($items - $shown) . ' more' : ()), @end, '');
  }
  put_file("$file.txt", $text);
  return $id;
}
sub make_report { # make_report [if-due]: with it, silent, and only when a report is due
  my $if_due = ($_[0] // '') eq 'if-due'; require Fcntl;
  die "HOME is not set\n" if $home eq ''; mkdir $inbox unless -d $inbox;
  if (!take_lock()) { return if $if_due; die "another report is being made ($file.lock)\n" }
  on_signal(sub { die "stopped\n" });
  my $ok = eval {
    if ($if_due && !due()) { drop_lock(); return 1 }
    unlink glob_parts(); open(my $log, '>', "$file.log") or die "cannot write $file.log: $!\n"; print {$log} "started $started\n"; close $log;
    open(my $out, '>&', \*STDOUT); open STDOUT, '>>', "$file.log"; { my $old = select STDOUT; $| = 1; select $old }
    my $id = eval { build() }; my $err = $@; if (!defined $id) { print "failed: $err" }
    else { print "good report $id\n" }
    close STDOUT; open STDOUT, '>&', $out; die $err unless defined $id;
    print shown(real($inbox)) . "/scratch-report.txt\n" unless $if_due; 1 };
  my $err = $@; unlink glob_parts(); drop_lock(); die $err unless $ok;
}
sub glob_parts { opendir(my $d, $inbox) or return (); map { "$inbox/$_" } grep { /^scratch-report\.(?:part\d+|giterr|(?:txt|show)\.new)$/ } readdir $d }

# --- the start of a session (LR16, LR17) --------------------------------------------------------------
sub last_try_failed { my $t = slurp("$file.log") // ''; $t =~ /\S/ && $t !~ /^good report \S+\s*\z/m }
sub due { my $h = header() or return 1; $h->{started} <= time - 7 * $day || last_try_failed() }
sub session_start { # exit 3: a report is due, scratch-report.sh starts it in the background
  return if $home eq ''; my $h = header();
  if ($h && -e "$file.show" && (slurp("$file.show") // '') =~ /\A\Q$h->{id}\E\n/ && rename "$file.show", "$file.shown.$$") { # only one session gets it
    my $t = slurp("$file.shown.$$") // ''; unlink "$file.shown.$$"; $t =~ s/\A[^\n]*\n//; print $t;
  }
  my $lock = lock_state(); return if $lock eq 'at work' || !($lock eq 'left over' || due());
  print 'Lodestar: the last try of the scratch report did not finish; a new one starts now. Its log: ' . shown(real($inbox)) . "/scratch-report.log\n" if $lock eq 'left over' || last_try_failed();
  $| = 1; print ''; exit 3;
}
1;
