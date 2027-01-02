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

`env-guard.sh`, a global hook next to `delete-guard.sh`, with its own entries in
`install.sh`: the entry of the delete guard does not cover Read and Grep. The
same script has the helper commands for normal work with these files.

**Environment files**: `.env`, `.env.<name>`, `<name>.env`, `.envrc`, `.dev.vars`,
`.dev.vars.<name>`. One that git tracks counts as public only when its name is not
on the fail list of EG15 and its content equals the committed one, compared after
git's own line-end conversion; a file marked skip-worktree or assume-unchanged is
compared too. So a public file counts as secret from its first edit until the commit,
and the block message says so.

**Key files**: `*.key`, `*.p8`, `*.p12`, `*.pfx`, `*.jks`, `*.keystore`, `id_rsa`,
`id_dsa`, `id_ecdsa`, `id_ed25519`, `.pgpass`, `.git-credentials`, `.netrc`,
`.aws/credentials`, `service-account*.json`, and a `*.pem` that holds a
`PRIVATE KEY` header (one that is not on this machine counts too).

Both kinds are **secret files**. They match without letter case, through links and
in each Windows path form. Not secret: names that end in `.example`, `.sample` or
`.template`, `*.pub`, and everything under `node_modules`, `.venv` and `.git`.

**Knowingly not covered**: a name built in a variable, a script file or program
that reads the file or prints its own environment, `.npmrc`, tools of MCP
servers, a file the owner attaches with `@`, Codex.

## Acceptance criteria

- EG1. Read and Edit on a secret file are blocked, and so is Write on one that
  exists. Write of a new one passes.
- EG2. Reading. A Bash, PowerShell or Monitor call is blocked when a secret file is the
  input of one of these: `cat`, `tac`, `nl`, `bat`, `less`, `more`, `head`, `tail`,
  `grep`, `rg`, `findstr`, `sed`, `awk`, `cut`, `sort`, `diff`, `strings`, `base64`,
  `xxd`, `od`, `hexdump`, `jq`, `yq`, `cp`, `mv`; `Get-Content`, `gc`, `type`,
  `Select-String`, `sls`, `Copy-Item`, `Move-Item`, `ReadAllText`; `git diff --no-index`,
  `git show <rev>:<file>`; an input redirect; inline code (`node -e`, `python -c`,
  `perl -e`, `ruby -e`, a heredoc to an interpreter) that names the file; `curl` and
  `scp` when the file is the content sent. The same holds inside `bash -c`, `sh -c`,
  `pwsh -Command`, `cmd /c`, `ssh`, `docker exec`, `find -exec` and `xargs`, and with
  quotes, a full path, a `cd` before it, or a wildcard that matches a secret file.
  The name decides, also when the file is not found on this machine. In `jq`, `awk` and
  `sed` programs and in inline code only a file argument or a quoted string that is a
  path counts, also one with a variable or `<` in front (`${dir}/.env`, `<.env`):
  `.data.key` and `c.env.DB` pass. There the name of a key file without a slash (`'menu.key'`)
  counts only when the file exists; an environment file always counts. `git diff`, `git diff --cached`, `git show`,
  `git log -p` and `git stash show -p` are blocked when their output would include a
  secret file; forms that print only names or counts pass, and the message gives
  `-- . ':!<file>'`.
- EG3. Losing keys. A call that would replace or edit in place an existing secret file is
  blocked: `>`, `tee` without `-a`, `sed -i`, `truncate`, `curl -o`, `wget -O`, `vercel env
  pull <file>`, `Set-Content`, `Out-File`, `Clear-Content`, `New-Item -Force`, `Tee-Object`
  without `-Append`, and the target of `cp`, `mv`, `Copy-Item`, `Move-Item`, `copy` and `move`; `cp -n` from a file that is
  not secret passes. Adding with `>>`, `tee -a` or `Add-Content` passes only when the file is
  empty or ends in a line break; `>>` of PowerShell is blocked (it may write UTF-16).
  Where the delete guard is off (by its own test: the session's project or the current
  folder), these are blocked: a delete that names an existing secret file; a delete of a
  folder, or `git worktree remove`, when the folder holds a secret file, unless the main
  worktree has an identical copy; and `git clean` with `-x` or `-X` when it would take one
  (`-n` passes). Where it is on, deletes are left to it.
- EG4. Searching. The Grep tool, a recursive shell search and `git grep --no-index` or
  `--untracked` are blocked only when they would search the content of a secret file
  and print lines: ignore rules, hidden files, globs, and modes that print only names or
  counts are taken into account. The message gives the option that leaves the file out.
- EG5. These pass: listing names, `git status`, `git check-ignore`, `test -f`, the guard's
  own helpers; programs that load the file
  themselves (`make`, `node --env-file`, a test run); `source` and `.` when no command
  in the call prints variables (`env`, `printenv`, `set` or `export` or `declare` that
  list, `echo` or `printf` of a variable other than `$?` and `$#`) or traces the shell
  (`set -o xtrace`, `set -o verbose`, or an option group of `set`, `bash` or `sh` that holds
  `x` or `v`, such as `set -euxo pipefail`), while `set -a` and `set -euo pipefail` pass; a key used to sign in (`ssh -i`, `scp -i`,
  `curl --key`); `cp .env.example .env` when `.env` does not exist; `grep .env
  .gitignore`; the expressions `process.env`, `process.env.PORT` and `import.meta.env`; a
  commit message, PR text or document that only mentions a name.
- EG6. `docker compose config`, `docker compose convert` and the same of `docker-compose` are blocked where an environment file would be read: in the
  folder of the project or of the compose file, by `--env-file`, or by `env_file:` in a
  compose file in use; also when that cannot be decided. Its forms that print no values
  (`-q`, `--services`) pass.
- EG7. `env-guard.sh names <file>` takes only environment files. It prints each valid
  variable name at the start of an assignment and "set" or "empty" (`A=`, `A=""`,
  `A=''` and `A= # note` are empty). Commented-out assignments give only a count. From a
  line that is no assignment, comment or blank, a `-----BEGIN` line or an unclosed
  quote on, the rest of the file gives only a count. A line of only letters and digits
  with a lower-case letter among them, then `=` or `==` and nothing after it, is no
  assignment either: it can be the second line of a key (`openssl rand -base64 64`
  gives two). The same holds for any name followed by only `==`. No value, part of one or length
  is ever printed, also with CRLF, a BOM, `export`, or a last key line that ends in `=`.
- EG8. `env-guard.sh add <file> <NAME>` adds an empty variable for the owner to fill in. Every
  byte that is there stays; a missing line break at the end is added first, in the
  file's own style. It refuses an unclosed quote, a file that does not exist, and one
  that git does not ignore, a file in UTF-16, and a `<NAME>` that is no valid name
  (`A=secret`). A name that is there already changes nothing, also after a line that is
  no assignment, or written `export NAME=` or `NAME = x`.
- EG9. `env-guard.sh copy --from <worktree>` or `--to <worktree>` copies the environment files
  between two worktrees of one repository, only where git ignores them at the target.
  It never replaces a file and prints only names.
- EG10. The block message names the file and what to do instead, and holds no content of it.
- EG11. After install the guard is on in every project. Only a line the owner types, "tắt khóa
  env" or "bật khóa env" ("env guard off", "env guard on"), switches it, for one
  repository with all its worktrees. The switch of the repository that holds the file
  decides, wherever the session runs; a file in no repository is always guarded. A command or edit by the agent that would switch it
  is refused. Each session start says when it is off.
- EG12. When the guard cannot check a call (a tool is missing, cut input, its own limit of 10
  seconds, which lies below the hook's), it blocks a call that names a secret file, a
  recursive search that prints lines, a reading command with a wildcard, and the forms of
  EG6 that print values. Where the delete guard is off it also blocks `git clean` with `-x` or
  `-X` without `-n`, a recursive delete and `git worktree remove`. It passes any other with a visible note.
- EG13. After install, and after an upgrade of an older install, Read, Grep, Edit, Write,
  Bash, PowerShell, Monitor, the owner's lines and the session start reach the guard. An entry at an
  old path is replaced, the entries of other hooks are unchanged, and a second run
  changes nothing.
- EG14. On the owner's machine the median of 50 calls is at most 100 ms for a call that
  does not concern the guard (a bare Bash start took 26 ms), and at most 1 s for one
  that does, in a project with `node_modules`. Measured before merge.
- EG15. `doctor.sh` fails when git tracks `.env`, `.env.local`, `.env.<name>.local`, `.dev.vars` or
  `.dev.vars.<name>`, and warns on any other tracked environment file (some projects keep
  public settings there).

## Steps

1. Critic, owner's approval of the criteria.
2. Tests, build, review with the security checklist, PR. Docs in the same PR: check A6
   in `rules/enforcement.md`, `enforcement/README.md`, one line on the helpers in the
   global `CLAUDE.md`.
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

- Run 2 (full, 2026-12-28; the criteria were EG1 to EG12 then, the new numbers stand below): not read: delete-guard.pl, the tests, lodestar-lib.sh; nothing timed; consuming projects not searched.
- BLOCKER: shell overwrites of an existing file pass. Fixed: EG3.
- BLOCKER: `names` can print the last line of a key as a name. Fixed: EG7.
- BLOCKER: `add` can join the last value. Fixed: EG8.
- MAJOR: a search or wildcard that cannot be checked passes. Fixed: EG12.
- MAJOR: a walk through `node_modules` breaks the time limit. Fixed: section 2 leaves it out.
- MAJOR: `process.env` looks like a file. Fixed: EG5.
- MAJOR: the switch needs two more hook events. Fixed: EG13.
- MAJOR: committed public env files. Fixed: section 2 (tracked is public), EG15.
- MAJOR: `source` blocked without a replacement; keys used to sign in. Fixed: EG5, EG2.
- MAJOR: wrappers and more readers missing. Fixed: EG2.
- MINOR: search wording, helpers and `rm`, quiet compose forms, "empty", `copy` direction, the switch lines, more names, public certificates, docs step. Fixed: EG4, EG5, EG6, EG7, EG9, EG11, section 2, step 2.
- Run 3 (full, 2026-12-28): not read: delete-guard.pl, the tests, lodestar-lib.sh, consuming projects; nothing run or timed.
- BLOCKER: EG5 lets `rm` pass, but the delete guard acts only where it is on; elsewhere `rm .env` and `git clean -fdx` destroy the keys. Fix: block these where it is off. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MAJOR: "tracked is public" (section 2) contradicts EG15 and is wrong for local changes. Fix: public only when not on EG15's fail list and equal to the committed file. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MAJOR: EG3 `>>` joins the last value when the file has no line break at its end; PowerShell 5.1 adds UTF-16. Fix: pass only when the file is empty or ends in a line break; block PowerShell `>>`. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MAJOR: EG3 misses `Copy-Item`, `Move-Item`, `copy` and `move` as targets. Fix: add them. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MAJOR: EG7 `names` prints part of a two-line base64 value. Fix: a line of letters and digits, with a lower-case letter, that ends in `=` or `==` and nothing after it is no assignment. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MAJOR: EG2, EG5: `.data.key` and `c.env.DB` look like files. Fix: in `jq`, `awk`, `sed` programs and inline code only a file argument or a quoted path counts. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MAJOR: EG5: `source` with shell tracing prints every value. Fix: `set -x`, `set -v`, `bash -x`, `sh -x` block it. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MAJOR: EG6 misses `env_file:` and a compose file elsewhere. Fix: use the compose file's folder; block when it has `env_file:` or that cannot be decided. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MAJOR: EG11 does not say whose switch counts across repositories. Fix: that of the repository that holds the file; a file in none is always guarded. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MINOR: EG8 `add`: a name after an odd line counts as there; an invalid name and a UTF-16 file are refused. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MINOR: EG12 also blocks the value-printing forms of `docker compose config`. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MINOR: EG3, EG5: `cp -n` passes. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MINOR: the answers to run 1 use the numbers of the EG1 to EG12 version. Fixed: noted here.
- Run 4 (narrowed, 2026-12-28, on the owner's fixes; 8 of 15 criteria changed): not read: most of delete-guard.pl, the tests, consuming projects; nothing run or timed.
- BLOCKER: EG3: where the delete guard is off, deleting a folder or `git worktree remove` still takes the `.env` inside. Fix: block it when the folder holds a secret file, unless the main worktree has an identical copy. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MAJOR: EG12: `git clean -x` or `-X` and recursive deletes pass when the guard cannot check. Fix: block them there, where the delete guard is off. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MAJOR: section 2, EG2: `git diff`, `git diff --cached`, `git show`, `git log -p` and `git stash show -p` print a changed tracked secret file. Fix: block when their output would include one; names and counts pass; the message gives `-- . ':!<file>'`. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MAJOR: EG5: combined trace options (`set -ex`, `set -euxo pipefail`, `bash -ex`). Fix: any option group with `x` or `v`; `set -a`, `set -e` and `set -euo pipefail` pass. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MAJOR: EG3 misses `New-Item -Force`, `Clear-Content`, `Tee-Object` without `-Append`, `truncate`, `curl -o`, `wget -O`, `vercel env pull <file>`. Fix: add them. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MINOR: EG3: "delete guard is off" means the delete guard's own test (session or current folder), not the file's repository. For the build, with a two-repository test. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MINOR: section 2: compare with the committed file after git's own line-end conversion. For the build, tested with `autocrlf=true`. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MINOR: section 2: a public file counts as secret from its first edit until the commit. The message says so. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MINOR: EG2: a quoted path with a variable or `<` in front counts. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MINOR: EG6: `docker-compose config` and `docker compose convert` count too. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.
- MINOR: EG7: a name followed by only `==` is never an assignment, whatever its case. Left to the owner (run limit); the owner asked for the fix on 2026-12-28: fixed.

## Decision log

| Date | Decision |
|---|---|
| 2026-12-28 | Split from the keeper: this part needs nothing from the owner's machine and helps every project at once. |
| 2026-12-28 | Owner typed "duyệt env-guard": the criteria with all 12 open fixes of critic run 3. When the narrowed run on these fixes finds nothing serious, tests and build start without a new question; otherwise the owner is asked. |
| 2026-12-28 | Run 4 found one BLOCKER and four MAJOR. Owner typed "duyệt env-guard" again: all 11 fixes, then tests and build without another critic run. So these last fixes have no critic run; the security review of the code covers them. Serious findings there are fixed before the merge, rare cases go to the debt list. |
| 2026-12-29 | Owner agreed: in code, the name of a key file without a slash counts only when the file exists (EG2). No critic run: one condition, with checks in `enforcement/test-env-guard-3.sh`. |

## Progress log

| Date | Step |
|---|---|
| 2026-12-28 | Four critic runs; the owner approved the criteria with all fixes, which are in. |
| 2026-12-28 | Failing tests written (`enforcement/test-env-guard.sh`, second half in `-2.sh`); nothing built yet. |
| 2026-12-28 | Built; all test parts green on Windows, EG14 met. Security review: 3 MAJOR and 10 MINOR fixed with checks in `enforcement/test-env-guard-3.sh`, the rest is in `.ai/tech-debt.md`. PR #294. |
| 2027-01-02 | Live since PR #294, names in code fixed in PR #295. Closed, in release 2.9.25. |
