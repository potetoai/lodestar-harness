#!/usr/bin/env bash
# Tests-first contract for scratch-cleanup phase 1 (SC1-SC15), run through
# scratch.sh and install.sh. Every home, root, project and repository lives in
# one temp folder; the real ones are never used.
# Usage: bash enforcement/test-scratch.sh [part]   (no part: all of them)
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
S="$here/agents/claude/global/scratch.sh"
parts='crash purge done lock crashpurge repos roots run new install' # slow ones first
last_part=hook # measures time, so it runs alone
case "$(uname -s)" in MSYS*|MINGW*|CYGWIN*) win=1 ;; *) win= ;; esac
for required in jq git perl; do
  command -v "$required" >/dev/null 2>&1 || { echo "Cannot run required fixture tool: $required" >&2; exit 2; }
done

tmp=$(mktemp -d "${TMPDIR:-/tmp}/lodestar-scratch-test.XXXXXXXX") || exit 2
tmp=$(cd "$tmp" && pwd -P)
win_rmdir() { cmd //c rmdir "$(cygpath -w "$(dirname "$1")")\\$(basename "$1")" >/dev/null 2>&1; }
cleanup() {
  local pid link
  while read -r pid; do kill -CONT "$pid"; kill -9 "$pid"; done < <(cat "$tmp"/*/pids 2>/dev/null) 2>/dev/null
  case "$tmp" in
    /*/lodestar-scratch-test.*)
      # Links go first and one by one, so nothing can follow a junction.
      find "$tmp" -type l 2>/dev/null | while IFS= read -r link; do
        if [ -n "$win" ]; then win_rmdir "$link"; fi
        [ ! -L "$link" ] || rm -f -- "$link"
      done
      chmod -R u+rwx "$tmp" 2>/dev/null
      # A background sweep may still stand in the folder for a moment (Windows).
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
unset LODESTAR_SKIP_HOOKS LODESTAR_SCRATCH_CRASH CLAUDE_PROJECT_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export HOME="$tmp/home" LODESTAR_INBOX="$tmp/home/.lodestar" LODESTAR_SCRATCH_ROOT="$tmp/root" \
  CLAUDE_SETTINGS="$tmp/home/.claude/settings.json"

# --- helpers -----------------------------------------------------------------
# canon: one spelling per path (drive form, letter case, links in the parents).
canon() {
  local p=${1//$'\r'/}
  if [ -n "$win" ]; then cygpath -mal -- "$p" 2>/dev/null | tr '[:upper:]' '[:lower:]' | sed 's:/*$::'
  elif [ -d "$p" ]; then (cd "$p" && pwd -P)
  else printf '%s\n' "$p"; fi
}
ctmp=$(canon "$tmp")
inside() { case "$(canon "$1")" in "$ctmp"/*) return 0 ;; esac; return 1; }
guard() {
  local v
  for v in "$HOME" "$LODESTAR_INBOX" "$LODESTAR_SCRATCH_ROOT" "$CLAUDE_SETTINGS"; do
    inside "$v" || { echo "FAIL unsafe path outside the temp folder: $v"; exit 3; }
  done
}
guard
if git -C "$tmp" rev-parse >/dev/null 2>&1; then echo "The temp folder is inside a git repository: $tmp" >&2; exit 2; fi

FX=ok out='' err='' rc=0
sec() { FX=ok; }
broken() { [ "$FX" != ok ] || FX=$1; }
t() {
  local label=$1; shift
  if [ ! -f "$S" ] && [ "$FX" != ok ]; then echo "FAIL $label [scratch.sh is missing]"
  elif [ "$FX" != ok ]; then echo "FAIL $label [$FX]"
  elif "$@" >/dev/null 2>&1; then echo "PASS $label"
  else echo "FAIL $label [rc=$rc $(head -n 1 <<<"$err" | cut -c1-160)]"; fi
}
skip() { echo "SKIP $1 ($2)"; }
until_ok() { # until_ok <tenths of a second> <command...>
  local n=$1; shift
  while ! "$@" >/dev/null 2>&1; do n=$((n - 1)); [ "$n" -gt 0 ] || return 1; sleep 0.1; done
}
new_repo() {
  mkdir -p "$1" && git -C "$1" init -q "${@:2}" && git -C "$1" config user.name 'Scratch fixture' &&
    git -C "$1" config user.email 'scratch@example.invalid' && git -C "$1" config core.autocrlf false
}
commit() { git -C "$1" add -A && git -C "$1" commit -q --allow-empty -m "${2:-fixture}"; }
use_root() { R=$1; export LODESTAR_SCRATCH_ROOT=$1; guard; }
# begin: a home of its own for the part, and one project.
begin() {
  H="$tmp/$1"; mkdir -p "$H/home/.claude" "$H/tmp"; : > "$H/pids"
  export HOME="$H/home" LODESTAR_INBOX="$H/home/.lodestar" CLAUDE_SETTINGS="$H/home/.claude/settings.json"
  export TMPDIR="$H/tmp" CLAUDE_CODE_SESSION_ID=session-main
  if [ -n "$win" ]; then USERPROFILE=$(cygpath -w "$HOME"); export USERPROFILE; fi
  use_root "$H/root"
  P="$H/app"; new_repo "$P" || broken 'fixture: git init'
}
sc() { (cd "${CWD:-$P}" && bash "$S" "$@"); }
run() { out=$("$@" 2>"$H/err"); rc=$?; err=$(cat "$H/err"); }
ran() { [ "$rc" != 126 ] && [ "$rc" != 127 ]; }
said() { grep -qiE -- "$1" <<<"$out
$err"; }
mk() { # mk <name>: a scratch folder with content; sets ID, DIR
  run sc new "$1"
  DIR=$out ID=$(basename "${out:-none}")
  if [ "$rc" != 0 ] || [ -z "$out" ] || [ ! -d "$out" ] || [ ! -d "$R/active/$ID" ]; then
    broken "scratch.sh new gave no folder: rc=$rc $(head -n 1 <<<"$err" | cut -c1-120)"
    ID="no-folder-$1" DIR="$H/no-folder/$1"; mkdir -p "$DIR"
  elif ! inside "$out"; then echo "FAIL new made a folder outside the temp folder: $out"; exit 3
  else DIR="$R/active/$ID"; fi
  mkdir -p "$DIR/sub dir"; echo "$1" > "$DIR/f.txt"; echo "deep $1" > "$DIR/sub dir/g.txt"
}
ledger() { tr -d '\r' < "$R/ledger.jsonl"; }
rec() { ledger | jq -cR --arg i "$1" 'fromjson? | select(.id == $i)' | tr -d '\r'; }
has() { rec "$1" | jq -e "$2"; } # has <id> <jq test>
edit() { # edit <id> <jq filter>
  ledger 2>/dev/null | jq -c --arg i "$1" "if .id == \$i then $2 else . end" 2>/dev/null | tr -d '\r' > "$H/ledger.new"
  if [ -s "$H/ledger.new" ]; then cat "$H/ledger.new" > "$R/ledger.jsonl"; else broken 'ledger is missing or not JSON lines'; fi
}
now() { date +%s; }
ago() { echo $(( $(now) - $1 * 86400 )); }
bin() { # bin <id> <trashed, as JSON>: put a folder in the trash by hand
  [ -d "$R/active/$1" ] || { broken "no active folder $1"; return; }
  mkdir -p "$R/trash"; mv "$R/active/$1" "$R/trash/$1" || broken "fixture: move $1"
  edit "$1" ".state = \"trashed\" | .trashed = $2"
}
tree() { (cd "$1" && find . -type d | LC_ALL=C sort && find . -type f -exec cksum {} + | LC_ALL=C sort); }
# snap: names, file contents and ledger of a root. Not the lock, and not git's
# index files: reading a repository may refresh them.
snap() { (cd "$R" 2>/dev/null && find . -path ./lock.d -prune -o -print | LC_ALL=C sort &&
  find . -path ./lock.d -prune -o -type f ! -name index -exec cksum {} + | LC_ALL=C sort); }
same() { [ -n "$1" ] && [ "$1" = "$2" ]; }
# refuse <label> <regex for the reason> <command...>: an error with a reason,
# and nothing changed. A missing script (127) or a killed one is no refusal.
refused() { [ "$rc" != 0 ] && [ "$rc" -lt 126 ] && [ -n "$err" ] && grep -qiE -- "$1" <<<"$err" && same "$before" "$after"; }
refuse() {
  local label=$1 why=$2; shift 2
  before=$(snap); run "$@"; after=$(snap)
  t "$label" refused "$why"
}
in_active() { [ "$rc" = 0 ] && [ -d "$R/active/$1" ] && [ ! -e "$R/trash/$1" ]; }
in_trash() { [ "$rc" = 0 ] && [ -d "$R/trash/$1" ] && [ ! -e "$R/active/$1" ] && has "$1" '.state == "trashed"'; }
gone() { [ ! -e "$R/trash/$1" ] && [ ! -e "$R/active/$1" ]; }
link_dir() { # link_dir <target> <link>: a junction on Windows, else a symlink
  if [ -n "$win" ]; then cmd //c mklink //J "$(cygpath -w "$2")" "$(cygpath -w "$1")" >/dev/null 2>&1
  else ln -s "$1" "$2"; fi
  [ -L "$2" ] || broken "fixture: link $2"
}
listed() { # listed <root>: scratch-roots.txt names it
  local line want; want=$(canon "$1")
  while IFS= read -r line || [ -n "$line" ]; do [ "$(canon "$line")" != "$want" ] || return 0; done < "$LODESTAR_INBOX/scratch-roots.txt"
  return 1
}
bg_pid() { echo "$1" >> "$H/pids"; }
# block/unblock <folder>: it cannot be renamed or fully deleted meanwhile.
block() {
  if [ -n "$win" ]; then # a native program's current folder is locked
    : > "$H/ping.out"
    (cd "$1/sub dir" && exec "$(cygpath -u "$SYSTEMROOT")/System32/PING.EXE" -n 100 127.0.0.1) > "$H/ping.out" 2>&1 &
    blocker=$!; bg_pid "$blocker"
    until_ok 50 test -s "$H/ping.out" || broken 'fixture: no program holds the folder'
  else chmod 555 "$1/sub dir" "$(dirname "$1")" "$R/trash"; fi
}
unblock() {
  if [ -n "$win" ]; then kill "$blocker"; wait "$blocker"
  else chmod 755 "$(dirname "$1")" "$R/trash"; chmod 755 "$1/sub dir"; fi 2>/dev/null
}

# --- SC1 ---------------------------------------------------------------------
new_record() { has "$ID" ".state == \"active\" and .trashed == null and .session == \"$1\" and .created >= $t0 and .created <= $(now)"; }
project_is() { [ "$(canon "$(rec "$ID" | jq -r .project)")" = "$(canon "$1")" ]; }
fresh_folder() { [ "$rc" = 0 ] && [ "$(wc -l <<<"$out")" -eq 1 ] && [ -z "$(ls -A "$out")" ] && [ "$(canon "$(dirname "$out")")" = "$(canon "$R/active")" ]; }
part_new() {
  begin new; mkdir -p "$P/deep/er"
  t0=$(now); CWD="$P/deep/er"; run sc new probe
  t 'SC1 new prints one path: an empty folder under active of the root' fresh_folder
  mk probe; first=$ID
  t 'SC1 new records id, session, creation time and state in the ledger' new_record session-main
  t 'SC1 the project is the top level of the git worktree' project_is "$P"
  mk probe; CWD=
  t 'SC1 two calls with one name give two folders' test "$first" != "$ID"
  sec; t0=$(now)
  mk_unknown() { unset CLAUDE_CODE_SESSION_ID; mk nosession; export CLAUDE_CODE_SESSION_ID=session-main; }
  mk_unknown
  t 'SC1 without a session id the record says unknown' new_record unknown
  sec; mkdir -p "$H/plain/sub"; CWD="$H/plain/sub"; mk plain; CWD=
  t 'SC1 without git the project is the current folder' project_is "$H/plain/sub"
  sec; { commit "$P" && git -C "$P" worktree add -q "$H/tree2" -b tree2; } >/dev/null 2>&1 || broken 'fixture: worktree'
  CWD="$H/tree2"; mk wt; CWD=
  t 'SC1 a linked worktree is a project of its own' project_is "$H/tree2"
  refuse 'SC1 done from the main worktree refuses the folder of a linked one' "project" sc 'done' "$ID"
  sec; mk prefix; new_repo "$H/app2"; CWD="$H/app2"
  refuse 'SC1 projects never match by prefix' "project" sc 'done' "$ID"; CWD=

  # Each project has a root of its own. The temp folder and the home are on one
  # drive, so the default root is in this home.
  own_root() { # own_root <project folder> <name>: new without a set root lands in the root of that name
    CWD=$1; run env -u LODESTAR_SCRATCH_ROOT bash -c 'cd "$1" && bash "$2" new own' _ "$1" "$S"; CWD=
    [ "$rc" = 0 ] && [ -d "$out" ] && inside "$out" && [ "$(canon "$(dirname "$out")")" = "$(canon "$HOME/.lodestar/scratch/$2/active")" ]
  }
  sec; t 'SC1 the default root is named after the project' own_root "$P" app
  t 'SC1 another project has another root' own_root "$H/app2" app2
  t 'SC1 a linked worktree uses the root of its repository' own_root "$H/tree2" app
  mkdir -p "$H/plain/My App.v2"; t 'SC1 without git the root is named after the folder, in plain characters' own_root "$H/plain/My App.v2" My-App-v2
  mkdir -p "$H/plain/___"; t 'SC1 a folder without a usable name uses the root "project"' own_root "$H/plain/___" project
  mkdir -p "$H/plain/con-x"; t 'SC1 a name that only starts like a Windows device stays' own_root "$H/plain/con-x" con-x
  listed() { grep -qi '/scratch/app$' "$LODESTAR_INBOX/scratch-roots.txt" && grep -qi '/scratch/app2$' "$LODESTAR_INBOX/scratch-roots.txt"; }
  t 'SC1 each root is listed' listed
  id=$(basename "$(cd "$P" && env -u LODESTAR_SCRATCH_ROOT bash "$S" new fin)")
  run env -u LODESTAR_SCRATCH_ROOT bash -c 'cd "$1" && bash "$2" done "$3"' _ "$P" "$S" "$id"
  t 'SC2 done moves it to the trash of its project' eval '[ "$rc" = 0 ] && [ -d "$HOME/.lodestar/scratch/app/trash/$id" ]'
  id=$(basename "$(cd "$P" && env -u LODESTAR_SCRATCH_ROOT bash "$S" new chk)")
  run sc check session-main "t:$HOME/.lodestar/scratch/app/active/$id/x" "t:$HOME/.lodestar/scratch/app/trash/$id"
  t 'SC1 check knows a folder in the root of a project' eval '[ "$(cut -c1-3 <<<"$out" | tr -d "\r\t" | paste -sd, -)" = yes,no ]'
}

# --- SC10 --------------------------------------------------------------------
temp_vars() { # all three set, for a native program, to a folder in the scratch folder
  local name value
  for name in TMPDIR TMP TEMP; do
    value=$(tr -d '\r' <<<"$out" | sed -n "s/^$name=//p" | head -n 1)
    [ -n "$value" ] || return 1
    if [ -n "$win" ]; then case "$value" in [A-Za-z]:[/\\]*) ;; *) return 1 ;; esac; fi
    case "$(canon "$value")" in "$(canon "$DIR")"|"$(canon "$DIR")"/*) ;; *) return 1 ;; esac
    [ -d "$value" ] || return 1
  done
}
part_run() {
  begin run; mk work
  if [ -n "$win" ]; then run sc run "$ID" -- cmd //c set; else run sc run "$ID" -- env; fi
  t 'SC10 run sets TMPDIR, TMP and TEMP to a folder in the scratch folder, readable by native programs' temp_vars
  run sc run "$ID" -- bash -c 'exit 7'
  t 'SC10 run returns the exit code of the command' test "$rc" = 7
  py=; for c in python3 python; do if [ -z "$py" ] && "$c" -c 'print(1)' >/dev/null 2>&1; then py=$c; fi; done
  if [ -n "$py" ]; then
    run sc run "$ID" -- "$py" -c 'import tempfile; print(tempfile.mkdtemp())'
    py_inside() { [ "$rc" = 0 ] && case "$(canon "$out")" in "$(canon "$DIR")"/*) ;; *) return 1 ;; esac; }
    t 'SC10 a Python temp folder lands in the scratch folder' py_inside
  else skip 'SC10 a Python temp folder lands in the scratch folder' 'no working Python'; fi
  not_run() { refused "$1" && [ ! -e "$H/ran" ]; }
  no_run() { local label=$1 why=$2; shift 2; before=$(snap); run "$@" -- touch "$H/ran"; after=$(snap); t "$label" not_run "$why"; }
  no_run 'SC10 run refuses an unknown id' . sc run "$ID-nope"
  CLAUDE_CODE_SESSION_ID=session-other no_run 'SC10 run refuses the folder of another session' session sc run "$ID"
  CLAUDE_CODE_SESSION_ID=session-other run sc run "$ID" --session session-main -- bash -c 'exit 5'
  t 'SC10 run takes the folder when the command names its session' test "$rc" = 5
  new_repo "$H/other"; CWD="$H/other"; no_run 'SC10 run refuses the folder of another project' project sc run "$ID"; CWD=
  # A command that waits for a file, at most 60 seconds.
  sc run "$ID" -- bash -c 'touch "$1/started"; n=600; until [ -e "$1/go" ] || [ $n = 0 ]; do n=$((n-1)); sleep 0.1; done' _ "$H" >/dev/null 2>&1 &
  runner=$!; until_ok 100 test -e "$H/started" || broken 'run did not start the command'
  t 'SC10 run does not hold the root lock while the command runs' test ! -e "$R/lock.d"
  refuse 'SC10 done refuses and names a folder with a live run' "$ID" sc 'done' "$ID"
  touch "$H/go"; wait "$runner"
  run sc 'done' "$ID"
  t 'SC10 done works once the run has ended' in_trash "$ID"
  no_run 'SC10 run refuses an id that is not active' . sc run "$ID"
}

# --- SC2, SC3, rename only (SC9) ---------------------------------------------
part_done() {
  begin 'done'; mk old; old=$ID; bin "$old" "$(ago 8)"
  mk one; before=$(tree "$DIR"); inode=$(ls -di "$DIR" | awk '{print $1}'); t0=$(now)
  run sc 'done' "$ID"
  moved_whole() { in_trash "$ID" && same "$before" "$(tree "$R/trash/$ID")" && has "$ID" ".trashed >= $t0 and .trashed <= $(now)"; }
  t 'SC2 done moves the folder whole to the trash of its root and records the time' moved_whole
  t 'SC9 done renames the folder, it does not copy it' test "$(ls -di "$R/trash/$ID" | awk '{print $1}')" = "$inode"
  t 'SC2 a done that worked runs purge' gone "$old"

  sec
  if [ -z "$win" ] && [ "$(id -u)" = 0 ]; then
    skip 'SC2 a purge failure is reported and does not undo the done' 'root ignores file modes'
    skip 'SC9 a failed move leaves the source and the ledger as they were' 'root ignores file modes'
  else
    mk stuck; stuck=$ID; bin "$stuck" "$(ago 8)"; mk two
    if [ -n "$win" ]; then block "$R/trash/$stuck"; else chmod 555 "$R/trash/$stuck/sub dir"; fi
    run sc 'done' "$ID"
    # The exit code is open here: the done worked, the purge did not.
    reported() { ran && [ ! -e "$R/active/$ID" ] && [ -f "$R/trash/$ID/f.txt" ] && has "$ID" '.state == "trashed"' && [ -d "$R/trash/$stuck" ] && said "$stuck|purge" && rec "$stuck" | grep -q .; }
    t 'SC2 a purge failure is reported and does not undo the done' reported
    if [ -n "$win" ]; then unblock; else chmod 755 "$R/trash/$stuck/sub dir"; fi
    sec; mk three; block "$DIR"
    refuse 'SC9 a failed move leaves the source and the ledger as they were' . sc 'done' "$ID"
    unblock "$DIR"
  fi

  sec; mk mine
  refuse 'SC3 done refuses an id that is not in the ledger' . sc 'done' "$ID-nope"
  new_repo "$H/other"; CWD="$H/other"
  refuse 'SC3 done refuses the folder of another project' project sc 'done' "$ID"; CWD=
  CLAUDE_CODE_SESSION_ID=session-new refuse 'SC3 done refuses the folder of another session' session sc 'done' "$ID"
  CLAUDE_CODE_SESSION_ID=session-new refuse 'SC3 done refuses a wrong --session' session sc 'done' "$ID" --session session-wrong
  CLAUDE_CODE_SESSION_ID=session-new run sc 'done' "$ID" --session session-main
  t 'SC3 done works when the command names the recorded session' in_trash "$ID"
  sec; unset CLAUDE_CODE_SESSION_ID; mk nosession
  refuse 'SC3 done refuses a folder of an unknown session' session sc 'done' "$ID"
  run sc 'done' "$ID" --session unknown
  t 'SC3 done works with --session unknown for such a folder' in_trash "$ID"
  export CLAUDE_CODE_SESSION_ID=session-main

  sec; mkdir -p "$R/victim" "$H/target"; echo keep > "$R/victim/f"; echo keep > "$H/target/f"
  mk linked; mv "$DIR" "$H/linked.away"; link_dir "$H/target" "$DIR"
  refuse 'SC3 done refuses a folder that is a link to another place' . sc 'done' "$ID"
  t 'SC3 the target of that link is intact' grep -q keep "$H/target/f"
  sec; mk shape; edit "$ID" '., (.id = "../victim"), (.id = "'"$ID"'/sub dir")'
  refuse 'SC3 done refuses a recorded id with ..' . sc 'done' ../victim
  refuse 'SC3 done refuses a recorded folder that is not a direct child of active' . sc 'done' "$ID/sub dir"
  sec; mk nofield; edit "$ID" 'del(.project)'
  refuse 'SC3 done refuses a record without its project' . sc 'done' "$ID"
  sec; mk cut; line=$(rec "$ID")
  { ledger | grep -vF "\"$ID\""; echo "${line%??????????}"; } > "$H/cut"; cat "$H/cut" > "$R/ledger.jsonl"
  refuse 'SC3 done refuses a record cut short' . sc 'done' "$ID"

  sec
  if [ -n "$win" ]; then
    use_root "$H/root-case"; mk case; cygpath -m "$R" | tr '[:lower:]' '[:upper:]' > "$LODESTAR_INBOX/scratch-roots.txt"
    run sc 'done' "$ID"; t 'SC3 another letter case and C:/ name the same root' in_trash "$ID"
    sec; mk slash; drive=$(cygpath -m "$R"); echo "/$(cut -c1 <<<"$drive" | tr '[:upper:]' '[:lower:]')${drive#?:}" > "$LODESTAR_INBOX/scratch-roots.txt"
    run sc 'done' "$ID"; t 'SC3 /c/ names the same root' in_trash "$ID"
  else skip 'SC3 letter case, C:/ and /c/ name the same root' 'Windows only'; fi
}

# --- SC4 ---------------------------------------------------------------------
part_repos() {
  begin repos; T="$H/template" O="$H/out"; mkdir -p "$O"
  { new_repo "$H/origin.git" --bare && new_repo "$T" && echo one > "$T/a.txt" && echo ignored.txt > "$T/.gitignore" && commit "$T" &&
    git -C "$T" remote add origin "$H/origin.git" && git -C "$T" push -q origin HEAD:refs/heads/main && git -C "$T" fetch -q origin; } >/dev/null 2>&1 || broken 'fixture: template'
  mk repos; W="$DIR/a/b"; mkdir -p "$W"
  copy() { G="$W/$1"; cp -R "$T" "$G" && git -C "$G" status >/dev/null 2>&1 || broken "fixture: copy $1"; }
  held() { # held <label> <name>: done refuses and names it; then it leaves the folder
    refuse "SC4 done refuses $1" "$2" sc 'done' "$ID"; mv "$W/$2" "$O/$2" || broken "fixture: move $2"
  }
  copy dirty-repo; echo two >> "$G/a.txt"; held 'uncommitted changes in a repository with a remote' dirty-repo
  copy untracked-repo; echo two > "$G/b.txt"; held 'an untracked file in a repository with a remote' untracked-repo
  copy stash-repo; { echo two >> "$G/a.txt"; git -C "$G" stash; } >/dev/null 2>&1; git -C "$G" rev-parse -q --verify refs/stash >/dev/null || broken 'fixture: stash'
  held 'a stash in a repository with a remote' stash-repo
  copy ahead-repo; commit "$G" ahead; held 'a commit on no remote' ahead-repo
  copy side-repo; { git -C "$G" checkout -q -b side && commit "$G" side && git -C "$G" checkout -q -; } >/dev/null 2>&1 || broken 'fixture: side branch'
  held 'a commit on no remote on a branch that is not checked out' side-repo
  { new_repo "$H/outer" && commit "$H/outer" && git -C "$H/outer" worktree add -q "$W/linked-tree"; } >/dev/null 2>&1 || broken 'fixture: linked worktree'
  held 'a linked worktree' linked-tree
  { new_repo "$W/owner-repo" && commit "$W/owner-repo" && git -C "$W/owner-repo" worktree add -q "$H/owned"; } >/dev/null 2>&1 || broken 'fixture: owned worktree'
  held 'a repository without a remote that owns a worktree elsewhere' owner-repo
  { git clone -q --bare "$T" "$W/bare-owner.git" && git -C "$W/bare-owner.git" worktree add -q "$H/bare-owned" -b other; } >/dev/null 2>&1 || broken 'fixture: bare owner'
  held 'a bare repository that owns a worktree elsewhere' bare-owner.git
  new_repo "$W/unreadable-repo"; echo '[broken' > "$W/unreadable-repo/.git/config"
  held 'a repository git cannot read' unreadable-repo

  copy clean-repo; echo x > "$G/ignored.txt"
  [ -z "$(git -C "$G" status --porcelain)" ] || broken 'fixture: clean repository'
  new_repo "$W/local-repo"; { echo one > "$W/local-repo/a"; commit "$W/local-repo"; echo two >> "$W/local-repo/a"; } >/dev/null 2>&1
  before=$(cksum < "$W/local-repo/a"); run sc 'done' "$ID"
  t 'SC4 done moves a pushed, clean repository (ignored files allowed) and one without a remote' in_trash "$ID"
  run sc restore "$ID"
  t 'SC4 the repository without a remote can be restored' test "$before" = "$(cksum < "$W/local-repo/a")"
  sec; mk top; cp -R "$T/." "$DIR/"; echo two >> "$DIR/a.txt"
  refuse 'SC4 done refuses a scratch folder that is itself such a repository' "$ID" sc 'done' "$ID"
}

# --- SC5, SC6, SC7 -----------------------------------------------------------
part_purge() {
  begin purge
  mk back; before=$(tree "$DIR"); bin "$ID" "$(ago 1)"; run sc restore "$ID"
  restored() { in_active "$ID" && same "$before" "$(tree "$R/active/$ID")" && has "$ID" '.state == "active" and .trashed == null'; }
  t 'SC5 restore puts the folder back whole and clears the trash time' restored
  sec; bin "$ID" "$(ago 1)"; mkdir -p "$R/active/$ID"; echo other > "$R/active/$ID/mine"
  refuse 'SC5 restore refuses to overwrite an existing path' . sc restore "$ID"

  sec; day=86400; week=$((7 * day)); mkdir -p "$H/target/d" "$R/victim"; echo keep > "$H/target/f"; echo keep > "$R/victim/f"
  mk over; over=$ID; bin "$ID" $(( $(now) - week - 5 ))
  mk under; under=$ID; bin "$ID" $(( $(now) - week + 600 ))
  mk notime; notime=$ID; bin "$ID" null
  mk badtime; badtime=$ID; bin "$ID" '"last week"'
  mk future; future=$ID; bin "$ID" $(( $(now) + 30 * day ))
  mk oldfiles; oldfiles=$ID; find "$DIR" -exec touch -t 202001010000 {} +; bin "$ID" "$(ago 1)"
  mk inactive; inactive=$ID; edit "$ID" ".trashed = $(ago 30)"
  mk dup; dup=$ID; bin "$ID" "$(ago 30)"; edit "$ID" '., .'
  mk renamed; renamed=$ID; bin "$ID" "$(ago 30)"; mv "$R/trash/$ID" "$R/trash/$ID-other"
  mk aslink; aslink=$ID; bin "$ID" "$(ago 30)"; mv "$R/trash/$ID" "$H/aslink.away"; link_dir "$H/target" "$R/trash/$ID"
  mk links; links=$ID; link_dir "$H/target" "$DIR/dirlink"
  MSYS=winsymlinks:lnk ln -s "$H/target" "$DIR/symlink"; MSYS=winsymlinks:lnk ln -s "$H/target/f" "$DIR/filelink"
  [ -L "$DIR/symlink" ] && [ -L "$DIR/filelink" ] || broken 'fixture: symlinks'
  bin "$ID" "$(ago 30)"
  mk shape; edit "$ID" "., (.id = \"../victim\" | .state = \"trashed\" | .trashed = $(ago 30))"
  mkdir -p "$R/trash/stray"; echo keep > "$R/trash/stray/f"; echo keep > "$R/notes.txt"
  find "$R/trash/stray" "$R/notes.txt" -exec touch -t 202001010000 {} +
  use_root "$H/unlisted"; mk hidden; hidden=$ID; bin "$ID" "$(ago 30)"; use_root "$H/root"
  echo "$R" > "$LODESTAR_INBOX/scratch-roots.txt"
  run sc purge; ran || broken 'purge did not run'
  t 'SC6 purge deletes a folder after 7 full days in the trash' gone "$over"
  # From here a purge that did nothing must not pass.
  [ "$FX" != ok ] || gone "$over" || broken 'purge deleted nothing'
  kept() { [ -f "$R/trash/$1/f.txt" ] && rec "$1" | grep -q .; }
  t 'SC6 purge keeps a folder just under 7 days' kept "$under"
  t 'SC6 purge keeps a folder without a trash time' kept "$notime"
  t 'SC6 purge keeps a folder with an unreadable trash time' kept "$badtime"
  t 'SC6 purge keeps a folder with a trash time in the future' kept "$future"
  t 'SC6 purge goes by the ledger, not by file dates' kept "$oldfiles"
  t 'SC6 purge keeps an active folder even with an old trash time' test -f "$R/active/$inactive/f.txt"
  dup_kept() { kept "$dup" && said "$dup"; }
  t 'SC6 purge keeps and reports a duplicate record' dup_kept
  t 'SC6 purge keeps a folder whose name is not its record' test -f "$R/trash/$renamed-other/f.txt"
  t 'SC6 purge does not follow a trash folder that is a link' grep -q keep "$H/target/f"
  t 'SC6 purge does not follow .. in a record' grep -q keep "$R/victim/f"
  strays() { grep -q keep "$R/trash/stray/f" && grep -q keep "$R/notes.txt"; }
  t 'SC6 purge leaves unrecorded files in a root alone' strays
  t 'SC6 purge leaves a root that is not listed alone' test -f "$H/unlisted/trash/$hidden/f.txt"
  links_ok() { gone "$links" && grep -q keep "$H/target/f" && [ -d "$H/target/d" ]; }
  t "SC7 purge deletes a folder with symlinks${win:+ and junctions}, their targets stay intact" links_ok
  [ -n "$win" ] || skip 'SC7 the same with a Windows junction' 'Windows only'
  refuse 'SC6 restore refuses a trash folder that is a link' . sc restore "$aslink"
  refuse 'SC6 restore refuses a record with ..' . sc restore ../victim

  sec; use_root "$H/root-cut"; mk cut; bin "$ID" "$(ago 30)"; line=$(rec "$ID"); echo "${line%??????????}" > "$R/ledger.jsonl"
  run sc purge
  cut_kept() { ran && [ -f "$R/trash/$ID/f.txt" ] && said "$ID|damaged|invalid|unreadable|not valid"; }
  t 'SC6 purge keeps and reports a damaged record' cut_kept
  sec
  if [ -n "$win" ]; then
    use_root "$H/root-case"; mk case; bin "$ID" "$(ago 30)"
    cygpath -m "$R" | tr '[:lower:]' '[:upper:]' > "$LODESTAR_INBOX/scratch-roots.txt"
    run sc purge; t 'SC6 purge works on a root in another letter case' gone "$ID"
    sec; mk slash; bin "$ID" "$(ago 30)"; drive=$(cygpath -m "$R")
    echo "/$(cut -c1 <<<"$drive" | tr '[:upper:]' '[:lower:]')${drive#?:}" > "$LODESTAR_INBOX/scratch-roots.txt"
    run sc purge; t 'SC6 purge works on a root spelled /c/' gone "$ID"
  else skip 'SC6 purge on a root in another spelling' 'Windows only'; fi
}

# --- SC8, SC12 ---------------------------------------------------------------
part_roots() {
  begin roots; roots="$LODESTAR_INBOX/scratch-roots.txt"
  mk good; good=$ID; goodroot=$R
  # bad <label> <root> [folder that must stay empty or absent]
  no_new() { [ "$rc" != 0 ] && [ "$rc" -lt 126 ] && [ -z "$out" ] && [ -n "$err" ] && [ -z "$(ls -A "$1" 2>/dev/null)" ]; }
  bad() { run env LODESTAR_SCRATCH_ROOT="$2" bash -c 'cd "$1" && bash "$2" new x' _ "$P" "$S"; t "SC8 new refuses $1" no_new "${3:-$H/absent}"; }
  mkdir -p "$H/t1" "$H/t2" "$H/t3" "$H/r2/trash" "$H/r3/active"
  bad 'an empty root' '' "$HOME/.lodestar/scratch-area"
  bad 'a relative root' rel/scratch "$P/rel"
  bad 'the home folder as root' "$HOME" "$HOME/active"
  link_dir "$H/t1" "$H/r1"; bad 'a root that is a link' "$H/r1" "$H/t1"
  link_dir "$H/t2" "$H/r2/active"; bad 'a root whose active is a link' "$H/r2" "$H/t2"
  link_dir "$H/t3" "$H/r3/trash"; bad 'a root whose trash is a link' "$H/r3" "$H/r3/active"
  bad 'a root inside a git repository' "$P/scratch" "$P/scratch"
  # A drive root is real, so only the read-only command may meet it.
  cp "$roots" "$H/roots.good" 2>/dev/null
  if [ -n "$win" ]; then echo 'C:/' >> "$roots"; else echo / >> "$roots"; fi
  run sc list; t 'SC8 a listed root that is a drive stops list with an error' no_new_list
  cp "$H/roots.good" "$roots" 2>/dev/null

  sec; mk aged; bin "$ID" "$(ago 8)"
  if [ -n "$win" ]; then
    free=; for l in Q R U V W X Y Z; do if [ -z "$free" ] && [ ! -e "$l:/" ]; then free=$l; fi; done
    [ -n "$free" ] || broken 'fixture: no free drive letter'
    { echo "$free:/.lodestar/scratch-area"; cat "$H/roots.good"; } > "$roots"
    run sc purge
    skipped() { ran && gone "$ID" && said "$free:|/$free/"; }
    t 'SC8 a root on a drive that is not connected is named, the others are purged' skipped
    cp "$H/roots.good" "$roots"
  else skip 'SC8 a root on a drive that is not connected' 'Windows only'; fi

  sec; mk big; big=$ID; head -c 3145728 /dev/zero > "$DIR/big.bin"; edit "$ID" ".created = $(ago 8)"
  mk young; young=$ID; edit "$ID" ".created = $(ago 1)"
  use_root "$H/root2"; mk binned; binned=$ID; bin "$ID" "$(ago 2)"; use_root "$goodroot"
  run sc list
  row() { grep -F -- "$1" <<<"$out"; }
  row_rest() { row "$1" | sed "s/$1//g"; }
  shows_all() { [ "$rc" = 0 ] && row "$big" && row "$young" && row "$binned" && row "$good"; }
  t 'SC12 list shows active and trashed folders of every root' shows_all
  with_project() { row "$big" | grep -qi '[/\\]app' && row "$binned" | grep -qi '[/\\]app'; }
  t 'SC12 list shows the project' with_project
  t 'SC12 list shows the age' eval 'row_rest "$big" | grep -qE "(^|[^0-9])(8 ?d|192 ?h)"'
  t 'SC12 list shows the size' eval 'row_rest "$big" | grep -qiE "3[0-9]{3,}|3([.,][0-9]+)? ?M"'
  left_over() { row "$big" | grep -qiE 'left.?over' && ! row "$young" | grep -qiE 'left.?over'; }
  t 'SC12 list marks only the active folder older than 7 days as left over' left_over
  run sc purge
  t 'SC12 purge leaves an old active folder alone' eval '[ "$rc" = 0 ] && [ -f "$R/active/$big/big.bin" ] && has "$big" ".state == \"active\""'
}
no_new_list() { [ "$rc" != 0 ] && [ "$rc" -lt 126 ] && [ -n "$err" ]; }

# --- SC9: locks --------------------------------------------------------------
owner_pid() { sed -n 's/.*"pid"[: ]*"\{0,1\}\([0-9][0-9]*\).*/\1/p' "$R/lock.d/owner" 2>/dev/null | head -n 1; }
# hold: stop a real command while it has the lock, so owner is the script's own.
hold() {
  local try end
  for try in 1 2 3 4 5 6 7 8 9 10; do
    (cd "$P" && exec bash "$S" new "holder$try") >/dev/null 2>&1 &
    holder=$!; end=$((SECONDS + 10)); lockpid=
    while [ -z "$lockpid" ] && kill -0 "$holder" 2>/dev/null && [ "$SECONDS" -lt "$end" ]; do
      if [ -s "$R/lock.d/owner" ]; then
        kill -STOP "$holder" 2>/dev/null; lockpid=$(owner_pid)
        [ -n "$lockpid" ] || kill -CONT "$holder" 2>/dev/null
      fi
    done
    [ -z "$lockpid" ] || [ "$lockpid" = "$holder" ] || kill -STOP "$lockpid" 2>/dev/null
    sleep 0.3 # its children finish
    if [ -n "$lockpid" ] && kill -0 "$lockpid" 2>/dev/null && [ "$(owner_pid)" = "$lockpid" ]; then
      bg_pid "$holder"; bg_pid "$lockpid"; return 0
    fi
    kill -CONT "$holder" ${lockpid:+"$lockpid"} 2>/dev/null; wait "$holder" 2>/dev/null
  done
  broken 'no command was seen holding lock.d/owner'
}
release() { kill -CONT "$lockpid" "$holder" 2>/dev/null; wait "$holder" 2>/dev/null; }
# contend: new and done against the held lock; each may wait or fail.
contend() {
  local n
  before=$(snap; cat "$R/lock.d/owner" 2>/dev/null)
  rm -f "$H"/c?.rc "$H"/c?.out
  { sc new second > "$H/c1.out" 2>/dev/null; echo $? > "$H/c1.rc"; } & c1=$!
  { sc 'done' "$1" > "$H/c2.out" 2>/dev/null; echo $? > "$H/c2.rc"; } & c2=$!
  until_ok 25 test -s "$H/c1.rc" -a -s "$H/c2.rc"
  after=$(snap; cat "$R/lock.d/owner" 2>/dev/null); contended=ok
  for n in 1 2; do
    if [ -s "$H/c$n.rc" ]; then case "$(cat "$H/c$n.rc")" in 0|126|127) contended="command $n did not wait or fail" ;; esac; fi
    [ ! -s "$H/c$n.out" ] || [ -s "$H/c$n.rc" ] || contended="command $n printed while waiting"
  done
}
stood() { [ "$contended" = ok ] && same "$before" "$after"; }
part_lock() {
  begin lock; sleep 300 & sleeper=$!; bg_pid "$sleeper"; born=$(now)
  mk first; kept=$ID; hold; contend "$kept"
  t 'SC9 a live lock is never broken: a second command waits or fails and changes nothing' stood
  release; wait "$c1" "$c2" 2>/dev/null
  if [ -n "$win" ]; then
    sec; mk pids; hold; cp "$R/lock.d/owner" "$H/owner.real" 2>/dev/null || broken 'no owner file'
    dead=$(bash -c 'echo $$'); sed "s/\(\"pid\"[: ]*\"\{0,1\}\)[0-9][0-9]*/\1$dead/" "$H/owner.real" > "$R/lock.d/owner" 2>/dev/null
    grep -q '"winpid"' "$H/owner.real" 2>/dev/null || broken 'owner has no winpid'
    contend "$ID"
    t 'SC9 a lock whose Windows process is alive holds, even when its pid is gone' stood
    cat "$H/owner.real" > "$R/lock.d/owner" 2>/dev/null; release; wait "$c1" "$c2" 2>/dev/null
  else skip 'SC9 a lock whose Windows process is alive holds' 'Windows only'; fi

  sec; mk base; LODESTAR_SCRATCH_CRASH=ledger-before-rename run sc new crashed
  [ -s "$R/lock.d/owner" ] || broken 'the crash left no lock.d/owner'
  until_ok 50 eval '[ $(now) -ge $((born + 3)) ]'
  if [ "$FX" = ok ]; then
    wp=0; [ -z "$win" ] || wp=$(cat "/proc/$sleeper/winpid")
    jq -c --argjson p "$sleeper" --argjson w "$wp" '.pid = $p | if has("winpid") then .winpid = $w else . end' "$R/lock.d/owner" | tr -d '\r' > "$H/owner.reused" || broken 'owner is not JSON'
    cat "$H/owner.reused" > "$R/lock.d/owner"
  fi
  run sc new after
  t 'SC9 a lock whose process id now belongs to a later or earlier process is stale' eval '[ "$rc" = 0 ] && [ -d "$out" ]'
  sec; mk base2; mkdir -p "$R/lock.d"; echo garbage > "$R/lock.d/owner"
  refuse 'SC9 a lock that cannot be judged stops the command, which names it' 'lock' sc new blocked
  t 'SC9 and that lock stays' grep -q garbage "$R/lock.d/owner"
  rm -f "$R/lock.d/owner"; rmdir "$R/lock.d" 2>/dev/null

  sec; use_root "$H/busy"
  for n in 1 2 3 4; do { sc new "p$n" > "$H/p$n.out" 2>/dev/null; } & eval "q$n=$!"; done; wait "$q1" "$q2" "$q3" "$q4"
  all_recorded() {
    local n line made=0
    for n in 1 2 3 4; do
      line=$(cat "$H/p$n.out"); [ -n "$line" ] || continue
      made=$((made + 1)); has "$(basename "$line")" '.state == "active"' || return 1
    done
    [ "$made" -gt 0 ] && [ "$(ledger | jq -c . | wc -l)" -eq "$made" ]
  }
  t 'SC9 parallel new calls lose no record' all_recorded
  both=ok
  for n in 1 2 3; do
    export LODESTAR_INBOX="$H/home/first$n"
    LODESTAR_SCRATCH_ROOT="$H/a$n" sc new x >/dev/null 2>&1 & q1=$!
    LODESTAR_SCRATCH_ROOT="$H/b$n" sc new x >/dev/null 2>&1 & q2=$!
    wait "$q1" "$q2"; { listed "$H/a$n" && listed "$H/b$n"; } 2>/dev/null || both="round $n lost a root"
  done
  t 'SC9 two first calls on different roots leave both listed' test "$both" = ok
  kill "$sleeper"; wait "$sleeper" 2>/dev/null
}

# --- SC9: crashes ------------------------------------------------------------
crash() { local point=$1; shift; LODESTAR_SCRATCH_CRASH=$point run sc "$@"; [ "$rc" = 137 ] || broken "no crash at $point (rc=$rc)"; }
# whole <id> <tree>: complete in one place, and list shows it
whole() {
  local at="$R/active/$1"
  if [ -d "$R/trash/$1" ]; then [ ! -e "$at" ] || return 1; at="$R/trash/$1"; fi
  same "$2" "$(tree "$at")" && sc list | grep -qF -- "$1"
}
intact() { [ "$(rec "$other")" = "$other_rec" ] && ledger | jq -c .; }
part_crash() {
  begin crash; mk other; other=$ID; other_rec=$(rec "$other")
  survives() { whole "$ID" "$before" && intact && sc purge && whole "$ID" "$before"; }
  for point in done-after-clear ledger-before-rename done-after-move; do
    # An earlier trash time, as a crashed restore leaves it.
    sec; mk "$point"; before=$(tree "$DIR"); edit "$ID" ".trashed = $(ago 30)"; crash "$point" 'done' "$ID"
    if [ "$point" != ledger-before-rename ]; then t "SC9 $point: the earlier trash time is cleared" has "$ID" '.trashed == null'; fi
    t "SC9 done crashing at $point: whole in one place, listed, kept by purge" survives
  done
  for point in ledger-before-rename restore-after-move; do
    sec; mk "$point"; before=$(tree "$DIR"); bin "$ID" "$(ago 3)"; crash "$point" restore "$ID"
    t "SC9 restore crashing at $point: whole in one place, listed, kept by purge" survives
  done
  sec; edit "$ID" ".trashed = $(ago 9)"
  t 'SC9 after a crashed restore the folder stays, however old its trash time' survives
}
part_crashpurge() {
  begin crashpurge; mk other; other=$ID; other_rec=$(rec "$other")
  before=$(ledger); crash ledger-before-rename new lost
  t 'SC9 a new that crashes before the record prints no path and leaves the old ledger' eval '[ -z "$out" ] && same "$before" "$(ledger)"'
  sec; mk next
  t 'SC9 the lock of a crashed command does not block the next one' intact
  for point in purge-after-mark purge-mid-delete; do
    sec; mk "$point"; bin "$ID" "$(ago 8)"; crash "$point" purge
    t "SC9 $point: the record was marked first" has "$ID" '.state == "purging"'
    run sc list
    t "SC9 $point: list shows the folder as partly deleted" eval 'grep -F -- "$ID" <<<"$out" | grep -qiE "part.*delet"'
    refuse "SC9 $point: restore refuses it" . sc restore "$ID"
    run sc purge
    t "SC9 $point: the next purge finishes it" eval '[ "$rc" = 0 ] && gone "$ID" && intact'
  done
  # Last: these two roots stay listed, and one of them has no usable ledger.
  sec; crash_root="$H/fresh"; LODESTAR_SCRATCH_ROOT=$crash_root crash ledger-before-rename new lost
  t 'SC9 new lists the root before it makes a folder there' listed "$crash_root"
  sec; use_root "$H/norecord"; mkdir -p "$R/ledger.jsonl"; run sc new x
  t 'SC9 a new that cannot record its folder fails and prints no path' eval '[ "$rc" != 0 ] && [ "$rc" -lt 126 ] && [ -z "$out" ] && [ -n "$err" ]'
}

# --- SC13, SC14, SC15 --------------------------------------------------------
part_install() {
  begin install; I="$here/agents/claude/global/install.sh"
  cat > "$CLAUDE_SETTINGS" <<'E'
{"model":"fixture","permissions":{"allow":["Bash(ls:*)"]},"hooks":{
 "SessionStart":[{"hooks":[{"type":"command","command":"echo mine"}]}],
 "PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"echo \"pre $HOME\"","timeout":5}]}]}}
E
  old=$(jq -cS . "$CLAUDE_SETTINGS"); run bash "$I"; new=$(jq -cS . "$CLAUDE_SETTINGS")
  t 'SC13 install registers one sweep on SessionStart' jq -e '[.hooks.SessionStart[].hooks[].command | select(test("^bash \".*/scratch\\.sh\" sweep$"))] | length == 1' "$CLAUDE_SETTINGS"
  keeps() { [ "$rc" = 0 ] && jq -ne --argjson a "$old" --argjson b "$new" '($a | del(.hooks)) == ($b | del(.hooks)) and ([$a.hooks | to_entries[] | .key as $k | .value[] | . as $g | $b.hooks[$k] | index($g) != null] | all)'; }
  t 'SC13 install keeps every other hook and setting' keeps
  before=$(cksum < "$CLAUDE_SETTINGS"); run bash "$I"
  t 'SC13 a second install changes nothing' eval '[ "$rc" = 0 ] && [ "$before" = "$(cksum < "$CLAUDE_SETTINGS")" ]'
  for bad in '{"hooks": ' ''; do
    kind='an empty settings file'; [ -z "$bad" ] || kind='invalid JSON'
    printf '%s' "$bad" > "$CLAUDE_SETTINGS"; run bash "$I"
    t "SC13 $kind stops the install and stays as it was" eval '[ "$rc" != 0 ] && [ -n "$err" ] && [ "$(cat "$CLAUDE_SETTINGS")" = "$bad" ]'
  done
  sec; mk place
  only_inside() { local line; while IFS= read -r line; do inside "$line" || return 1; done < "$LODESTAR_INBOX/scratch-roots.txt"; }
  t 'SC14 the listed roots are all in the temp folder' only_inside
  sec; t 'SC14 test.sh runs this file' grep -q '^bash "$here/test-scratch.sh" || failed=1' "$here/test.sh"
  told() {
    local text; text=$(grep -B 8 -A 8 'scratch\.sh' "$here/agents/claude/global/CLAUDE.md") || return 1
    grep -qw new <<<"$text" && grep -qw run <<<"$text" && grep -qw 'done' <<<"$text" && grep -qiE 'test|temporary' <<<"$text"
  }
  t 'SC15 the global bootstrap tells agents to use new, run and done of scratch.sh' told
}

# --- SC11 --------------------------------------------------------------------
ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000'; }
part_hook() {
  begin hook; echo '{}' > "$CLAUDE_SETTINGS"; bash "$here/agents/claude/global/install.sh" >/dev/null 2>&1
  hook=$(jq -r '[.hooks.SessionStart[]?.hooks[]?.command | select(test("scratch\\.sh\" sweep$"))][0] // ""' "$CLAUDE_SETTINGS" | tr -d '\r')
  [ -n "$hook" ] || broken 'install.sh registers no sweep'
  sweep() { (cd "$P" && bash -c "${hook:-false}" <<<'{"hook_event_name":"SessionStart","source":"startup"}'); }
  mk old1; one=$ID; for n in 1 2 3 4 5 6 7 8; do mkdir "$DIR/$n"; (cd "$DIR/$n" && for f in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do : > "$f"; done); done
  bin "$ID" "$(ago 8)"; mk alive; alive=$ID; edit "$ID" ".created = $(ago 30)"
  use_root "$H/root2"; mk old2; two=$ID; bin "$ID" "$(ago 8)"; use_root "$H/root"
  # run captures the output, so it also waits for a sweep that keeps it open.
  start=$(ms); run sweep; took=$(( $(ms) - start ))
  t "SC11 the session-start hook returns within 2 seconds (${took} ms) with exit 0" eval '[ "$rc" = 0 ] && [ "$took" -le 2000 ]'
  all_gone() { [ ! -e "$H/root/trash/$one" ] && [ ! -e "$H/root2/trash/$two" ]; }
  [ "$FX" != ok ] || until_ok 200 all_gone
  t 'SC11 it purges every listed root in the background' all_gone
  t 'SC12 the sweep leaves an old active folder alone' test -f "$H/root/active/$alive/f.txt"
  [ "$FX" != ok ] || until_ok 100 test ! -e "$H/root/lock.d" -a ! -e "$H/root2/lock.d"
  mkdir -p "$R/lock.d"; echo garbage > "$R/lock.d/owner"
  start=$(ms); run sweep; took=$(( $(ms) - start ))
  t "SC11 a purge that fails never blocks the session (${took} ms)" eval '[ "$rc" = 0 ] && [ "$took" -le 2000 ]'
  [ "$FX" != ok ] || sleep 1 # that background purge ends before its folder goes
}

# --- run ---------------------------------------------------------------------
one() { ( trap - EXIT; "part_$1"; echo "END $1" ) > "$tmp/$1.out" 2> "$tmp/$1.err"; }
report() {
  grep -v "^END $1\$" "$tmp/$1.out" | sed "s/^/[$1] /"
  grep -q "^END $1\$" "$tmp/$1.out" || { echo "[$1] FAIL the part stopped before its end"; tail -n 5 "$tmp/$1.err"; echo "FAIL" >> "$tmp/$1.out"; }
  shown="$shown $1"
}
shown=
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
count() { local p; for p in $shown; do grep "^$1" "$tmp/$p.out"; done | wc -l | tr -d ' '; }
failed=$(count FAIL)
echo "Scratch tests: $(count PASS) passed, $failed failed, $(count SKIP) skipped in ${SECONDS}s"
[ "$failed" = 0 ]
