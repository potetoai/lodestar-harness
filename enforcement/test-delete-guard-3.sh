# shellcheck shell=bash disable=SC2016,SC2034,SC2154
# Tests-first contract for scratch-cleanup phase 3, the lint (LR1-LR8). No
# script of its own: test-delete-guard.sh reads it and runs its parts with its
# helpers. The scripts below are only read by the lint, never run.
# Usage: bash enforcement/test-delete-guard.sh <lint|linthook|lintinstall>

# --- helpers -----------------------------------------------------------------
# lint_table <file name>: lines "<criterion> <yes|no|raw> <code>". All code goes
# into one file, with an empty line after each entry, and is linted in one run.
# yes: a finding on a line of the entry; no: none; raw: only there for others.
# @N is a line break. The first entry must be a "yes": a "no" counts only when
# the run worked and found that one. In a Makefile each entry is a recipe.
lint_table() {
  local name=$1 file=$H/lint/$1 crit want line text from to at=0 breaks entries=() entry hits first=''
  mkdir -p "$H/lint"; : > "$file"
  while read -r crit want line; do
    [ -n "$crit" ] || continue
    text=${line//@N/$'\n'}
    case $name:$want in Makefile:yes|Makefile:no) text="t$at:"$'\n\t'"${line//@N/$'\n\t'}" ;; esac
    breaks=${text//[!$'\n']/}; from=$((at + 1)); to=$((from + ${#breaks})); at=$((to + 1))
    printf '%s\n\n' "$text" >> "$file"; entries+=("$crit|$want|$from|$to|$line")
  done
  run gd lint "$file"
  hits=$(sed -nE "s/^(.*[/\\\\])?${name//./\\.}:([0-9]+): ..*/\\2/p" <<<"$out")
  hit() { local h; for h in $hits; do [ "$h" -lt "$1" ] || [ "$h" -gt "$2" ] || return 0; done; return 1; }
  worked() { [ "$rc" = 1 ] && hit $first; }
  for entry in "${entries[@]}"; do
    IFS='|' read -r crit want from to line <<<"$entry"
    [ -n "$first" ] || first="$from $to"
    case $want in
      yes) t "$crit $name finds: $line" eval 'worked && hit "$from" "$to"' ;;
      no) t "$crit $name lets pass: $line" eval 'worked && ! hit "$from" "$to"' ;;
      raw) ;;
      *) echo "FAIL $crit bad table line: $want" ;;
    esac
  done
}

# --- LR1 to LR5 --------------------------------------------------------------
part_lint() {
  begin lint; OWNID=$ID
  lint_table table.sh <<'E'
LR2 yes rm -rf "$KNOWN"
LR1 yes rm -rf /
LR1 yes rm -rf /*
LR1 yes rm -rf ~
LR1 yes rm -rf ~/
LR1 yes rm -rf ~/*
LR1 yes rm -rf .
LR1 yes rm -rf ..
LR1 yes rm -rf ./*
LR1 yes rm -rf *
LR1 yes rm -f *
LR1 yes rm -rf ../build
LR1 yes rm -rf dist/../../x
LR1 yes rm -rf C:/
LR1 yes rm -rf C:/*
LR1 yes rm -rf "$HOME"
LR1 yes rm -rf "$HOME"/*
LR1 yes rm -rf "${HOME:?}"
LR1 yes rm -rf "${HOME:?}"/*
LR1 yes rm -rf "$PWD"
LR1 yes rm -rf "${X1:?}/../y"
LR1 yes rm -rf dist /
LR1 yes sudo rm -rf /
LR1 yes find . -delete
LR1 yes find . -type f -delete
LR1 yes find . -exec rm {} \;
LR1 yes find / -exec rm -rf {} +
LR1 yes ls | xargs rm -rf ~
LR1 yes trap 'rm -rf ..' EXIT
LR1 yes eval 'rm -rf ~'
LR1 yes bash -c 'rm -rf ./*'
LR1 no find . -name '*.pyc' -delete
LR1 no find . -path './out/*' -exec rm {} +
LR1 no find dist -delete
LR1 no rm -rf dist
LR1 no rm -rf ./dist
LR1 no rm -rf dist/*
LR1 no rm -f *.log
LR1 no rm -rf /srv/app/cache
LR1 no rm -rf ~/projects/app/dist
LR1 no rm -rf C:/work/app/dist
LR1 no rm -rf "${HOME:?}/.cache/app"
LR2 yes rm -rf $A1
LR2 yes rm -rf "${A1}"
LR2 yes rm -rf "$A1/sub"
LR2 yes rm -rf "$A1"/*
LR2 yes rm -f "$A1"/*
LR2 yes rm -r -f -- "$A1"
LR2 yes rm --recursive "$A1"
LR2 yes rm -Rf dist "$A1"
LR2 yes rm -rf \@N  "$A1"
LR2 yes if true; then rm -rf "$A1"; fi
LR2 yes f() { ls; rm -rf "$1"; }
LR2 yes rm -rf $(cat list.txt)
LR2 yes rm -rf "$(pwd)"
LR2 yes rm -rf `cat list.txt`
LR2 yes rm -rf "${A1:-}"
LR2 yes rm -rf "${A1:-/}"
LR2 yes rm -rf "${A1:-/}"/*
LR2 yes find "$A1" -delete
LR2 yes find "$A1" -name '*.o' -exec rm {} +
LR2 yes ls | xargs rm -rf "$A1"
LR2 yes trap 'rm -rf "$A1"' EXIT
LR2 yes eval 'rm -rf "$A1"'
LR2 yes bash -c 'rm -rf "$A1"'
LR2 no rm -rf "${A2:?}"
LR2 no rm -rf "${A2:?}/sub"
LR2 no rm -rf "${A2:?}"/*
LR2 no rm -rf "${A2:-/srv/app/cache}"
LR2 no find "${A2:?}" -delete
LR2 no rm -rf "dist/$A2"
LR2 no rm "$A2"
LR2 no rm -f "$A2"
LR2 no T1=$(mktemp -d)@Nrm -rf "$T1"
LR2 no T2=$(mktemp -d "${TMPDIR:-/tmp}/x.XXXXXX") || exit 1@Nrm -rf -- "$T2"
LR2 no T3=$(mktemp -d)@Ntrap 'rm -rf "$T3"' EXIT
LR2 yes T4=$(mktemp -d)@Nrm -rf "$T4"/*
LR2 yes T5=$(mktemp -d)@Nrm -rf "$T5/sub"
LR2 yes T6=$(mktemp -d)@NT6=$1@Nrm -rf "$T6"
LR4 no # rm -rf "$B1"
LR4 no ls # rm -rf /
LR4 no echo 'rm -rf "$B1"'
LR4 no echo "rm -rf $B1"
LR4 no printf '%s\n' 'rm -rf /'
LR4 no grep -n 'rm -rf "$B1"' notes.txt
LR4 no cat <<'X'@Nrm -rf "$B1"@NX
LR4 yes echo "$(rm -rf "$B1")"
LR4 no rm -rf "$B1" # delete-ok: the caller checked it
LR4 no # delete-ok: the caller checked it@Nrm -rf "$B1"
LR4 yes rm -rf "$B1" # delete-ok:
LR4 yes rm -rf "$B1" # delete-ok
LR4 yes # delete-ok:@Nrm -rf "$B1"
LR4 yes # delete-ok: too far away@Nls@Nrm -rf "$B1"
LR4 yes echo 'delete-ok: in no comment'; rm -rf "$B1"
E
  lint_table Makefile <<'E'
LR2 yes rm -rf $(KNOWN)
LR2 raw BUILD = dist
LR2 raw OUT := build/out
LR2 raw MAYBE ?= cache
LR2 raw EMPTY =
LR1 yes rm -rf /
LR1 yes rm -rf ./*
LR1 yes $(RM) -r ..
LR1 yes $(RM) *
LR1 yes rm -rf $$HOME
LR1 no rm -rf dist
LR1 no $(RM) -r dist
LR1 no $(RM) *.o
LR1 no find . -name '*.pyc' -delete
LR2 yes rm -rf $(EMPTY)
LR2 yes rm -rf $(EMPTY)/*
LR2 yes rm -rf ${NOWHERE}/sub
LR2 yes $(RM) -r $(NOWHERE)
LR2 yes $(RM) $(NOWHERE)/*
LR2 yes @rm -rf $(NOWHERE)
LR2 yes rm -rf "$$DIR"
LR2 no rm -rf "$${DIR:?}"
LR2 no rm -rf $(BUILD)
LR2 no rm -rf ${BUILD}/*
LR2 no $(RM) -r $(OUT)
LR2 no -rm -rf $(MAYBE)
LR2 no $(RM) $(NOWHERE)
LR4 no # rm -rf $(NOWHERE)
LR4 no @echo "rm -rf $(NOWHERE)"
LR4 no rm -rf $(NOWHERE) # delete-ok: set by the caller
LR4 yes rm -rf $(NOWHERE) # delete-ok:
E
  lint_table table.py <<'E'
LR3 yes shutil.rmtree(os.environ["KNOWN"])
LR1 yes shutil.rmtree("/")
LR1 yes shutil.rmtree(".")
LR1 yes shutil.rmtree('..')
LR1 yes shutil.rmtree("../build")
LR1 yes shutil.rmtree("C:/")
LR1 no shutil.rmtree("dist")
LR1 no shutil.rmtree("/srv/app/cache", ignore_errors=True)
LR3 yes shutil.rmtree(os.environ.get("OUT"))
LR3 yes shutil.rmtree(os.getenv("OUT"), ignore_errors=True)
LR3 yes shutil.rmtree(sys.argv[1])
LR3 yes shutil.rmtree(Path.home())
LR3 yes shutil.rmtree(os.path.expanduser("~"))
LR3 yes shutil.rmtree(os.getcwd())
LR3 yes shutil.rmtree(Path.cwd())
LR3 yes rmtree(sys.argv[1])
LR3 yes d1 = os.environ["OUT"]@Nshutil.rmtree(d1)
LR3 yes d2 = sys.argv[1]@Nprint(d2)@Nshutil.rmtree(d2, True)
LR3 no shutil.rmtree(os.path.join(os.environ["OUT"], "build"))
LR3 no shutil.rmtree(Path.home() / ".cache" / "app")
LR3 no d3 = os.path.join(os.getcwd(), "dist")@Nshutil.rmtree(d3)
LR3 no d4 = tempfile.mkdtemp()@Nshutil.rmtree(d4)
LR3 no shutil.rmtree(tmp_path)
LR3 no shutil.rmtree(self.folder)
LR3 no os.remove(sys.argv[1])
LR4 no # shutil.rmtree(sys.argv[1])
LR4 no print("shutil.rmtree('/')")
LR4 no shutil.rmtree(sys.argv[1])  # delete-ok: checked above
LR4 no # delete-ok: checked above@Nshutil.rmtree(sys.argv[1])
LR4 yes shutil.rmtree(sys.argv[1])  # delete-ok:
E
  lint_table table.mjs <<'E'
LR3 yes fs.rmSync(process.env.KNOWN, { recursive: true });
LR1 yes fs.rmSync("/", { recursive: true });
LR1 yes fs.rmSync('.', { recursive: true, force: true });
LR1 yes fs.rmSync("..", { force: true, recursive: true });
LR1 yes fs.rmdirSync("../build", { recursive: true });
LR1 no fs.rmSync("dist", { recursive: true });
LR1 no fs.rmSync("/srv/app/cache", { recursive: true });
LR3 yes fs.rmSync(process.argv[2], { recursive: true });
LR3 yes fs.rmSync(os.homedir(), { recursive: true });
LR3 yes fs.rmdirSync(process.cwd(), { recursive: true });
LR3 yes fs.rm(process.env.OUT, { recursive: true }, done);
LR3 yes await fs.promises.rm(process.env.OUT, { recursive: true });
LR3 yes rmSync(process.env.OUT, { recursive: true });
LR3 yes fs.rmSync(process.env.OUT, {@N  recursive: true,@N});
LR3 yes const d1 = process.env.OUT;@Nfs.rmSync(d1, { recursive: true });
LR3 no const d2 = path.join(process.cwd(), "dist");@Nfs.rmSync(d2, { recursive: true });
LR3 no fs.rmSync(path.join(process.env.OUT, "build"), { recursive: true });
LR3 no fs.rmSync(`${process.cwd()}/dist`, { recursive: true });
LR3 no fs.rmSync(dir, { recursive: true });
LR3 no fs.rmSync(process.env.OUT);
LR3 no fs.rmSync(process.env.OUT, { force: true });
LR4 no // fs.rmSync(process.env.OUT, { recursive: true });
LR4 no /* fs.rmSync("/", { recursive: true }); */
LR4 no console.log('fs.rmSync("/", { recursive: true })');
LR4 no fs.rmSync(process.env.OUT, { recursive: true }); // delete-ok: checked above
LR4 no // delete-ok: checked above@Nfs.rmSync(process.env.OUT, { recursive: true });
LR4 yes fs.rmSync(process.env.OUT, { recursive: true }); // delete-ok:
E
  lint_table table.ps1 <<'E'
LR3 yes Remove-Item "$known\*"
LR1 yes Remove-Item C:\ -Recurse
LR1 yes Remove-Item C:\*
LR1 yes Remove-Item -Recurse -Force .
LR1 yes Remove-Item *
LR1 yes rm -Recurse ~
LR1 yes ri $HOME -Recurse
LR1 yes Remove-Item "$HOME\*" -Force
LR1 yes rd .. -Recurse
LR1 no Remove-Item dist -Recurse
LR1 no Remove-Item C:\app\cache -Recurse -Force
LR1 no Remove-Item *.log
LR3 yes Remove-Item "$x\*" -Recurse -Force
LR3 yes Remove-Item -Recurse "$x\sub"
LR3 yes Remove-Item $x/* -Force
LR3 yes del "$env:OUT\*"
LR3 yes remove-item "$x\*" -recurse
LR3 yes Remove-Item "$PSScriptRoot\*" -Recurse
LR3 no Remove-Item "$PSScriptRoot\dist" -Recurse
LR3 no Remove-Item $x -Recurse
LR3 no Remove-Item "$x\a.txt"
LR4 no # Remove-Item "$x\*"
LR4 no <# Remove-Item C:\ -Recurse #>
LR4 no Write-Host 'Remove-Item C:\ -Recurse'
LR4 no Remove-Item "$x\*" # delete-ok: checked above
LR4 no # delete-ok: checked above@NRemove-Item "$x\*"
LR4 yes Remove-Item "$x\*" # delete-ok:
E

  # What counts as a script.
  sec; local K=$H/kinds name; mkdir -p "$K"
  for name in a.sh a.bash; do echo 'rm -rf "$X"' > "$K/$name"; done
  echo 'shutil.rmtree(sys.argv[1])' > "$K/a.py"
  for name in a.js a.mjs a.cjs a.ts; do echo 'fs.rmSync(process.env.OUT, { recursive: true });' > "$K/$name"; done
  echo 'Remove-Item "$x\*" -Recurse' > "$K/a.ps1"
  for name in Makefile a.mk; do printf 'clean:\n\trm -rf $(NOWHERE)\n' > "$K/$name"; done
  printf '#!/bin/sh\nrm -rf "$X"\n' > "$K/tool-sh"
  printf '#!/usr/bin/env bash\nrm -rf "$X"\n' > "$K/tool-bash"
  printf '#!/usr/bin/env python3\nshutil.rmtree(sys.argv[1])\n' > "$K/tool-python"
  printf '#!/usr/bin/env node\nfs.rmSync(process.env.OUT, { recursive: true });\n' > "$K/tool-node"
  run gd lint "$K"/*
  for name in a.sh a.bash a.py a.js a.mjs a.cjs a.ts a.ps1 Makefile a.mk tool-sh tool-bash tool-python tool-node; do
    t "LR5 reads $name as a script" eval '[ "$rc" = 1 ] && grep -qE "(^|[/\\\\])${name//./\\.}:[12]: ." <<<"$out"'
  done

  # LR5: the output, the exit codes, and that it only reads.
  sec; local F=$H/files; mkdir -p "$F/folder"
  echo 'rm -rf dist' > "$F/clean.sh"
  printf 'ls\n\nrm -rf "$X"\nrm -rf "$Y"\n' > "$F/two finds.sh"
  printf 'ls\necho "never closed\nrm -rf "$X\n' > "$F/broken.sh"
  printf 'ls\r\nrm -rf "$X"\r\nrm -rf dist\r\n' > "$F/crlf.sh"
  run gd lint "$F/clean.sh"; t 'LR5 no finding: exit 0 and no output' eval '[ "$rc" = 0 ] && [ -z "$out$err" ]'
  before=$(tree "$F"); run gd lint "$F/clean.sh" "$F/two finds.sh"
  t 'LR5 findings: exit 1' eval '[ "$rc" = 1 ] && [ -n "$out" ]'
  t 'LR5 one line per finding with file and line' eval '[ "$(grep -cE "two finds\.sh:[34]: .+" <<<"$out")" = 2 ] && [ "$(grep -c . <<<"$out")" = 2 ]'
  t 'LR5 a finding in shell names a safe form' eval 'grep -qF ":?" <<<"$out"'
  t 'LR5 it changes nothing' eval '[ "$rc" = 1 ] && [ -n "$out" ] && [ "$before" = "$(tree "$F")" ]'
  run gd lint "$F/crlf.sh"; t 'LR5 Windows line ends are read' eval '[ "$rc" = 1 ] && [ "$(grep -c . <<<"$out")" = 1 ] && grep -q "crlf\.sh:2: " <<<"$out"'
  run gd lint "$F/broken.sh" "$F/none.sh" "$F/folder" "$F/two finds.sh"
  t 'LR5 a file not checked: exit 2' eval '[ "$rc" = 2 ] && said "not checked"'
  t 'LR5 a file it cannot parse is named, with the reason' said 'broken\.sh: not checked, .'
  t 'LR5 a missing file is named' said 'none\.sh: not checked, .'
  t 'LR5 a folder is named' said 'folder: not checked, .'
  t 'LR5 it goes on with the other files' eval '[ "$rc" = 2 ] && grep -qE "two finds\.sh:3: ." <<<"$out"'
  bash_call "bash $G lint src/a.sh '$F/clean.sh'"; t 'LR5 an agent can run it where the guard is on' passed
}

# --- LR6, LR7 ----------------------------------------------------------------
# post <tool> <file> <old lines before the change> <removed text> <added text>:
# the PostToolUse hook after a change. The change starts below the given number
# of lines; the file must already hold the result. Write with 0 lines and no
# removed text is a new file, which has an empty patch. OLD and NEW: other
# texts for old_string and new_string than the whole lines of the patch.
post() {
  jq -nc --arg t "$1" --arg f "$(native "$2")" --argjson n "$3" --arg o "$4" --arg a "$5" --arg c "$(native "${CWD:-$P}")" --rawfile all "$2" '
    def rows: if . == "" then [] else split("\n") end;
    ($o | rows) as $old | ($a | rows) as $new
    | (if $t == "Write" and $n == 0 and $o == "" then [] else
        [{oldStart: ($n + 1), oldLines: ($old | length), newStart: ($n + 1), newLines: ($new | length), lines: (($old | map("-" + .)) + ($new | map("+" + .)))}] end) as $patch
    | {session_id: "session-main", cwd: $c, hook_event_name: "PostToolUse", tool_name: $t,
       tool_input: ({file_path: $f} + (if $t == "Write" then {content: $all} else {old_string: (env.OLD // $o), new_string: (env.NEW // $a)} end)),
       tool_response: {filePath: $f, originalFile: null, structuredPatch: $patch}}' > "$H/in.json" || broken 'fixture: hook input'
  after
}
after() { run eval '(cd "${CWD:-$P}" && CLAUDE_PROJECT_DIR=${CWD:-$P} PATH="${WITH:-$PATH}" "$self" "$G" lint-hook < "$H/in.json")'; }
told() { [ "$rc" = 2 ] && [ -z "$out" ] && grep -qE -- "$1" <<<"$err" && spoke=1; }
# Silence counts only from a hook that has spoken before.
silent() { [ -n "$spoke" ] && [ "$rc" = 0 ] && [ -z "$out$err" ]; }
part_linthook() {
  begin linthook; OWNID=$ID; self=$(command -v bash); spoke='' WITH=''; local f=$P/tool.sh name tool
  printf '#!/bin/sh\nls\nrm -rf "$X"\n' > "$f"; post Write "$f" 0 '' ''
  t 'LR6 a new script: the finding is shown with its line' told 'tool\.sh:3'
  t 'LR6 it says that the file is written' eval 'told . && said "written"'
  t 'LR6 it says what to change' eval 'told . && grep -qF ":?" <<<"$err"'
  printf 'rm -rf "$OLDER"\nls\nrm -rf "$NEWER"\nls\n' > "$f"; post Edit "$f" 2 'ls -l' 'rm -rf "$NEWER"'
  t 'LR6 an edit: the line it wrote is shown' told 'tool\.sh:3'
  t 'LR6 the older line is not' eval 'told . && ! said "tool\.sh:1([^0-9]|$)"'
  printf 'rm -rf "$OLDER"\nls\nrm -rf dist\n' > "$f"; post Edit "$f" 2 'ls -l' 'rm -rf dist'
  t 'LR6 only an older line has a finding: silent' silent
  printf 'rm -rf "$OLDER"\nls\nrm -rf "$NEWER"\n' > "$f"; post Write "$f" 2 'ls -l' 'rm -rf "$NEWER"'
  t 'LR6 Write over an older file: only the new line' eval 'told "tool\.sh:3" && ! said "tool\.sh:1([^0-9]|$)"'
  printf 'rm -rf dist\n' > "$f"; post Write "$f" 0 '' ''; t 'LR6 no finding: silent' silent
  printf 'echo "never closed\nrm -rf "$X\n' > "$f"; post Write "$f" 0 '' ''; t 'LR6 a file it cannot parse: silent' silent
  printf 'rm -rf "$X"\n' > "$P/notes.md"; post Write "$P/notes.md" 0 '' ''; t 'LR6 another file kind: silent' silent
  printf '#!/usr/bin/env bash\nrm -rf "$X"\n' > "$P/tool"; post Write "$P/tool" 0 '' ''; t 'LR6 a script known by its first line' told 'tool:2'
  printf 'import shutil, sys\nshutil.rmtree(sys.argv[1])\n' > "$P/tool.py"; post Write "$P/tool.py" 0 '' ''; t 'LR6 a python script' told 'tool\.py:2'

  # Where the guard is on: the project of the session or of the file.
  sec; new_repo "$H/off" >/dev/null 2>&1; mkdir -p "$H/loose"
  for name in "$H/off/a.sh" "$H/loose/a.sh" "$OWN/a.sh" "$P/a.sh"; do echo 'rm -rf "$X"' > "$name"; done
  post Write "$H/off/a.sh" 0 '' ''; t 'LR6 on in the project of the session, the file in another one' told 'a\.sh:1'
  post Write "$OWN/a.sh" 0 '' ''; t 'LR6 a script in a scratch folder' told 'a\.sh:1'
  CWD=$H/off; post Write "$P/a.sh" 0 '' ''; t 'LR6 on in the project of the file, the session in another one' told 'a\.sh:1'
  post Write "$H/off/a.sh" 0 '' ''; t 'LR6 off in both: silent' silent
  post Write "$H/loose/a.sh" 0 '' ''; t 'LR6 off in both, the file in no project: silent' silent
  CWD=''

  # LR7: an edit of the target alone, whose texts hold no delete word.
  sec; printf 'ls\nrm -rf "$X"/out\n' > "$f"; export OLD='{X:?}' NEW='X'
  post Edit "$f" 1 'rm -rf "${X:?}"/out' 'rm -rf "$X"/out'; unset OLD NEW
  t 'LR7 an edit that only turns ${X:?} into $X is found' told 'tool\.sh:2'

  # LR7: what starts a program. The fakes write a mark and fail; they stand on
  # PATH only for the hook, not for the fixture.
  sec; mkdir -p "$H/log" "$H/noinbox"
  for name in jq perl git bash; do
    printf '#!%s\necho %s >> "%s/started"\nexit 1\n' "$self" "$name" "$H" > "$H/log/$name"; chmod +x "$H/log/$name"
  done
  WITH=$H/log:$PATH
  echo 'rm -rf "$X"' > "$f"; post Write "$f" 0 '' ''
  t 'LR7 with a delete word a program starts (the marks work)' eval '[ "$rc" = 0 ] && [ -s "$H/started" ]'
  t 'LR7 when the tools fail it is silent and the edit does not fail' silent
  marked=; [ ! -s "$H/started" ] || marked=1
  still() { [ -n "$marked" ] && silent && [ ! -e "$H/started" ]; }
  rm -f "$H/started"; echo 'echo hello' > "$f"; post Write "$f" 0 '' ''
  t 'LR7 no word of a wide delete: no program starts' still
  rm -f "$H/started"; echo 'rm -rf "$X"' > "$f"; keep=$LODESTAR_INBOX; export LODESTAR_INBOX=$H/noinbox
  post Write "$f" 0 '' ''; t 'LR7 the guard is on nowhere: no program starts' still
  export LODESTAR_INBOX=$keep

  sec
  for tool in jq perl; do
    mkdir -p "$H/slow-$tool"; printf '#!%s\nexec sleep 20\n' "$self" > "$H/slow-$tool/$tool"; chmod +x "$H/slow-$tool/$tool"
    WITH=$H/slow-$tool:$PATH; start=$(ms); after; took=$(( $(ms) - start ))
    t "LR7 $tool hangs: silent after about 5 seconds (${took} ms)" eval 'silent && [ "$took" -lt 12000 ]'
  done
  WITH=''
  echo '{"tool_name":"Write","tool_input":{"file_path":"x.sh","content":"rm -rf' > "$H/in.json"; after; t 'LR7 input that is cut off: silent' silent
  : > "$H/in.json"; after; t 'LR7 no input: silent' silent
  echo 'rm -rf "$X"' > "$f"; post Write "$f" 0 '' ''; rm -f "$f"; after; t 'LR7 the file is gone: silent' silent
}

# --- LR8 ---------------------------------------------------------------------
part_lintinstall() {
  begin lintinstall off; OWNID=$ID; I="$here/agents/claude/global/install.sh"
  cat > "$CLAUDE_SETTINGS" <<'E'
{"model":"fixture","hooks":{"PostToolUse":[{"matcher":"Edit|Write","hooks":[{"type":"command","command":"echo post","timeout":5},
   {"type":"command","command":"bash \"/old/enforcement/agents/claude/global/delete-guard.sh\" lint-hook","timeout":30}]}],
 "Stop":[{"hooks":[{"type":"prompt","prompt":"p"}]}]}}
E
  run bash "$I"
  ours='[.hooks.PostToolUse[]? | . as $g | .hooks[]? | select((.command // "") | test("/delete-guard\\.sh\" lint-hook$")) | {m: ($g.matcher // ""), c: .command, t: .timeout}]'
  new="($ours"' | length == 1 and (.[0].c | contains("/old/") | not))'
  t 'LR8 install adds one hook for Edit and Write' jq -e "$new and ($ours"' | .[0].m | split("|") | (index("Edit") != null and index("Write") != null))' "$CLAUDE_SETTINGS"
  t 'LR8 its own entry at an old path is replaced' jq -e "$new" "$CLAUDE_SETTINGS"
  t 'LR8 its timeout is longer than the 5 seconds of the lint' jq -e "$new and ($ours"' | .[0].t > 5)' "$CLAUDE_SETTINGS"
  t 'LR8 every other hook and setting stays' jq -e "$new"' and .model == "fixture" and ([.hooks.PostToolUse[] | select(.matcher == "Edit|Write") | .hooks[] | select(.command == "echo post" and .timeout == 5)] | length == 1)
    and .hooks.Stop[0].hooks[0].prompt == "p" and ([.hooks.PostToolUse[].hooks[].command | select(test("context-nudge"))] | length == 1) and ([.hooks.PreToolUse[].hooks[].command | select(test("delete-guard\\.sh\" hook$"))] | length == 1)' "$CLAUDE_SETTINGS"
  before=$(cksum < "$CLAUDE_SETTINGS"); run bash "$I"
  t 'LR8 a second install changes nothing' eval '[ "$rc" = 0 ] && jq -e "$new" "$CLAUDE_SETTINGS" && [ "$before" = "$(cksum < "$CLAUDE_SETTINGS")" ]'
  run gd on; self=$(command -v bash) WITH=''; echo 'rm -rf "$X"' > "$P/tool.sh"; post Write "$P/tool.sh" 0 '' ''
  hookcmd=$(jq -r "$ours | .[0].c // \"false\"" "$CLAUDE_SETTINGS" | tr -d '\r')
  run eval '(cd "$P" && CLAUDE_PROJECT_DIR=$P bash -c "$hookcmd" < "$H/in.json")'; t 'LR8 the installed command shows a finding' told 'tool\.sh:1'
}
