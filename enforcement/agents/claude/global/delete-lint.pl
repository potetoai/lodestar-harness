# The lint of delete-guard.pl, loaded by it: advice on wide deletes written
# inside scripts. It reads files only. "LR" numbers are the criteria in
# plans/completed/scratch-cleanup.md, section 5.
use strict;
use warnings;

# --- the shell reader, with a line for every command ----------------------------
{
  package LintReader;
  our @ISA = ('Reader');
  sub lines { ($_[0] =~ tr/\n//) }
  sub line_at { my ($o, $p) = @_; ($o->{line0} // 1) + lines(substr $o->{s}, 0, $p) }
  sub child { my ($o, $text, $line) = @_; my $r = LintReader->new($text); $r->{depth} = $o->{depth} + 1; $r->{line0} = $line < 1 ? 1 : $line; $r }
  sub nested {
    my ($o, $text) = @_; my $r = $o->child($text, $o->line_at($o->{p}) - lines($text));
    $r->run; push @{$o->{out}}, @{$r->{out}};
  }
  sub scan {
    my ($o, $text) = @_; my $heredoc = ((caller 1)[3] // '') =~ /::newline$/ ? 1 : 0; my $w = { v => '', m => '' };
    my $r = $o->child($text, $o->line_at($o->{p}) - lines($text) - $heredoc);
    while ($r->{p} < length $text) {
      my $c = $r->at;
      if ($c eq '\\') { $r->{p} += 2 } elsif ($c eq '$' && $r->at(2) eq '$(' || $c eq '`') { $r->dollar($w) } else { $r->{p}++ }
    }
    push @{$o->{out}}, @{$r->{out}};
  }
  # {in} holds one entry per open if, loop, case, { and (: 1 when what is inside may not run
  sub maybe { my $o = shift; ($o->{last} // '') =~ /^(?:&&|\|\|)$/ ? 1 : 0 }
  sub start { my $o = shift; my $new = !$o->{cmd}; $o->SUPER::start; $o->{cmd}{maybe} = $o->maybe || grep({ $_ } @{$o->{in} // []}) ? 1 : 0 if $new }
  sub inner { my ($o, $close) = @_; my @was = @$o{'last', 'after'}; push @{$o->{in}}, 1; $o->{last} = ''; $o->SUPER::inner($close); pop @{$o->{in}}; @$o{'last', 'after'} = @was }
  sub case { my $o = shift; push @{$o->{in}}, 1; $o->SUPER::case; pop @{$o->{in}} } # it reads its own esac
  sub word {
    my $o = shift; my $first = $o->{cmd} && !@{$o->{cmd}{words}}; my $w = $o->SUPER::word(@_); $w->{src} = substr $o->{s}, $w->{from}, $o->{p} - $w->{from};
    if ($first && $w->{src} =~ /^(?:(if|while|until|for|select)|(\{)|fi|done|\})$/) { if (defined $1) { push @{$o->{in}}, 1 } elsif (defined $2) { push @{$o->{in}}, $o->maybe; $o->{last} = '' } else { pop @{$o->{in}} } }
    return $w;
  }
  sub finish {
    my ($o, $op) = @_; my $n = @{$o->{out}}; $o->SUPER::finish($op);
    # a line break right after && goes on with it; after "&& (cmd)" or "&& ((n++))" it ends the list
    my $goes_on = $op eq "\n" && @{$o->{out}} == $n && substr($o->{s}, $o->{after} // 0, $o->{p} - ($o->{after} // 0)) =~ /^(?:\s|\\\n|#[^\n]*)*+$/;
    $o->{last} = $op unless $goes_on; $o->{after} = $o->{p} + ($goes_on ? 0 : length $op); return if @{$o->{out}} == $n;
    my $c = $o->{out}[-1]; $c->{line} = $o->line_at($c->{from}); $c->{end} = $c->{line} + lines($c->{raw});
    $_->{line} = $o->line_at($_->{from}) for @{$c->{words}};
  }
}

# --- places ------------------------------------------------------------------------
my $FIX_VAR = 'Write "${NAME:?}" so an empty name stops the script, or a literal path.';
my $FIX_PLACE = 'Name the folder to delete, below a folder of its own.';
my $FIX_OUT = 'Join a literal folder name to it, or check it first and say so: delete-ok: <reason>.';
# risky <literal path>: why it is a dangerous place, else ''. The path is judged as
# written, and again with its "." and ".." followed: dist/../* is the current folder.
sub risky {
  my $p = shift; my $why = risky_as_written($p); return $why if $why ne '' || $p !~ m{(?:^|[/\\])\.\.?(?:[/\\]|$)};
  $p =~ s{\\}{/}g; my ($root, $rest) = $p =~ m{^(/|[A-Za-z]:/|~[^/]*/)(.*)$}s ? ($1, $2) : ('', $p); my @way;
  for (split m{/+}, $rest) { next if $_ eq '' || $_ eq '.'; if ($_ eq '..' && @way && $way[-1] ne '..') { pop @way } else { push @way, $_ } }
  $p = $root . join '/', @way; return risky_as_written($p eq '' ? '.' : $p);
}
sub risky_as_written {
  my $p = shift; $p =~ s{\\}{/}g; $p =~ s{/+}{/}g; $p =~ s{(?<=.)/$}{}; my $was = $p;
  1 while $p =~ s{(^|/)\./}{$1} && $p ne '';
  my $wild = $p =~ s{(^|/)(?:\*|\.\*|\{[^/]*\*[^/]*\})$}{$1} ? 1 : 0; $p =~ s{(?<=.)/$}{} unless $p =~ m{^[A-Za-z]:/$};
  my $all = $wild ? 'everything in ' : '';
  return $wild ? 'it takes everything in the current folder' : $was eq '' ? '' : 'it is the current folder' if $p eq '';
  return "it is ${all}the root folder" if $p eq '/';
  return "it is ${all}the current folder" if $p eq '.';
  return "it is ${all}a drive" if $p =~ m{^(?:[A-Za-z]:/?|/[A-Za-z]|/mnt/[A-Za-z])$};
  return "it is ${all}a home folder" if $p =~ m{^(?:~[\w.-]*|/root|(?:/mnt)?(?:/[A-Za-z]|[A-Za-z]:)?/(?:home|Users)(?:/[^/*?]+)?)$}i;
  my $depth = 0; my $full = $p =~ m{^(?:/|~|[A-Za-z]:)};
  for (grep { $_ ne '' } split m{/}, $p) { if ($_ eq '..') { return 'it climbs out with ..' if --$depth < 0 || $full && $depth < 1 } elsif ($_ ne '.') { $depth++ } }
  return '';
}

# --- shell and Makefile ----------------------------------------------------------------
my $lint_make = 0;
sub bare { my $s = shift // ''; return ($1, 1) if $s =~ /^'([^']*)'$/; $s =~ s/\\(["\$`\\])/$1/g; $s =~ s/["']//g; ($s, 0) }
my $MKTEMP = qr/^(?:\$\(\s*(?:command\s+)?mktemp\b[^;|&]*\)|`\s*mktemp\b[^;|&]*`)$/;
# without_names <text>: what is left of it when every name in it is empty
sub without_names { my $e = shift; $e =~ s/\$\{[^{}]*\}|\$\([^()]*\)|`[^`]*`|\$\w+|\$[\@*#?!]//g; $e }
sub climbs { $_[0] =~ m{(?:^|/)\.\.(?:/|$)} }
# assigned <commands>, <names known from around them>: what each name is worth (LR2).
# 2: sure; 1.5: sure inside quotes only, a value holds a blank; 1: only when nothing follows
# it (all mktemp, or it may have no value yet, and an empty name alone deletes nothing); 0: not
my $SYSTEM = qr{^/+(?:(?:bin|boot|dev|etc|lib\w*|sbin|sys|usr|var)(?:/|$)|(?:opt|srv|tmp|mnt|media|root)/*$)};
sub assigned {
  my ($list, $known) = @_; my (%temp, %value, %worth, %always); my $see = sub { my ($n, $v, $checked) = @_; push @{$value{$n}}, [$v, $checked]; $temp{$n} = ($temp{$n} // 1) && defined $v && $v =~ $MKTEMP };
  for my $at (0 .. $#$list) {
    my $c = $list->[$at]; my @w = @{$c->{words}}; my $lead = 1;
    my $next = $at < $#$list && $list->[$at + 1]{words}[0]; my $checked = @w == 1 && $c->{op} eq '||' && $next && $next->{v} =~ /^(?:exit|return)$/;
    my $sets = @w && ($w[0]{m} =~ /^(?:local|declare|export|readonly|typeset)$/ || !grep { $_->{m} !~ /^\w+(?:\[.*\])?\+?=/ } @w); # not "X=1 command", which sets it for the command only
    for my $i (0 .. $#w) {
      my $m = $w[$i]{m} // '';
      if ($m =~ /^(?:local|declare|export|readonly|typeset)$/ && $lead) { next }
      if ($lead && $m =~ /^(\w+)(\[.*\])?(\+?)=/) {
        my ($n, $odd) = ($1, $2 || $3); (my $v = $w[$i]{src} // $w[$i]{v}) =~ s/^\w+(?:\[.*?\])?\+?=//; ($v) = bare($v);
        next unless $sets; $see->($n, $odd || $v =~ /^\(/ ? undef : $v, $checked); $always{$n} = 1 unless $c->{maybe};
      } elsif ($lead && $m =~ /^-/ && $i) { next }
      elsif ($i == 0 && $m =~ /^(?:for|select)$/) { $see->($w[1]{v}) if $w[1]; last }
      elsif ($m =~ /^(?:read|mapfile|readarray|unset|getopts|printf)$/ && $lead) { last if $m eq 'printf' && ($w[$i + 1]{v} // '') ne '-v'; $see->($_->{v}) for grep { $_->{v} =~ /^\w+$/ } @w[$i + 1 .. $#w]; last }
      elsif ($i && $w[0]{m} =~ /^(?:local|declare|export|readonly|typeset)$/) { next }
      else { $lead = 0 }
    }
  }
  my $worth = sub {
    my $n = shift; my $all = 2; my $made = grep { $_->[1] && ($_->[0] // '') =~ $MKTEMP } @{$value{$n}};
    for (@{$value{$n}}) {
      my ($v, $checked) = @$_; my $one = 0;
      if (!defined $v) { }
      elsif ($v =~ $MKTEMP) { $one = 2 if $checked }
      elsif ($v =~ /^\$\(\s*cd\s+(?:--\s+)?\$(?:$n|\{$n\})\s*&&\s*pwd(?:\s+-[LP])?\s*\)$/) { $one = 2 if $made }
      elsif ((my $e = without_names($v)) !~ /[\$`]/) {
        if ($v =~ /^\$(?:(\w+)|\{(\w+)\})(.*)$/s && !climbs($3)) { $one = $worth{$1 // $2} // $known->{$1 // $2} // 0 }
        if ($one < 1.5) { $one = $e ne '' && risky($e) eq '' && !($v =~ /^[\$`]/ && $e =~ $SYSTEM) ? 2 : 0 } $one = 1.5 if $one && $v =~ /\s/;
      }
      $all = $one if $one < $all;
    }
    $all = $all == 2 ? 1 : 0 if !$always{$n}; return $all || ($temp{$n} ? 1 : 0);
  };
  for (1 .. 20) { my $more; for my $n (sort keys %value) { my $x = $worth->($n); $more = 1 if $x != ($worth{$n} // 0); $worth{$n} = $x } last unless $more } # until no name gets better
  return \%worth;
}
# target <word> <temp names> <find with a filter>: why it is a finding, and the fix
sub target {
  my ($w, $temp, $filtered) = @_; my ($t, $plain) = bare($w->{src} // $w->{v});
  if ($plain || $t !~ /[\$`]/) {
    $t =~ s{\\(.)}{$1}g unless $t =~ /^[A-Za-z]:\\/; my $why = risky($t);
    return if $why eq '' || $filtered && $t =~ m{^\./?$}; return ($why, $FIX_PLACE);
  }
  if ($t =~ /^(\$\{(\w+)[^{}]*\}|\$(\w+)|\$\(\s*pwd\s*(?:-[LP]\s*)?\)|`\s*pwd\s*`)(.*)$/s) {
    my ($head, $n, $rest) = ($1, $2 // $3 // 'PWD', $4);
    if ($n eq 'HOME' || $n eq 'USERPROFILE' || $n eq 'PWD') { my $why = $rest =~ /[\$`]/ ? '' : risky(($n eq 'PWD' ? '.' : '~') . $rest); return ($why, $FIX_PLACE) if $why ne '' }
    if ($head =~ /^\$\{\w+:\?/) { return $rest =~ m{(?:^|/)\.\.(?:/|$)} ? ('it climbs out with ..', $FIX_PLACE) : () }
    if ($head =~ m{^\$\{\w+:-([^\$`{}]+)\}$}) {
      my $lit = $1; if ($lit =~ m{^(?:/|~|[A-Za-z]:)}) { my $why = risky($lit); $why = risky($lit . ($rest =~ /[\$`]/ ? '' : $rest)) if $why eq ''; return $why eq '' ? () : ("without a value $why", $FIX_PLACE) }
    }
    if ($head =~ /^\$(?:\w+|\{\w+\})$/ && (my $worth = $temp->{$n})) { return if $worth == 1 ? $rest eq '' : ($worth == 2 || ($w->{src} // '') =~ /^"/) && !climbs($rest) }
    return ("\$$n can be empty or another folder", $FIX_VAR =~ s/NAME/$n/r) if $n =~ /^[A-Za-z_]\w*$/ && $n !~ /^__make_/;
    return ('$(' . ($n =~ s/^__make_//r) . ') has no value in this file, so it can be empty', 'Give it a literal value in the Makefile.') if $n =~ /^__make_/;
    return ('it starts with a variable, which can be empty or another folder', $FIX_VAR);
  }
  return if $t =~ /^(?:\$\(\s*mktemp\b[^;|&]*\)|`\s*mktemp\b[^;|&]*`)$/;
  return ('it starts with a variable, which can be empty or another folder', $FIX_VAR) if $t =~ /^[\$`]/;
  my $e = without_names($t);
  my $why = $e =~ /[\$`]/ ? '' : risky($e); return $why eq '' ? () : ("with an empty name $why", $FIX_VAR);
}
sub shell_text { # shell_text <text> <first line> <temp names>
  my ($text, $line, $temp) = @_; my $r = LintReader->new($text); $r->{line0} = $line; my $list = $r->run;
  my $own = assigned($list, $temp); for (keys %{$temp // {}}) { $own->{$_} = $temp->{$_} if !exists $own->{$_} || $temp->{$_} < $own->{$_} }
  return map { shell_command($_, $own, @{$_->{words}}) } @$list;
}
sub shell_command {
  my ($c, $temp, @w) = @_; my $from = @w ? $w[0]{line} // $c->{line} : $c->{line};
  $_->{line} //= $c->{line} for @w; @w = unwrap(@w); return unless @w;
  my $n = name_of($w[0]); my @a = @w[1 .. $#w];
  my $found = sub { my ($w, $why, $fix) = @_; { line => $w->{line}, from => $from, to => $c->{end}, why => $why, fix => $fix } };
  my $inner = sub { my $w = shift or return (); my ($t, $plain) = ($w->{src} // $w->{v}, 0); if ($t =~ /^'(.*)'$/s) { $t = $1 } elsif ($t =~ s/^\$?"(.*)"$/$1/s) { $t =~ s/\\(["\$`\\])/$1/g }
    return map { $_->{from} = $from if $_->{from} > $from; $_ } eval { shell_text($t, $w->{line}, $temp) } };
  if ($n eq 'rm') {
    my ($rec, $end, @t); for my $w (@a) { if (!$end && !$w->{dyn} && $w->{v} =~ /^-./) { $end = 1 if $w->{v} eq '--'; $rec = 1 if $w->{v} =~ /^-[a-zA-Z]*[rR]/ && $w->{v} !~ /^--/ || $w->{v} =~ /^--rec/; next } push @t, $w }
    return map { my $w = $_; my @f = $rec || $w->{glob} ? target($w, $temp) : (); @f ? $found->($w, @f) : () } @t;
  }
  if ($n eq 'trap') { shift @a if @a && $a[0]{v} eq '--'; return $inner->($a[0]) }
  if ($n eq 'eval') { return @a == 1 ? $inner->($a[0]) : map({ $_->{from} = $from; $_ } eval { shell_text(join(' ', map { $_->{src} // $_->{v} } @a), $from, $temp) }) }
  if ($n =~ /^(?:bash|sh|zsh|dash|ksh)$/) { my ($is_c, undef, @s) = shell_args(@a); return () unless $is_c && $s[0]; $temp = {} if ($s[0]{src} // '') =~ /^'/; return $inner->($s[0]) }
  if ($n eq 'find') { my ($roots, $filter, $deletes, @more) = find_parts($c, $temp, @a); return @more if !$deletes; return (@more, map { my $w = $_; my @f = target($w, $temp, $filter); @f ? $found->($w, @f) : () } @$roots) }
  if ($n eq 'xargs') {
    my @r = after_flags('InLPsdEa', @a); return unless @r; my @own = shell_command({ %$c, line => $from }, $temp, @r); # its own literal targets
    @r = unwrap(@r); return @own unless @r && name_of($r[0]) eq 'rm'; my $rec = grep { $_->{v} =~ /^-(?:[a-zA-Z]*[rR]|-rec)/ } @r;
    my $p = $c->{pipe}; return @own unless ref $p; my @p = unwrap(@{$p->{words}}); return @own unless @p; my $by = name_of($p[0]);
    if ($by eq 'find') { my ($roots, $filter) = find_parts($p, $temp, @p[1 .. $#p]); return (@own, map { my $w = $_; my @f = target($w, $temp, $filter); @f ? $found->({ line => $from }, @f) : () } @$roots) }
    return @own unless $by =~ /^(?:echo|printf|ls)$/; # the words of any other command are no names of files to delete
    return (@own, map { my $w = $_; my @f = $w->{v} =~ /^-/ && !$w->{dyn} || !$rec && !$w->{glob} ? () : target($w, $temp); @f ? $found->({ line => $from }, @f) : () } @p[1 .. $#p]);
  }
  return;
}
sub find_parts { # its folders, is there a filter on names, does it delete, findings in what it runs
  my ($c, $temp, @a) = @_; my (@roots, $filter, $deletes, @more);
  shift @a while @a && $a[0]{v} =~ /^-(?:[HLP]|O\d?)$/;
  push @roots, shift @a while @a && ($a[0]{dyn} || $a[0]{v} !~ /^(?:-.|[(!]$)/);
  @roots = ({ v => '.', m => '.', src => '.', line => $c->{line} }) unless @roots;
  for my $i (0 .. $#a) {
    my $v = $a[$i]{v}; $filter = 1 if $v =~ /^-i?(?:name|path|wholename|regex)$/; $deletes = 1 if $v eq '-delete';
    if ($v =~ /^-(?:exec|execdir|ok|okdir)$/) { my @r = unwrap(@a[$i + 1 .. $#a]); if (@r && name_of($r[0]) eq 'rm') { $deletes = 1 } elsif (@r) { push @more, shell_command($c, $temp, @r) } }
  }
  return (\@roots, $filter, $deletes, @more);
}
sub lint_make {
  my $t = shift; my (%value, @f, $err); my @l = split /\n/, $t, -1; my $i = 0;
  for my $l (@l) { if ($l =~ /^ *(?:(?:export|override) +)*([\w.-]+)\s*(?:[:?+]|::)?=\s*(.*?)\s*(?:#.*)?$/) { $value{$1} = $2 if $2 ne '' && !defined $value{$1} } }
  while ($i < @l) {
    my $at = $i; my $l = $l[$i++]; while ($l =~ /\\$/ && $i < @l) { $l .= "\n" . $l[$i++] }
    my $r; if ($l =~ /^\t(.*)/s) { $r = $1 } elsif ($l =~ /^[^\s#=][^=#]*?:(?!=)[^=#;]*;(.*)/s) { $r = $1 } else { next }
    $r =~ s/^[\@+\-\s]+//; next if $r !~ /\brm\b|\bfind\b|\bRM\b/;
    $r =~ s/\$\$/\x03/g; $r =~ s/\$[({]RM[)}]/rm -f/g;
    for (1 .. 6) { last unless $r =~ s/\$[({]([\w.-]+)[)}]/defined $value{$1} ? $value{$1} : '${__make_' . ($1 =~ tr{.-}{__}r) . '}'/ge }
    $r =~ s/\$[({]wildcard\s+([^(){}]*)[)}]/$1/g; $r =~ s/\$[({][\@<*?^+%|][DF][)}]|\$[\@<*?^+%|]/target/g; $r =~ s/\x03/\$/g;
    my @got = eval { shell_text($r, $at + 1, {}) }; if ($@) { $err //= 'a recipe that the reader cannot split, line ' . ($at + 1); next } push @f, @got;
  }
  return ($err, @f);
}

# --- python, node, PowerShell --------------------------------------------------------------
# Every step below takes time in line with the length of the text only: a hook waits for it.
my $JS_STRING = qr/"(?:[^"\\\n]++|\\.)*+"|'(?:[^'\\\n]++|\\.)*+'/s;
my $JS_REGEX = qr{/(?![*/])(?:[^\\/\n\[]++|\\[^\n]|\[(?:[^\]\\\n]++|\\[^\n])*+\])++/\w*};
sub regex_may_start { $_[0] =~ m{(?:^|[(,=:\[!&|?\{\};\n>]|\breturn)\s*\z} } # regex_may_start <the last 200 characters before a "/">
# js_template <text>: pos stands behind the opening backtick; goes behind the closing one, else false
sub js_template {
  my $t = \$_[0]; my @in = ('`');
  while (@in) {
    if ($in[-1] eq '`') {
      $$t =~ /\G(?:[^\\`\$]++|\\.|\$(?!\{))++/gcs;
      if ($$t =~ /\G`/gc) { pop @in } elsif ($$t =~ /\G\$\{/gc) { push @in, '{' } else { return 0 }
    } else {
      $$t =~ m~\G[^"'`{}/]++~gc; return 0 if $$t =~ m{\G(?=/\*)}gc && index($$t, '*/', pos($$t) + 2) < 0;
      if ($$t =~ /\G([{`])/gc) { push @in, $1 } elsif ($$t =~ /\G\}/gc) { pop @in }
      elsif ($$t =~ m{\G(?://[^\n]*|/\*.*?\*/)}gcs || $$t =~ /\G$JS_STRING/gc) { }
      elsif ($$t =~ m{\G(?=/)}gc && regex_may_start(before($$t)) && $$t =~ /\G$JS_REGEX/gc) { }
      elsif ($$t !~ /\G./gcs) { return 0 }
    }
  }
  return 1;
}
sub before { my $p = pos $_[0]; my $n = $p < 200 ? $p : 200; substr $_[0], $p - $n, $n }
# mask <kind> <text>: the same length; strings as \1, comments as blanks. Dies on an open string.
sub mask {
  my ($kind, $t) = @_; my $o = ''; pos($t) = 0; my $hide = sub { (my $x = $_[0]) =~ s/[^\n]/ /g; $x }; my $str = sub { my ($q, $x, $e) = @_; $x =~ s/[^\n]/\x01/g; $q . $x . $e };
  while (pos($t) < length $t) {
    if ($kind eq 'py') {
      if ($t =~ /\G#[^\n]*/gc) { $o .= $hide->($&) } elsif ($t =~ /\G("""|''')((?:[^\\"']++|\\.|(?!\1)["'])*+)\1/gcs) { $o .= $str->($1, $2, $1) }
      elsif ($t =~ /\G(["'])((?:[^\\\n]|\\.)*?)\1/gcs) { $o .= $str->($1, $2, $1) } elsif ($t =~ /\G["']/gc) { die "an open string\n" }
      elsif ($t =~ /\G(?:[^#"']+)/gc) { $o .= $& }
    } elsif ($kind eq 'js') {
      if ($t =~ m{\G//[^\n]*}gc || $t =~ m{\G/\*.*?\*/}gcs) { $o .= $hide->($&) }
      elsif ($t =~ /\G$JS_STRING/gc) { my $x = $&; my $q = substr $x, 0, 1; $o .= $str->($q, substr($x, 1, -1), $q) }
      elsif ($t =~ /\G`/gc) { my $p = pos $t; js_template($t) or die "an open string\n"; $o .= $str->('`', substr($t, $p, pos($t) - $p - 1), '`') }
      elsif ($t =~ m{\G(?=/)}gc && regex_may_start(substr $o, length $o > 200 ? -200 : 0) && $t =~ /\G$JS_REGEX/gc) { $o .= $str->('', $&, '') }
      elsif ($t =~ /\G["']/gc) { $o .= ' ' } # an apostrophe in JSX text
      elsif ($t =~ m{\G(?:[^/"'`]+|/)}gc) { $o .= $& }
    } else {
      if ($t =~ /\G<#.*?#>/gcs) { $o .= $hide->($&) } elsif ($o =~ /(?:^|[\s;(){}|])\z/ && $t =~ /\G#[^\n]*/gc) { $o .= $hide->($&) }
      elsif ($t =~ /\G\@(["'])[ \t]*\n.*?\n\1\@/gcs) { $o .= $str->('', $&, '') } elsif ($t =~ /\G'((?:[^']|'')*)'/gc) { $o .= $str->("'", $1, "'") }
      elsif ($t =~ /\G"((?:[^"`]|`.|"")*)"/gcs) { $o .= $str->('"', $1, '"') } elsif ($t =~ /\G["']/gc) { die "an open string\n" }
      elsif ($t =~ /\G(?:`.|[^`#<\@'"]+|.)/gcs) { $o .= $& }
    }
  }
  return $o;
}
# args <mask> <place after the opening bracket>: [start, end] of each argument
sub args {
  my ($m, $p) = @_; my ($n, $from, @r) = (0, $p); pos($m) = $p;
  while ($m =~ /([(\[{])|([)\]}])|(,)/g) {
    if (defined $1) { $n++ } elsif (defined $2) { if (!$n--) { push @r, [$from, pos($m) - 1]; return @r } } elsif (!$n) { push @r, [$from, pos($m) - 1]; $from = pos $m }
  }
  die "an open bracket\n";
}
sub rhs_end { # the end of an expression that starts here
  my ($m, $p) = @_; my $n = 0; pos($m) = $p;
  while ($m =~ /([(\[{])|([)\]}])|([;\n])/g) { if (defined $1) { $n++ } elsif (defined $2) { return pos($m) - 1 if --$n < 0 } elsif (!$n) { return pos($m) - 1 } }
  return length $m;
}
my %SOURCE = (
  py => qr/^(?:(?:os\.)?environ(?:\[[^\[\]]*\]|\.get\([^()]*\))|(?:os\.)?getenv\([^()]*\)|sys\.argv(?:\[[^\[\]]*\])?|(?:pathlib\.)?Path\.(?:home|cwd)\(\)|os\.getcwd\(\)|(?:os\.path\.)?expanduser\(\s*["'](?:~|\$HOME)["']\s*\))$/,
  js => qr/^(?:process\.env(?:\.\w+|\[[^\[\]]*\])|process\.argv(?:\[[^\[\]]*\]|\.at\([^()]*\))|(?:os\.)?homedir\(\)|process\.cwd\(\))$/ );
# outside <kind> <expression> <mask> <text>: why the target comes from outside the program (LR3)
sub outside {
  my ($kind, $e, $m, $t, $seen) = @_; $seen //= {}; # each name is followed once, else p = f(p) never ends
  for (1 .. 12) { # what only wraps it
    my $was = $e; $e =~ s/^\s+|\s+$//g; $e =~ s/^\((.*)\)$/$1/s if $e =~ /^\([^()]*\)$/;
    if ($kind eq 'py') { $e =~ s/^(?:str|(?:pathlib\.)?(?:Pure)?Path|os\.fspath|os\.path\.(?:abspath|realpath|normpath|expanduser|expandvars))\((.*)\)$/$1/s if balanced_in($e); $e =~ s/\.(?:resolve|absolute|expanduser|as_posix)\([^()]*\)$//; $e =~ s/\s+or\s+(?:""|'')$//; $e = '"."' if $was ne $e && $e eq '' }
    else { $e =~ s/^(?:(?:path\.)?(?:resolve|normalize)|String)\(([^,]*)\)$/$1/s if balanced_in($e); $e =~ s/\s*(?:\?\?|\|\|)\s*(?:""|''|``)$//; $e =~ s/(?<=[\w\])])!$//; $e =~ s/\s+as\s+\w+$//; $e =~ s/\.toString\(\)$//; $e =~ s/^`\$\{([^{}]*)\}`$/$1/; $e = '"."' if $was ne $e && $e eq '' }
    last if $e eq $was;
  }
  if ($e =~ /^[rbuRBU]{0,2}(["'`])((?:(?!\1).)*)\1$/s && ($1 ne '`' || $2 !~ /\$\{/)) { my $x = $2; return $x eq '' ? '' : risky($x) }
  return 'it climbs out with ..' if $e =~ m{["'`/]\.\.(?=["'`/])};
  return 'it comes from outside the program, with nothing literal joined to it' if $e =~ $SOURCE{$kind};
  if ($e =~ /^([A-Za-z_\$][\w\$]*)((?:\??\.\w+)*)$/) {
    my ($n, $rest) = ($1, $2); my $q = quotemeta $n;
    if ($rest ne '' && $kind eq 'py') { return $m =~ /(?<![\w.])$q\s*(?:,\s*\w+\s*)?=\s*[^\n]*\.parse_(?:known_)?args\(/ ? "$e comes from the arguments of the program" : '' }
    return '' if $rest ne '' || $seen->{$n}++ || keys %$seen > 50;
    if ($kind eq 'js') { return "$n comes from outside the program" if $m =~ /\{[^{}=]*(?<![\w.])$q(?![\w:])[^{}=]*\}\s*=\s*process\.env\b(?!\s*[.\[])/ || $m =~ /\[[^\[\]=]*(?<![\w.])$q(?!\w)[^\[\]=]*\]\s*=\s*process\.argv\b/ }
    my $assign = $kind eq 'py' ? qr/^[ \t]*$q[ \t]*(?::[^=\n]+)?=(?!=)[ \t]*/m : qr/(?<![\w.\$])$q\s*(?::[^=\n;,()]+)?=(?![=>])\s*/;
    my @at; while ($m =~ /$assign/g) { push @at, pos $m }
    for my $p (@at) { my $why = outside($kind, substr($t, $p, rhs_end($m, $p) - $p), $m, $t, $seen); return $why =~ /^it (?:comes|is|takes|climbs)/ ? "$n: $why" : $why if $why ne '' }
  }
  return '';
}
sub balanced_in { my $e = shift; my $i = index $e, '('; return 0 if $i < 0; my $m = eval { mask('py', $e) } // return 0; my @a = eval { args($m, $i + 1) }; @a && $a[-1][1] == length($e) - 1 }
sub lint_code { # python and node
  my ($kind, $t) = @_; my $m = mask($kind, $t); my @f; my $call = $kind eq 'py' ? qr/(?<!def )(?<!\w)rmtree\s*\(/ : qr/(?<!function )(?<![\w\$])(?:rm|rmSync|rmdir|rmdirSync)\s*\(/;
  while ($m =~ /$call/g) {
    my ($at, $open) = ($-[0], pos $m); my @a = args($m, $open); my $end = $a[-1][1]; pos($m) = $open;
    next if $kind eq 'js' && substr($m, $open, $end - $open) !~ /(?<!\w)recursive\s*(?::(?!\s*false\b)|[,}])/;
    my ($x) = grep { substr($t, $_->[0], $_->[1] - $_->[0]) =~ /^\s*path\s*=(?!=)/ } @a; $x //= $a[0]; my $e = substr $t, $x->[0], $x->[1] - $x->[0]; $e =~ s/^\s*path\s*=\s*//;
    my $why = outside($kind, $e, $m, $t); next if $why eq '';
    my $line = 1 + (substr($t, 0, $at) =~ tr/\n//); push @f, { line => $line, from => $line, to => $line + (substr($t, $at, $end - $at) =~ tr/\n//), why => $why, fix => $why =~ /outside|arguments/ ? $FIX_OUT : $FIX_PLACE };
  }
  return @f;
}
sub lint_pwsh {
  my $t = shift; my $m = mask('ps', $t); my @f;
  while ($m =~ /(?:^|[;|{}(&=\n])[ \t]*(?:remove-item|rmdir|rm|ri|del|erase|rd)(?![\w-])/gi) {
    my $p = pos $m; my $line = 1 + (substr($t, 0, $p) =~ tr/\n//); my ($rec, $wild, @t) = (0, 0); my $skip = 0;
    while (1) {
      $m =~ /\G(?:[ \t]|`\n|(?<=,)\n)+/gc; $p = pos($m) // $p; last if $m !~ /\G[^;|{}\n)&]/gc; pos($m) = $p;
      if ($m =~ /\G,/gc) { next }
      my $n = 0; my $e = $p; # one word, brackets and strings whole
      while ($e < length $m) { my $c = substr $m, $e, 1; if ($c =~ /["']/) { my $z = index $m, $c, $e + 1; last if $z < 0; $e = $z + 1; next } if ($c =~ /[(\[{]/) { $n++ } elsif ($c =~ /[)\]}]/) { last if --$n < 0 } elsif (!$n && $c =~ /[\s;|,&]/) { last } $e++ }
      last if $e == $p; my $x = substr $t, $p, $e - $p; pos($m) = $e;
      if ($x =~ /^-(\w+)(:?)/) { my $k = lc $1; $rec = 1 if $k =~ /^r(?:e(?:c(?:u(?:r(?:se?)?)?)?)?)?$/; $skip = $k !~ /^(?:p(?:a(?:th?)?)?|lit\w*|r\w*|fo\w*|wh\w*|conf\w*|v\w*)$/ && !$2 ? 1 : 0; next }
      if ($skip) { $skip = 0; next } push @t, $x;
    }
    pos($m) = $p; # the next command starts here
    for my $x (@t) {
      my $s = $x; my $single = $s =~ /^'/; $s =~ s/^(["'])(.*)\1$/$2/s; $s =~ s/["']//g; next unless $rec || $s =~ /[*?]/; my ($why, $fix) = ('', $FIX_PLACE);
      if ($single || $s !~ /^[\$(]/) { $why = $s =~ /[\$(]/ && !$single ? '' : risky($s) }
      elsif ($s =~ m{^(?:\$\{?(?:HOME|env:USERPROFILE|env:HOME|PWD)\}?|\$\(\s*(?:pwd|Get-Location)\s*\))(.*)$}is && (my $w = risky(($s =~ /PWD|Get-Location/i ? '.' : '~') . $1)) ne '') { $why = $w }
      elsif ($s =~ m{^(\$(?:\{[^{}]*\}|\([^()]*\)|[\w:]+))[\\/](.*)$}s) { my ($v, $rest) = ($1, $2); if ($rest =~ m{(?:^|[\\/])\.\.(?:[\\/]|$)}) { $why = 'it climbs out with ..' } elsif ($v !~ /^\$\{?PSScriptRoot\}?$/i || $rest !~ m{^[^\\/*?\$]+}) { ($why, $fix) = ("$v can be empty, and then this starts at the root of the drive", 'Check it first (if (-not $x) { throw }) and say so: delete-ok: <reason>, or write a literal path.') } }
      push @f, { line => $line, from => $line, to => $line, why => $why, fix => $fix } if $why ne '';
    }
  }
  return @f;
}

# --- files -------------------------------------------------------------------------------
sub script_kind {
  my ($f, $text) = @_; my ($n) = $f =~ m{([^/\\]*)$};
  return 'make' if $n =~ /^(?:GNU)?makefile$/i || $n =~ /\.mk$/i; return 'sh' if $n =~ /\.(?:sh|bash)$/i; return 'py' if $n =~ /\.py$/i; return 'js' if $n =~ /\.(?:[mc]?js|ts)$/i; return 'ps' if $n =~ /\.ps1$/i;
  my ($l) = $text =~ /\A(?:\xEF\xBB\xBF)?(#![^\n]*)/ or return '';
  return $l =~ /\bpython[\d.]*\b/ ? 'py' : $l =~ /\bnode(?:js)?\b/ ? 'js' : $l =~ m{[/\s](?:ba|z|da|k)?sh\b} ? 'sh' : '';
}
# lint_file <path>: why it was not checked, or '', and its findings by line
sub lint_file {
  my $f = shift; -f posix($f) or return ('there is no such file'); my $t = slurp(posix($f)) // return ('it cannot be read');
  my $kind = script_kind($f, $t); return ('it is no script that this reads') if $kind eq ''; return ('it is no text') if $t =~ /\0/;
  $t =~ s/\A\xEF\xBB\xBF//; $t =~ s/\r$//mg; my ($err, @f) = ('');
  local $SIG{__WARN__} = sub { };
  my $ok = eval { if ($kind eq 'sh') { @f = shell_text($t, 1, {}) } elsif ($kind eq 'make') { ($err, @f) = lint_make($t); $err //= '' } elsif ($kind eq 'ps') { @f = lint_pwsh($t) } else { @f = lint_code($kind, $t) } 1 };
  if (!$ok) { ($err = "$@") =~ s/\s+/ /g; $err =~ s/ at \S+ line \d+.*| $//g; return ("it cannot be parsed: $err") }
  my @l = ('', split /\n/, $t, -1); my %seen; my $silent = sub { my $x = $l[$_[0]] // ''; $x =~ m{(?:#|//|/\*).*?\bdelete-ok:[ \t]*[^\s*]} };
  @f = grep { my $x = $_; !$seen{"$x->{line} $x->{why}"}++ && !grep { $silent->($_) } ($x->{from} > 1 ? $x->{from} - 1 : ()), ($x->{line} > 1 ? $x->{line} - 1 : ()), $x->{from} .. $x->{line} } sort { $a->{line} <=> $b->{line} } @f;
  return ($err eq '' ? '' : "part of it cannot be parsed: $err", @f);
}
sub lint {
  my @files = @_ or die "usage: delete-guard.sh lint <file>...\n"; my ($found, $missed) = (0, 0);
  for my $f (@files) {
    my ($err, @f) = lint_file($f); print "$f:$_->{line}: $_->{why}. $_->{fix}\n" for @f; $found = 1 if @f;
    if ($err ne '') { print "$f: not checked, $err\n"; $missed = 1 }
  }
  exit($missed ? 2 : $found ? 1 : 0);
}
# lint_hook: stdin holds cwd, file, lines and the new text, split by \x1f. Lines is
# "all", a list of numbers, or "find": then the new text is looked for in the file.
sub lint_hook {
  $SIG{ALRM} = 'DEFAULT'; alarm 5; # the hook stops waiting then, and this must not go on alone
  my $in = do { local $/; <STDIN> } // ''; $in =~ s/\r\n/\n/g; my ($dir, $file, $lines, $new) = split /\x1f/, $in, 4; return unless defined $new && $file ne '';
  $dir = posix($dir ne '' ? $dir : Cwd::getcwd()); $file = posix($file); $file = "$dir/$file" unless $file =~ m{^/}; my ($home_of) = $file =~ m{^(.*)/}; $home_of = '/' if $home_of eq '';
  my $on = grep { defined && $_ ne '' && -d $_ && is_on($_) } $ENV{CLAUDE_PROJECT_DIR} ? posix($ENV{CLAUDE_PROJECT_DIR}) : undef, $dir, $home_of; return unless $on;
  my ($err, @f) = lint_file($file); return unless @f; my %mine;
  if ($lines eq 'find') { my $t = slurp($file) // return; my $at = $new eq '' ? -1 : index $t, $new; return if $at < 0; my $a = 1 + (substr($t, 0, $at) =~ tr/\n//); $mine{$_} = 1 for $a .. $a + ($new =~ s/\n\z//r =~ tr/\n//) }
  elsif ($lines ne 'all') { $mine{$_} = 1 for split /,/, $lines }
  @f = grep { my $x = $_; $lines eq 'all' || grep { $mine{$_} } $x->{from} .. $x->{to} } @f if $lines ne 'all'; return unless @f;
  my $name = real($file); my $n = @f; my @show = @f > 8 ? @f[0 .. 7] : @f;
  print "FOUNDLodestar delete lint: the file is written, nothing was blocked. Change these deletes:\n" . join('', map { "$name:$_->{line}: $_->{why}. $_->{fix}\n" } @show) . ($n > 8 ? 'and ' . ($n - 8) . " more\n" : '')
    . "If a delete is right as it is, put a comment on its line or the line above: delete-ok: <reason>\n";
}
1;
