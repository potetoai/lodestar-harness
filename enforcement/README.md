# Enforcement

Machine checks that every Lodestar project must pass. The rules are in
`../rules/enforcement.md`; this folder holds the tooling.

| Path | Kind | What it is |
|---|---|---|
| `bootstrap.sh` | tool | Installs or upgrades the checks in a project |
| `test.sh` | tool | Self-test for bootstrap, doctor and hooks |
| `user-path.ps1` | tool | Windows: puts a folder first in the user `PATH`; called by `setup-machine.sh` |
| `self-hosted-runner.sh` | tool | Linux/WSL: runs a private repo's CI on this machine when GitHub minutes run out ([guide](setup-guide.md#optional-run-ci-on-this-machine)) |
| `VERSION` | tool | Template version, recorded in each project's `.ai/enforcement.json` |
| `agents/claude/` | [managed] | Claude Code hooks, `settings.json`, `doctor.sh`; `global/` holds the machine-wide reminder and `scratch.sh` (scratch folders with a 7-day trash), `delete-guard.sh` (blocks deletes outside them where it is on, and lints deletes in scripts), `env-guard.sh` (keeps the content of `.env` and key files out of the session, and stops commands that would lose them), `keeper-check.sh` (at the session start, only where the key keeper is installed: is a login saved that gets around it) and `scratch-report.sh` (weekly list of files agents left behind) |
| `agents/codex/` | [managed] | Codex project adapter/configuration and global installers that run shared Lodestar checks |
| `github/ci.yml` | [managed] | GitHub Actions workflow; calls only `make`. Runs on PRs (a newer push cancels the older run; Markdown-only PRs skip setup and verify) and weekly on main when main changed; not on every merge, to save private-repo minutes |
| `stacks/<lang>/` | [project] | Starting `Makefile`, `.gitignore`, deps for one language |
| `project/` | [project] | Starting `AGENTS.md` and `.ai/` files |

The project `.ai/project.md` comes from `../project/.ai/project.md`.

Claude remains Orca's default agent. Codex uses the same policy when selected;
installing its hooks does not change runtime defaults. See
[runtime parity](runtime-parity.md) for lifecycle coverage and activation checks.

## 1. One-time machine setup

Quick path: run `bash enforcement/setup-machine.sh` from Git Bash. It checks
every item below, installs or creates only what is missing (asking first),
and prints a health report; `--check` changes nothing. Plain step-by-step guide:
[setup-guide.md](setup-guide.md). The manual steps:

Install `make` and `jq`. On Windows:

```powershell
winget install --exact --id ezwinports.make
winget install --exact --id jqlang.jq
```

Then restart the terminal and Claude Code (and Orca, if you use it) so they see
the new User `PATH`. `setup-machine.sh` adds Git Bash, `make`, and `jq` to it,
so direct Windows commands resolve to Git Bash rather than the WSL shim.
On macOS: `brew install make jq`. On Linux both are usually installed.

Then register the global reminder. At the start of every session in a
project that is not ready, it tells the agent to run onboarding first. It
never blocks:

```bash
bash /path/to/lodestar-harness/enforcement/agents/claude/global/install.sh
# Codex: the active CODEX_HOME, or ~/.codex when unset.
bash /path/to/lodestar-harness/enforcement/agents/codex/global/install.sh
```

Global installation registers session-start readiness/maintenance, per-prompt
readiness and post-tool context reminders; for Claude also the session-start
sweep of `scratch.sh`, which deletes scratch folders 7 days after they went to
the trash, its session hook, which gives every Bash command of a session a
temp folder in scratch (unused for 3 days, it goes to the trash), and the delete guard with its lint (both silent in a project where
`delete-guard.sh on` was not run), and the env guard, which is on in every project until the owner
types "tắt khóa env" there ("bật khóa env" turns it on again). Claude uses `~/.claude/settings.json`;
Codex uses `<CODEX_HOME>/hooks.json`. The machine setup command installs Codex
instructions and hooks in both the default and active homes. Existing Orca
hooks and unrelated settings are preserved. Changed configuration is backed
up; malformed or ambiguous hook configuration is reported rather than overwritten.

The shared readiness script already exempts the Lodestar source repository,
after its handoff reminder. This source repository uses its own `AGENTS.md`,
README, self-tests and link checks, without another onboarding waiver.

## 2. Add the checks to a project

Run from Git Bash (Windows) or any shell (macOS/Linux):

```bash
bash /path/to/lodestar-harness/enforcement/bootstrap.sh <project-dir> --stack <node-ts|python>
```

Then:

1. Fill in `AGENTS.md` and `.ai/project.md` (replace every `[placeholder]` line).
2. Adjust the `Makefile` recipes to the project's real tools.
3. Run `make setup`, then `make verify`.
4. Run `bash .claude/hooks/doctor.sh` until it prints "Ready".
5. On GitHub, protect `main`: require a pull request and the `CI` check.

Running `bootstrap.sh` again is safe: it preserves unrelated settings and
hooks, adds missing Lodestar hooks and repairs their managed registrations.
Events and matchers matter as well as commands; a guard on the wrong event
does not satisfy registration checks.

Codex runs project hooks only after the owner trusts them: open Codex in the
project, type `/hooks`, trust the Lodestar hooks. Codex asks again when
the hook definition changes. Doctor A4c asks Codex which required hooks
are missing (an untrusted project shows none), disabled, untrusted or
modified, and warns when Codex does not answer; an old trust entry does not
establish current trust. It starts Codex, so it does not run with `--quiet`.
Codex keeps trust per home (`~/.codex`, or `CODEX_HOME` when an orchestrator
sets it), so trust the hooks once in each; A4c names the home it checked.
Review global hooks as well as project hooks. Activation remains pending
until the required definitions are enabled/trusted and live execution is verified.

Doctor stops with "wrong bash" (exit 2, nothing checked) when it is started
by the WSL shim in a Windows folder or by a bash without `grep`. That is not
a project failure: run it again with Git Bash.

## 3. Upgrade a project after the templates change

Release cadence (owner decision 2026-10-19): batch template changes and
raise `VERSION` at most once every 7-14 days, so each project upgrades
rarely. Merged changes wait on main until the next batch. Release at once
only for a fault that blocks work in a project (a hook blocking correct
work, a false approval, a broken install) or a security fix. Projects read
`rules/` and `agents/` live from this repo, so a rule text that needs new
hooks must not reach main before its hooks are released: keep that PR open
until the release day and merge it with the batch, unless its fault is on
the list above.

Release day is Saturday (owner, 2026-11-13). Until then the handoff keeps a
line `Unreleased: <PR numbers>`. The release PR text carries
`Lodestar release: batch` or `Lodestar release: urgent, <reason from the
list above>`; CI (`scripts/check-release-rhythm.sh`) fails a batch release
less than 6 days after the last raise on main. When the owner asks for an
early release, say once what it costs (one upgrade session per project,
about 1M weighted units in all) and the next release day, then follow the
owner's choice. In projects, an upgrade that is not urgent rides the 14-day
maintenance run (`workflows/maintenance.md`).

Raise `VERSION`, then in each project:

```bash
bash /path/to/lodestar-harness/enforcement/bootstrap.sh <project-dir> --stack <s> --upgrade
```

`--upgrade` overwrites [managed] files only. [project] files are never touched.
Every run adds the lines it needs to `.gitignore`, `.gitattributes` and, for
node-ts at the repo root, `.prettierignore` (`.claude/`, `.codex/`). Files are
installed with LF line endings, also from a CRLF checkout of this repo.

## 4. Add a language or an agent

- Language: add `stacks/<lang>/` with a `Makefile` that implements the
  command contract, plus `.gitignore`. Update the `ci.yml` toolchain steps if
  the language needs one.
- Agent: add `agents/<name>/` next to `agents/claude/`. The shared core is
  `make verify`; the adapter only wires the agent's hook system to it.

## 5. Before you commit changes here

```bash
bash enforcement/test.sh
bash scripts/check-links.sh
```

On Windows Git Bash `test.sh` refuses to run (over an hour there): push and
let CI run it. Set `LODESTAR_LOCAL_TEST=1` to run it here only when GitHub
Actions minutes run out.
