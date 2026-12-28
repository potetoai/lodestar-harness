# Plan: a guard on files that hold keys

Lodestar route: BUILD_REVIEW risk=high

High risk: credentials. Tests-first, security review. Second half of the same
goal: `key-keeper.md`.

## 1. Why this plan

The rules tell agents not to write secrets into code or logs, and CI scans for
leaked ones. Nothing in the template stops an agent from opening a `.env`
file. What it prints goes to the model and stays in the session's transcript.

The guard stops mistakes of a careless or too helpful agent. It is no wall:
code that an agent runs can still read the file. Production keys therefore move
out of reach in `key-keeper.md`.

## 2. Design

`env-guard.sh`, a global PreToolUse hook next to `delete-guard.sh`, with its own
entry in `install.sh`: the entry of the delete guard does not cover Read and Grep.
The same script has the helper commands for the owner's normal work.

**Secret files**, matched without letter case, by name, through links and in
each Windows path form:

- `.env`, `.env.<name>`, `<name>.env`, `.envrc`, `.dev.vars`, `.dev.vars.<name>`;
- `*.key`, `*.p8`, `*.p12`, `*.pfx`, `*.jks`, `*.keystore`, `*.pem`, `id_rsa`,
  `id_ed25519`, `id_ecdsa`;
- `.pgpass`, `.git-credentials`, `.netrc`, `service-account*.json`.

Not secret: names that end in `.example`, `.sample` or `.template`, and `*.pub`.

**Knowingly not covered**: a name built in a variable, a script file that reads
the file, a program that prints its own environment, `.npmrc` (mostly plain
settings), Codex.

## Acceptance criteria

- EG1. Read and Edit on a secret file are blocked, and so is Write on one that
  exists (it is gitignored, so its keys would be lost). Write of a new one passes.
- EG2. A Bash, PowerShell or Monitor call is blocked when a secret file is the input
  of: `cat`, `tac`, `less`, `more`, `head`, `tail`, `grep`, `rg`, `sed`, `awk`,
  `cut`, `sort`, `diff`, `strings`, `base64`, `xxd`, `od`, `jq`, `tee`, `cp`, `mv`,
  `source`, `.`, `curl`, `scp`; `Get-Content`, `gc`, `type`, `Select-String`,
  `Copy-Item`; `git diff --no-index`, `git show <rev>:<file>`; an input redirect;
  `find -exec` or `xargs` with one of these; or inline code (`node -e`,
  `python -c`, a heredoc to an interpreter) that names the file. Quotes, a full path, a
  wildcard that matches a secret file, and a `cd` before it change nothing.
  `docker compose config` is blocked in a folder with a secret file.
- EG3. A search with the Grep tool or a recursive shell search is blocked only when it
  would print lines of a secret file: ignore rules, hidden files, globs, and modes
  that print only names or counts are taken into account. The message
  gives the option that leaves the file out.
- EG4. These pass: listing names, `git status`, `git check-ignore`, `test -f`; programs
  that load the file themselves (`make`, `node --env-file`, a test run); `cp
  .env.example .env` when `.env` does not exist; `grep .env .gitignore`; `echo .env >>
  .gitignore`; a commit message, PR text or document that only mentions the name.
- EG5. `env-guard.sh names <file>` prints each valid variable name at the start of an
  assignment and "set" or "empty". Any other line, a commented-out assignment and
  the inside of a multi-line value give only a count. No value, part of one or
  length is ever printed, also with CRLF, a BOM, `export`, or an unclosed quote.
- EG6. `env-guard.sh add <file> <NAME>` adds an empty variable for the owner to fill in;
  a name that is there already changes nothing. `env-guard.sh copy <worktree>` gives
  another worktree of the same repository the secret files of this one, only where
  git ignores them there, and never replaces a file. Neither prints a value.
- EG7. The block message names the file and what to do instead, and holds no content of it.
- EG8. After install the guard is on in every project. Only a line the owner types turns
  it off or on, for one project; the message and the session start say when it is off.
- EG9. When the guard cannot check a call (a tool is missing, a time limit, cut input), it
  blocks a call that names a secret file and passes any other with a visible note.
- EG10. After install, and after an upgrade of an older install, Read, Grep, Edit, Write,
  Bash, PowerShell and Monitor reach the guard, the entries of other hooks are
  unchanged, and a second run changes nothing.
- EG11. On the owner's machine the median of 50 calls is at most 100 ms for a call that
  does not concern the guard (a bare Bash start took 26 ms), and at most 1 s for one
  that does, in a project with `node_modules`. Measured before merge.
- EG12. `doctor.sh` fails when git tracks a secret environment file (the first line of the
  list), not only one named exactly `.env`.

## Steps

1. Critic, owner's approval of the criteria.
2. Tests, build, review with the security checklist, PR.
3. After the merge: install for each profile, a live check in one project with a
   made-up key.

## Criteria review

- Run 1 (full, 2026-12-28, as KS1 to KS7 of the common draft): not read: delete-guard.pl past line 120, lodestar-lib.sh, consuming projects; the existing guard was not timed.
- MAJOR: the helper can print odd lines (multi-line keys, comments) as names. Fixed: EG5.
- MAJOR: "and the like" cannot be tested; PowerShell, inline code, `find -exec` missing. Fixed: EG2, and section 2 names what is not covered.
- MAJOR: a folder search prints secret lines without naming the file, or every search is blocked. Fixed: EG3.
- MAJOR: false blocks on making a first `.env` and on worktrees; overwriting loses keys. Fixed: EG1, EG4, EG6.
- MAJOR: "private key files" undefined. Fixed: the list in section 2.
- MAJOR: nothing on the switch or on a guard that cannot decide. Fixed: EG8, EG9.
- MAJOR: `install.sh` does not register Read and Grep. Fixed: EG10.
- MAJOR: 50 ms had no data. Fixed: EG11.
- MINOR: `doctor.sh` misses `.env.production`. Fixed: EG12.

## Decision log

| Date | Decision |
|---|---|
| 2026-12-28 | Split from the keeper: this part needs nothing from the owner's machine and helps every project at once. |

## Progress log

| Date | Step |
|---|---|
| 2026-12-28 | Draft, critic run 1, criteria rewritten. |
