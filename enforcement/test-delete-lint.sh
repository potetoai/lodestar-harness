#!/usr/bin/env bash
# shellcheck disable=SC2016
# Tests for the findings of the first review of scratch-cleanup phase 3: the
# lint on large and odd scripts, and three gaps of the weekly report. The main
# contract is in test-delete-guard-3.sh and test-scratch-report.sh. The scripts
# below are only read by the lint, never run. All files are in one temp folder.
# Usage: bash enforcement/test-delete-lint.sh
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
for required in jq git perl; do
  command -v "$required" >/dev/null 2>&1 || { echo "Cannot run required fixture tool: $required" >&2; exit 2; }
done
tmp=$(mktemp -d "${TMPDIR:-/tmp}/lodestar-lint-test.XXXXXXXX") || exit 2
tmp=$(cd "$tmp" && pwd -P)
run_pid=
cleanup() {
  [ -z "$run_pid" ] || kill -9 "$run_pid" 2>/dev/null
  case "$tmp" in */lodestar-lint-test.*) rm -rf -- "${tmp:?}" ;; esac
}
trap cleanup EXIT
trap 'exit 130' INT TERM
unset LODESTAR_SKIP_HOOKS CLAUDE_PROJECT_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE \
  LODESTAR_REPORT_READERS LODESTAR_REPORT_READ_LIMIT LODESTAR_REPORT_PROJECT_LIMIT
export HOME="$tmp/home" LODESTAR_INBOX="$tmp/home/.lodestar" LODESTAR_SCRATCH_ROOT="$tmp/root"
export CLAUDE_SETTINGS="$tmp/home/.claude/settings.json" CLAUDE_CONFIG_DIR="$tmp/home/.claude" CLAUDE_CODE_SESSION_ID=session-main
export XDG_CONFIG_HOME="$tmp/config" APPDATA="$tmp/config" USERPROFILE="$tmp/home"
mkdir -p "$LODESTAR_INBOX" "$CLAUDE_CONFIG_DIR" "$tmp/config" "$tmp/files"
native() { if command -v cygpath >/dev/null 2>&1; then cygpath -m -- "$1"; else printf '%s\n' "$1"; fi; }

# The scripts run from a copy in a made-up repository.
L=$tmp/lodestar P=$tmp/app F=$tmp/files; mkdir -p "$L/enforcement/agents/claude" "$P"
cp -R "$here/agents/claude/global" "$L/enforcement/agents/claude/"
G=$L/enforcement/agents/claude/global/delete-guard.sh RS=$L/enforcement/agents/claude/global/scratch-report.sh
for d in "$L" "$P"; do
  git -C "$d" init -q -b main && git -C "$d" config user.name 'Lint fixture' && git -C "$d" config user.email 'lint@example.invalid' &&
    git -C "$d" config core.autocrlf false && git -C "$d" add -A && git -C "$d" commit -q --allow-empty -m fixture || { echo "FAIL fixture: $d"; exit 1; }
done

failed=0 out='' rc=0
t() { local label=$1; shift; if "$@" >/dev/null 2>&1; then echo "PASS $label"; else echo "FAIL $label [rc=$rc $(head -n 1 <<<"$out" | cut -c1-160)]"; failed=1; fi; }
# lint <file>: ended with its children after 20 s (exit 142)
limited() { perl -e 'my $n = shift; my $p = fork // die; if (!$p) { setpgrp(0, 0); exec @ARGV } $SIG{ALRM} = sub { kill "KILL", -$p; kill "KILL", $p; waitpid $p, 0; exit 142 }; alarm $n; waitpid $p, 0; exit($? >> 8 || $? & 127)' "$@"; }
lint() { limited 20 bash "$G" lint "$1" > "$tmp/out" 2>&1; rc=$?; out=$(cat "$tmp/out"); }
finds() { [ "$rc" = 1 ] && grep -qE "$1" <<<"$out"; }
# entry <yes|no> <label> <file name> <text>: a sure finding stands below the
# text, so a "no" counts only when the file was read to its end.
entry() {
  local want=$1 label=$2 f=$F/$3 sure n; n=$(printf '%s\n' "$4" | grep -c '')
  case $3 in *.sh) sure='rm -rf "$SURE"' ;; *.py) sure='shutil.rmtree(sys.argv[1])' ;; *) sure='fs.rmSync(process.env.SURE, { recursive: true });' ;; esac
  printf '%s\n\n%s\n' "$4" "$sure" > "$f"; lint "$f"
  only_sure() { finds ":$((n + 2)): " && [ "$(grep -c . <<<"$out")" = 1 ]; }
  if [ "$want" = yes ]; then t "finds: $label" eval 'finds ":$((n + 2)): " && [ "$(grep -c . <<<"$out")" = 2 ]'
  else t "lets pass: $label" only_sure; fi
}

# --- time (M1, M2, M3) ----------------------------------------------------------
perl -e 'print "import shutil\n"; print "def f$_(path):\n    path = Path(path)\n\n" for 1 .. 30; print "def g(path):\n    shutil.rmtree(path)\n\nshutil.rmtree(sys.argv[1])\n"' > "$F/self.py"
lint "$F/self.py"; t 'time: a python name assigned from itself 30 times' finds 'self\.py:95: '
perl -e 'print "function f$_(dir) { dir = path.resolve(dir); other = dir; dir = other; }\n" for 1 .. 30; print "fs.rmSync(dir, { recursive: true });\nfs.rmSync(process.env.OUT, { recursive: true });\n"' > "$F/self.js"
lint "$F/self.js"; t 'time: node names assigned from each other' finds 'self\.js:32: '
perl -e 'print "const v$_ = call(\"text $_\", v / 2, /a[\"]b/g);\n" for 1 .. 9000; print "fs.rmSync(process.env.OUT, { recursive: true });\n"' > "$F/large.js"
lint "$F/large.js"; t 'time: a node script of 400 KB' finds 'large\.js:9001: '
perl -e 'print "const a = `\${l.map(r => { return `", "<b>\${r.c}</b>" x 200, "` })}`;\nfs.rmSync(process.env.OUT, { recursive: true });\n"' > "$F/nested.js"
lint "$F/nested.js"; t 'time: a template inside a template, 200 values' finds 'nested\.js:2: '

# --- names that are followed (M1) ---------------------------------------------------
entry yes 'python: outside through a name and itself' a1.py $'p = sys.argv[1]\np = Path(p)\nq = p\nshutil.rmtree(q)'
entry yes 'python: the way round a circle' a2.py $'a = b\nb = a\nb = os.environ["OUT"]\nshutil.rmtree(a)'
entry no 'python: a circle with nothing from outside' a3.py $'a = b\nb = a\nshutil.rmtree(a)'

# --- templates (M3) ---------------------------------------------------------------
entry no 'template: three levels of braces' b1.js 'const a = `${r.map(x => { if (x) { return 1 } })}`;'
entry no 'template: an object in an object' b2.js 'const a = `${f({ a: { b: { c: 1 } } })}`;'
entry no 'template: strings that hold braces and backticks' b3.js 'const a = `${f("}", '"'"'`'"'"')} \` $ {`;'
entry no 'template: a regular expression with a quote' b4.js 'const a = `${s.replace(/["`}]/g, "")}`;'
entry no 'template: a delete in its text' b5.js 'const a = `x ${y} fs.rmSync("/", { recursive: true })`;'
entry yes 'a delete behind a template' b6.js 'const a = `${f({ a: { b: 1 } })}`; fs.rmSync("/", { recursive: true });'
printf 'const a = `${f({ a: 1 )}`;\nfs.rmSync("/", { recursive: true });\nconst b = `open\n' > "$F/open.js"
lint "$F/open.js"; t 'template: one that never ends is named' eval '[ "$rc" = 2 ] && grep -q "open\.js: not checked, ." <<<"$out"'

printf 'const a = `${f(1) /* }`;\nfs.rmSync("/", { recursive: true });\n' > "$F/comment.js"
lint "$F/comment.js"; t 'template: a comment in it that never ends is named' eval '[ "$rc" = 2 ] && grep -q "comment\.js: not checked, ." <<<"$out"'

# --- recursive: false (m1) -----------------------------------------------------------
entry no 'recursive: false' c1.js 'fs.rmSync(process.env.OUT, { recursive: false });'
entry no 'recursive:false, more after it' c2.js 'fs.rmSync(process.env.OUT, {recursive:false, force: true});'
entry yes 'recursive as a short name' c3.js 'fs.rmSync(process.env.OUT, { recursive });'
entry yes 'recursive: a name' c4.js 'fs.rmSync(process.env.OUT, { recursive: falsey });'

# --- places that come back (m3) ---------------------------------------------------------
n=0
while read -r want code; do n=$((n + 1)); entry "$want" "$code" "d$n.sh" "$code"; done <<'E'
yes rm -rf dist/../*
yes rm -rf dist/..
yes rm -rf ~/x/../*
yes rm -rf /home/me/x/..
yes rm -rf ~/.
yes rm -rf /.
yes rm -rf ./a/b/../../*
yes rm -rf "$HOME"/x/..
no rm -rf dist/../build
no rm -rf dist/.
no rm -rf /srv/app/x/../cache
no rm -rf ~/x/../y
E

# --- xargs (m4) ------------------------------------------------------------------------
while read -r want code; do n=$((n + 1)); entry "$want" "$code" "d$n.sh" "$code"; done <<'E'
no grep -l "$pat" src/* | xargs rm -f
no grep -rl "$pat" src | xargs rm -rf
no cat "$list" | xargs rm -rf
no echo "$file" | xargs rm -f
yes echo "$dir" | xargs rm -rf
yes ls "$dir"/* | xargs rm -f
yes printf '%s\n' "$dir" | xargs rm -r
yes find "$dir" -type f | xargs rm -f
no find . -name '*.o' | xargs rm -f
E

# --- sure names (LR2, narrowed after LR9) ----------------------------------------------
while read -r want code; do n=$((n + 1)); entry "$want" "sure names: $code" "d$n.sh" "${code//@N/$'\n'}"; done <<'E'
no P=$H/app@Nrm -rf "$P"
no P=$H/app@Nrm -rf "$P/two" "$P"/*
no tmp=$(mktemp -d) || exit 2@NH=$tmp/$1@Nexport HOME="$H/home"@Nrm -rf "$HOME/.git"
no A=/srv/app/cache@Nrm -rf "$A"/*
no tmp=$(mktemp -d) || exit 2@Ntmp=$(cd "$tmp" && pwd -P)@Nrm -rf -- "$tmp"
no tmp=$(mktemp -d) || exit 2@NH="$tmp/$1"@Nrm -rf "$H/x" "$H"/c?.out
no f() { local d; d=$(mktemp -d) || return 1; rm -rf "$d/sub"; }
yes P=$1@Nrm -rf "$P"
yes P=$H/@Nrm -rf "$P"
yes P=$H/$1@Nrm -rf "$P/x"
yes P=$H/app@NP=$1@Nrm -rf "$P"
yes P=$H/app@Nread -r P@Nrm -rf "$P"
yes P=$H/app@Nfor P in "$@"; do rm -rf "$P"; done
yes P=$H/app@NP+=$1@Nrm -rf "$P"
yes P=$H/app@Nrm -rf "$P/../.."
yes P=$H/../..@Nrm -rf "$P"
yes P=$HOME@Nrm -rf "$P"
yes P=.@Nrm -rf "$P"
yes P=/@Nrm -rf "$P"
yes A=$B@NB=$A@Nrm -rf "$A"
yes P=${1:-/}@Nrm -rf "$P"
yes P=$(cat app.txt)@Nrm -rf "$P"
yes tmp=$(mktemp -d)@NH=$tmp/$1@Nrm -rf "$H"
yes tmp=$(mktemp -d)@Ntmp=$(cd "$tmp" && pwd -P)@Nrm -rf "$tmp"
yes tmp=$(cd "$tmp" && pwd -P)@Nrm -rf "$tmp"
yes rm -rf "$(git rev-parse --git-dir)"/state-*
yes local tmp=$(mktemp -d) || exit 1@Nrm -rf "$tmp/x"
yes P=$H/app@Nwhile read -r P; do rm -rf "$P"; done
yes P=$H/app@Nunset P@Nrm -rf "$P/x"
yes P=$H/app@Nprintf -v P '%s' "$1"@Nrm -rf "$P"
yes L="$H/a $1"@Nrm -rf $L
no L="$H/a b"@Nrm -rf "$L"
no P=$H/app@Ntrap 'rm -rf "$P"' EXIT
yes f() { local d=$(mktemp -d) || return 1; rm -rf "$d"/*; }
yes d=$(mktemp -d | tr -d '\r') || exit@Nrm -rf "$d"/*
yes tmp=$(mktemp -d) || exit@NR=$tmp/../..@Nrm -rf "$R"
yes P=$H/app@NQ=$P/..@Nrm -rf "$Q"/*
yes tmp=$(mktemp -d) || exit@NB=${tmp%/*}@Nrm -rf "$B"
yes P=$H/app@Nrm -rf "${P%/*}"/*
yes D="build $OUT/"@Nrm -rf $D
yes D=(build "$OUT"/)@Nrm -rf "${D[@]}"
yes OUT=$H/out make install@Nrm -rf "$OUT"/*
yes HOME="$tmp/home" bash x.sh@Nrm -rf "$HOME/.git"
yes if [ -n "$1" ]; then OUT=$1/out; fi@Nrm -rf "$OUT"/*
yes [ -n "$1" ] && OUT=$1/out@Nrm -rf "$OUT"/*
yes [ -n "$1" ] && { ls; OUT=$1/out; }@Nrm -rf "$OUT"/*
yes case $1 in a) OUT=$1/out ;; esac@Nrm -rf "$OUT"/*
no OUT=$H/out@Nif x; then OUT=$H/other; fi@Nrm -rf "$OUT"/*
no if x; then ls; fi; for i in 1 2; do ls; done; OUT=$H/out@Nrm -rf "$OUT"/*
no f() { OUT=$H/out; }@Nf@Nrm -rf "$OUT"/*
no if x; then OUT=$H/out; fi@Nrm -rf "$OUT"
yes P=$DESTDIR/usr@Nrm -rf "$P/lib"
yes P=$ROOT/etc@Nrm -rf "$P"
no tmp=$(mktemp -d) || exit@NP=$tmp/usr@Nrm -rf "$P/lib"
yes P=${X%/app}@Nrm -rf "$P"/*
yes P=$(echo app)@Nrm -rf "$P"
yes tmp=$(mktemp -d) || exit@Ntmp=$(cd "$tmp"; pwd)@Nrm -rf "$tmp"
yes tmp=$(mktemp -d) || exit@Ntmp=$(cd "$tmp/.." && pwd)@Nrm -rf "$tmp"
yes HOME=$tmp/home@Nrm -rf "$HOME"
no case $1 in -h) usage ;; esac@NOUT=$H/out@Nrm -rf "$OUT"/*
no while [ $# -gt 0 ]; do case $1 in -h) usage ;; *) shift ;; esac; done@NOUT=$H/out@Nrm -rf "$OUT"/*
no case $1 in -h) usage; esac@NOUT=$H/out@Nrm -rf "$OUT"/*
yes [ -n "$1" ] &&@N  OUT=$1/out@Nrm -rf "$OUT"/*
yes [ -n "$1" ] && # a comment@N@N  OUT=$1/out@Nrm -rf "$OUT"/*
yes P=$H/app@Nbash -c 'rm -rf "$P"/*'
yes (OUT=$H/out; ls)@Nrm -rf "$OUT"/*
yes x=$(OUT=$H/out; ls)@Nrm -rf "$OUT"/*
no A=$B@NB=$A/sub@Nrm -rf "$A"
no [ -n "$1" ] && (ls)@NOUT=$H/out@Nrm -rf "$OUT"/*
no [ -n "$1" ] || (ls && cd x)@N@N# a comment@NOUT=$H/out@Nrm -rf "$OUT"/*
no [ -n "$1" ] && ((n++))@NOUT=$H/out@Nrm -rf "$OUT"/*
yes [ -n "$1" ] && (ls) &&@N  OUT=$1/out@Nrm -rf "$OUT"/*
yes [ -n "$1" ] && ((n++)) && # a comment@N@N  # and one more@N  OUT=$1/out@Nrm -rf "$OUT"/*
E

# --- the hook on \rm (m2) ---------------------------------------------------------------
(cd "$P" && bash "$G" on) >/dev/null 2>&1; t 'fixture: the guard is on' test -s "$LODESTAR_INBOX/delete-guard/on.txt"
printf '#!/bin/sh\n\\rm -rf "$X"\n' > "$P/alias.sh"
jq -nc --arg f "$(native "$P/alias.sh")" --arg c "$(native "$P")" --rawfile a "$P/alias.sh" '{session_id: "s", cwd: $c, hook_event_name: "PostToolUse", tool_name: "Write",
  tool_input: {file_path: $f, content: $a}, tool_response: {type: "create", filePath: $f, structuredPatch: []}}' > "$tmp/in.json"
out=$(cd "$P" && CLAUDE_PROJECT_DIR=$P bash "$G" lint-hook < "$tmp/in.json" 2>&1); rc=$?
t 'the hook sees rm written with a backslash' eval '[ "$rc" = 2 ] && grep -q "alias\.sh:2" <<<"$out"'

# --- the report (m5, m6, m7) ----------------------------------------------------------------
REP=$LODESTAR_INBOX/scratch-report.txt
native "$P" > "$LODESTAR_INBOX/projects.txt"
export CLAUDE_CONFIG_DIR="$P/dot-claude"; mkdir -p "$CLAUDE_CONFIG_DIR/projects/p"
echo '{}' > "$CLAUDE_CONFIG_DIR/projects/p/own-session.jsonl"; echo x > "$P/fresh.txt"
make_report() { out=$(cd "$L" && PATH="${WITH:-$PATH}" bash "$RS" make 2>&1); rc=$?; }
make_report
t 'report: files of a profile inside a project are not listed' eval 'grep -q "fresh\.txt" "$REP" && ! grep -q "own-session" "$REP"'
t 'report: no gap in a whole project' eval 'grep -q "^Totals:" "$REP" && ! grep -q "Not everything" "$REP"'

# shim <commands>: a git that runs them first when it lists untracked files
shim() {
  mkdir -p "$tmp/shim"; printf '#!%s\ncase "$*" in *--others*) %s ;; esac\nexec "%s" "$@"\n' "$(command -v bash)" "$1" "$(command -v git)" > "$tmp/shim/git"
  chmod +x "$tmp/shim/git"; WITH=$tmp/shim:$PATH
}
shim "echo \"warning: could not open directory 'locked/': Permission denied\" >&2"
make_report
t 'report: a folder that git cannot open is a gap' eval '[ "$rc" = 0 ] && grep -q "Not everything could be read" "$REP" && grep -q "projects that could not be read: .*app" "$REP"'
t 'report: the files that git could see are still listed' grep -q 'fresh\.txt' "$REP"

shim "echo x >> '$tmp/gitcalls'; sleep 4"
rm -f -- "$REP"
(cd "$L" && trap '' HUP && PATH=$WITH exec bash "$RS" make) >/dev/null 2>&1 &
run_pid=$!
for _ in $(seq 300); do [ ! -s "$tmp/gitcalls" ] || break; sleep 0.1; done
kill -HUP "$run_pid" 2>/dev/null; wait "$run_pid"; rc=$?; run_pid=
t 'report: a run under nohup outlives a hangup' eval '[ -s "$tmp/gitcalls" ] && [ "$rc" = 0 ] && [ -s "$REP" ]'

t 'test.sh runs this file' grep -q '^bash "$here/test-delete-lint.sh" || failed=1' "$here/test.sh"
exit $failed
