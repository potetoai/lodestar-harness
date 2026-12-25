#!/usr/bin/env bash
# Second tests-first round for scratch-cleanup phase 1: the findings of the
# phase 1 review (plans/active/scratch-cleanup.md). test-scratch.sh stays
# locked, so the few helpers needed here are repeated.
# Every home, root and project lives in one temp folder.
# Usage: bash enforcement/test-scratch-2.sh [part]   (no part: all of them)
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
S="$here/agents/claude/global/scratch.sh"
parts='wait volume env locks slow doubt space third'
case "$(uname -s)" in MSYS*|MINGW*|CYGWIN*) win=1 ;; *) win= ;; esac
for required in jq git; do
  command -v "$required" >/dev/null 2>&1 || { echo "Cannot run required fixture tool: $required" >&2; exit 2; }
done

tmp=$(mktemp -d "${TMPDIR:-/tmp}/lodestar-scratch-test.XXXXXXXX") || exit 2
tmp=$(cd "$tmp" && pwd -P)
unlink_dir() { cmd //c rmdir "$(cygpath -w "$(dirname "$1")")\\$(basename "$1")" >/dev/null 2>&1; }
cleanup() {
  local pid link n
  while read -r pid; do kill -9 "$pid"; done < <(cat "$tmp"/*/pids 2>/dev/null) 2>/dev/null
  case "$tmp" in /*/lodestar-scratch-test.*) ;; *) return ;; esac
  # Links go first and one by one. A junction to a volume id does not look like
  # a link here, so the tests write down each one they make, wherever it moved.
  if [ -n "$win" ]; then
    find "$tmp" -name 'volume-link' 2>/dev/null | while IFS= read -r link; do unlink_dir "$link"; done
    find "$tmp" -type l 2>/dev/null | while IFS= read -r link; do unlink_dir "$link"; done
    if find "$tmp" -name 'volume-link' 2>/dev/null | grep -q .; then echo "Left alone, a link is still in it: $tmp" >&2; return; fi
  fi
  for n in 1 2 3 4 5 6 7 8 9 10; do
    rm -rf -- "$tmp" 2>/dev/null
    [ -e "$tmp" ] || return 0
    sleep 1
  done
  echo "Could not remove $tmp" >&2
}
trap cleanup EXIT
trap 'exit 130' INT TERM
unset LODESTAR_SKIP_HOOKS LODESTAR_SCRATCH_CRASH CLAUDE_PROJECT_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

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
begin() { # a home, a root and a project of its own for the part
  H="$tmp/$1"; R="$H/root"; P="$H/app"
  mkdir -p "$H/home/.claude" "$H/tmp" "$P"; : > "$H/pids"
  export HOME="$H/home" LODESTAR_INBOX="$H/home/.lodestar" LODESTAR_SCRATCH_ROOT="$R" \
    TMPDIR="$H/tmp" CLAUDE_CODE_SESSION_ID=session-main
  if [ -n "$win" ]; then USERPROFILE=$(cygpath -w "$HOME"); export USERPROFILE; fi
  git -C "$P" init -q || broken 'fixture: git init'
}
sc() { (cd "$P" && bash "$S" "$@"); }
run() { out=$("$@" 2>"$H/err"); rc=$?; err=$(cat "$H/err"); }
mk() { # mk <name>: a scratch folder with content; sets ID, DIR
  run sc new "$1"
  ID=$(basename "${out:-none}") DIR="$R/active/$(basename "${out:-none}")"
  if [ "$rc" != 0 ] || [ ! -d "$DIR" ]; then broken "scratch.sh new gave no folder: $err"; ID=none DIR="$H/none"; fi
  mkdir -p "$DIR/sub dir"; echo "$1" > "$DIR/f.txt"; echo "deep $1" > "$DIR/sub dir/g.txt"
}
ledger() { tr -d '\r' < "$R/ledger.jsonl"; }
has() { ledger | jq -cR --arg i "$1" 'fromjson? | select(.id == $i)' | jq -e "$2"; }
edit() { # edit <id> <jq filter>
  ledger | jq -c --arg i "$1" "if .id == \$i then $2 else . end" | tr -d '\r' > "$H/ledger.new"
  if [ -s "$H/ledger.new" ]; then cat "$H/ledger.new" > "$R/ledger.jsonl"; else broken 'ledger is missing or not JSON lines'; fi
}
bin() { # bin <id>: put a folder in the trash by hand, 8 days ago
  { mkdir -p "$R/trash" && mv "$R/active/$1" "$R/trash/$1"; } || broken "fixture: move $1"
  edit "$1" ".state = \"trashed\" | .trashed = $(( $(date +%s) - 8 * 86400 ))"
}
gone() { [ ! -e "$R/trash/$1" ] && [ ! -e "$R/active/$1" ]; }
# live: sets LIVE to the lock text of a running scratch.sh. A run marker has it.
live() {
  local n
  mk alive
  sc run "$ID" -- bash -c 'touch "$1/alive"; exec sleep 300' _ "$H" >/dev/null 2>&1 &
  until_ok 200 test -e "$H/alive" || broken 'run did not start'
  LIVE=$(cat "$R/runs/$ID".* 2>/dev/null)
  LIVEPID=$(jq -r .pid <<<"$LIVE" | tr -d '\r')
  [ -n "$LIVEPID" ] && kill -0 "$LIVEPID" || broken 'the run marker names no live process'
  for n in $! "$LIVEPID"; do echo "$n" >> "$H/pids"; done
}
lock() { mkdir -p "$R/$1" && printf '%s\n' "$2" > "$R/$1/owner"; }
unlock() { rm -f "$R/$1/owner"; rmdir "$R/$1" 2>/dev/null; }

# --- finding 1: a junction to a volume id --------------------------------------
volume_link() { # volume_link <target> <link>, both in the temp folder
  local target volume
  target=$(cygpath -w "$1")
  volume=$(MSYS2_ARG_CONV_EXCL='*' mountvol "${target:0:2}" /L | tr -d ' \r\n')
  case $volume in '\\?\Volume{'*'}\') ;; *) broken 'fixture: no volume id'; return ;; esac
  cmd //c mklink //J "$(cygpath -w "$2")" "$volume${target:3}" >/dev/null 2>&1
  [ -e "$2/keep" ] || broken "fixture: volume link $2"
}
part_volume() {
  begin volume; mkdir -p "$H/target/d"; echo keep > "$H/target/keep"; echo keep > "$H/target/d/f"
  safe() { grep -q keep "$H/target/keep" && grep -q keep "$H/target/d/f"; }
  if [ -z "$win" ]; then
    skip 'SC7 purge keeps a folder with a junction to a volume id' 'Windows only'
    skip 'SC8 a root, active or trash that is such a junction is refused' 'Windows only'
  else
    mk vol; vol=$ID; volume_link "$H/target" "$DIR/sub dir/volume-link"; bin "$vol"
    mk plain; plain=$ID; mkdir -p "$DIR/thư mục & 100%/sâu"; echo x > "$DIR/thư mục & 100%/sâu/f"
    long=$DIR; for n in 1 2 3 4 5; do long=$long/$(printf "$n%.0s" {1..60}); done; mkdir -p "$long"
    cmd //c mklink //J "$(cygpath -w "$DIR/sub dir/loop")" "$(cygpath -w "$DIR")" >/dev/null 2>&1
    [ -L "$DIR/sub dir/loop" ] || broken 'fixture: loop junction'
    bin "$plain"
    run sc purge
    t 'SC7 purge does not delete through a junction to a volume id' safe
    t 'SC7 purge keeps that folder' test -d "$R/trash/$vol/sub dir"
    t 'SC7 purge names that folder' grep -qF -- "$vol" <<<"$err"
    t 'SC7 purge still deletes long and non-English names and an ordinary junction loop' gone "$plain"
    good=$R; mkdir -p "$H/target2/d"; echo keep > "$H/target2/keep"
    refused() { [ "$rc" != 0 ] && [ -z "$out" ] && [ -n "$err" ] && [ "$(ls -A "$H/target2" | tr '\n' ' ')" = 'd keep ' ] && [ -z "$(ls -A "$H/target2/d")" ]; }
    for kind in root active trash; do
      sec; case_root="$H/link-$kind"; mkdir -p "$case_root"
      if [ "$kind" = root ]; then volume_link "$H/target2" "$case_root/volume-link"; case_root="$case_root/volume-link"
      else
        # The link needs its real name here; cleanup finds it by "volume-link".
        volume_link "$H/target2" "$case_root/$kind"
      fi
      run env LODESTAR_SCRATCH_ROOT="$case_root" bash -c 'cd "$1" && bash "$2" new x' _ "$P" "$S"
      t "SC8 new refuses a scratch root whose $kind is a junction to a volume id" refused
      [ "$kind" = root ] || unlink_dir "$case_root/$kind"
    done
    R=$good
  fi
}

# --- findings 2 and 6: the environment of a run --------------------------------
part_env() {
  begin env; mk work
  # shellcheck disable=SC2016 -- expanded by the inner shell
  run sc run "$ID" -- bash -c 'mkdir -p "$TMPDIR/bin" && printf "#!/bin/sh\necho stub\n" > "$TMPDIR/bin/gh" && chmod +x "$TMPDIR/bin/gh" && PATH="$TMPDIR/bin:$PATH" && gh'
  t 'SC10 a program put in front of PATH under TMPDIR is the one that runs' test "$out" = stub
  sec; names='ID DIR ROOT STATE PROJECT SESSION HELD MARKER ME win now week inbox session id rc'
  seen=$(work=$ID; for name in $names; do export "$name=from outside"; done
    # shellcheck disable=SC2086 -- a list of names
    cd "$P" && bash "$S" run "$work" -- env 2>/dev/null | tr -d '\r' | grep -E "^(${names// /|})=" | grep -v '=from outside$'
    [ "${PIPESTATUS[0]}" = 0 ] || echo 'the run failed')
  rc=${seen//$'\n'/ }
  t 'SC10 run passes the environment on as it was' test -z "$seen"
  t 'SC10 and removes its marker after such a run' test -z "$(ls -A "$R/runs" 2>/dev/null)"
  run sc run "$ID" -- valid_id abc
  t 'SC10 run runs programs, not functions of the script' test "$rc" = 127
}

# --- findings 4, 5, 10: locks ---------------------------------------------------
part_locks() {
  begin locks; live; mk due; due=$ID; bin "$due"; mk stay; stay=$ID
  lock lock.d "$LIVE"; before=$(ledger)
  sc purge >/dev/null 2>"$H/purge.err" & purge=$!; echo "$purge" >> "$H/pids"
  sleep 3
  waits() { [ -f "$R/trash/$due/f.txt" ] && [ "$before" = "$(ledger)" ]; }
  t 'SC9 purge deletes nothing while another command holds the root lock' waits
  # Finding 10: a "done" that ended while this purge waited.
  { mv "$R/active/$stay" "$R/trash/$stay" && edit "$stay" ".state = \"trashed\" | .trashed = $(date +%s)"; } || broken 'fixture: done meanwhile'
  unlock lock.d; wait "$purge"; rc=$?; err=$(cat "$H/purge.err")
  t 'SC9 it goes on when the lock is free' gone "$due"
  t 'SC6 a folder trashed while purge waited is no problem to report' eval '[ "$rc" = 0 ] && ! grep -qF -- "$stay" <<<"$err" && [ -d "$R/trash/$stay" ]'

  sec; mk marked; mkdir -p "$R/runs"; echo garbage > "$R/runs/$ID.1.1"
  run sc 'done' "$ID"
  still() { [ "$rc" != 0 ] && [ -f "$R/active/$ID/f.txt" ] && has "$ID" '.state == "active"' && grep -qF -- "$ID" <<<"$err"; }
  t 'SC10 done refuses while a run marker cannot be judged' still
  t 'SC10 and that marker stays' test -e "$R/runs/$ID.1.1"
  rm -f "$R/runs/$ID.1.1"

  if [ -r /proc/self/ns/pid ] || [ -L /proc/self/ns/pid ]; then
    sec; dead=$(bash -c 'echo $$')
    jq -e 'has("ns")' <<<"$LIVE" >/dev/null || broken 'the owner text has no process namespace'
    other=$(jq -c --argjson p "$dead" '.pid = $p | .ns = "pid:[1]"' <<<"$LIVE")
    lock lock.d "$other"; run sc new blocked
    t 'SC9 a lock from another process namespace is never taken as gone' eval '[ "$rc" != 0 ] && [ -z "$out" ] && grep -q "lock.d/owner" <<<"$err" && [ "$(cat "$R/lock.d/owner")" = "$other" ]'
    unlock lock.d
    sec; jq -e 'has("ns")' <<<"$LIVE" >/dev/null || broken 'the owner text has no process namespace'
    echo "$other" > "$R/runs/$ID.1.1"; run sc 'done' "$ID"
    t 'SC10 nor is a run from another process namespace' still
    rm -f "$R/runs/$ID.1.1"
  else skip 'SC9 a lock or run from another process namespace' 'Linux only'; fi
}
# A lock of a live owner, for longer than any command waits.
part_wait() {
  begin wait; live; lock lock.d "$LIVE"
  run sc new late
  held() { [ "$rc" != 0 ] && [ "$rc" -lt 126 ] && [ -z "$out" ] && [ "$(cat "$R/lock.d/owner")" = "$LIVE" ]; }
  t 'SC9 a command that waited its full time fails and leaves the live lock' held
  names() { grep -q "$LIVEPID" <<<"$err" && grep -q 'lock.d/owner' <<<"$err"; }
  t 'SC9 it names the process and the lock' names
}

# --- finding 3: a long delete --------------------------------------------------
part_slow() {
  begin slow; mk big; big=$ID; bin "$big"; mk next; next=$ID
  # A find that waits before it deletes stands for a very large folder.
  real=$(command -v find); mkdir -p "$H/stub"
  { echo '#!/usr/bin/env bash'
    echo "case \" \$* \" in *' -delete '*) touch '$H/deleting'; n=1200; until [ -e '$H/go' ] || [ \$n = 0 ]; do n=\$((n-1)); sleep 0.1; done ;; esac"
    echo "exec '$real' \"\$@\""; } > "$H/stub/find"; chmod +x "$H/stub/find"
  (export PATH="$H/stub:$PATH"; sc purge) >/dev/null 2>&1 & purge=$!; echo "$purge" >> "$H/pids"
  until_ok 200 test -e "$H/deleting" || broken 'purge did not start to delete'
  t 'SC9 the folder is marked before it is deleted' has "$big" '.state == "purging"'
  t 'SC9 a long delete does not hold the root lock' test ! -e "$R/lock.d/owner"
  run timeout 20 bash -c 'cd "$1" && bash "$2" new quick' _ "$P" "$S"
  t 'SC9 new works during a long delete' eval '[ "$rc" = 0 ] && [ -d "$out" ]'
  start=$(date +%s); run timeout 25 bash -c 'cd "$1" && bash "$2" purge' _ "$P" "$S"; took=$(( $(date +%s) - start ))
  t "SC9 a second purge leaves the work to the first (${took} s)" eval '[ "$rc" = 0 ] && [ "$took" -le 15 ] && [ -f "$R/trash/$big/f.txt" ]'
  run timeout 25 bash -c 'cd "$1" && bash "$2" "done" "$3"' _ "$P" "$S" "$next"
  t 'SC9 done works during a long delete' eval '[ "$rc" = 0 ] && [ -f "$R/trash/$next/f.txt" ] && has "$next" ".state == \"trashed\""'
  run sc restore "$big"
  t 'SC9 restore refuses the folder that is being deleted' test "$rc" != 0
  touch "$H/go"; wait "$purge"; rc=$?
  finished() { [ "$rc" = 0 ] && gone "$big" && ! has "$big" . && has "$next" . && [ "$(ledger | jq -c . | wc -l)" -eq 2 ] && [ ! -e "$R/purge.d" ]; }
  t 'SC9 the first purge then ends, and no other record is lost' finished
}

# --- second review: a check that cannot be made means keep ---------------------
stub() { # stub <program> <case pattern for its arguments> <what it does then>
  local real; real=$(command -v "$1"); mkdir -p "$H/stub-$1"
  { echo '#!/usr/bin/env bash'; echo "case \" \$* \" in $2) $3 ;; esac"; echo "exec '$real' \"\$@\""; } > "$H/stub-$1/$1"
  chmod +x "$H/stub-$1/$1"
}
with_stub() { (export PATH="$H/stub-$1:$PATH"; shift; sc "$@"); }
part_doubt() {
  begin doubt; mkdir -p "$H/target/d"; echo keep > "$H/target/keep"; echo keep > "$H/target/d/f"
  safe() { grep -q keep "$H/target/keep" && grep -q keep "$H/target/d/f"; }
  kept() { safe && [ -f "$R/trash/$ID/f.txt" ] && [ -f "$R/trash/$ID/sub dir/g.txt" ] && has "$ID" '.state == "trashed"' && grep -qF -- "$ID" <<<"$err"; }
  back() { [ "$rc" = 0 ] && [ -f "$R/active/$ID/f.txt" ] && has "$ID" '.state == "active"'; }
  if [ -n "$win" ]; then
    mk vol; volume_link "$H/target" "$DIR/sub dir/volume-link"; bin "$ID"
    # The arguments of the listing only, so the deletes stay real.
    stub find "' . -xdev -type d '*" 'exit 254'; stub robocopy "*" 'exit 16'; stub iconv "*' UTF-16 '*" 'exit 1'
    run with_stub find purge; t 'SC7 a folder list that fails means keep' kept
    run with_stub robocopy purge; t 'SC7 a Windows list that fails means keep' kept
    run with_stub iconv purge; t 'SC7 a Windows list that cannot be read means keep' kept
    run sc restore "$ID"; t 'SC5 a folder that purge refused can be restored' back
    sec; mk colon; mkdir "$DIR/a:b?c"; echo x > "$DIR/a:b?c/f"; bin "$ID"
    run sc purge; t 'SC6 purge deletes a folder with a colon in a name' gone "$ID"
    skip 'SC7 purge keeps a folder with a bind mount' 'Linux only'
  else
    skip 'SC7 a folder check that fails means keep' 'Windows only'
    if unshare -rm true 2>/dev/null; then
      mk bind; mkdir "$DIR/my mnt"; bin "$ID"
      # shellcheck disable=SC2016 -- expanded by the inner shell
      run unshare -rm bash -c 'mount --bind "$1" "$2" && [ -f "$2/keep" ] && cd "$3" && bash "$4" purge' _ "$H/target" "$R/trash/$ID/my mnt" "$P" "$S"
      t 'SC7 purge keeps a folder with a bind mount in it' kept
      run sc restore "$ID"; t 'SC5 that folder can be restored' back
    else skip 'SC7 purge keeps a folder with a bind mount' 'no user namespaces here'; fi
  fi
}
# A head that fails stands for a full disk.
part_space() {
  begin space; mk due; bin "$ID"; own="$R/.lodestar-scratch-reserve"
  echo mine > "$R/reserve"
  t 'SC6 new leaves a reserve file for a full disk' eval '[ "$(wc -c < "$own")" -eq 262144 ]'
  stub head '*' 'exit 1'; run with_stub head purge
  t 'SC6 purge works on a full disk and gives the reserve up' eval '[ "$rc" = 0 ] && gone "$ID" && [ ! -e "$own" ]'
  t "SC6 it leaves a user's own file alone" grep -q mine "$R/reserve"
  echo mine > "$own"; run with_stub head purge
  t 'SC6 also one with the name of the reserve file' grep -q mine "$own"
}

# --- third review ---------------------------------------------------------------
part_third() {
  begin third; mkdir -p "$H/target"; echo keep > "$H/target/keep"
  if [ -z "$win" ]; then
    skip 'SC3 done refuses a folder that is a junction to a volume id' 'Windows only'
    skip 'SC7 purge keeps a junction with a line break in its name' 'Windows only'
    skip 'SC6 a folder trashed anew during the check gets a new 7 days' 'Windows only'
    return
  fi
  mk swapped; mv "$DIR" "$H/away"; volume_link "$H/target" "$DIR"; before=$(ledger)
  run sc 'done' "$ID"
  t 'SC3 done refuses a folder that is a junction to a volume id' eval '[ "$rc" != 0 ] && grep -q keep "$H/target/keep" && [ ! -e "$R/trash/$ID" ] && [ "$before" = "$(ledger)" ]'
  unlink_dir "$DIR"
  sec; mkdir -p "$H/target2"; echo keep > "$H/target2/keep"
  mk lines; mkdir "$DIR/x"; volume_link "$H/target2" "$DIR/volume-link"
  odd=$'x\ncomplete'; mv "$DIR/volume-link" "$DIR/$odd"; [ -f "$DIR/$odd/keep" ] || broken 'fixture: line break in a name'
  bin "$ID"; run sc purge
  t 'SC7 purge keeps a junction with a line break in its name' eval 'grep -q keep "$H/target2/keep" && [ -f "$R/trash/$ID/f.txt" ]'
  mv "$R/trash/$ID/$odd" "$R/trash/$ID/volume-link" 2>/dev/null; unlink_dir "$R/trash/$ID/volume-link"
  sec; mk anew; bin "$ID"; t0=$(date +%s)
  stub find "' . -xdev -type d '*" "( cd '$P' && bash '$S' restore '$ID' && bash '$S' done '$ID' && touch '$H/anew' ) >/dev/null 2>&1"
  run with_stub find purge
  [ -e "$H/anew" ] || broken 'fixture: no restore and done during the check'
  t 'SC6 a folder trashed anew during the check gets a new 7 days' eval '[ -f "$R/trash/$ID/f.txt" ] && has "$ID" ".state == \"trashed\" and .trashed >= $t0"'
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
echo "Scratch tests, round 2: $(count PASS) passed, $failed failed, $(count SKIP) skipped in ${SECONDS}s"
[ "$failed" = 0 ]
