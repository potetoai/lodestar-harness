#!/usr/bin/env bash
# Scratch folders for agents: test and temporary files go into a recorded
# folder, "done" moves it to a trash, "purge" deletes it after 7 days there.
#   scratch.sh new <name>                       make a folder, print its path; its base name is the id
#   scratch.sh run <id> [--session <id>] -- <command...>   run with the temp folder inside it
#   scratch.sh done <id> [--session <id>]       move it to the trash
#   scratch.sh restore <id>                     bring it back
#   scratch.sh list | purge                     show all | delete what is due
#   scratch.sh sweep                            SessionStart hook: tidy in the background
#   scratch.sh session                          SessionStart hook: a temp folder for all commands of the session
#   scratch.sh tidy                             trash the session folders unused for 3 days, then purge
#   scratch.sh check <session> <kind>:<path>... for delete-guard.sh: is it this session's scratch; changes nothing
# Only a ledger record makes a folder ours, never its name, place or age.
# Every doubt means: keep the files and say so.
set -uo pipefail
_scratch_env=$(export -p) # "run" gives its command this, not what is set below
self=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")

if [ "${1:-}" = sweep ]; then # never blocks or fails a session
  inbox=${LODESTAR_INBOX:-${HOME:-}/.lodestar}
  [ "${LODESTAR_SKIP_HOOKS:-}" != 1 ] && [ -s "$inbox/scratch-roots.txt" ] || exit 0
  # The background shell itself must not keep the output of the hook open.
  { ( cd / && exec nohup bash "$self" tidy ) </dev/null > "$inbox/scratch-sweep.log" 2>&1 & } 2>/dev/null
  exit 0
fi
# Claude Code puts the text of $CLAUDE_ENV_FILE in front of every Bash command
# of the session. Whatever goes wrong: exit 0, nothing written, and commands
# keep the normal temp folder. This part also runs in an old Bash.
if [ "${1:-}" = session ]; then
  [ "${LODESTAR_SKIP_HOOKS:-}" != 1 ] && [ -n "${CLAUDE_ENV_FILE:-}" ] && [ -n "${HOME:-}" ] || exit 0
  in=; [ -t 0 ] || IFS= read -r -d '' -t 2 in
  sid=$(printf '%s' "$in" | jq -r '.session_id | select(type == "string" and . != "unknown" and (test("[[:cntrl:]]") | not))' 2>/dev/null | tr -d '\r')
  [ -n "$sid" ] && cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null && git rev-parse --show-toplevel >/dev/null 2>&1 || exit 0
  inbox=${LODESTAR_INBOX:-$HOME/.lodestar}
  mkdir -p "$inbox" 2>/dev/null
  line=$(CLAUDE_CODE_SESSION_ID=$sid bash "$self" session-line 2>"$inbox/scratch-session.log") && [ -n "$line" ] &&
    printf '\n%s\n' "$line" >> "$CLAUDE_ENV_FILE"
  exit 0
fi

die() { echo "scratch.sh: $*" >&2; exit 1; }
note() { echo "scratch.sh: $*" >&2; }
crash() { [ "${LODESTAR_SCRATCH_CRASH:-}" != "$1" ] || kill -9 $$ "${BASHPID:-$$}"; } # tests only
case "$(uname -s)" in MSYS*|MINGW*|CYGWIN*) win=1 ;; *) win= ;; esac
[ -n "${HOME:-}" ] || die "HOME is not set"
command -v jq >/dev/null || die "jq is not on the PATH"
[ -z "$win" ] || command -v iconv >/dev/null || die "iconv is not on the PATH"
inbox=${LODESTAR_INBOX:-$HOME/.lodestar}
[ -z "$win" ] || inbox=$(cygpath -m -- "$inbox") || die "cannot read the path $inbox"
roots_file=$inbox/scratch-roots.txt
week=604800
unused=259200 # 3 days: a session left open over a weekend keeps its folder
now=$(date +%s)
# Git Bash must not rewrite an argument that looks like a path.
json() { MSYS2_ARG_CONV_EXCL='*' command jq "$@"; }

# --- paths ---------------------------------------------------------------------
# resolve <existing folder>: its real path, links followed; C:/ form on Windows.
resolve() {
  local p
  p=$(cd -P -- "$1" 2>/dev/null && pwd -P) || return 1
  if [ -n "$win" ]; then cygpath -ml -- "$p"; else printf '%s\n' "$p"; fi
}
key() { if [ -n "$win" ]; then printf '%s' "${1,,}"; else printf '%s' "$1"; fi; } # for comparing
there() { [ -e "$1" ] || [ -L "$1" ]; }
# plain_child <folder> <name>: Windows itself lists it as a folder that is no
# junction or other reparse point. Git Bash takes a junction to a volume id
# (\\?\Volume{...}) for a plain folder: no -L, same device, and find walks in.
plain_child() {
  [ -n "$win" ] || return 0
  (cd -- "$1" && DIRCMD='' MSYS2_ARG_CONV_EXCL='*' cmd /d /u /c dir /AD-L /B) </dev/null 2>/dev/null |
    iconv -f UTF-16LE -t UTF-8 | tr -d '\r' | grep -ixF -- "$2" >/dev/null
}
# only_plain <folder in the trash>: find would walk only into folders that
# Windows lists as plain ones. robocopy /L only lists, and enters no junction;
# whatever it does not list (also after an error) means keep.
only_plain() {
  local log=${2:-$ROOT/purge.d/folders} bad rc at mount
  if [ -z "$win" ]; then
    # A bind mount can have the same device number, so -xdev would enter it.
    [ -r /proc/self/stat ] || return 0 # macOS has none
    at=
    while read -r _ _ _ _ mount _; do
      at=$(printf '%b' "${mount//\\/\\0}") || return 1
      case $at/ in "$1"/*) note "a mount is in it: $at"; return 1 ;; esac
    done < /proc/self/mountinfo
    [ -n "$at" ] || { note "cannot read the mounts, so kept: $1"; return 1; }
    return 0
  fi
  rm -f "$log"
  (cd -- "$1" && MSYS2_ARG_CONV_EXCL='*' robocopy . "$(cygpath -w "$log.none")" /L /E /XJ /NFL /NJH /NJS /NC /NS /NP \
    /R:0 /W:0 "/UNILOG:$(cygpath -w "$log")") </dev/null >/dev/null 2>&1
  [ $? -lt 8 ] && [ -s "$log" ] || return 1
  bad=$(cd -- "$1" && LC_ALL=C awk '
    list == 1 { sub(/\r$/, ""); sub(/^[\t ]+/, ""); gsub(/\\/, "/"); if ($0 == "") next
      # Git Bash stores these characters in names as U+F000 plus their code.
      if (/\357\200/) { gsub(/\357\200\242/, "\""); gsub(/\357\200\252/, "*"); gsub(/\357\200\272/, ":")
        gsub(/\357\200\274/, "<"); gsub(/\357\200\276/, ">"); gsub(/\357\200\277/, "?") }
      gsub(/\357\201\274/, "|")
      if (top == "") top = $0; else if (index($0, top) == 1) { sub(/\/$/, ""); plain["./" substr($0, length(top) + 1)] = 1 }
      next }
    { last = $0 }
    $0 == "." { seen = 1; next }
    $0 != "complete" && !($0 in plain) && bad == "" { bad = $0 }
    END { if (bad != "") print bad; else if (top == "" || !seen || last != "complete") print "(no full list of its folders)" }' list=1 <(iconv -f UTF-16 -t UTF-8 "$log") list=2 \
    <(find . -xdev -type d \( -name $'*\n*' -printf 'a line break in a name\n' -o -print \) && echo complete))
  rc=$?
  rm -f "$log"
  [ "$rc" = 0 ] && [ -z "$bad" ] && return 0
  note "not a plain folder: $1/${bad#./}"; return 1
}
device() { stat -c %d "$1" 2>/dev/null || stat -f %d "$1" 2>/dev/null; }

# use_root <path>: check it and set ROOT. Returns 1 when its drive is not
# connected; a root that is not acceptable stops the command.
use_root() {
  local raw=$1 d rest='' home
  [ -n "$raw" ] || die "the scratch root is empty"
  if [ -n "$win" ]; then
    case $raw in [A-Za-z]:[/\\]*|/[!/]*) ;; *) die "the scratch root is a drive or not a full path: $1" ;; esac
    raw=$(cygpath -m -- "$raw") || die "cannot read the scratch root: $1"
    [ -d "${raw:0:3}" ] || return 1
  else
    case $raw in /*) ;; *) die "the scratch root is not a full path: $1" ;; esac
  fi
  case "$raw/" in */../*|*/./*) die "the scratch root holds . or ..: $1" ;; esac
  while [ "${raw%/}" != "$raw" ]; do raw=${raw%/}; done
  case $raw in ''|[A-Za-z]:) die "the scratch root is a drive: $1" ;; esac
  [ ! -L "$raw" ] || die "the scratch root is a link: $1"
  d=$raw
  while [ ! -d "$d" ]; do
    ! there "$d" || die "not a folder: $d (scratch root $1)"
    rest=/${d##*/}$rest d=${d%/*}
    case $d in ''|[A-Za-z]:) d=$d/ ;; esac
  done
  d=$(resolve "$d") || die "cannot open the scratch root: $1"
  ROOT=${d%/}$rest
  case $ROOT in ''|[A-Za-z]:) die "the scratch root is a drive: $1" ;; esac
  for home in "$HOME" ${USERPROFILE:+"$USERPROFILE"}; do
    home=$(resolve "$home") || continue
    case "$(key "$home")/" in "$(key "$ROOT")"/*) die "the scratch root is or holds the home folder: $1" ;; esac
  done
  if [ -d "$ROOT" ] && [ "$(device "$ROOT")" != "$(device "$ROOT/..")" ]; then die "the scratch root is a drive: $1"; fi
  d=$ROOT
  while :; do
    if there "$d/.git" || { [ -f "$d/HEAD" ] && [ -d "$d/objects" ] && [ -d "$d/refs" ]; }; then
      die "the scratch root is inside a git repository ($d): $1"
    fi
    case $d in */*) d=${d%/*} ;; *) break ;; esac
  done
  for d in active trash; do
    [ ! -L "$ROOT/$d" ] && { ! there "$ROOT/$d" || plain_child "$ROOT" "$d"; } || die "$d of the scratch root is a link: $ROOT/$d"
  done
  ! there "$ROOT" || plain_child "${ROOT%/*}/" "${ROOT##*/}" || die "the scratch root is a link: $1"
}

# read_roots [quiet]: every listed root is checked before any is used. ROOTS:
# those that are there; KNOWN: also those without a folder yet. With a path only
# the roots that hold it, by spelling: each root costs time to check.
read_roots() { # [quiet] [path]
  local line a b
  ROOTS=() KNOWN=()
  [ -e "$roots_file" ] || return 0
  [ -r "$roots_file" ] || die "cannot read $roots_file"
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    [ -n "$line" ] || continue
    if [ -n "${2:-}" ]; then
      a=$2 b=$line; [ -z "$win" ] || a=${a,,} b=${b,,}
      case $a in "$b"/*) ;; *) continue ;; esac
    fi
    if ! use_root "$line"; then [ -n "${1:-}" ] || note "skipped, the drive is not connected: $line"; continue; fi
    ! known || continue
    KNOWN+=("$ROOT")
    if [ -d "$ROOT" ]; then ROOTS+=("$ROOT"); else [ -n "${1:-}" ] || note "skipped, the folder is not there: $line"; fi
  done < "$roots_file"
}
known() { local r; for r in ${KNOWN[@]+"${KNOWN[@]}"}; do [ "$(key "$r")" != "$(key "$ROOT")" ] || return 0; done; return 1; }

# child <active|trash> <id>: sets DIR; true only for a real folder that is a
# direct child of that folder of ROOT, on the same drive, and no link.
child() {
  DIR=${ROOT:?}/${1:?}/${2:?}
  valid_id "$2" && [ ! -L "$ROOT/$1" ] && [ ! -L "$DIR" ] && [ -d "$DIR" ] &&
    [ "$(key "$(resolve "$DIR")")" = "$(key "$DIR")" ] && [ "$(device "$DIR")" = "$(device "$ROOT")" ] &&
    plain_child "$ROOT/$1" "$2"
}
valid_id() { case $1 in ''|-*|*[!abcdefghijklmnopqrstuvwxyz0123456789-]*) return 1 ;; esac; }

# --- processes and locks -------------------------------------------------------
# started <pid>: when it began. 1: no such process, 2: cannot tell.
started() {
  local line boot
  if [ -n "$win" ]; then
    [ -d "/proc/$1" ] || return 1
    stat -c %Y "/proc/$1" 2>/dev/null || return 2
  elif [ -r /proc/self/stat ]; then
    [ -d "/proc/$1" ] || return 1
    { read -r line < "/proc/$1/stat" && read -r boot < /proc/sys/kernel/random/boot_id; } 2>/dev/null || return 2
    set -- ${line##*) }
    [ "$1" != Z ] || return 1
    echo "$boot:${20}"
  else # macOS
    line=$(LC_ALL=C TZ=UTC0 ps -o stat= -o lstart= -p "$1" 2>/dev/null)
    if [ -z "$line" ]; then ps -p $$ >/dev/null 2>&1 && return 1; return 2; fi
    set -- $line
    case $1 in Z*) return 1 ;; esac
    shift; echo "$*"
  fi
}
me() { # the JSON that names this process in a lock or a run marker
  local start winpid='' ns=''
  start=$(started $$) && [ -n "$start" ] || die "cannot read the start time of this process"
  if [ -n "$win" ]; then
    read -r winpid < /proc/$$/winpid && [ -n "$winpid" ] || die "cannot read the Windows id of this process"
    winpid="\"winpid\":$winpid,"
  fi
  # A process id means nothing in another Linux process namespace (a container).
  if [ -z "$win" ] && [ -r /proc/self/stat ]; then
    ns=$(readlink /proc/self/ns/pid) && [ -n "$ns" ] || die "cannot read the process namespace"
    ns="\"ns\":\"$ns\","
  fi
  ME="{\"pid\":$$,$winpid$ns\"start\":\"$start\"}"
}
# alive <JSON of me>: 0 yes, 1 confirmed gone, 2 cannot tell. Sets KEY, WHO.
alive() {
  local pid winpid ns start got list
  WHO='no readable owner'
  [[ $1 =~ ^\{\"pid\":([0-9]+),(\"winpid\":([0-9]+),)?(\"ns\":\"([^\"]+)\",)?\"start\":\"([^\"]+)\"\}$ ]] || return 2
  pid=${BASH_REMATCH[1]} winpid=${BASH_REMATCH[3]} ns=${BASH_REMATCH[5]} start=${BASH_REMATCH[6]}
  WHO="process $pid${winpid:+, Windows process $winpid}"
  KEY=$pid-${start//[!0-9A-Za-z]/-}
  if [ -n "$win" ]; then
    [ -n "$winpid" ] || return 2
    got=; { read -r got < "/proc/$pid/winpid"; } 2>/dev/null
    if [ "$got" != "$winpid" ]; then
      # Not visible here (another Git Bash, or gone): ask Windows. A stopped
      # process has a mark before its first column.
      list=$(ps -W 2>/dev/null | awk 'NR > 1 { print ($1 ~ /^[0-9]+$/) ? $4 : $5 }')
      read -r got < /proc/$$/winpid
      grep -qx "$got" <<<"$list" || return 2
      if grep -qx "$winpid" <<<"$list"; then return 0; else return 1; fi
    fi
  fi
  if [ -z "$win" ] && [ -r /proc/self/stat ]; then
    [ -n "$ns" ] && [ "$(readlink /proc/self/ns/pid)" = "$ns" ] || return 2
  fi
  got=$(started "$pid") || return $?
  [ -n "$got" ] || return 2
  [ "$got" = "$start" ]
}

HELD=() TAKING='' ME='' MARKER=''
# take <file>: the lock is the file. It appears whole and only once, by a hard
# link. Waits at most 30 seconds for a live owner; with "once" it returns 1.
take() {
  local file=$1 mine=$1.take.$$.$RANDOM text rc misses=0 end=$((SECONDS + 30))
  [ -n "$ME" ] || me
  TAKING=$mine
  while :; do
    mkdir -p "${file%/*}" 2>/dev/null
    if printf '%s\n' "$ME" 2>/dev/null > "$mine" && ln "$mine" "$file"; then
      HELD+=("$file"); rm -f "$mine"; TAKING=; return 0
    fi 2>/dev/null
    rc=3
    if text=$(cat "$file" 2>/dev/null); then alive "$text"; rc=$?; fi
    case $rc in
      0) if [ "${2:-}" = once ]; then rm -f "$mine"; TAKING=; return 1; fi
        # Windows gives a process id to a new program after a while.
        [ "$SECONDS" -lt "$end" ] || die "busy: $WHO holds the lock $file. If that is no scratch.sh, remove the lock by hand" ;;
      1) # Its owner is gone. The right to remove this one owner is a lock of
         # its own, so a slow second process cannot remove the next owner.
        take "$file.break-$KEY"; TAKING=$mine
        [ "$(cat "$file" 2>/dev/null)" != "$text" ] || rm -f "$file"
        drop; continue ;;
      2) # Gone since the read, or not readable: only the second stops us.
        [ "$(cat "$file" 2>/dev/null)" != "$text" ] ||
          die "cannot tell whether the owner of the lock $file still runs. Nothing was changed. Remove the lock by hand when no scratch.sh runs" ;;
      3) misses=$((misses + 1)); [ "$misses" -lt 40 ] || die "cannot make the lock $file (is the disk full, or a kind without hard links, such as exFAT?)" ;;
    esac
    sleep 0.2
  done
}
drop() { # the lock taken last
  local file=${HELD[${#HELD[@]}-1]}
  rm -f "$file"; rmdir "${file%/*}" 2>/dev/null
  unset "HELD[${#HELD[@]}-1]"
}
finish() {
  [ -z "$TAKING" ] || rm -f "$TAKING"
  [ -z "$MARKER" ] || rm -f "$MARKER"
  while [ "${#HELD[@]}" -gt 0 ]; do drop; done
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# --- ledger --------------------------------------------------------------------
ledger_ok() { [ ! -L "$ROOT/ledger.jsonl" ] && { [ ! -e "$ROOT/ledger.jsonl" ] || { [ -f "$ROOT/ledger.jsonl" ] && [ -r "$ROOT/ledger.jsonl" ]; }; }; }
swap() { # <file>.new becomes <file>; a virus scanner may hold it for a moment
  mv -f "$1.new" "$1" 2>/dev/null || { sleep 0.5; mv -f "$1.new" "$1"; } || { rm -f "$1.new"; return 1; }
}
# change <id> <jq filter for its record>: all other lines stay as they are.
change() {
  local f=$ROOT/ledger.jsonl
  # shellcheck disable=SC2016 -- jq variables
  json -Rr --arg id "$1" --argjson now "$now" '. as $line | (fromjson? // null) as $r
    | if ($r | type) == "object" and $r.id == $id then ($r | '"$2"' | tojson) else $line end' < "$f" | tr -d '\r' > "$f.new" ||
    { rm -f "$f.new"; return 1; }
  crash ledger-before-rename
  swap "$f"
}
# table: one line per record: kind, id, state, created, trashed, session,
# project, auto. Kind is ok, or damaged or duplicate: never act on those.
table() {
  ledger_ok || die "cannot read the ledger $ROOT/ledger.jsonl"
  [ -e "$ROOT/ledger.jsonl" ] || return 0
  # shellcheck disable=SC2016 -- jq variables
  json -nRr 'def plain: type == "string" and . != "" and (test("[[:cntrl:]]") | not);
    def time: type == "number" and . > 0 and . < 1e11 and . == floor;
    def id: type == "string" and test("\\A[a-z0-9][a-z0-9-]*\\z");
    [inputs | select(test("[^[:space:]]")) | {l: ., r: (fromjson? // null)}] as $all
    | (reduce ($all[].r | objects | .id | strings) as $i ({}; .[$i] += 1)) as $times
    | [$all[] | select(.r | type != "object") | .l] as $broken
    | $all[] | .l as $l | .r as $r
    | if ($r | type) != "object" or ($r.id | id | not) then ["damaged", "", "", "", "", "", ($l | gsub("[[:cntrl:]]"; " ") | .[0:120]), ""]
      else [(if $times[$r.id] != 1 or any($broken[]; contains($r.id)) then "duplicate"
             elif ($r.project | plain) and ($r.session | plain) and ($r.created | time) and ($r.state | IN("active", "trashed", "purging")) then "ok"
             else "damaged" end),
        $r.id, ($r.state | tostring), (if $r.created | time then $r.created else 0 end | tostring),
        (if $r.trashed == null then "none" elif $r.trashed | time then $r.trashed | tostring else "bad" end),
        ($r.session | tostring), ($r.project | tostring), (if $r.auto == true then "auto" else "" end)] | map(gsub("[[:cntrl:]]"; " ")) end
    | join("\u001f")' < "$ROOT/ledger.jsonl" | tr -d '\r'
}
row() { IFS=$'\x1f' read -r KIND ID STATE CREATED TRASHED SESSION PROJECT AUTO; }
# load <id>: its one good record in ROOT. 1: not there.
load() {
  local all; all=$(table) || die "cannot read the ledger $ROOT/ledger.jsonl"
  while row; do
    [ "$ID" = "$1" ] || continue
    [ "$KIND" = ok ] || die "refused: the ledger $ROOT/ledger.jsonl has a $KIND record for $1"
    return 0
  done <<<"$all"
  return 1
}
# open_record <id>: find its root, lock it, and read the record under the lock.
open_record() {
  local r found=
  valid_id "$1" || die "refused: not a scratch id: $1"
  read_roots
  for r in ${ROOTS[@]+"${ROOTS[@]}"}; do
    ROOT=$r; load "$1" || continue
    [ -z "$found" ] || die "refused: $1 is recorded in two roots, $found and $r"
    found=$r
  done
  [ -n "$found" ] || die "refused: $1 has no record in a scratch ledger"
  ROOT=$found; take "$ROOT/lock.d/owner"
  load "$1" || die "refused: $1 has no record in a scratch ledger"
}

# --- whose folder it is --------------------------------------------------------
g() ( unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_NAMESPACE
  GIT_OPTIONAL_LOCKS=0 git -c core.fsmonitor=false "$@" 2>/dev/null )
project() { local top; top=$(g rev-parse --show-toplevel) && [ -n "$top" ] || top=.; resolve "$top"; }
# project_name <project>: the folder name of its root, the same for all worktrees
# of a repository. Two projects may share one: the ledger tells them apart.
project_name() {
  local dir name
  dir=$(g rev-parse --git-common-dir) && [ -n "$dir" ] && dir=$(resolve "$dir") || dir=$1
  case ${dir##*/} in .[Gg][Ii][Tt]) dir=${dir%/*} ;; esac
  name=${dir##*/} name=${name%.git}
  name=${name//[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-]/-}; name=${name:0:40}
  while [ "${name#-}" != "$name" ]; do name=${name#-}; done
  while [ "${name%-}" != "$name" ]; do name=${name%-}; done
  case ${name,,} in con|prn|aux|nul|com[0-9]|lpt[0-9]) name=project-$name ;; esac # Windows devices
  printf '%s\n' "${name:-project}"
}
mine() { # mine <session named in the command, or empty>: project and session match
  local here; here=$(project) || die "cannot read the current folder"
  [ "$(key "$here")" = "$(key "$PROJECT")" ] || die "refused: $ID belongs to the project $PROJECT, not to $here"
  if [ -n "$1" ]; then
    [ "$1" = "$SESSION" ] || die "refused: $ID was recorded for the session $SESSION, not $1"
  elif [ "$SESSION" = unknown ] || [ "$SESSION" != "${CLAUDE_CODE_SESSION_ID:-unknown}" ]; then
    die "refused: $ID was recorded for another or an unknown session. If it is yours, add: --session $SESSION"
  fi
}
# holds_work <folder>: a repository or worktree in it that must not go; sets WHY.
holds_work() {
  local hits=() hit at tree dir out
  while IFS= read -r -d '' hit; do hits+=("$hit"); done < <(find "$1" \( -iname .git -o -name HEAD \) -print0 2>/dev/null && printf 'complete\0')
  if [ "${#hits[@]}" = 0 ] || [ "${hits[${#hits[@]}-1]}" != complete ]; then WHY="a folder that cannot be searched: $1"; return 0; fi
  unset "hits[${#hits[@]}-1]"
  for hit in ${hits[@]+"${hits[@]}"}; do
    at=${hit%/*} tree=
    case ${hit##*/} in
      HEAD) case ${at##*/} in .[Gg][Ii][Tt]) continue ;; esac
        [ -d "$at/objects" ] || continue # else a bare repository or a submodule's store
        dir=$at ;;
      *) dir=$hit tree=$at ;;
    esac
    WHY="a repository git cannot read: $at"
    # The folder is named, so git never falls back to a repository above it.
    dir=$(g --git-dir="$dir" rev-parse --absolute-git-dir) && [ -n "$dir" ] || return 0
    if [ -e "$dir/commondir" ]; then WHY="a linked git worktree: $at"; return 0; fi
    if [ -d "$dir/worktrees" ] && [ -n "$(ls -A "$dir/worktrees" 2>&1)" ]; then WHY="a repository with a linked worktree: $at"; return 0; fi
    out=$(g --git-dir="$dir" remote) || return 0
    [ -n "$out" ] || continue
    if [ -n "$tree" ]; then
      out=$(g -C "$tree" --git-dir="$dir" --work-tree=. status --porcelain --untracked-files=normal --ignore-submodules=none) || return 0
      if [ -n "$out" ]; then WHY="a repository with uncommitted or untracked files: $at"; return 0; fi
    fi
    out=$(g --git-dir="$dir" for-each-ref refs/stash) || return 0
    if [ -n "$out" ]; then WHY="a repository with a stash: $at"; return 0; fi
    out=$(g --git-dir="$dir" rev-list --max-count=1 --all --not --remotes) || return 0
    if [ -n "$out" ]; then WHY="a repository with commits on no remote: $at"; return 0; fi
  done
  return 1
}
# move <from> <to>: a rename in one ROOT, or nothing. mv copies between drives.
move() {
  [ "$(device "$1")" = "$(device "${2%/*}")" ] || return 1
  ! there "$2" && mv -- "$1" "$2" && [ -d "$2" ] && ! there "$1"
}

# --- commands ------------------------------------------------------------------
# stale: the loaded auto folder had no command of its session for 3 full days.
# Its use mark is <root>/used/<id>; without one, the time it was made counts.
stale() {
  local at=$CREATED mark=$ROOT/used/$ID
  if there "$mark"; then at=$(stat -c %Y "$mark" 2>/dev/null || stat -f %m "$mark" 2>/dev/null) || return 1; fi
  [ -n "$at" ] && [ "$at" -le "$now" ] && [ $((now - at)) -ge "$unused" ]
}
use() { mkdir -p "$ROOT/used" && true >| "$ROOT/used/$1"; }
# again <project> <session>: this session's auto folder, the one made last.
again() {
  local all best='' at=0
  all=$(table) || die "cannot read the ledger $ROOT/ledger.jsonl"
  while row; do
    [ "$KIND:$STATE:$AUTO" = ok:active:auto ] && [ "$SESSION" = "$2" ] && [ "$(key "$PROJECT")" = "$(key "$1")" ] &&
      [ "$CREATED" -ge "$at" ] && child active "$ID" && [ -w "$DIR" ] && best=$ID at=$CREATED
  done <<<"$all"
  [ -n "$best" ] && child active "$best" && use "$best"
}

cmd_new() { # <name> [auto]: auto is the temp folder of the session
  local name=${1,,} project session raw auto=${2:-}
  name=${name//[!abcdefghijklmnopqrstuvwxyz0123456789-]/-}; name=${name:0:40}
  while [ "${name#-}" != "$name" ]; do name=${name#-}; done
  project=$(project) || die "cannot read the current folder"
  [[ $project != *[[:cntrl:]]* ]] || die "the project path has a control character"
  session=${CLAUDE_CODE_SESSION_ID:-unknown}
  [[ $session != *[[:cntrl:]]* ]] || die "the session id has a control character"
  raw=$HOME/.lodestar/scratch/$(project_name "$project")
  # The temp folder of a session stays on the home drive, where the system has
  # its own: on a slow project drive, tests that use a database took 4 times as long.
  # All projects share one short root: Windows programs fail at 260 characters,
  # and tests nest deep folders in it.
  [ -z "$auto" ] || raw=$HOME/.lodestar/t
  if [ -n "${LODESTAR_SCRATCH_ROOT+set}" ]; then raw=$LODESTAR_SCRATCH_ROOT
  elif [ -n "$win" ]; then
    raw=$(cygpath -m -- "$raw")
    [ -n "$auto" ] || case $project in [A-Za-z]:/*) [ "$(key "${project:0:1}")" = "$(key "${raw:0:1}")" ] || raw=${project:0:1}:/.lodestar/scratch/${raw##*/} ;; esac
  fi
  use_root "$raw" || die "the drive of the scratch root is not connected: $raw"
  raw=$ROOT
  # Checking every listed root takes about 0.5 s each on Windows, and the start
  # of a session has 15 s: there, its own root by name in the list is enough.
  listed() {
    if [ -n "$auto" ]; then [ -e "$roots_file" ] && tr -d '\r' < "$roots_file" | grep -xF ${win:+-i} -- "$ROOT" >/dev/null
    else read_roots quiet; ROOT=$raw; known; fi
  }
  if ! listed; then
    take "$inbox/scratch-roots.lock/owner"
    if ! listed; then
      { { [ ! -e "$roots_file" ] || awk 1 "$roots_file"; } && printf '%s\n' "$ROOT"; } > "$roots_file.new" && swap "$roots_file" ||
        die "cannot write $roots_file"
    fi
    drop
  fi
  mkdir -p "$ROOT/active" "$ROOT/trash" || die "cannot make the scratch root $ROOT"
  use_root "$raw" || die "the scratch root is gone: $raw"
  take "$ROOT/lock.d/owner"
  ledger_ok || die "cannot use the ledger $ROOT/ledger.jsonl; no folder was made"
  if [ -n "$auto" ] && again "$project" "$session"; then drop; printf '%s\n' "$DIR"; return; fi
  if [ -n "$auto" ]; then
    local n abc=abcdefghijklmnopqrstuvwxyz0123456789
    ID=; for n in 1 2 3 4 5; do ID+=${abc:RANDOM % 36:1}; done
  else ID=$(printf '%s-%(%y%m%d)T-%04x%04x' "${name:-scratch}" "$now" "$RANDOM" "$RANDOM"); fi
  DIR=$ROOT/active/$ID
  if [ -n "$auto" ]; then
    # mktemp -d adds 15 characters, and a socket path may have about 104.
    raw=$(shell_path "$DIR") || die "cannot read the path $DIR"
    [ "${#raw}" -le "${LODESTAR_SCRATCH_MAX:-80}" ] || die "no temp folder for this session: $raw has more than 80 characters"
  fi
  ! there "$ROOT/trash/$ID" && mkdir "$DIR" || die "cannot make the folder $DIR"
  # shellcheck disable=SC2016 -- jq variables
  if ! { { [ ! -e "$ROOT/ledger.jsonl" ] || awk 1 "$ROOT/ledger.jsonl"; } &&
      json -nc --arg i "$ID" --arg p "$project" --arg s "$session" --argjson c "$now" --arg a "$auto" \
        '{id: $i, project: $p, session: $s, created: $c, trashed: null, state: "active"} + if $a == "" then {} else {auto: true} end'; } | tr -d '\r' > "$ROOT/ledger.jsonl.new" ||
    ! { crash ledger-before-rename; swap "$ROOT/ledger.jsonl"; }; then
    rm -f "$ROOT/ledger.jsonl.new"; rmdir "$DIR"
    die "cannot record the folder in $ROOT/ledger.jsonl; no folder was made"
  fi
  [ -z "$auto" ] || use "$ID"
  reserve
  drop
  printf '%s\n' "$DIR"
}
# /c/... on Windows: C:/... would split in a PATH. Git Bash itself converts it
# for native programs.
shell_path() { if [ -n "$win" ]; then cygpath -u -- "$1"; else printf '%s\n' "$1"; fi; }
quoted() { local s; s=$(printf '%s\n' "$1" | sed "s/'/'\\\\''/g") && printf "'%s'" "$s"; }

# cmd_session: prints the line for $CLAUDE_ENV_FILE. It is read before each
# command, in bash or zsh, so it starts no program: when the folder is there
# and writable, renew the use mark (>| also under set -C) and name the folder.
cmd_session() {
  local dir mark
  # The traps of the script do not run in $( ): it must drop its own locks.
  dir=$(trap finish EXIT; trap 'exit 143' TERM HUP; cmd_new t auto) && [ -n "$dir" ] || exit 1
  mark=$(quoted "$(shell_path "${dir%/active/*}/used/${dir##*/}")") dir=$(quoted "$(shell_path "$dir")")
  printf 'if [ -d %s ] && [ -w %s ] && { true >| %s; } 2>/dev/null; then export TMPDIR=%s TMP=%s TEMP=%s; fi\n' "$dir" "$dir" "$mark" "$dir" "$dir" "$dir"
}

cmd_run() { # <id> <session> <command...>
  local id=$1 rc tmp
  open_record "$id"; mine "$2"; shift 2
  [ "$STATE" = active ] && child active "$id" || die "refused: $id is not an active scratch folder"
  [ ! -L "$DIR/tmp" ] && mkdir -p "$DIR/tmp" "$ROOT/runs" || die "cannot make the temp folder $DIR/tmp"
  # The marker is outside the folder; "done" reads it under the same lock.
  MARKER=$ROOT/runs/$id.$$.$RANDOM
  printf '%s\n' "$ME" > "$MARKER" || die "cannot record the run in $ROOT/runs"
  drop
  tmp=$(shell_path "$DIR/tmp") || die "cannot read the path $DIR/tmp"
  # Only $1.. are used after the eval: it sets any name back to what it was.
  ( set -- "$tmp" "$@"; eval "$_scratch_env" 2>/dev/null
    export TMPDIR="$1" TMP="$1" TEMP="$1"; shift; exec "$@" )
  rc=$?
  exit "$rc"
}

cmd_done() { # <id> <session>
  open_record "$1"; mine "$2"
  put_away "$1"
  drop
  bash "$self" purge >/dev/null || note "$1 is in the trash; the purge of older folders had a problem, see above"
}
# put_away <id> [sweep]: the loaded record's folder goes to the trash; under the
# lock. "sweep": the caller searched it for repositories, and it goes only when
# no command of its session came in between.
put_away() {
  local id=$1 sweep=${2:-} from m text
  child active "$id" || die "refused: $id is not a real folder directly in $ROOT/active (after a crash: see list, restore)"
  from=$DIR
  [ "$STATE" != purging ] || die "refused: $id is being purged"
  for m in "$ROOT/runs/$id".*; do
    text=$(cat "$m" 2>/dev/null) || { there "$m" || continue; }
    alive "$text"
    case $? in 1) rm -f "$m" ;; *) die "refused: a run of $id is alive, or cannot be confirmed gone: $WHO, $m. If that is no scratch.sh, remove that file by hand" ;; esac
  done
  [ -n "$sweep" ] || ! holds_work "$from" || die "refused: $id holds $WHY"
  ! there "$ROOT/trash/$id" || die "refused: $ROOT/trash/$id exists"
  if [ "$TRASHED" != none ]; then change "$id" '.trashed = null' || die "cannot write the ledger of $ROOT; nothing was moved"; fi
  crash done-after-clear
  [ -z "$sweep" ] || stale || exit 0
  move "$from" "$ROOT/trash/$id" || die "could not move $from to the trash; it stays. Is a program still using it?"
  crash done-after-move
  now=$(date +%s) # the checks may have taken a while
  change "$id" '.state = "trashed" | .trashed = $now' ||
    die "$id is in the trash, but the ledger could not be written. It is kept there; restore $id brings it back"
  rm -f "$ROOT/used/$id"
}

# retire <id>: an unused auto folder goes to the trash. In a shell of its own,
# so a refusal ends only this one. The search for repositories may take long,
# so it runs without the lock; then the record and the mark are read again.
retire() (
  HELD=() TAKING='' MARKER=''
  trap finish EXIT
  load "$1" && [ "$STATE:$AUTO" = active:auto ] || exit 0
  if there "$ROOT/active/$1"; then
    child active "$1" || die "kept, not a real folder directly in $ROOT/active: $1"
    ! holds_work "$DIR" || die "kept, $1 holds $WHY"
  fi
  take "$ROOT/lock.d/owner"
  now=$(date +%s)
  load "$1" && [ "$STATE:$AUTO" = active:auto ] && stale || exit 0
  if ! there "$ROOT/active/$1"; then
    # A sweep was killed after its move: the 7 days start now.
    child trash "$1" || exit 0
    change "$1" '.state = "trashed" | .trashed = $now' || die "cannot write the ledger of $ROOT"
    rm -f "$ROOT/used/$1"; exit 0
  fi
  put_away "$1" sweep
)
cmd_tidy() {
  local r all rc=0
  read_roots
  for r in ${ROOTS[@]+"${ROOTS[@]}"}; do
    ROOT=$r
    all=$(table) || { rc=1; continue; }
    while row; do
      [ "$KIND:$STATE:$AUTO" = ok:active:auto ] && stale || continue
      retire "$ID" </dev/null || rc=1
    done <<<"$all"
  done
  cmd_purge || rc=1
  return "$rc"
}

cmd_restore() { # <id>
  local id=$1
  open_record "$id"
  [ "$STATE" != purging ] || die "refused: $id is partly deleted"
  [ -z "$AUTO" ] || use "$id" || die "cannot renew the use mark of $id; nothing was changed"
  if [ "$STATE" = trashed ] && ! there "$ROOT/trash/$id" && child active "$id"; then
    : # an earlier restore stopped after the move: only the record is left to do
  else
    ! there "$ROOT/active/$id" || die "refused: $ROOT/active/$id exists"
    child trash "$id" || die "refused: $id is not a real folder directly in $ROOT/trash"
    move "$DIR" "$ROOT/active/$id" || die "could not move $DIR back; it stays in the trash"
    crash restore-after-move
  fi
  change "$id" '.state = "active" | .trashed = null' || die "$id is back in $ROOT/active, but the ledger could not be written"
  printf '%s\n' "$ROOT/active/$id"
}

# erase <id>: delete a trashed folder. find never enters a link or junction and
# -xdev no other drive; links and files go first, then the empty folders.
erase() {
  child trash "$1" && only_plain "$DIR" || return 1
  find "${DIR:?}" -xdev ! -type d -delete
  crash purge-mid-delete
  child trash "$1" || return 1
  find "${DIR:?}" -xdev -type d -delete
  ! there "$DIR"
}
ripe() { # the loaded record is marked, or was in the trash for 7 full days
  case $STATE:$TRASHED in purging:*) return 0 ;; trashed:none|trashed:bad|active:*) return 1 ;; esac
  [ "$TRASHED" -le "$now" ] && [ $((now - TRASHED)) -ge "$week" ]
}
# purge_root: marks what is due under the root lock, then deletes without it, so
# other commands go on. Only purge touches a marked folder, and one purge at a
# time has its own lock. Returns 1 when something was kept that needs a look.
purge_root() {
  local all id rc=0 due=()
  take "$ROOT/purge.d/owner" once || { note "another purge is at work in $ROOT"; return 0; }
  take "$ROOT/lock.d/owner"
  now=$(date +%s) # a folder may have gone to the trash while this waited
  all=$(table) || die "cannot read the ledger $ROOT/ledger.jsonl"
  while row; do
    [ -n "$KIND" ] || continue
    if [ "$KIND" != ok ]; then note "kept, $KIND record in $ROOT: ${ID:-$PROJECT}"; rc=1; continue; fi
    case $STATE in
      active) continue ;;
      purging)
        if ! there "$ROOT/trash/$ID" && ! there "$ROOT/active/$ID"; then
          change "$ID" empty || { note "cannot write the ledger of $ROOT"; rc=1; }
          continue
        fi ;;
      trashed)
        # Only a restore that stopped after its move leaves this.
        if ! there "$ROOT/trash/$ID" && there "$ROOT/active/$ID"; then continue; fi
        if [ "$TRASHED" = none ] || [ "$TRASHED" = bad ] || [ "$TRASHED" -gt "$now" ]; then
          note "kept, no usable trash time: $ID in $ROOT"; rc=1; continue
        fi
        [ $((now - TRASHED)) -ge "$week" ] || continue ;;
    esac
    if there "$ROOT/active/$ID" || ! child trash "$ID"; then
      note "kept, not a real folder only in $ROOT/trash: $ID"; rc=1; continue
    fi
    due+=("$ID")
  done <<<"$all"
  drop
  for id in ${due[@]+"${due[@]}"}; do
    # Checked before the mark, so a folder that is refused can be restored.
    if ! { child trash "$id" && only_plain "$DIR"; }; then note "kept, it may lead to other places: $ROOT/trash/$id"; rc=1; continue; fi
    take "$ROOT/lock.d/owner"
    # It may have been restored, and trashed again, since the first look.
    if ! load "$id" || there "$ROOT/active/$id" || ! ripe; then drop; continue; fi
    if [ "$STATE" != purging ] && ! change "$id" '.state = "purging"'; then
      note "kept, cannot write the ledger of $ROOT: $id"; rc=1; drop; continue
    fi
    drop
    crash purge-after-mark
    if ! erase "$id"; then note "purge could not delete all of $ROOT/trash/$id; the next purge goes on"; rc=1; continue; fi
    take "$ROOT/lock.d/owner"
    change "$id" empty || { note "cannot write the ledger of $ROOT"; rc=1; }
    drop
    echo "purged $id"
  done
  drop
  return "$rc"
}
# A purge needs a little space for its locks and the ledger. The reserve file
# gives it on a full disk.
reserve() { there "$ROOT/.lodestar-scratch-reserve" || head -c 262144 /dev/zero > "$ROOT/.lodestar-scratch-reserve" || rm -f "$ROOT/.lodestar-scratch-reserve"; } 2>/dev/null
make_space() {
  local f=$ROOT/.lodestar-scratch-reserve probe=$ROOT/.lodestar-scratch-space.$$
  if ! { head -c 65536 /dev/zero > "$probe"; } 2>/dev/null &&
    [ -f "$f" ] && [ ! -L "$f" ] && [ "$(wc -c < "$f")" -eq 262144 ]; then rm -f "$f"; fi # only ours has that size
  rm -f "$probe"
}
cmd_purge() {
  local r rc=0
  read_roots
  for r in ${ROOTS[@]+"${ROOTS[@]}"}; do
    ROOT=$r
    there "$ROOT/ledger.jsonl" || continue
    make_space; purge_root || rc=1; reserve
  done
  return "$rc"
}

cmd_list() {
  local r all at since size mark text=
  read_roots
  for r in ${ROOTS[@]+"${ROOTS[@]}"}; do
    ROOT=$r
    all=$(table) || die "cannot read the ledger $ROOT/ledger.jsonl"
    while row; do
      [ -n "$KIND" ] || continue
      if [ -z "$ID" ]; then note "damaged record in $ROOT: $PROJECT"; continue; fi
      at=missing since=$CREATED size=- mark=
      if there "$ROOT/active/$ID"; then
        at=active
        [ $((now - CREATED)) -le "$week" ] || mark='  left over'
      elif there "$ROOT/trash/$ID"; then
        at=trash
        case $TRASHED in none|bad) ;; *) since=$TRASHED ;; esac
      fi
      if [ "$at" != missing ]; then
        size=$(du -sk "$ROOT/$at/$ID" 2>/dev/null | awk '{ if ($1 < 1024) print $1 "K"; else printf "%.1fM\n", $1 / 1024 }')
      fi
      [ "$STATE" != purging ] || mark='  partly deleted'
      [ "$KIND" = ok ] || mark="$mark  $KIND record"
      text+="$ID  $PROJECT  $(((now - since) / 86400))d  ${size:-?}  $at$mark"$'\n'
    done <<<"$all"
  done
  printf '%s' "$text"
}

# own <kind> <path>: strictly inside an active folder of $CHECK_SESSION, and
# nothing in or around it that "done" would refuse. Sets PROJECT, or WHY.
# Kinds: f a file or folder; w a file that is written to, so no link; t what
# rm -r walks; g, G the folder of a wildcard, without and with -r; i a folder
# that something is put into.
own() {
  local kind=$1 path=$2 at r root='' rel id d name
  if [ -n "$win" ]; then path=$(cygpath -m -- "$path") || { WHY='a path that cannot be read'; return 1; }; fi
  while [ "${path%/}" != "$path" ]; do path=${path%/}; done
  if [ -L "$path" ]; then case $kind in f) ;; *) WHY='a link or junction'; return 1 ;; esac; fi
  if [ -d "$path" ] && [ ! -L "$path" ]; then at=$(resolve "$path")
  else case $kind in g|G) WHY='not a folder'; return 1 ;; esac
    at=$(resolve "${path%/*}/") && at=${at%/}/${path##*/}; fi || { WHY='in a folder that is not there'; return 1; }
  for r in ${ROOTS[@]+"${ROOTS[@]}"}; do
    case "$(key "$at")" in "$(key "$r")"/active/*) root=$r ;; esac
  done
  WHY='not in a scratch folder of this session'
  [ -n "$root" ] || return 1
  ROOT=$root rel=${at:$((${#root} + 8))}
  id=$(key "${rel%%/*}")
  if [ "$rel" = "${rel%%/*}" ]; then case $kind in g|G|i) ;; *) WHY='a whole scratch folder (use scratch.sh done)'; return 1 ;; esac; fi
  valid_id "$id" && load "$id" && [ "$STATE" = active ] && [ "$SESSION" = "$CHECK_SESSION" ] && child active "$id" || return 1
  d=$DIR
  while [ "$(key "$d")" != "$(key "$at")" ]; do
    if there "$d/.git" || [ -d "$d/objects" ]; then ! holds_work "$d" || return 1; fi
    rel=${at:$((${#d} + 1))} name=${rel%%/*}
    [ "$rel" != "$name" ] || break
    plain_child "$d" "$name" || { WHY='behind a link or junction'; return 1; }
    d=$d/$name
  done
  [ -d "$at" ] && [ ! -L "$at" ] || return 0
  case $kind in t|G)
    [ "$(key "$at")" = "$(key "$DIR")" ] || plain_child "${at%/*}" "${at##*/}" || { WHY='a link or junction'; return 1; }
    only_plain "$at" "$ROOT/check.$$" 2>/dev/null || { WHY='a folder with a link or junction to another place in it'; return 1; } ;;
  esac
  case $kind in i) return 0 ;; esac
  ! holds_work "$at"
}
cmd_check() { # <session> <kind>:<path>...: one line each, yes and the project, or no and why
  local arg path
  CHECK_SESSION=$1; shift
  for arg in "$@"; do
    WHY=
    case $arg in
      work:*) if holds_work "${arg#*:}"; then printf 'no\t%s\n' "$WHY"; else printf 'yes\t\n'; fi; continue ;;
      plain:*) arg=${arg#*:}; if plain_child "${arg%/*}/" "${arg##*/}"; then printf 'yes\t\n'; else printf 'no\ta link or junction\n'; fi; continue ;;
    esac
    # The guard waits for this, so all roots are checked only when no line of
    # the list holds the path as it is spelled.
    path=${arg#*:}; [ -z "$win" ] || path=$(cygpath -m -- "$path")
    [ -z "$path" ] || read_roots quiet "$path"
    [ -n "$path" ] && [ "${#ROOTS[@]}" -gt 0 ] || read_roots quiet
    if own "${arg%%:*}" "${arg#*:}"; then printf 'yes\t%s\n' "$PROJECT"; else printf 'no\t%s\n' "$WHY"; fi
  done
}

usage() { sed -n '4,11s/^# *//p' "$self" >&2; exit 2; }
command=${1:-}; [ $# -eq 0 ] || shift
case $command in
  new) [ $# -eq 1 ] && [ -n "$1" ] || usage; cmd_new "$1" ;;
  list) [ $# -eq 0 ] || usage; cmd_list ;;
  purge) [ $# -eq 0 ] || usage; cmd_purge ;;
  tidy) [ $# -eq 0 ] || usage; cmd_tidy ;;
  session-line) [ $# -eq 0 ] || usage; cmd_session ;;
  restore) [ $# -eq 1 ] || usage; cmd_restore "$1" ;;
  check) [ $# -ge 2 ] || usage; cmd_check "$@" ;;
  'done'|run)
    id= session=
    while [ $# -gt 0 ] && [ "$1" != -- ]; do
      case $1 in
        --session) [ -n "${2:-}" ] || usage; session=$2; shift 2 ;;
        *) [ -z "$id" ] && [ -n "$1" ] || usage; id=$1; shift ;;
      esac
    done
    [ -n "$id" ] || usage
    if [ "$command" = 'done' ]; then [ $# -eq 0 ] || usage; cmd_done "$id" "$session"
    else [ $# -ge 2 ] || usage; shift; cmd_run "$id" "$session" "$@"; fi ;;
  *) usage ;;
esac
