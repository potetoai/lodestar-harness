#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
# Tests-first contract for scratch-cleanup phase 3, the weekly report
# (LR10-LR18), run through scratch-report.sh and check-readiness.sh. The
# scripts run from a copy in a made-up Lodestar repository. Every home,
# profile, root, record and project lives in one temp folder.
# Usage: bash enforcement/test-scratch-report.sh [part]   (no part: all of them)
# What the tests take for granted beside the criteria: a time that the script
# keeps in its own files (scratch-report*) is a number of seconds or starts
# with YYYY-MM-DD, or is the file time; the title of a list stands on a line of
# its own above the items.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
parts='killed gaps limits period records lists work shape readers safe show'
last_part=start # measures time, so it runs alone
case "$(uname -s)" in MSYS*|MINGW*|CYGWIN*) win=1 ;; *) win= ;; esac
for required in jq git perl; do
  command -v "$required" >/dev/null 2>&1 || { echo "Cannot run required fixture tool: $required" >&2; exit 2; }
done

tmp=$(mktemp -d "${TMPDIR:-/tmp}/lodestar-report-test.XXXXXXXX") || exit 2
tmp=$(cd "$tmp" && pwd -P)
win_rmdir() { cmd //c rmdir "$(cygpath -w "$(dirname "$1")")\\$(basename "$1")" >/dev/null 2>&1; }
cleanup() {
  local pid link
  while read -r pid; do kill -9 "$pid"; done < <(cat "$tmp"/*/pids 2>/dev/null) 2>/dev/null
  case "$tmp" in
    /*/lodestar-report-test.*)
      # Links go first and one by one, so nothing can follow a junction.
      find "$tmp" -type l 2>/dev/null | while IFS= read -r link; do
        if [ -n "$win" ]; then win_rmdir "$link"; fi
        [ ! -L "$link" ] || rm -f -- "$link"
      done
      chmod -R u+rwx "$tmp" 2>/dev/null
      for pid in 1 2 3 4 5 6 7 8 9 10; do
        rm -rf -- "$tmp" 2>/dev/null
        [ -e "$tmp" ] || return 0
        sleep 1
      done
      echo "Could not remove $tmp" >&2 ;;
  esac
}
trap cleanup EXIT
trap 'exit 130' INT TERM
unset LODESTAR_SKIP_HOOKS LODESTAR_SCRATCH_CRASH CLAUDE_PROJECT_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE \
  LODESTAR_REPORT_READERS LODESTAR_REPORT_READ_LIMIT LODESTAR_REPORT_PROJECT_LIMIT
if git -C "$tmp" rev-parse >/dev/null 2>&1; then echo "The temp folder is inside a git repository: $tmp" >&2; exit 2; fi

# --- helpers -----------------------------------------------------------------
native() { if [ -n "$win" ]; then cygpath -w -- "$1"; else printf '%s\n' "$1"; fi; } # as Claude Code writes a path
listed_as() { if [ -n "$win" ]; then cygpath -m -- "$1"; else printf '%s\n' "$1"; fi; } # as projects.txt holds it
FX=ok out='' err='' rc=0 rep=''
sec() { FX=ok; [ -f "$RS" ] || FX='scratch-report.sh is missing'; }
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
  [ "$FX" = ok ] || return 1
  while ! "$@" >/dev/null 2>&1; do n=$((n - 1)); [ "$n" -gt 0 ] || return 1; sleep 0.1; done
}
ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000'; }
run() { out=$("$@" 2>"$H/err"); rc=$?; err=$(cat "$H/err"); }
new_repo() {
  mkdir -p "$1" && git -C "$1" init -q -b main && git -C "$1" config user.name 'Report fixture' &&
    git -C "$1" config user.email 'report@example.invalid' && git -C "$1" config core.autocrlf false
}
commit() { git -C "$1" add -A && git -C "$1" commit -q --allow-empty -m fixture; }
project() { # project <folder>: a repository with one saved file; *.log and ign/ are ignored
  { new_repo "$1" && echo saved > "$1/saved.txt" && printf '*.log\nign/\n' > "$1/.gitignore" && commit "$1"; } >/dev/null 2>&1 || broken "fixture: $1"
}
inside() { case "$1" in "$tmp"/*) return 0 ;; esac; return 1; }
# begin <part>: a home of its own. P: a project of projects.txt. L: the
# Lodestar repository with a copy of the scripts. O: a repository that is not in
# projects.txt. N: a folder in no repository. ORCA: the Orca profiles.
begin() {
  H="$tmp/$1"; mkdir -p "$H/home/.claude" "$H/home/.lodestar" "$H/profile" "$H/tmp" "$H/roaming" "$H/config" "$H/plain"; : > "$H/pids"
  export HOME="$H/home" LODESTAR_INBOX="$H/home/.lodestar" CLAUDE_SETTINGS="$H/home/.claude/settings.json" CLAUDE_CONFIG_DIR="$H/profile"
  export TMPDIR="$H/tmp" XDG_CONFIG_HOME="$H/config" LODESTAR_SCRATCH_ROOT="$H/root" CLAUDE_CODE_SESSION_ID=session-main
  APPDATA=$(native "$H/roaming"); export APPDATA
  if [ -n "$win" ]; then USERPROFILE=$(cygpath -w "$HOME"); export USERPROFILE; ORCA=$H/roaming
  elif [ "$(uname -s)" = Darwin ]; then ORCA="$HOME/Library/Application Support"; else ORCA=$H/config; fi
  ORCA=$ORCA/orca/claude-profiles
  local v; for v in "$HOME" "$LODESTAR_INBOX" "$CLAUDE_CONFIG_DIR" "$XDG_CONFIG_HOME" "$LODESTAR_SCRATCH_ROOT" "$TMPDIR" "$ORCA"; do
    inside "$v" || { echo "FAIL LR18 unsafe path outside the temp folder: $v"; exit 3; }
  done
  P=$H/app L=$H/lodestar O=$H/other N=$H/plain CWD='' LOG="$HOME/.claude/projects/p/main.jsonl" REP=$LODESTAR_INBOX/scratch-report.txt
  RS=$L/enforcement/agents/claude/global/scratch-report.sh
  mkdir -p "$L/enforcement/agents/claude"; cp -R "$here/agents/claude/global" "$L/enforcement/agents/claude/"; : > "$L/enforcement/bootstrap.sh"
  sec; project "$P"; project "$L"
  listed_as "$P" > "$LODESTAR_INBOX/projects.txt"
  date +%F > "$LODESTAR_INBOX/gh-sweep.txt" # the daily GitHub sweep ran already
}
iso() { perl -MPOSIX -e 'print strftime("%Y-%m-%dT%H:%M:%S.000Z", gmtime(time - 86400 * $ARGV[0]))' "$1"; }
aged() { perl -e '$t = time - 86400 * shift; utime $t, $t, @ARGV' "$1" "${@:2}"; } # aged <days> <file>...: sets the file time
put() { mkdir -p "$(dirname "$1")"; printf '%s\n' "${2:-x}" > "$1"; }
# record <days ago> <tool> <input JSON> <result JSON or null>: the two lines of a call in LOG
calls=0
record() {
  calls=$((calls + 1)); mkdir -p "$(dirname "$LOG")"
  MSYS2_ARG_CONV_EXCL='*' jq -nc --arg d "$(iso "$1")" --arg n "$2" --argjson i "$3" --argjson r "$4" --arg c "$(native "${CWD:-$P}")" --arg id "toolu_$calls" '
    {type: "assistant", timestamp: $d, cwd: $c, sessionId: "s", message: {content: [{type: "tool_use", id: $id, name: $n, input: $i}]}},
    (if $r == null then empty else {type: "user", timestamp: $d, cwd: $c, sessionId: "s", message: {content: [{type: "tool_result", tool_use_id: $id}]}, toolUseResult: $r} end)' |
    tr -d '\r' >> "$LOG"
}
wrote() { # wrote <path> [days ago] [create|update|none]: a Write call and its result
  local f; f=$(MSYS2_ARG_CONV_EXCL='*' jq -nc --arg f "$(native "$1")" --arg t "${3:-create}" '{i: {file_path: $f, content: "SECRETCONTENT"}, r: (if $t == "none" then null else {type: $t, filePath: $f} end)}')
  record "${2:-1}" Write "$(jq -c .i <<<"$f")" "$(jq -c .r <<<"$f")"
}
typed() { record "${2:-1}" Bash "$(MSYS2_ARG_CONV_EXCL='*' jq -nc --arg c "$1" '{command: $c}')" '{"stdout":"","stderr":""}'; } # typed <command> [days ago]
made() { put "$1"; wrote "$@"; }
damage() { mkdir -p "$(dirname "$1")"; printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"x' '{"type":"user","message":{"content":"end"}}' >> "$1"; } # a cut line that is not the last one
report_sh() { (cd "$L" && PATH="${WITH:-$PATH}" bash "$RS" "$@"); }
mkrep() { run report_sh make; readrep; }
readrep() { rep=$(tr -d '\r' < "$REP" 2>/dev/null); }
started() { run eval '(cd "$L" && CLAUDE_PROJECT_DIR=$L PATH="${WITH:-$PATH}" bash "$L/enforcement/agents/claude/global/check-readiness.sh" <<< "{\"session_id\":\"s\"}")'; }
wipe() { rm -rf "$LODESTAR_INBOX"/scratch-report*; }
said() { grep -qiE -- "$1" <<<"$out"; }
good() { [ -s "$REP" ] && [ -n "$rep" ]; }
times() { grep -cF -- "$1" <<<"$rep"; }
has() { good && grep -qF -- "$1" <<<"$rep"; }
hasnt() { good && ! grep -qF -- "$1" <<<"$rep"; }
# in_list <made|written|work|scratch> <text>: on one line of the report only, in that list
in_list() {
  good && [ "$(times "$2")" = 1 ] && LIST=$1 TEXT=$2 awk '{ l = tolower($0) }
    l ~ /made by an agent/ { s = "made" } l ~ /written by an agent/ { s = "written" }
    l ~ /not committed yet/ { s = "work" } l ~ /scratch folders left over/ { s = "scratch" }
    index($0, ENVIRON["TEXT"]) && s == ENVIRON["LIST"] { f = 1 } END { exit !f }' <<<"$rep"
}
top() { good && head -n 20 <<<"$rep" | grep -qiE -- "$1"; }
line_with() { grep -iE -- "$1" <<<"$2" | grep -qE "(^|[^0-9])$3([^0-9]|\$)"; } # line_with <regex> <text> <number>
# slow_git <seconds> [more commands]: a git that writes a mark and waits in "slowproj"
slow_git() {
  mkdir -p "$H/slow"; : > "$H/gitcalls"
  printf '#!%s\ncase "$PWD $*" in *slowproj*) echo x >> "%s/gitcalls"; %s ;; esac\nexec "%s" "$@"\n' "$(command -v bash)" "$H" "$1" "$(command -v git)" > "$H/slow/git"
  chmod +x "$H/slow/git"; WITH=$H/slow:$PATH
}
age_report() { # age_report <days>: everything the report keeps was written that much earlier
  local f
  while IFS= read -r f; do
    perl -MPOSIX -MTime::Local -i -pe 'BEGIN { $n = 86400 * shift } s/\b(1[0-9]{9})\b/$1 - $n/ge; s/\b(20\d\d)-(\d\d)-(\d\d)(?=\b|T)/strftime("%Y-%m-%d", gmtime(timegm(0, 0, 12, $3, $2 - 1, $1) - $n))/ge' "$1" "$f"
    aged "$1" "$f"
  done < <(find "$LODESTAR_INBOX" -name 'scratch-report*' -type f)
}
fresh_report() { [ -s "$REP" ] && [ -n "$(find "$REP" -mmin -60)" ]; }
idle() { [ ! -e "$LODESTAR_INBOX/scratch-report.lock" ]; }

# --- LR10 --------------------------------------------------------------------
part_records() {
  begin records; local own=$LOG
  made "$N/from-home.txt"
  for n in 1 2 3 4 5 6 7; do typed "echo x > rel-$n.txt"; done
  LOG="$HOME/.claude/projects/p/5e55/subagents/agent-1.jsonl"; made "$N/from-subagent.txt"
  LOG="$CLAUDE_CONFIG_DIR/projects/p/a.jsonl"; made "$N/from-config-dir.txt"
  LOG="$ORCA/one/home/projects/p/a.jsonl"; made "$N/from-orca.txt"
  LOG="$H/moved/p/a.jsonl"; made "$N/from-link.txt"
  mkdir -p "$ORCA/two/home" "$ORCA/three/home"
  if [ -n "$win" ]; then link() { cmd //c mklink //J "$(cygpath -w "$2")" "$(cygpath -w "$1")" >/dev/null 2>&1; }; else link() { ln -s "$1" "$2"; }; fi
  link "$H/moved" "$ORCA/two/home/projects"; link "$HOME/.claude/projects" "$ORCA/three/home/projects"
  { [ -L "$ORCA/two/home/projects" ] && [ -L "$ORCA/three/home/projects" ]; } || broken 'fixture: links'
  LOG=$own; made "$N/too-old.txt" 9; made "$N/six-days.txt" 6
  mkrep
  t 'LR10 make writes a report' good
  t 'LR10 it reads ~/.claude' has from-home.txt
  t 'LR10 it reads subagents' has from-subagent.txt
  t 'LR10 it reads $CLAUDE_CONFIG_DIR' has from-config-dir.txt
  t 'LR10 it reads the Orca profiles' has from-orca.txt
  t 'LR10 it follows a link' has from-link.txt
  t 'LR10 a folder that two profiles share is read once' eval 'good && line_with "relative|variable" "$rep" 7'
  t 'LR10 the first report takes 7 days: a call of 6 days ago' has six-days.txt
  t 'LR10 and not one of 9 days ago' hasnt too-old.txt
  t 'LR18 the report names no path outside the temp folder' eval 'has from-home.txt && hasnt "$(listed_as "$here")" && hasnt "$(native "$here")"'
  t 'LR18 test.sh runs this file' grep -q '^bash "$here/test-scratch-report.sh" || failed=1' "$here/test.sh"
}

# --- LR11 --------------------------------------------------------------------
part_lists() {
  begin lists; project "$O"
  made "$N/made.txt"; made "$N/updated.txt" 1 update; made "$N/no-result.txt" 1 none
  wrote "$N/gone.txt"
  made "$P/made.log"; made "$P/ign/deep.txt"; made "$O/other.log"; made "$P/committed.txt"; made "$O/kept.txt"
  commit "$P" >/dev/null 2>&1; commit "$O" >/dev/null 2>&1
  made "$H/root/active/x-1/in-scratch.txt"
  put "$N/arrow.txt"; typed "ls -la > $N/arrow.txt"
  put "$N/with space.txt"; typed "cd src && ls > \"$N/with space.txt\""
  put "$P/arrow.log"; typed "ls > '$P/arrow.log'"
  put "$N/append.txt"; typed "echo x >> $N/append.txt"
  put "$N/quoted.txt"; typed "echo 'a > $N/quoted.txt'"
  typed "ls > $N/arrow-gone.txt"
  put "$O/tracked-arrow.txt"; commit "$O" >/dev/null 2>&1; typed "ls > $O/tracked-arrow.txt"
  put "$H/root/active/x-1/arrow-scratch.txt"; typed "ls > $H/root/active/x-1/arrow-scratch.txt"
  put "$N/relative.txt"; CWD=$N; typed 'ls > relative.txt'; typed 'ls > "$OUT/variable.txt"'; typed 'ls > ./relative.txt'; CWD=''
  mkdir -p "$N/a-folder"; wrote "$N/a-folder"
  printf '%s\n' "$(listed_as "$H/root")" > "$LODESTAR_INBOX/scratch-roots.txt"
  mkrep
  t 'LR11 a file made with Write is in "made by an agent"' in_list made made.txt
  t 'LR11 also one that git ignores in a project' in_list made made.log
  t 'LR11 also one in an ignored folder' in_list made deep.txt
  t 'LR11 also one that git ignores in a repository not in projects.txt' in_list made other.log
  t 'LR11 a file that was there before (update) is not' eval 'has made.txt && hasnt updated.txt'
  t 'LR11 a call without a result is not' eval 'has made.txt && hasnt no-result.txt'
  t 'LR11 a file that is gone is not' eval 'has made.txt && hasnt gone.txt'
  t 'LR11 a folder at the path is not' eval 'has made.txt && hasnt a-folder'
  t 'LR11 a file in a scratch root is not' eval 'has made.txt && hasnt in-scratch.txt'
  t 'LR11 a tracked file of a project is not' eval 'has made.txt && hasnt committed.txt'
  t 'LR11 LR12 a tracked file of another repository is in no list' eval 'has made.txt && hasnt kept.txt && hasnt tracked-arrow.txt'
  t 'LR11 a full path behind > is in "written by an agent"' in_list written arrow.txt
  t 'LR11 also with a space in quotes' in_list written 'with space.txt'
  t 'LR11 also an ignored one' in_list written arrow.log
  t 'LR11 a file written with >> is not' eval 'has arrow.txt && hasnt append.txt'
  t 'LR11 a > inside quotes writes nothing' eval 'has arrow.txt && hasnt quoted.txt'
  t 'LR11 a target of > that is gone is not' eval 'has arrow.txt && hasnt arrow-gone.txt'
  t 'LR11 a target of > in a scratch root is not' eval 'has arrow.txt && hasnt arrow-scratch.txt'
  t 'LR11 relative and variable targets are not listed' eval 'has arrow.txt && hasnt relative.txt && hasnt variable.txt'
  t 'LR11 they are counted' eval 'good && line_with "relative|variable" "$rep" 3'
}

# --- LR12 --------------------------------------------------------------------
part_work() {
  begin work; project "$O"; local old young
  git -C "$P" worktree add -q "$H/tree" -b side >/dev/null 2>&1 || broken 'fixture: worktree'
  git -C "$O" worktree add -q "$H/otree" -b side >/dev/null 2>&1 || broken 'fixture: second worktree'
  put "$P/plain-wip.txt"; put "$P/old-wip.txt"; aged 20 "$P/old-wip.txt"; put "$P/quiet.log"; echo two > "$P/saved.txt"
  put "$L/lodestar-wip.txt"; put "$H/tree/tree-wip.txt"
  made "$P/agent-wip.txt"; put "$P/arrow-wip.txt"; typed "ls > $P/arrow-wip.txt"
  made "$O/agent-other.txt"; put "$O/arrow-other.txt"; typed "ls > $O/arrow-other.txt"; made "$H/otree/agent-otree.txt"
  put "$O/unnamed.txt"
  scratch() { (cd "$P" && bash "$L/enforcement/agents/claude/global/scratch.sh" new "$1"); }
  old=$(basename "$(scratch left-old)"); young=$(basename "$(scratch left-young)")
  case $old:$young in left-old*:left-young*) ;; *) broken 'fixture: scratch folders' ;; esac
  jq -c --arg i "$old" 'if .id == $i then .created -= 8 * 86400 else . end' "$H/root/ledger.jsonl" | tr -d '\r' > "$H/ledger.new" && cat "$H/ledger.new" > "$H/root/ledger.jsonl"
  mkrep
  t 'LR12 an untracked file of a project is in "not committed yet"' in_list work plain-wip.txt
  t 'LR12 also in the Lodestar repository' in_list work lodestar-wip.txt
  t 'LR12 also in a worktree of a project' in_list work tree-wip.txt
  t 'LR12 also when an agent made it with Write, in this list only' in_list work agent-wip.txt
  t 'LR12 also when it was written with >, in this list only' in_list work arrow-wip.txt
  t 'LR12 one that did not change in the period is not listed' eval 'has lodestar-wip.txt && hasnt old-wip.txt'
  t 'LR12 an ignored file that no record names is not listed' eval 'has lodestar-wip.txt && hasnt quiet.log'
  t 'LR12 a tracked file with changes is not listed' eval 'has lodestar-wip.txt && hasnt saved.txt'
  t 'LR12 another repository: a file named by Write' in_list work agent-other.txt
  t 'LR12 another repository: a file named by >' in_list work arrow-other.txt
  t 'LR12 a worktree of another repository: a file named by Write' in_list work agent-otree.txt
  t 'LR12 another repository: a file that no record names is not listed' eval 'has agent-other.txt && hasnt unnamed.txt'
  t 'LR12 a scratch folder active for 8 days is in "scratch folders left over"' in_list scratch "$old"
  t 'LR12 a new scratch folder is not' eval 'has "$old" && hasnt "$young"'
  t 'LR13 a folder is listed with its day' eval 'has "$old" && grep -F "$old" <<<"$rep" | grep -qE "20[0-9]{2}-[0-9]{2}-[0-9]{2}"'
  # Without its path: a random id such as ...-1234567b would read as a size.
  t 'LR13 and without a size' eval 'has "$old" && ! grep -F "$old" <<<"$rep" | sed "s|[^ ]*$old||" | grep -qiE "[0-9] ?(bytes?|b|kb|mb|kib|mib|k|m)([^a-z0-9]|$)"'
}

# --- LR13 --------------------------------------------------------------------
part_shape() {
  begin shape; local day shown more
  made "$P/.ai/note.md"; put "$P/.ai/handoff.log"; wrote "$P/.ai/handoff.log"
  made "$HOME/.claude/plans/plan-home.md"; made "$CLAUDE_CONFIG_DIR/plans/plan-config.md"; made "$ORCA/one/home/plans/plan-orca.md"
  mkdir -p "$N"; head -c 1234 /dev/zero | tr '\0' x > "$N/sized.txt"; aged 3 "$N/sized.txt"; wrote "$N/sized.txt" 3
  day=$(perl -MPOSIX -e '$t = (stat shift)[9]; print strftime("%Y-%m-%d", localtime $t), "|", strftime("%Y-%m-%d", gmtime $t)' "$N/sized.txt")
  made "$N/both.txt"; typed "ls > $N/both.txt"; wrote "$N/both.txt" 2
  put "$P/project-wip.txt"
  project "$H/many"; listed_as "$H/many" >> "$LODESTAR_INBOX/projects.txt"
  for n in $(seq 10 54); do echo x > "$H/many/many-$n.txt"; done
  if [ -n "$win" ]; then
    put "$N/spelled.txt"; wrote "$N/spelled.txt"; typed "ls > $(cygpath -u "$(cygpath -m "$N")")/spelled.txt"
    typed "ls > '$(cygpath -w "$N")\\spelled.txt'"; typed "ls > $(cygpath -m "$N")/spelled.txt"
  else
    put "$P/$(printf 'esc\033[31mname.txt')"; put "$P/$(printf 'first\nsecond.txt')"
  fi
  mkrep
  t 'LR13 .ai files of a project are not listed' eval 'has both.txt && hasnt note.md && hasnt handoff.log'
  t 'LR13 files in a Claude profile are not listed' eval 'has both.txt && hasnt plan-home.md && hasnt plan-config.md && hasnt plan-orca.md'
  t 'LR13 a file named by Write twice and by > is listed once' in_list made both.txt
  t 'LR13 a path is shown in full' eval 'good && tr "\\\\" / <<<"$rep" | grep -qF "shape/plain/sized.txt"'
  t 'LR13 a file is shown with its size' eval 'has sized.txt && grep -F sized.txt <<<"$rep" | grep -qE "1[.,]?234|1[.,]2"'
  t 'LR13 and with its day' eval 'has sized.txt && grep -F sized.txt <<<"$rep" | grep -qE "$day"'
  t 'LR13 items in no project stand under "no project"' eval 'has sized.txt && grep -qi "no project" <<<"$rep"'
  t 'LR13 the others under their project' eval 'has project-wip.txt && grep -v "wip\.txt" <<<"$rep" | grep -qE "(^|[^a-z])app([^a-z]|$)"'
  shown=$(grep -cE 'many-[0-9]{2}\.txt' <<<"$rep"); more=$(grep -oiE 'and [0-9]+ more' <<<"$rep" | head -n 1 | tr -dc 0-9)
  t 'LR13 at most 40 lines per project, then "and N more"' eval 'good && [ "$shown" -gt 0 ] && [ "$shown" -le 40 ] && [ "$((shown + ${more:-0}))" = 45 ]'
  if [ -n "$win" ]; then
    t 'LR13 three spellings of one file count as one' in_list made spelled.txt
    case $N in
      /tmp/*) t 'LR13 the /tmp spelling counts too' eval 'grep -qF "ls > /tmp/" "$LOG" && in_list made spelled.txt' ;;
      *) skip 'LR13 the /tmp spelling' 'the temp folder of this run is not below /tmp' ;;
    esac
    skip 'LR13 control characters in a name' 'Windows does not allow them'
  else
    t 'LR13 control characters in a name are escaped' eval 'good && grep -q "esc.*31mname\.txt" <<<"$rep" && ! grep -q "$(printf "\033")" <<<"$rep"'
    t 'LR13 a line break in a name is escaped' eval 'good && grep -q "first.*second\.txt" <<<"$rep"'
  fi
}
part_readers() {
  begin readers; local n one
  for n in 01 02 03 04 05 06 07 08 09 10 11 12; do
    LOG="$HOME/.claude/projects/p$n/a.jsonl"; made "$N/reader-$n.txt"; put "$N/reader-arrow-$n.txt"; typed "ls > $N/reader-arrow-$n.txt"
    # Long lines: writes of several readers into one pipe would mix.
    perl -e 'for (1 .. 40) { print "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"tool_use Write > ", "x" x 20000, "\"}]}}\n" }' >> "$LOG"
    wrote "$N/reader-$n.txt" 2
  done
  same_part() { grep -vE '[0-9]{2}:[0-9]{2}' <<<"$rep"; } # a line with a time of day may differ
  export LODESTAR_REPORT_READERS=1; mkrep; one=$(same_part)
  t 'LR13 one reader finds every file' eval 'good && [ "$(times reader-)" = 24 ]'
  wipe; export LODESTAR_REPORT_READERS=6; mkrep; unset LODESTAR_REPORT_READERS
  t 'LR13 the report is the same with 6 readers' eval 'good && [ -n "$one" ] && [ "$one" = "$(same_part)" ]'
}

# --- LR14 --------------------------------------------------------------------
part_safe() {
  begin safe; local name before index G=$L/enforcement/agents/claude/global
  mv "$G/scratch.sh" "$G/scratch-real.sh"
  printf '#!/usr/bin/env bash\necho "called $*" >> "%s/scratch-calls"\nexec bash "%s/scratch-real.sh" "$@"\n' "$H" "$G" > "$G/scratch.sh"
  mkdir -p "$H/net"
  for name in curl wget gh ssh scp nc rsync; do printf '#!/bin/sh\necho %s >> "%s/sent"\nexit 1\n' "$name" "$H" > "$H/net/$name"; chmod +x "$H/net/$name"; done
  made "$N/made.txt"; put "$N/arrow.txt"; typed "echo SECRETCOMMAND > $N/arrow.txt"; put "$P/wip.txt" SECRETCONTENT
  commit "$L" >/dev/null 2>&1
  # Another file time makes "git status" want to write the index again.
  aged 1 "$P/saved.txt" "$L/saved.txt"
  all() {
    (cd "$H" && find home profile roaming config plain app lodestar -name 'scratch-report*' -path 'home/.lodestar/*' -prune -o -print | LC_ALL=C sort
      find home profile roaming config plain app lodestar -name 'scratch-report*' -path 'home/.lodestar/*' -prune -o -type f -exec cksum {} + | LC_ALL=C sort)
  }
  index=$(cksum < "$P/.git/index"; cksum < "$L/.git/index"); before=$(all)
  WITH=$H/net:$PATH; mkrep
  t 'LR14 the git index stays byte for byte the same' eval 'has wip.txt && [ "$index" = "$(cksum < "$P/.git/index"; cksum < "$L/.git/index")" ]'
  t 'LR14 nothing else changes' eval 'has wip.txt && [ "$before" = "$(all)" ]'
  t 'LR14 no temp file stays behind' eval 'good && [ -z "$(ls -A "$H/tmp")" ]'
  t 'LR14 it sends nothing' eval 'good && [ ! -e "$H/sent" ]'
  t 'LR14 no file content and no command text in its files' eval 'has arrow.txt && has made.txt && ! grep -rqE "SECRET(CONTENT|COMMAND)" "$LODESTAR_INBOX"'
  t 'LR14 it does not run "scratch.sh list"' eval 'good && ! grep -q "called list" "$H/scratch-calls"'
}

# --- LR15 --------------------------------------------------------------------
part_gaps() {
  begin gaps; local own=$LOG
  LOG="$HOME/.claude/projects/p/unfinished.jsonl"; made "$N/before-end.txt"; printf '%s' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_pa' >> "$LOG"
  mkdir -p "$H/not-git"; for n in "$H/gone-1" "$H/gone-2" "$H/not-git"; do listed_as "$n" >> "$LODESTAR_INBOX/projects.txt"; done
  mkrep
  t 'LR15 gone folders and one without git: counted on one line' eval 'good && [ "$(grep -cE "gone-[12]|not-git" <<<"$rep")" -le 1 ] && line_with "gone|not git|no longer|without git" "$rep" 3'
  t 'LR15 the lines before an unfinished last line are read' has before-end.txt
  t 'LR15 an unfinished last line is no gap' eval 'good && ! grep -iE "damaged|unfinished\.jsonl" <<<"$rep" | grep -qE "[1-9]|unfinished"'

  LOG="$HOME/.claude/projects/p/hurt.jsonl"; made "$N/above.txt"; damage "$LOG"; made "$N/below.txt"; LOG=$own
  mkrep
  t 'LR15 a damaged record is named at the top' top 'damaged|hurt\.jsonl'
  t 'LR15 the other records of that file count' eval 'has above.txt && has below.txt'
  project "$H/badproj"; echo garbage > "$H/badproj/.git/index"; listed_as "$H/badproj" >> "$LODESTAR_INBOX/projects.txt"; put "$P/after-bad.txt"
  mkrep
  t 'LR15 a project git cannot read is named at the top' top badproj
  t 'LR15 the other projects are in the report' has after-bad.txt
  if [ -n "$win" ] || [ "$(id -u)" = 0 ]; then skip 'LR15 a profile that cannot be read' 'needs file permissions'
  else
    mkdir -p "$ORCA/locked/home/projects/p"; chmod 000 "$ORCA/locked/home/projects"; mkrep; chmod 755 "$ORCA/locked/home/projects"
    t 'LR15 a profile that cannot be read is named at the top' top locked
  fi

  # Nothing to list, but a gap.
  rm -rf "$HOME/.claude/projects" "$H/badproj" "$P/after-bad.txt"; wipe
  listed_as "$P" > "$LODESTAR_INBOX/projects.txt"; damage "$HOME/.claude/projects/p/hurt.jsonl"; mkrep
  t 'LR15 with a gap it never says that nothing is left' eval 'top "damaged|hurt\.jsonl" && ! grep -qiE "nothing (is |was )?(left|found|to )|no leftovers|all clean" <<<"$rep"'
}
part_limits() {
  begin limits; local n start took
  project "$H/slowproj"; listed_as "$H/slowproj" >> "$LODESTAR_INBOX/projects.txt"; put "$P/quick.txt"
  slow_git 'exec sleep 40'; export LODESTAR_REPORT_PROJECT_LIMIT=2
  start=$(ms); mkrep; took=$(( $(ms) - start ))
  t "LR15 a project over its limit is given up (${took} ms)" eval 'good && [ -s "$H/gitcalls" ] && [ "$took" -lt 30000 ]'
  t 'LR15 it is named at the top' top slowproj
  t 'LR15 the other projects are in the report' has quick.txt
  if [ -n "$win" ]; then skip 'LR15 the limit without a timeout program' 'needs a PATH of links'
  else
    mkdir -p "$H/bin"; local IFS=:; for n in $PATH; do [ ! -d "$n" ] || ln -s "$n"/* "$H/bin/" 2>/dev/null; done; unset IFS
    rm -f "$H/bin/timeout" "$H/bin/gtimeout"; wipe; bash=$(command -v bash)
    start=$(ms); run eval '(cd "$L" && PATH="$H/slow:$H/bin" "$bash" "$RS" make)'; took=$(( $(ms) - start )); readrep
    t "LR15 the limit holds without a timeout program (${took} ms)" eval '[ "$took" -lt 30000 ] && top slowproj && has quick.txt'
  fi
  unset LODESTAR_REPORT_PROJECT_LIMIT; WITH=''; listed_as "$P" > "$LODESTAR_INBOX/projects.txt"; wipe

  # About 120 MB of calls: one reader cannot parse them in a second.
  mkdir -p "$HOME/.claude/projects/big"
  perl -e '$l = "{\"type\":\"assistant\",\"timestamp\":\"$ARGV[0]\",\"cwd\":\"/x\",\"sessionId\":\"s\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"id\":\"t\",\"name\":\"Write\",\"input\":{\"file_path\":\"/none/x\",\"content\":\"" . ("a > b " x 30) . "\"}}]}}\n"; $b = $l x 1000; print $b for 1 .. int(120e6 / length $b)' "$(iso 1)" > "$HOME/.claude/projects/big/a.jsonl"
  export LODESTAR_REPORT_READ_LIMIT=1 LODESTAR_REPORT_READERS=1; start=$(ms); mkrep; took=$(( $(ms) - start )); unset LODESTAR_REPORT_READ_LIMIT LODESTAR_REPORT_READERS
  t "LR15 the time limit of the records holds (${took} ms)" eval 'good && [ "$took" -lt 25000 ]'
  t 'LR15 a limit that was reached is named at the top' top 'limit|time|seconds'
  t 'LR15 the projects are still in the report' has quick.txt
}

# --- The period, LR16 --------------------------------------------------------
part_period() {
  begin period
  made "$N/day-05.txt" 5; made "$N/day-10.txt" 10; made "$N/day-18.txt" 18; made "$N/day-26.txt" 26; made "$N/day-40.txt" 40
  put "$P/wip-10.txt"; aged 10 "$P/wip-10.txt"
  mkrep; t 'LR10 the first report takes 7 days' eval 'has day-05.txt && hasnt day-10.txt && hasnt wip-10.txt'
  mkrep; t 'LR10 a report right after it takes 7 days too' eval 'has day-05.txt && hasnt day-10.txt'
  age_report 12; mkrep
  t 'LR10 the period starts when the last report started' eval 'has day-10.txt && has wip-10.txt && hasnt day-18.txt'
  # A report with a gap in the records does not move the start.
  age_report 12; damage "$HOME/.claude/projects/p/hurt.jsonl"; mkrep; age_report 8; mkrep
  t 'LR10 a report with a gap in the records does not count for the period' eval 'has day-18.txt && hasnt day-26.txt'
  rm -f "$HOME/.claude/projects/p/hurt.jsonl"; mkrep; age_report 60; mkrep
  t 'LR10 the period is 30 days at most' eval 'has day-26.txt && hasnt day-40.txt'
}
part_killed() {
  begin killed; local before group
  project "$H/slowproj"; listed_as "$H/slowproj" >> "$LODESTAR_INBOX/projects.txt"; put "$P/wip.txt"
  shot() { # a make that is killed while it looks at a project
    slow_git 'sleep 30'
    [ "$FX" = ok ] || return 0
    (cd "$L" && PATH=$WITH exec perl -e 'setpgrp(0, 0); exec @ARGV' bash "$RS" make) >/dev/null 2>&1 &
    group=$!; echo "$group" >> "$H/pids"
    until_ok 300 test -s "$H/gitcalls" || broken 'make did not come to the project'
    kill -9 -- "-$group" 2>/dev/null || kill -9 "$group"; wait "$group" 2>/dev/null
    WITH=''
  }
  lock=$LODESTAR_INBOX/scratch-report.lock
  mkrep; before=$(cksum < "$REP" 2>/dev/null); shot
  t 'LR16 a killed run leaves the old report whole' eval 'good && [ "$before" = "$(cksum < "$REP")" ]'
  t 'LR16 it leaves its lock' test -e "$lock"

  sec; wipe; shot; started; sleep 3
  failed_try() { grep -iE 'scratch-report[^ ]*log' <<<"$out"; }
  t 'LR16 a new lock: no second run starts' eval '[ "$rc" = 0 ] && [ -e "$lock" ] && [ ! -e "$REP" ]'
  t 'LR16 and no word of a failed try while a run may be at work' eval '[ "$rc" = 0 ] && [ -e "$lock" ] && [ -z "$(failed_try)" ]'
  aged 2 "$lock"; started
  t 'LR16 a left-over lock: one line says so, with the path of the log' eval '[ "$rc" = 0 ] && [ "$(failed_try | wc -l)" -eq 1 ]'
  t 'LR16 and it tries again' until_ok 450 fresh_report
  t 'LR16 the new run takes its lock away' until_ok 50 idle
  started; t 'LR16 after a good report it does not say so again' eval '[ "$rc" = 0 ] && fresh_report && [ -z "$(failed_try)" ]'
}
part_start() {
  begin start; local start took once
  project "$H/slowproj"; listed_as "$H/slowproj" >> "$LODESTAR_INBOX/projects.txt"; put "$P/wip.txt"
  done_now() { fresh_report && idle; }
  slow_git "[ -e '$H/waited' ] || { : > '$H/waited'; sleep 12; }" # only once
  start=$(ms); started; took=$(( $(ms) - start )); there=; [ ! -e "$REP" ] || there=1
  t 'LR16 a session start in the Lodestar repository starts make' until_ok 900 done_now
  t "LR16 it does not wait for it (${took} ms)" eval 'fresh_report && [ "$rc" = 0 ] && [ -z "$there" ] && [ "$took" -lt 10000 ]'
  # The number of git calls in one project shows how many reports were made.
  sec; wipe; slow_git 'sleep 1'; mkrep; once=$(wc -l < "$H/gitcalls"); wipe; slow_git 'sleep 1'
  if [ "$FX" = ok ]; then started & started & wait; fi
  until_ok 600 done_now; sleep 1
  t 'LR16 two starts at once make one report' eval 'done_now && [ "$once" -gt 0 ] && [ "$(wc -l < "$H/gitcalls")" -eq "$once" ]'
  WITH=''
  sec; age_report 8; started; t 'LR16 a report of 8 days ago: a new one is made' until_ok 450 done_now
  renewed=; done_now && renewed=1
  age_report 3; started; sleep 4; t 'LR16 a report of 3 days ago: none is made' eval '[ -n "$renewed" ] && [ "$rc" = 0 ] && idle && ! fresh_report'
  age_report 8; (cd "$P" && CLAUDE_PROJECT_DIR=$P bash "$L/enforcement/agents/claude/global/check-readiness.sh" <<< '{"session_id":"s"}' >/dev/null 2>&1); sleep 4
  t 'LR16 a session start in another project makes none' eval '[ -n "$renewed" ] && idle && ! fresh_report'
}

# --- LR17 --------------------------------------------------------------------
part_show() {
  begin show; local n
  made "$N/item-1.txt"; made "$N/item-2.txt"; made "$N/item-3.txt"
  for n in $(seq 10 64); do echo x > "$P/wip-$n.txt"; done
  for n in $(seq 10 34); do damage "$HOME/.claude/projects/p/hurt-$n.jsonl"; done
  mkrep; good || broken 'make wrote no report'
  run eval '(cd "$P" && CLAUDE_PROJECT_DIR=$P bash "$L/enforcement/agents/claude/global/check-readiness.sh" <<< "{\"session_id\":\"s\"}")'
  elsewhere=$out
  run report_sh session; first=$out
  shown() { [ "$rc" = 0 ] && [ -n "$first" ]; }
  t 'LR17 the next session start shows the report' eval 'shown && said "scratch-report\.txt"'
  t 'LR17 in the Lodestar repository only' eval 'shown && ! grep -q "scratch-report" <<<"$elsewhere"'
  t 'LR17 at most 30 lines' eval 'shown && [ "$(wc -l <<<"$first")" -le 30 ]'
  t 'LR17 the total of each list' eval 'shown && line_with "made by an agent" "$first" 3 && line_with "not committed yet" "$first" 55'
  t 'LR17 one line with the count of a kind of gap' eval 'shown && line_with "damaged|record" "$first" 25 && [ "$(grep -c "hurt-" <<<"$first")" -le 1 ]'
  t 'LR17 items, then "and N more"' eval 'shown && grep -qE "(item|wip)-[0-9]+\.txt" <<<"$first" && said "and [0-9]+ more"'
  t 'LR17 the path of the whole file' eval 'shown && tr "\\\\" / <<<"$first" | grep -qF ".lodestar/scratch-report.txt"'
  t 'LR17 it says: tell the owner, delete nothing without their word' eval 'shown && said "owner" && said "delete nothing"'
  t 'LR17 it says: no path or project name in a commit, a PR or a tracked file' eval 'shown && said "commit" && said "PR|pull request" && said "tracked"'
  run report_sh session; t 'LR17 it is shown once' eval '[ -n "$first" ] && [ "$rc" = 0 ] && [ -z "$out" ]'

  sec; mkrep; started; t 'LR17 check-readiness.sh shows the next one' eval 'said "scratch-report\.txt" && said "delete nothing"'
  rm -rf "$HOME/.claude/projects" "$P"/wip-*.txt; rm -f "$N"/item-*; wipe; mkrep; run report_sh session
  t 'LR17 an empty report without gaps is not shown' eval '[ -n "$first" ] && good && [ "$rc" = 0 ] && [ -z "$out" ]'
  damage "$HOME/.claude/projects/p/hurt.jsonl"; mkrep; run report_sh session
  t 'LR17 an empty report with a gap is shown' eval '[ "$rc" = 0 ] && said "damaged|record"'
}

# --- run ---------------------------------------------------------------------
one() { ( trap - EXIT; "part_$1"; echo "END $1" ) > "$tmp/$1.out" 2> "$tmp/$1.err"; }
report() {
  grep -v "^END $1\$" "$tmp/$1.out" | sed "s/^/[$1] /"
  grep -q "^END $1\$" "$tmp/$1.out" || { echo "[$1] FAIL the part stopped before its end"; tail -n 5 "$tmp/$1.err"; echo "FAIL" >> "$tmp/$1.out"; }
  shown_parts="$shown_parts $1"
}
shown_parts=
if [ $# -gt 0 ]; then
  case " $parts $last_part " in *" $1 "*) ;; *) echo "Unknown part: $1. Parts: $parts $last_part" >&2; exit 2 ;; esac
  one "$1"; report "$1"
else
  for p in $parts; do
    while [ "$(jobs -rp | wc -l)" -ge 4 ]; do sleep 0.1; done
    one "$p" &
  done
  wait
  for p in $parts; do report "$p"; done
  one "$last_part"; report "$last_part"
fi
count() { local p; for p in $shown_parts; do grep "^$1" "$tmp/$p.out"; done | wc -l | tr -d ' '; }
failed=$(count FAIL)
echo "Scratch report tests: $(count PASS) passed, $failed failed, $(count SKIP) skipped in ${SECONDS}s"
[ "$failed" = 0 ]
