# The helper commands of env-guard.sh for environment files (EG7 to EG9 in
# plans/completed/env-guard.md). Loaded by env-guard.pl, whose path and git subs it uses.
#   names <file>                     which variables it has, each "set" or "empty"
#   add <file> <NAME>                an empty variable at the end, for the owner to fill in
#   copy --from|--to <worktree>      environment files between two worktrees of a repository
# Nothing here prints a value, a part or the length of one, or an argument that
# was refused: it could be a value.
use strict;
use warnings;
use Fcntl ();
our ($cwd, $git_failed);

my $name_re = qr/[A-Za-z_][A-Za-z0-9_]*/;
my $assign = qr/^[ \t]*(?:export[ \t]+)?($name_re)[ \t]*=(.*)$/s;

sub refuse { die "$_[0]\n" }
sub raw { my $f = shift; open(my $h, '<:raw', $f) or refuse('the file cannot be read'); local $/; my $t = <$h>; close $h; $t // '' }
# env_file <path as given>: the real path of an environment file that is there
sub env_file {
  my $p = full(shift); my $r = real($p);
  refuse('this command takes only environment files (.env, .env.<name>, <name>.env, .envrc, .dev.vars)') unless kind($p) eq 'env' && kind($r) eq 'env';
  refuse('there is no such file') unless -e $r;
  refuse('this is no plain file') unless -f $r;
  return $r;
}
# ignored <folder> <path in it>: git ignores the file and does not track it
sub ignored { my ($dir, $n) = @_; my (undef, $rc) = git($dir =~ /:$/ ? "$dir/" : $dir, 'check-ignore', '-q', '--', "./$n"); $rc == 0 }
sub plural { my ($n, $what) = @_; "$n $what" . ($n == 1 ? '' : 's') }

# --- names (EG7) -------------------------------------------------------------------
# open_quote <text>: a quote that nothing closes, or a \ at the very end. Quotes may
# span lines; a comment holds none.
sub open_quote {
  for (my $t = shift) {
    while (1) {
      next if /\G^[ \t]*#[^\n]*/gcm || /\G[ \t]+#[^\n]*/gc;
      next if /\G[^'"`\\\s]+/gc || /\G\s/gc || /\G\\./gcs;
      next if /\G"(?:[^"\\]++|\\.)*+"/gcs || /\G'[^']*'/gc || /\G`[^`]*`/gc;
      return !/\G\z/gc;
    }
  }
}
# key_line <line> <value of the line before>: the end of a key that was written over
# two lines looks like an assignment without a value
sub key_line {
  my ($l, $before) = @_; $l =~ s/^\s+|\s+$//g;
  return 1 if $l =~ /^[A-Za-z0-9]+==?$/ && $l =~ /[a-z]/ || $l =~ /^(?:export\s+)?$name_re\s*==$/;
  return 1 if $l =~ /^\w+=$/ && $l =~ /[a-z]/ && $l =~ /[A-Z]/ && $l =~ /[0-9]/; # base64url has _ too
  # base64 breaks its lines at 64 or 76 signs; what is left may hold no small letter
  return $l =~ /^[A-Z0-9]+=$/ && length($l) % 4 == 0 && $before =~ m{^(?:[A-Za-z0-9+/]{64}|[A-Za-z0-9+/]{76})$} && $before =~ /[^0-9A-Fa-f]/;
}
$main::file_helper{names} = sub {
  refuse('usage: env-guard.sh names <file>') unless @_ == 1;
  my $t = raw(env_file($_[0])); $t =~ s/^\xef\xbb\xbf//;
  my @line = split /\n/, $t; my ($old, $rest, $before) = (0, 0, ''); my @out;
  while (@line) {
    my $l = shift @line; $l =~ s/\r$//; my $was = $before; $before = '';
    next if $l =~ /^\s*$/;
    if ($l =~ /^\s*#/) { $old++ if $l =~ /^[\s#]*(?:export\s+)?$name_re\s*=/; next }
    if ($l !~ $assign || key_line($l, $was)) { $rest = 1 + @line; last }
    my ($n, $v) = ($1, $2); push @out, "$n: " . ($v =~ /^\s*(?:""|'')?(?:\s+#.*|\s*)$/ ? 'empty' : 'set');
    if (open_quote("x$v") || $v =~ /-----BEGIN/ && $v !~ /-----END/) { $rest = @line; last }
    ($before = $v) =~ s/^\s+|\s+$//g;
  }
  print map { "$_\n" } @out;
  print "(no variables)\n" unless @out || $old || $rest;
  print '(' . plural($old, 'commented-out assignment') . ")\n" if $old;
  print '(' . plural($rest, 'more line') . " not shown: from there on the file may hold a key over several lines)\n" if $rest;
};

# --- add (EG8) ------------------------------------------------------------------------
$main::file_helper{add} = sub {
  refuse('usage: env-guard.sh add <file> <NAME>') unless @_ == 2;
  my ($file, $name) = @_;
  refuse('the name is not valid: letters, digits and _ only, no digit first, and no value. Nothing was changed') unless $name =~ /\A$name_re\z/;
  my $f = env_file($file); my ($dir, $n) = $f =~ m{^(.*)/([^/]+)$};
  refuse('git does not ignore this file (or it is in no repository), so a key in it could be committed. Nothing was changed') unless ignored($dir, $n);
  my $t = raw($f);
  refuse('the file is in UTF-16 or holds zero bytes. Nothing was changed') if $t =~ /^(?:\xff\xfe|\xfe\xff)/ || $t =~ /\0/;
  (my $text = $t) =~ s/^\xef\xbb\xbf//;
  if ($text =~ /^[ \t]*(?:export[ \t]+)?\Q$name\E[ \t]*=/m) { print "$name is there already. Nothing was changed.\n"; return }
  refuse('a quote in the file is not closed, so a new line would become part of that value. Nothing was changed') if open_quote($text);
  my $eol = $t =~ /(\r?)\n[^\n]*\z/ && $1 ? "\r\n" : "\n"; # as the last line break
  my $new = ($t eq '' || $t =~ /\n\z/ ? '' : $eol) . "$name=$eol";
  open(my $h, '>>:raw', $f) or refuse('the file cannot be written. Nothing was changed');
  my $done = syswrite $h, $new; close $h;
  refuse('the file could not be written completely') unless defined $done && $done == length $new;
  print "$name was added without a value. The owner fills it in.\n";
};

# --- copy (EG9) --------------------------------------------------------------------------
# tree_of <folder>: (its worktree, the repository)
sub tree_of {
  my $d = real(shift); return unless -d $d; my $id = project($d); return if $git_failed || $id !~ /^git /;
  while (!there("$d/.git")) { return unless $d =~ s{/[^/]*$}{} } return ($d, $id);
}
sub env_files_in { # paths below <worktree>, without those of a repository or worktree inside it
  my $top = shift; my @want = map { ('-o', '-iname', $_) } qw(.env .env.* *.env .envrc .dev.vars .dev.vars.*); shift @want;
  my ($o, $rc) = capture('find', "$top/", '(', '-name', 'node_modules', '-o', '-name', '.git', '-o', '-name', '.venv', ')', '-prune', '-o', '(', '-type', 'f', '-o', '-type', 'l', ')', '(', @want, ')', '-print0');
  refuse('the files cannot be listed') if $rc && $o eq ''; my (@out, %own);
  for my $f (split /\0/, $o) {
    my $rel = substr $f, length($top) + 1; $rel =~ s{^/+}{}; next unless kind("$top/$rel") eq 'env';
    my ($d, $inside) = ($rel, 0);
    while ($d =~ s{/[^/]*$}{}) { $own{$d} //= there("$top/$d/.git") ? 1 : 0; $inside ||= $own{$d} }
    push @out, $rel unless $inside;
  }
  return sort @out;
}
# copy_one <source> <target worktree> <path in it>: why it was left out, or ''
sub copy_one {
  my ($from, $top, $rel) = @_; my $to = "$top/$rel"; my ($dir) = $to =~ m{^(.*)/};
  return 'it is there already' if there($to);
  return 'it is a link' if -l $from;
  return 'git does not ignore it there' unless ignored($top, $rel) && in_or_is(key($dir), key($top));
  my $data = eval { raw($from) }; return 'it cannot be read' unless defined $data;
  my $up = $top; for (split m{/}, substr $dir, length $top) { next if $_ eq ''; $up .= "/$_"; mkdir $up unless -d $up }
  my $mode = (stat $from)[2] & 0777;
  sysopen(my $h, $to, Fcntl::O_WRONLY() | Fcntl::O_CREAT() | Fcntl::O_EXCL(), $mode) or return 'it cannot be written';
  binmode $h; my $ok = print {$h} $data; $ok = close($h) && $ok;
  return '' if $ok; unlink $to; return 'it cannot be written'; # the half file that was made here
}
$main::file_helper{copy} = sub {
  my ($way, $other) = @_; my $usage = 'usage: env-guard.sh copy --from <worktree>, or --to <worktree>';
  refuse($usage) unless @_ == 2 && $way =~ /^--(?:from|to)$/ && $other ne '';
  my ($here, $repo) = tree_of($cwd); refuse('the current folder is in no git repository, or git fails') unless $here;
  my ($there, $repo2) = tree_of(full($other)); refuse('the other folder is no worktree of this repository') unless $there && $repo eq $repo2;
  refuse('both are the same worktree') if key($here) eq key($there);
  my ($from, $to) = $way eq '--from' ? ($there, $here) : ($here, $there); my ($failed, $n) = (0, 0);
  for my $rel (env_files_in($from)) {
    my $why = copy_one("$from/$rel", $to, $rel); $n++; $failed = 1 if $why =~ /cannot/;
    print $why eq '' ? 'copied: ' : 'left out: ', shown($rel), $why eq '' ? '' : " ($why)", "\n";
  }
  print "(no environment files there)\n" unless $n;
  refuse('not every file was copied') if $failed;
};
1;
