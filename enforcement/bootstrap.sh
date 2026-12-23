#!/usr/bin/env bash
# Install or upgrade the lodestar-harness enforcement layer (Readiness tier A)
# in a project.
#
# Usage: bootstrap.sh <project-dir> --stack <node-ts|python> [--upgrade]
#        bootstrap.sh <project-dir> --stack python=backend --stack node-ts=frontend
#
# A repo with several parts gets one Makefile per part, plus a root Makefile
# that runs each target in every part. Hooks and CI still call the root.
#
# [managed] files are created when missing; --upgrade overwrites them.
# [project] files are created when missing and never overwritten.
# An existing .claude/settings.json or .codex/hooks.json is merged (hooks added).
# Safe to run many times: a second run changes nothing.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
lodestar=$(cd "$here/.." && { pwd -W 2>/dev/null || pwd; })
dir= upgrade=0 stacks=()
while [ $# -gt 0 ]; do
  case "$1" in
    --stack) read -ra s <<< "${2:-}"; stacks+=("${s[@]}"); shift ;;  # also the space-joined form .ai/enforcement.json records
    --upgrade) upgrade=1 ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) dir=$1 ;;
  esac
  shift
done
[ -n "$dir" ] && [ ${#stacks[@]} -gt 0 ] ||
  { echo "Usage: bootstrap.sh <project-dir> --stack <$(ls "$here/stacks" | tr '\n' '|' | sed 's/|$//')>[=<subdir>] ... [--upgrade]" >&2; exit 1; }
parts=()
for s in "${stacks[@]}"; do
  [ -d "$here/stacks/${s%%=*}" ] || { echo "Unknown stack '${s%%=*}'. Choose one of: $(ls "$here/stacks" | tr '\n' ' ')" >&2; exit 1; }
  case "$s" in *=*) parts+=("${s#*=}") ;; esac
done
[ ${#parts[@]} = 0 ] || [ ${#parts[@]} = ${#stacks[@]} ] ||
  { echo "Give every --stack a subdir (stack=dir), or give a single --stack without one." >&2; exit 1; }
[ ${#parts[@]} -gt 0 ] || [ ${#stacks[@]} = 1 ] || { echo "Several stacks need subdirs: --stack <stack>=<dir>." >&2; exit 1; }
command -v jq >/dev/null || { echo "jq is required. See enforcement/README.md." >&2; exit 1; }
mkdir -p "$dir"
cd "$dir"

say() { printf '  %-8s %s\n' "$1" "$2"; }

# Refuse malformed hook configuration before changing anything.
for f in .claude/settings.json:claude/settings.json .codex/hooks.json:codex/hooks.json; do
  [ -f "${f%%:*}" ] || continue
  jq --arg kind project --slurpfile ours "$here/agents/${f#*:}" -f "$here/agents/merge-hooks.jq" "${f%%:*}" >/dev/null 2>&1 ||
    { echo "${f%%:*} is not valid hook configuration. Fix it by hand and run this again; nothing was changed." >&2; exit 1; }
done

# Templates are written with LF. On Windows git may check this repo out as
# CRLF (core.autocrlf=true); copied as is, every --upgrade would rewrite an
# unchanged file and formatters such as Prettier would fail on it.
copy() {
  cp "$1" "$2"   # for the file mode
  tr -d '\r' < "$1" > "$2"
}

# put SRC DST managed|project
put() {
  local src=$1 dst=$2 kind=$3
  if [ ! -e "$dst" ]; then
    mkdir -p "$(dirname "$dst")"; copy "$src" "$dst"; say created "$dst"
  elif [ "$kind" = managed ] && [ $upgrade = 1 ] && ! cmp -s <(tr -d '\r' < "$src") <(tr -d '\r' < "$dst"); then
    copy "$src" "$dst"; say updated "$dst"
  fi
}

# [managed]
for h in lodestar-lib lint-file verify-before-stop protect-tests locked-tests sensitive-gate guard-install approval-record plan-approve critic-limit feedback-check ci-checks doctor merge-pr pre-push; do
  put "$here/agents/claude/hooks/$h.sh" ".claude/hooks/$h.sh" managed
done
# Helpers sourced by feedback-check.sh (reminder state, Codex owner messages).
put "$here/agents/claude/hooks/reminder-lib.sh" .claude/hooks/reminder-lib.sh managed
put "$here/agents/claude/hooks/codex-owner.jq" .claude/hooks/codex-owner.jq managed
# Codex runs the same hooks through an adapter (.codex/hooks.json below).
put "$here/agents/codex/codex-hook.sh" .claude/hooks/codex-hook.sh managed
put "$here/agents/codex/codex-patch.jq" .claude/hooks/codex-patch.jq managed
put "$here/github/ci.yml" .github/workflows/ci.yml managed
# Renamed in 2.0.0 (orca-lib.sh became lodestar-lib.sh).
if [ $upgrade = 1 ] && [ -f .claude/hooks/orca-lib.sh ]; then rm .claude/hooks/orca-lib.sh; say removed .claude/hooks/orca-lib.sh; fi

# [project]
# Since 2.2.0 the instructions file is AGENTS.md (Claude and Codex both read
# it). A project's own CLAUDE.md is moved there, not replaced.
if [ -f CLAUDE.md ] && [ ! -e AGENTS.md ] && [ "$(tr -d '\r' < CLAUDE.md)" != "@AGENTS.md" ]; then
  mv CLAUDE.md AGENTS.md; say moved "CLAUDE.md -> AGENTS.md"
fi
put "$here/project/AGENTS.md" AGENTS.md project
put "$lodestar/project/.ai/project.md" .ai/project.md project
for f in invariants.md feedback-log.md tech-debt.md plans/TEMPLATE.md plans/active/.gitkeep plans/completed.md; do
  put "$here/project/.ai/$f" ".ai/$f" project
done
for s in "${stacks[@]}"; do
  sub=.; case "$s" in *=*) sub=${s#*=} ;; esac
  for f in "$here/stacks/${s%%=*}"/* "$here/stacks/${s%%=*}"/.[!.]*; do
    [ -f "$f" ] && put "$f" "$sub/$(basename "$f")" project
  done
done
# CI reads the toolchain version from a root .nvmrc / .python-version; without
# one it takes the newest release, which can break a green project overnight
# (doctor A12b). Pin what this machine runs; a missing tool writes nothing.
# Python: the project's .venv (the one make uses) wins over the PATH python.
pin() {   # pin FILE VERSION [SOURCE]
  [ -e "$1" ] || [ -z "$2" ] || { printf '%s\n' "$2" > "$1"; say created "$1 ($2${3:+ from $3})"; }
}
pyver() { "$@" --version 2>/dev/null | sed -nE 's/^Python ([0-9]+\.[0-9]+)\..*/\1/p' | head -1 || true; }
for s in "${stacks[@]}"; do
  sub=.; case "$s" in *=*) sub=${s#*=} ;; esac
  case "${s%%=*}" in
    node-ts) pin .nvmrc "$(node -v 2>/dev/null | sed -nE 's/^v([0-9]+)\..*/\1/p' || true)" ;;
    python)
      v= src=
      for py in "$sub/.venv/bin/python" "$sub/.venv/Scripts/python.exe" .venv/bin/python .venv/Scripts/python.exe; do
        [ -x "$py" ] && v=$(pyver "$py") && [ -n "$v" ] && { src=$py; break; }
      done
      [ -n "$v" ] || { v=$(pyver python3); [ -n "$v" ] || v=$(pyver python); src="PATH python"; }
      pin .python-version "$v" "$src" ;;
  esac
done

# Several parts: the root Makefile runs each target in every part that has
# it, and sends lint-file to the part that owns the file.
if [ ${#parts[@]} -gt 0 ]; then
  root=$(mktemp)
  {
    cat <<EOF
# Lodestar command contract (see lodestar-harness rules/enforcement.md).
# Repo with several parts: each target runs in every part that defines it.
# Generated by bootstrap.sh; this file belongs to the project.
# A passing top-level verify records itself, so the Stop hook skips a rerun.
PARTS := ${parts[*]}
TARGETS := setup lint format-check typecheck test verify verify-full
.PHONY: \$(TARGETS) lint-file test-mutation verify-quick

\$(TARGETS):
EOF
    cat <<'EOF'
	@for p in $(PARTS); do \
	  if $(MAKE) -s -C $$p -n $@ >/dev/null 2>&1; then $(MAKE) --no-print-directory -C $$p $@ || exit 1; fi; \
	done
	@[ "$@" != verify ] || [ "$(MAKELEVEL)" != 0 ] || [ ! -f .claude/hooks/verify-before-stop.sh ] || bash .claude/hooks/verify-before-stop.sh --record-pass

# Quick checks for the Stop hook: each part with changed files gets its own
# files, relative to the part; a part without verify-quick runs its verify.
verify-quick:
	@for p in $(PARTS); do \
	  f=$$(printf '%s\n' $(CHANGED) | sed -n "s#^$$p/##p"); \
	  [ -n "$$f" ] || continue; \
	  if $(MAKE) -s -C $$p -n verify-quick >/dev/null 2>&1; then $(MAKE) --no-print-directory -C $$p verify-quick CHANGED="$$(echo $$f)" || exit 1; \
	  elif $(MAKE) -s -C $$p -n verify >/dev/null 2>&1; then $(MAKE) --no-print-directory -C $$p verify || exit 1; fi; \
	done

# Mutation testing: each part gets its own files, relative to the part.
test-mutation:
	@for p in $(PARTS); do \
	  f=$$(printf '%s\n' $(FILES) | sed -n "s#^$$p/##p"); \
	  if [ -n "$$f" ] && $(MAKE) -s -C $$p -n test-mutation >/dev/null 2>&1; then \
	    $(MAKE) --no-print-directory -C $$p test-mutation FILES="$$(echo $$f)" || exit 1; fi; \
	done

# Send the file to the part that owns it (slashes normalized for Windows).
lint-file:
	@case "$(subst \,/,$(FILE))" in \
EOF
    for p in "${parts[@]}"; do
      printf '\t  */%s/*) $(MAKE) --no-print-directory -C %s lint-file FILE="$(FILE)" ;; \\\n' "$p" "$p"
    done
    printf '\tesac\n'
  } > "$root"
  put "$root" Makefile project
  rm -f "$root"
fi

# Maintenance clock (workflows/maintenance.md) starts at onboarding.
if [ ! -f .ai/last-maintenance ]; then
  date +%F > .ai/last-maintenance; say created .ai/last-maintenance
fi

# .ai/handoff.md: where the last session stopped. Local only: agents may not
# push to main, so a committed handoff would need a PR after every task.
if ! grep -qxF '.ai/handoff.md' .gitignore 2>/dev/null; then
  [ -s .gitignore ] && [ -n "$(tail -c1 .gitignore)" ] && echo >> .gitignore   # no newline at end
  echo '.ai/handoff.md' >> .gitignore; say updated .gitignore
fi

# Prettier (node-ts at the repo root runs it on every file) must skip the hook
# configs: jq writes them, and its layout is not Prettier's.
for s in "${stacks[@]}"; do
  [ "$s" = node-ts ] || continue
  for l in .claude/ .codex/; do
    grep -qxF "$l" .prettierignore 2>/dev/null && continue
    [ -s .prettierignore ] && [ -n "$(tail -c1 .prettierignore)" ] && echo >> .prettierignore   # no newline at end
    echo "$l" >> .prettierignore; say updated .prettierignore
  done
done

# Line endings. With core.autocrlf=true (common on Windows) git checks files
# out as CRLF, and formatters such as Prettier then fail on every file.
# A new repo (no commits yet) gets LF for all text files; an existing repo
# only gets it for shell scripts, so its files are not renormalized at once.
if ! git rev-parse -q --verify HEAD >/dev/null 2>&1; then
  if ! grep -qxF '* text=auto eol=lf' .gitattributes 2>/dev/null; then
    echo '* text=auto eol=lf' >> .gitattributes; say updated .gitattributes
  fi
elif ! grep -qxF '*.sh text eol=lf' .gitattributes 2>/dev/null; then
  echo '*.sh text eol=lf' >> .gitattributes; say updated .gitattributes
fi

# git's pre-push hook runs .claude/hooks/pre-push.sh (main only by PR,
# proto/* stays local). Git does not clone hooks, so a fresh clone needs
# this run again (doctor A4d says so). A pre-push hook that is not ours is
# left alone; the owner adds our line to it.
# A core.hooksPath (a global hooks folder, husky) is not ours to write: a
# hook there would run for other repos too, or be a tracked file.
if hp=$(git config core.hooksPath 2>/dev/null) && [ -n "$hp" ]; then
  echo "WARNING: core.hooksPath is set ($hp). Add this line to its pre-push hook: bash .claude/hooks/pre-push.sh \"\$@\" || exit 1"
elif hooks=$(git rev-parse --git-common-dir 2>/dev/null)/hooks; then
  pp=$hooks/pre-push
  if [ ! -e "$pp" ] || { grep -q 'Managed by lodestar-harness' "$pp" && ! cmp -s <(tr -d '\r' < "$here/agents/claude/git-pre-push") "$pp"; }; then
    act=$([ -e "$pp" ] && echo updated || echo created)
    mkdir -p "$hooks"; copy "$here/agents/claude/git-pre-push" "$pp"; chmod +x "$pp"; say "$act" "$pp"
  elif ! grep -q 'pre-push\.sh' "$pp"; then
    echo "WARNING: $pp is not Lodestar's. Add this line to it: bash .claude/hooks/pre-push.sh \"\$@\" || exit 1"
  fi
fi

# .claude/settings.json (Claude) and .codex/hooks.json (Codex, same format):
# add or repair our hooks (event, matcher, fields), keep everything else.
# agents/merge-hooks.jq says which hooks are ours. Malformed files were
# refused at the start, before any change.
merge_hooks() {   # merge_hooks OURS TARGET
  local ours=$1 target=$2 merged
  if [ ! -f "$target" ]; then
    put "$ours" "$target" managed
    return
  fi
  # An empty file has no hooks; jq would print nothing for it.
  if ! grep -q '[^[:space:]]' "$target"; then
    copy "$ours" "$target"; say created "$target"
    return
  fi
  merged=$(jq --arg kind project --slurpfile ours "$ours" -f "$here/agents/merge-hooks.jq" "$target" | tr -d '\r')
  if [ "$merged" != "$(jq . "$target" | tr -d '\r')" ]; then
    printf '%s\n' "$merged" > "$target"; say merged "$target"
  fi
}
merge_hooks "$here/agents/claude/settings.json" .claude/settings.json
merge_hooks "$here/agents/codex/hooks.json" .codex/hooks.json

# .ai/enforcement.json: which template version this project runs, and where
# lodestar-harness lives: "source" on this machine, "repo" for agents that run
# elsewhere (cloud maintenance). Empty when lodestar-harness has no origin
# remote (a downloaded copy).
repo=$({ git -C "$lodestar" remote get-url origin 2>/dev/null || true; } | sed -E 's#^git@([^:]+):#https://\1/#; s#\.git$##')
want=$(jq -n --arg v "$(tr -d '\r\n' < "$here/VERSION")" --arg s "${stacks[*]}" --arg o "$lodestar" --arg r "$repo" \
  '{version: $v, stack: $s, source: $o, repo: $r}' | tr -d '\r')
if [ ! -f .ai/enforcement.json ] ||
   { [ $upgrade = 1 ] && [ "$want" != "$(tr -d '\r' < .ai/enforcement.json)" ]; }; then
  printf '%s\n' "$want" > .ai/enforcement.json; say wrote .ai/enforcement.json
fi

# Native Windows make cannot run in a folder whose path has accents.
if w=$(pwd -W 2>/dev/null) && LC_ALL=C grep -q '[^ -~]' <<<"$w"; then
  echo "WARNING: the project path has accented characters ($w)."
  echo "  make on Windows cannot run there, so hooks and 'make verify' will fail. Rename the folder."
fi

# Enforcement files that git ignores never reach the repo, so hooks and CI
# silently vanish for everyone else.
if git rev-parse --git-dir >/dev/null 2>&1; then
  ignored=$(git check-ignore .claude/settings.json .codex/hooks.json .claude/hooks/*.sh .github/workflows/ci.yml .ai/*.md .ai/enforcement.json 2>/dev/null | grep -vxF .ai/handoff.md || true)
  if [ -n "$ignored" ]; then
    echo "WARNING: .gitignore hides these enforcement files. Unignore them (e.g. !.claude/settings.json, !.claude/hooks/):"
    printf '  %s\n' $ignored
  fi
fi

echo "Done. Next: fill in AGENTS.md and .ai/project.md, then run: bash .claude/hooks/doctor.sh"
