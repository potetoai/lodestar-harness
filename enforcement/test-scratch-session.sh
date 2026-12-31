#!/usr/bin/env bash
# Tests for the temp folder per session (plans/active/session-temp.md, ST1 to
# ST10): scratch.sh session, its line in $CLAUDE_ENV_FILE, and the sweep of
# auto folders. Every home, root and project lives in one temp folder.
# Usage: bash enforcement/test-scratch-session.sh [part]   (no part: all)
# shellcheck disable=SC2016 -- many snippets are expanded by an inner shell
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
S="$here/agents/claude/global/scratch.sh"
parts='env again drive short refuse sweep back race ledger install'
case "$(uname -s)" in MSYS*|MINGW*|CYGWIN*) win=1 ;; *) win= ;; esac
for required in jq git; do
  command -v "$required" >/dev/null 2>&1 || { echo "Cannot run required fixture tool: $required" >&2; exit 2; }
done
tmp=$(mktemp -d "${TMPDIR:-/tmp}/lodestar-session-test.XXXXXXXX") || exit 2
tmp=$(cd "$tmp" && pwd -P)
cleanup() {
  local pid n
  while read -r pid; do kill -9 "$pid"; done < <(cat "$tmp"/*/pids 2>/dev/null) 2>/dev/null
  case "$tmp" in /*/lodestar-session-test.*) ;; *) return ;; esac
  chmod -R u+w "$tmp" 2>/dev/null
  for n in 1 2 3 4 5 6 7 8 9 10; do
    rm -rf -- "$tmp" 2>/dev/null
    [ -e "$tmp" ] || return 0
    sleep 1
  done
  echo "Could not remove $tmp" >&2
}
trap cleanup EXIT
trap 'exit 130' INT TERM
unset LODESTAR_SKIP_HOOKS LODESTAR_SCRATCH_CRASH CLAUDE_PROJECT_DIR CLAUDE_ENV_FILE GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
# The path limit has its own test; the folders of the other tests are longer.
export LODESTAR_SCRATCH_MAX=1000

# --- helpers -----------------------------------------------------------------
FX=ok out='' err='' rc=0
sec() { FX=ok; }
broken() { [ "$FX" != ok ] || FX=$1; }
t() {
  local label=$1; shift
  if [ "$FX" != ok ]; then echo "FAIL $label [$FX]"
  elif "$@" >/dev/null 2>&1; then echo "PASS $label"
  else echo "FAIL $label [rc=$rc $(head -n 1 <<<"$err" | cut -c1-160)]"; fi
}
skip() { echo "SKIP $1 ($2)"; }
until_ok() { # until_ok <tenths of a second> <command...>
  local n=$1; shift
  while ! "$@" >/dev/null 2>&1; do n=$((n - 1)); [ "$n" -gt 0 ] || return 1; sleep 0.1; done
}
begin() { # begin <part> [root]: a home, a root and a project of its own
  H="$tmp/$1"; R="$H/${2:-root}"; P="$H/app"; E="$H/env.sh"
  mkdir -p "$H/home/.claude" "$H/tmp" "$P"; : > "$H/pids"; : > "$E"
  export HOME="$H/home" LODESTAR_INBOX="$H/home/.lodestar" LODESTAR_SCRATCH_ROOT="$R" \
    TMPDIR="$H/tmp" TMP="$H/tmp" TEMP="$H/tmp" CLAUDE_SETTINGS="$H/home/.claude/settings.json"
  unset CLAUDE_CODE_SESSION_ID
  if [ -n "$win" ]; then USERPROFILE=$(cygpath -w "$HOME"); export USERPROFILE; fi
  git -C "$P" init -q || broken 'fixture: git init'
}
run() { out=$("$@" 2>"$H/err"); rc=$?; err=$(cat "$H/err"); }
sc() { (cd "$P" && bash "$S" "$@"); }
# start <session> [folder]: what Claude Code does at a session start.
start() {
  local in; in=$(jq -nc --arg s "$1" '{session_id: $s, hook_event_name: "SessionStart", source: "startup"}')
  (cd "${2:-$P}" && CLAUDE_ENV_FILE=$E bash "$S" session <<<"$in")
}
# cmd <command>: a Bash command of the session, with the env text in front.
cmd() { (cd "$P" && bash -c "$(cat "$E")"$'\n'"$1"); }
folder() { cmd 'printf %s "$TMPDIR"'; } # the folder commands get now
# in_root: that is a folder of this test's root. The temp folder of the test may
# itself lie in some .../active/..., so its spelling proves nothing.
in_root() { local d; d=$(folder); [ -d "$d" ] && same "$d/.." "$R/active"; }
made() { # made <session>: start it on an empty env file; sets DIR, ID
  : > "$E"; run start "$1"; DIR=$(folder) ID=$(basename "$(folder)")
  in_root || { broken "no auto folder for $1"; DIR="$H/none" ID=none; }
}
ledger() { tr -d '\r' < "$R/ledger.jsonl"; }
has() { ledger | jq -cR --arg i "$1" 'fromjson? | select(.id == $i)' | jq -e "$2"; }
edit() { # edit <id> <jq filter>
  ledger | jq -c --arg i "$1" "if .id == \$i then $2 else . end" | tr -d '\r' > "$H/ledger.new"
  if [ -s "$H/ledger.new" ]; then cat "$H/ledger.new" > "$R/ledger.jsonl"; else broken 'ledger is missing or not JSON lines'; fi
}
ago() { echo $(( $(date +%s) - $1 * 86400 - ${2:-0} )); } # ago <days> [seconds more]
mark() { perl -e 'my $t = shift; utime $t, $t, @ARGV or exit 1' "$1" "$R/used/$2" || broken "no use mark for $2"; }
old() { edit "$1" ".created = $(ago 9)"; mark "$(ago "${2:-4}")" "$1"; }
active() { [ -d "$R/active/$1" ] && [ ! -e "$R/trash/$1" ] && has "$1" '.state == "active"'; }
trashed() { [ -d "$R/trash/$1" ] && [ ! -e "$R/active/$1" ] && has "$1" '.state == "trashed" and (.trashed | type) == "number"'; }
same() { [ "$(cd "$1" && pwd -P)" = "$(cd "$2" && pwd -P)" ]; }

# --- ST1, ST2, ST4 -------------------------------------------------------------
part_env() {
  begin env "ro ot's"
  : > "$E"; echo 'export OTHER=kept' > "$E"; run start s-one
  t 'ST5 session exits 0 and prints nothing' eval '[ "$rc" = 0 ] && [ -z "$out" ]'
  DIR=$(folder); ID=$(basename "$DIR")
  t 'ST1 a command gets an existing folder under active of the root' eval 'same "$DIR/.." "$R/active"'
  t 'ST1 TMPDIR, TMP and TEMP name the same folder' cmd '[ -n "$TMPDIR" ] && [ "$TMPDIR" = "$TMP" ] && [ "$(cygpath -u "$TEMP" 2>/dev/null || echo "$TEMP")" = "$TMPDIR" ]'
  t 'ST5 what another hook wrote stays' cmd '[ "$OTHER" = kept ]'
  t 'ST1 the path starts with a slash, so it can stand in a PATH' eval '[ "${DIR:0:1}" = / ]'
  t 'ST1 a program put in front of PATH under TMPDIR runs' cmd 'mkdir "$TMPDIR/bin" && printf "#!/bin/sh\necho stub\n" > "$TMPDIR/bin/gh" && chmod +x "$TMPDIR/bin/gh" && [ "$(PATH="$TMPDIR/bin:$PATH" gh)" = stub ]'
  t 'ST1 mktemp with a path under TMPDIR makes its folder there' cmd 'd=$(mktemp -d "$TMPDIR/x.XXXXXXXX") && [ "$(cd "$d/.." && pwd -P)" = "$(cd "$TMPDIR" && pwd -P)" ]'
  # The mktemp of macOS, called without a path, may not read TMPDIR at all.
  # Tried here without the hook, so a fault of the hook still fails.
  mkdir "$H/plain-tmp"; d=$(TMPDIR="$H/plain-tmp" mktemp -d); reads=1
  [ -n "$d" ] && ! same "$d/.." "$H/plain-tmp" && { reads=; rmdir "$d"; }
  if [ -z "$reads" ] && [ "$(uname -s)" = Darwin ]; then skip 'ST1 mktemp makes its folder there' 'this mktemp does not read TMPDIR'
  else t 'ST1 mktemp makes its folder there' cmd 'd=$(mktemp -d) && [ "$(cd "$d/.." && pwd -P)" = "$(cd "$TMPDIR" && pwd -P)" ]'; fi
  for tool in node python3 python; do
    case $tool in
      node) code='require("fs").writeFileSync(require("path").join(require("os").tmpdir(), "from-node"), "x")'; flag=-e ;;
      *) code='import os, tempfile; open(os.path.join(tempfile.gettempdir(), "from-'$tool'"), "w").close()'; flag=-c ;;
    esac
    if "$tool" "$flag" "" >/dev/null 2>&1; then
      (cd "$P" && bash -c "$(cat "$E")"$'\n''"$1" "$2" "$3"' _ "$tool" "$flag" "$code") >/dev/null 2>&1
      t "ST1 $tool writes its temp files there" test -f "$DIR/from-$tool"
    else skip "ST1 $tool writes its temp files there" "no $tool"; fi
  done
  native=$(git -C "$P" rev-parse --show-toplevel)
  t 'ST2 the record has the session, the project and auto' has "$ID" ".session == \"s-one\" and .auto == true and .state == \"active\" and (.project | ascii_downcase) == (\"$native\" | ascii_downcase)"
  echo x > "$DIR/f"
  t 'ST2 check takes it as scratch of this session' eval 'sc check s-one "f:$DIR/f" | grep -q "^yes"'
  t 'ST2 and not of another session' eval 'sc check s-two "f:$DIR/f" | grep -q "^no"'

  plain='[ "$TMPDIR" = "'$H/tmp'" ] && [ -z "$(cat "'$H/said'")" ]'
  gives_normal() { cmd ':' 2> "$H/said"; cmd "$plain"; }
  mark "$(ago 1)" "$ID"; before=$(ls -l "$R/used/$ID"); cmd ':'
  t 'ST6 each command renews the use mark' eval '[ "$before" != "$(ls -l "$R/used/$ID")" ]'
  state='set +o; compgen -v | grep -vxE "TMPDIR|TMP|TEMP|OTHER|PIPESTATUS|_"'
  t 'ST4 the line changes no other variable and no option' eval '[ "$(cd "$P" && bash -c "true"$'"'\n'"'"$state")" = "$(cmd "$state")" ]'
  for sh in bash zsh; do
    if ! command -v "$sh" >/dev/null 2>&1; then skip "ST4 the line works in $sh under set -euC" "no $sh"; continue; fi
    mark "$(ago 1)" "$ID"
    under=$(cd "$P" && "$sh" -euC -c "$(cat "$E")"$'\n''printf %s "$TMPDIR"' 2>&1)
    t "ST4 the line works in $sh under set -euC" test "$under" = "$DIR"
    t "ST4 and renews the use mark there ($sh)" eval '[ -n "$(find "$R/used/$ID" -mmin -5)" ]'
  done
  mv "$R/used" "$H/used"; echo x > "$R/used"
  t 'ST4 a use mark that cannot be renewed: the normal temp folder, no error text' gives_normal
  mv "$R/used" "$H/no-folder"; mv "$H/used" "$R/used"
  mv "$DIR" "$H/away"
  t 'ST4 a folder that is gone: the normal temp folder, no error text' gives_normal
  t 'ST4 and also under set -eu' eval '(cd "$P" && bash -euc "$(cat "$E")"$'"'\n'"'"true")'
  mv "$H/away" "$DIR"
  if [ -n "$win" ] || [ "$(id -u)" = 0 ]; then skip 'ST4 a folder that is not writable: the normal temp folder' 'needs a normal user on Linux or macOS'
  else
    chmod a-w "$DIR"
    t 'ST4 a folder that is not writable: the normal temp folder' gives_normal
    chmod u+w "$DIR"
  fi
  t 'ST9 done and restore take it like any other' eval 'CLAUDE_CODE_SESSION_ID=s-one sc done "$ID" && trashed "$ID" && sc restore "$ID" && active "$ID"'
}

# --- ST3 -----------------------------------------------------------------------
part_again() {
  begin again; made s-one; first=$ID; mark "$(ago 5)" "$first"
  run start s-one
  t 'ST3 a second start of the session uses the folder again' eval '[ "$(basename "$(folder)")" = "$first" ] && [ "$(ls "$R/active" | wc -l)" -eq 1 ]'
  mark "$(ago 5)" "$first"; run start s-one; run sc tidy
  t 'ST3 and renews its use mark' active "$first"
  mv "$R/active/$first" "$H/away"
  t 'ST3 with the text there twice, a folder that is gone still gives the normal one' eval '[ "$(folder)" = "$H/tmp" ]'
  run start s-one; second=$(basename "$(folder)")
  t 'ST3 a start after the folder is gone makes a new one' eval '[ "$second" != "$first" ] && [ -d "$R/active/$second" ]'
  mv "$H/away" "$R/active/$first"; edit "$first" ".created = $(ago 1)"; : > "$E"; run start s-one
  t 'ST3 of two folders of the session, the one made last' eval '[ "$(basename "$(folder)")" = "$second" ]'
  sec; if [ -n "$win" ]; then echo 'C:/' >> "$LODESTAR_INBOX/scratch-roots.txt"; else echo / >> "$LODESTAR_INBOX/scratch-roots.txt"; fi
  : > "$E"; run start s-list
  t 'ST10 a start does not check the other listed roots' in_root
  one=$R; R="$H/fresh"; : > "$E"; LODESTAR_SCRATCH_ROOT=$R run start s-list
  t 'ST10 also when its own root is not listed yet' in_root
  t 'ST10 and that root is listed then' eval '[ "$(grep -c "/fresh\$" "$LODESTAR_INBOX/scratch-roots.txt")" -eq 1 ]'
  R=$one
  printf '%s\n' "$(head -n 1 "$LODESTAR_INBOX/scratch-roots.txt")" > "$LODESTAR_INBOX/scratch-roots.txt"
  sec; for n in 1 2 3 4; do
    in="{\"session_id\":\"p$n\"}"; (cd "$P" && CLAUDE_ENV_FILE="$H/env$n" bash "$S" session <<<"$in") >/dev/null 2>&1 &
  done; wait
  dirs=$(for n in 1 2 3 4; do E="$H/env$n"; [ -f "$E" ] && folder; echo; done | grep '/active/' | sort -u | wc -l)
  t 'ST3 four sessions that start at once get four folders' test "$dirs" -eq 4
  E="$H/env.sh"; sec
  git -C "$P" -c user.name=t -c user.email=t@t commit -q --allow-empty -m x && git -C "$P" worktree add -q "$H/tree" >/dev/null 2>&1 || broken 'fixture: worktree'
  : > "$E"; run start s-one "$H/tree"
  t 'ST3 another worktree is another project: a folder of its own' eval '[ -d "$(folder)" ] && [ "$(basename "$(folder)")" != "$first" ] && same "$(folder)/.." "$R/active"'
}

# --- ST1: the drive ----------------------------------------------------------------
part_drive() {
  begin drive; R="$HOME/.lodestar/t"
  if [ -z "$win" ]; then skip 'ST1 a project on another drive: the temp folder is on the home drive' 'Windows only'; return; fi
  free=; for l in Q R U V W X Y Z; do if [ -z "$free" ] && [ ! -e "$l:/" ]; then free=$l; fi; done
  if [ -z "$free" ] || ! MSYS2_ARG_CONV_EXCL='*' subst "$free:" "$(cygpath -w "$H")"; then broken 'fixture: no second drive'
    t 'ST1 a project on another drive: the temp folder is on the home drive' true; return
  fi
  trap 'MSYS2_ARG_CONV_EXCL="*" subst "$free:" /D' EXIT
  P=$(cygpath -u "$free:/app"); unset LODESTAR_SCRATCH_ROOT
  # git names the real path behind such a drive letter; on a real drive it does not.
  mkdir "$H/bin"; printf '#!/bin/sh\ncase "$*" in *--show-toplevel*) echo %s:/app ;; *) exec "%s" "$@" ;; esac\n' "$free" "$(command -v git)" > "$H/bin/git"
  chmod +x "$H/bin/git"; PATH="$H/bin:$PATH"
  run start s-one; DIR=$(folder)
  t 'ST1 a project on another drive: the temp folder is on the home drive' same "$DIR/.." "$R/active"
  run start s-one
  t 'ST3 and a second start uses it again' test "$(folder)" = "$DIR"
  t 'ST2 and check takes it as scratch of this session' eval 'sc check s-one "f:$DIR/f" | grep -q "^yes"'
  run sc new kept
  t 'SC1 a folder made with new stays on the drive of the project' eval '[ "$rc" = 0 ] && case $out in "$free":/.lodestar/scratch/app/active/kept-*) true ;; *) false ;; esac'
}

# --- ST1: the short place ----------------------------------------------------------
# Without LODESTAR_SCRATCH_ROOT, as on a real machine: all projects share one
# short root. Windows programs fail at a path of 260 characters.
part_short() {
  begin short; unset LODESTAR_SCRATCH_ROOT; R="$HOME/.lodestar/t"
  P2="$H/$(printf 'long-name-%.0s' {1..6})"; mkdir "$P2"; git -C "$P2" init -q || broken 'fixture: git init'
  made s-one; one=$ID first=$DIR
  # /AppData/Local/Temp, where Windows has its own, is 19 characters.
  home=$(cd "$HOME" && pwd -P); got=$(cd "$DIR" && pwd -P)
  t "ST1 the folder adds at most 25 characters to the home folder ($(( ${#got} - ${#home} )))" test $(( ${#got} - ${#home} )) -le 25
  : > "$E"; run start s-one "$P2"; two=$(basename "$(folder)")
  t 'ST1 a project with a long name gets a folder in the same root, of the same length' eval 'in_root && [ "$two" != "$one" ] && [ "${#two}" = "${#one}" ]'
  t 'ST2 each record names its own project' eval '[ "$(ledger | jq -r .project | sort -u | wc -l)" -eq 2 ]'
  : > "$E"; run start s-one; t 'ST3 each project finds its own folder again' test "$(basename "$(folder)")" = "$one"
  : > "$E"; run start s-two; t 'ST3 another session of the project gets its own' eval 'in_root && [ "$(basename "$(folder)")" != "$one" ]'
  t 'ST1 the root is listed once' eval '[ "$(grep -c "/\.lodestar/t.\{0,1\}$" "$LODESTAR_INBOX/scratch-roots.txt")" -eq 1 ]'
  echo x > "$first/f"
  t 'ST2 check takes it as scratch of its session only' eval 'sc check s-one "f:$first/f" | grep -q "^yes" && sc check s-two "f:$first/f" | grep -q "^no"'
  run sc 'done' "$one" --session s-two; t 'ST9 done refuses another session' eval '[ "$rc" != 0 ] && active "$one"'
  run eval '(cd "$P2" && bash "$S" "done" "$one" --session s-one)'; t 'ST9 done refuses another project' eval '[ "$rc" != 0 ] && active "$one"'
  run sc 'done' "$one" --session s-one; t 'ST9 done moves it to the trash of that root' trashed "$one"
  run sc restore "$one"; t 'ST9 and restore brings it back' eval 'active "$one" && [ -f "$first/f" ]'
  old "$one"; old "$two"; run sc tidy
  t 'ST6 the sweep trashes the unused folders of all projects there' eval 'trashed "$one" && trashed "$two"'
  edit "$one" ".trashed = $(ago 8)"; run sc purge
  t 'ST6 and purge deletes what is due, and only that' eval '[ ! -e "$R/trash/$one" ] && trashed "$two"'
  sec; for n in 1 2 3 4; do
    at=$P; [ $((n % 2)) -eq 0 ] || at=$P2
    (E="$H/env$n"; start "p$n" "$at") >/dev/null 2>&1 &
  done; wait
  dirs=$(for n in 1 2 3 4; do E="$H/env$n"; [ -f "$E" ] && folder; echo; done | grep '/active/' | sort -u | wc -l)
  t 'ST3 four sessions of two projects that start at once get four folders' test "$dirs" -eq 4
  E="$H/env.sh"; sec
  # A session folder made before this change, in the root of its project.
  R="$HOME/.lodestar/scratch/app"; before=$(CLAUDE_CODE_SESSION_ID=s-old sc new before); before=$(basename "$before")
  edit "$before" '.auto = true'; mkdir -p "$R/used"; : > "$R/used/$before"; old "$before"; run sc tidy
  t 'ST6 the sweep still trashes the session folders in the older roots' trashed "$before"
  run eval 'CLAUDE_CODE_SESSION_ID=s-one sc new kept'; t 'SC1 a folder made with new stays in the root of its project' eval '[ "$rc" = 0 ] && same "$out/.." "$R/active"'
}

# --- ST5, ST1 length ---------------------------------------------------------------
part_refuse() {
  begin refuse; made good; echo 'export OTHER=kept' > "$E"
  quiet() { [ "$rc" = 0 ] && [ -z "$out" ] && [ "$(cat "$E")" = 'export OTHER=kept' ] && [ "$(ls "$R/active" | wc -l)" -eq 1 ]; }
  LODESTAR_SKIP_HOOKS=1 run start s-skip; t 'ST5 LODESTAR_SKIP_HOOKS=1: nothing' quiet
  run eval '(cd "$P" && bash "$S" session <<<"{\"session_id\":\"s-none\"}")'; t 'ST5 no CLAUDE_ENV_FILE: nothing' quiet
  mkdir "$H/nojq"; printf '#!/bin/sh\nexit 127\n' > "$H/nojq/jq"; chmod +x "$H/nojq/jq"
  PATH="$H/nojq:$PATH" run start s-nojq; t 'ST5 no jq that works: nothing' quiet
  in='{"session_id":"s-nohome"}'
  run eval '(cd "$P" && CLAUDE_ENV_FILE=$E env -u HOME -u LODESTAR_INBOX bash "$S" session <<<"$in")'; t 'ST5 no HOME: nothing' quiet
  for id in '' unknown $'a\tb' $'a\nb'; do run start "$id"; t "ST5 the session id $(printf %q "$id"): nothing" quiet; done
  for in in '{}' '' 'no json' '{"session_id":5}'; do
    run eval '(cd "$P" && CLAUDE_ENV_FILE=$E bash "$S" session <<<"$in")'; t "ST5 the input '$in': nothing" quiet
  done
  mkdir "$H/plain"; run start s-plain "$H/plain"; t 'ST5 no git repository: nothing' quiet
  long=$H/$(printf 'x%.0s' {1..80}); LODESTAR_SCRATCH_ROOT=$long LODESTAR_SCRATCH_MAX= run start s-long; t 'ST1 a path over 80 characters: nothing written, and the log says so' eval 'quiet && [ -z "$(ls "$long/active")" ] && grep -q "80 characters" "$LODESTAR_INBOX/scratch-session.log"'
  t 'ST5 and leaves no lock' eval '[ -d "$long" ] && [ ! -e "$long/lock.d" ]'
  sec
  for point in ledger-before-rename; do
    LODESTAR_SCRATCH_CRASH=$point run start s-crash
    t "ST5 killed at $point: nothing written, exit 0" eval '[ "$rc" = 0 ] && [ "$(cat "$E")" = "export OTHER=kept" ]'
  done
  run start s-after; t 'ST5 and no lock blocks the next session' in_root
  echo 'export OTHER=kept' > "$E"; mv "$R/ledger.jsonl" "$H/l"; mkdir "$R/ledger.jsonl"; run start s-noledger
  t 'ST5 a folder that cannot be recorded: nothing written, exit 0, no lock left' eval '[ "$rc" = 0 ] && [ -z "$out" ] && [ "$(cat "$E")" = "export OTHER=kept" ] && [ ! -e "$R/lock.d" ]'
}

# --- ST6, ST7, ST8 ---------------------------------------------------------------
part_sweep() {
  begin sweep
  for s in idle fresh almost future nomark newnomark repo running odd; do made "$s"; echo "$s" > "$DIR/f"; eval "$s=\$ID"; done
  old "$idle"; edit "$fresh" ".created = $(ago 30)"; old "$almost" 2
  edit "$almost" ".created = $(ago 30)"; mark "$(( $(ago 3) + 120 ))" "$almost"
  old "$future"; mark "$(ago -2)" "$future"
  edit "$nomark" ".created = $(ago 4)"; rm -f "$R/used/$nomark"; rm -f "$R/used/$newnomark"
  git init -q --bare "$H/far.git"; git clone -q "$H/far.git" "$R/active/$repo/clone" 2>/dev/null; echo work > "$R/active/$repo/clone/new"; old "$repo"
  CLAUDE_CODE_SESSION_ID=running sc run "$running" -- bash -c 'touch "$1"; exec sleep 300' _ "$H/alive" >/dev/null 2>&1 &
  echo $! >> "$H/pids"; until_ok 200 test -e "$H/alive" || broken 'run did not start'
  jq -r .pid "$R/runs/$running".* 2>/dev/null | tr -d '\r' >> "$H/pids"; old "$running"
  old "$odd"; edit "$odd" '.auto = "true"'
  named=$(basename "$(CLAUDE_CODE_SESSION_ID=x sc new t)"); edit "$named" ".created = $(ago 30)"
  due=$(basename "$(CLAUDE_CODE_SESSION_ID=x sc new due)"); mv "$R/active/$due" "$R/trash/$due"; edit "$due" ".state = \"trashed\" | .trashed = $(ago 8)"
  mkdir -p "$H/target"; echo keep > "$H/target/keep"
  SEARCHED=1 CLAUDE_CODE_SESSION_ID=repo run sc 'done' "$repo"
  t 'SC4 done refuses unsaved work, whatever the environment holds' eval '[ "$rc" != 0 ] && active "$repo"'
  run sc tidy
  t 'ST6 an auto folder unused for 3 days goes to the trash' trashed "$idle"
  t 'ST6 with its content' grep -qx idle "$R/trash/$idle/f"
  t 'ST6 a fresh use mark keeps an old folder' active "$fresh"
  t 'ST6 two minutes before 3 full days it stays' active "$almost"
  t 'ST6 a mark in the future means keep' active "$future"
  t 'ST6 without a mark the time it was made counts' eval 'trashed "$nomark" && active "$newnomark"'
  t 'ST7 a folder with unsaved work in a repository stays' eval 'active "$repo" && [ -f "$R/active/$repo/clone/new" ]'
  t 'ST7 and is named' grep -qF -- "$repo" <<<"$err"
  t 'ST7 a folder with a live run stays and is named' eval 'active "$running" && grep -qF -- "$running" <<<"$err"'
  t 'ST7 only auto true counts, not another value' active "$odd"
  t 'ST7 a folder made with new stays, whatever its name and age' active "$named"
  t 'ST7 the purge still runs' eval '[ ! -e "$R/trash/$due" ]'
}
part_back() {
  begin back; made idle; idle=$ID; old "$idle"; run sc tidy
  run sc restore "$idle"; run sc tidy
  t 'ST6 a restored folder stays at the next sweep' active "$idle"
  old "$idle"; run sc tidy
  t 'ST6 and goes again after 3 more unused days' trashed "$idle"

  LODESTAR_SCRATCH_CRASH=restore-after-move run sc restore "$idle"
  [ -d "$R/active/$idle" ] && has "$idle" '.state == "trashed"' || broken 'fixture: no restore killed after its move'
  mark "$(ago 4)" "$idle"; run sc restore "$idle"; run sc tidy
  t 'ST6 a restore that finishes a killed one renews the mark too' active "$idle"
  sec; old "$idle"; run sc tidy
  t 'ST6 the use mark goes with it' test ! -e "$R/used/$idle"
  made cut; cut=$ID; old "$cut"; LODESTAR_SCRATCH_CRASH=done-after-move run sc tidy
  [ -d "$R/trash/$cut" ] && has "$cut" '.state == "active"' || broken 'fixture: no sweep killed after its move'
  run sc tidy; t 'ST6 a sweep killed after the move is finished by the next one' eval 'trashed "$cut" && has "$cut" ".trashed > $(ago 1)"'
  sec

  # The hook as it is installed: in the background, for every listed root.
  made repo; repo=$ID; git init -q --bare "$H/far.git"; git clone -q "$H/far.git" "$DIR/clone" 2>/dev/null; echo work > "$DIR/clone/new"; old "$repo"
  made hooked; hooked=$ID; old "$hooked"
  t0=$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000'); run sc sweep
  took=$(( $(perl -MTime::HiRes=time -e 'printf "%d", time * 1000') - t0 ))
  t "ST8 the sweep returns within 2 seconds (${took} ms) with exit 0" eval '[ "$rc" = 0 ] && [ "$took" -le 2000 ]'
  until_ok 300 trashed "$hooked"
  t 'ST8 it moves the unused folder in the background' trashed "$hooked"
  t 'ST7 the sweep log names what it kept' until_ok 300 grep -qF -- "$repo" "$LODESTAR_INBOX/scratch-sweep.log"
}

# --- ST6, ST8: the lock ------------------------------------------------------------
part_race() {
  begin race; made one; one=$ID; old "$one"
  # git is asked about the repository inside, and waits there for the test.
  git -C "$DIR" init -q inner || broken 'fixture: git init'
  mkdir "$H/bin"; real=$(command -v git)
  printf '#!/usr/bin/env bash\ncase "$*" in *absolute-git-dir*) touch "%s/asked"; for _ in $(seq 300); do [ -e "%s/go" ] && break; sleep 0.1; done ;; esac\nexec "%s" "$@"\n' "$H" "$H" "$real" > "$H/bin/git"; chmod +x "$H/bin/git"
  (PATH="$H/bin:$PATH" sc tidy) > "$H/tidy.log" 2>&1 & pid=$!; echo "$pid" >> "$H/pids"
  until_ok 200 test -e "$H/asked" || broken 'the sweep did not look for repositories'
  t0=$SECONDS; run start one; took=$((SECONDS - t0))
  t "ST8 session does not wait while the sweep searches (${took} s)" eval '[ "$took" -lt 14 ] && [ ! -e "$H/go" ]'
  touch "$H/go"; wait "$pid"
  t 'ST6 a folder that its session takes again meanwhile stays' active "$one"
  t 'ST3 and it is the one commands get' eval '[ "$(basename "$(folder)")" = "$one" ]'
}

# --- ST9 ---------------------------------------------------------------------------
part_ledger() {
  begin ledger; made one; one=$ID
  before=$(basename "$(CLAUDE_CODE_SESSION_ID=x sc new before)")
  t 'ST9 a record of new has no auto' has "$before" '.auto != true'
  jq -nc --arg p "$P" 'range(1500) | {id: "gone-\(.)", project: $p, session: "s", created: 1700000000, trashed: null, state: "active"}' | tr -d '\r' >> "$R/ledger.jsonl"
  # The time of the check with 1,500 records, less the time with none. A busy
  # runner only adds time, so the best of three counts; slow code is slow in all.
  took() { local a; a=$(perl -MTime::HiRes=time -e 'print time'); sc check one "f:$R/active/$one/f" >/dev/null; perl -MTime::HiRes=time -e 'printf "%d", (time - $ARGV[0]) * 1000' "$a"; }
  best() { for _ in 1 2 3; do took; echo; done | sort -n | head -n 1; }
  big=$(best); cp "$R/ledger.jsonl" "$H/big"; head -n 2 "$H/big" > "$R/ledger.jsonl"; small=$(best); cat "$H/big" > "$R/ledger.jsonl"
  t "ST9 1,500 records cost at most 2 seconds ($((big - small)) ms)" test $((big - small)) -le 2000
  ledger | head -n 1 >> "$R/ledger.jsonl"; echo "{\"id\":\"$before\"" >> "$R/ledger.jsonl"
  run sc restore "$one"; t 'ST9 a duplicate record is found' eval '[ "$rc" != 0 ] && grep -q "duplicate" <<<"$err"'
  run sc restore "$before"; t 'ST9 a damaged line that names an id blocks that id' eval '[ "$rc" != 0 ] && grep -q "duplicate" <<<"$err"'
  old "$one" 2>/dev/null; FX=ok; run sc tidy
  t 'ST6 the sweep leaves a folder with a duplicate record' test -d "$R/active/$one"
}

# --- ST10 --------------------------------------------------------------------------
part_install() {
  begin install; I="$here/agents/claude/global/install.sh"
  echo '{"model":"x","hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"echo mine"}]},{"hooks":[{"type":"command","command":"bash \"/old/enforcement/agents/claude/global/scratch.sh\" session"}]}]}}' > "$CLAUDE_SETTINGS"
  run bash "$I"
  t 'ST10 install registers session once, with 15 seconds, and drops the old path' jq -e '[.hooks.SessionStart[].hooks[] | select(.command | test("scratch\\.sh\" session$"))] | length == 1 and .[0].timeout == 15 and (.[0].command | contains("/old/") | not)' "$CLAUDE_SETTINGS"
  t 'ST10 other hooks and settings stay' jq -e '.model == "x" and ([.hooks.SessionStart[].hooks[].command] | index("echo mine") != null)' "$CLAUDE_SETTINGS"
  before=$(cksum < "$CLAUDE_SETTINGS"); run bash "$I"
  t 'ST10 a second run changes nothing' eval '[ "$rc" = 0 ] && [ "$before" = "$(cksum < "$CLAUDE_SETTINGS")" ]'
  hook=$(jq -r '[.hooks.SessionStart[].hooks[].command | select(test("scratch\\.sh\" session$"))][0] // "false"' "$CLAUDE_SETTINGS" | tr -d '\r')
  (cd "$P" && CLAUDE_ENV_FILE=$E bash -c "$hook" <<<'{"session_id":"installed"}') >/dev/null 2>&1
  t 'ST10 the installed command works' in_root
  t 'ST10 test.sh runs this file' grep -q '^bash "$here/test-scratch-session.sh" || failed=1' "$here/test.sh"
}

# --- run ---------------------------------------------------------------------
one() { ( trap - EXIT; "part_$1"; echo "END $1" ) > "$tmp/$1.out" 2> "$tmp/$1.err"; }
report() {
  grep -v "^END $1\$" "$tmp/$1.out" | sed "s/^/[$1] /"
  grep -q "^END $1\$" "$tmp/$1.out" || { echo "[$1] FAIL the part stopped before its end"; tail -n 5 "$tmp/$1.err"; echo FAIL >> "$tmp/$1.out"; }
}
if [ $# -gt 0 ]; then
  case " $parts " in *" $1 "*) parts=$1 ;; *) echo "Unknown part: $1. Parts: $parts" >&2; exit 2 ;; esac
fi
for p in $parts; do one "$p" & done
wait
for p in $parts; do report "$p"; done
count() { local p; for p in $parts; do grep "^$1" "$tmp/$p.out"; done | wc -l | tr -d ' '; }
failed=$(count FAIL)
echo "Session temp tests: $(count PASS) passed, $failed failed, $(count SKIP) skipped in ${SECONDS}s"
[ "$failed" = 0 ]
