# Tech debt

Known shortcuts and gaps, kept on purpose. Each entry has a due date.

| Date | Debt | Why | Due |
|---|---|---|---|
| 2026-10-13 | Closed: the source-repository onboarding waiver was unnecessary. | Investigation confirmed `check-readiness.sh` exempts the Lodestar source repository since commit 4c23d3a, also documented in `plans/completed/round-2.md`. Use the source repository's self-tests and link checks; do not request another waiver. Clarifying the shared written rules is tracked in `plans/completed/codex-lodestar-parity.md`. | Resolved 2026-10-13 |
| 2026-12-28 | Env guard: ordinary forms that pass: text piped to an interpreter or shell (`cat <<EOF \| python3`, `echo 'cat .env' \| bash`); names from a substitution (`cat $(find . -name '.env*')`); `cp -r <folder>`; `gci \| where \| sls`, `% { gc $_ }`; git aliases, `git reflog -p`, `git format-patch --stdout`; searches and `git diff` over ssh; `install`, `ln -sf`, `Import-Csv`, `column`, `wsl cat`; and the "Not covered" list: `rsync`, `dd`, `git cat-file`, `git blame`, `for f in .env; do cat "$f"`, `git clean -fd` on a `.env` that is not ignored. | The guard stops mistakes in usual forms; no criterion names these. Add a form when a real session used it. | 2027-03-31 |
| 2026-12-28 | Env guard: the check runs before the call, so `git add -A && git diff --cached` passes on a `.env` that is not ignored; a git revision in a variable gives a note. | The result of the first command is not known yet. | 2027-03-31 |
| 2026-12-28 | Env guard: the switch is not protected against a script file the agent writes, `cat file \| claude -p`, or an edit of `settings.json` or of the guard; without perl a write to its state passes with a note. | It is a guard for mistakes, not a wall (`plans/completed/env-guard.md`, section 1). | 2027-03-31 |
| 2026-12-28 | Env guard: false blocks: a quoted name such as `'menu.key'` in inline code or `jq`; `rm -rf` of a clone with a committed test key, or of a build folder with a copied `.env`. | EG2 and EG3 say so; a change needs the owner. | 2027-03-31 |
| 2026-12-28 | Env guard: `names` shows `token` for a line `token=abc` inside an unquoted multi-line value, and gives only a count from an empty variable like `MyVar2=` on. | The two cannot be told apart from a key line. | 2027-03-31 |
