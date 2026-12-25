# Plan: agents clean up their own scratch files, and nothing else

Lodestar route: BUILD_REVIEW risk=high

High risk: the tool deletes files on the owner's machine. Tests-first.

## 1. Why this plan

The owner asked on 2026-12-25 for a way to have agents delete test files after
use without deleting an original or important file. A look at the machine the
same day showed why guessing by name or place fails:

- A gitignored `.tmp/` in a consuming project looked like leftovers. Its
  handoff and project docs name scripts, a patch and tools in it that are
  still needed.
- Probe folders beside the projects looked abandoned. The handoff of work in
  progress names at least one of them.

So an agent may delete only what is recorded as its own scratch, never what
looks like scratch.

## 2. Design

Three phases, one PR each, usable one by one. The owner approved this on
2026-12-25; each phase's criteria pass a critic before its tests are written.

1. Scratch folders and trash: `enforcement/agents/claude/global/scratch.sh`
   and a session-start sweep. Criteria below.
2. Guard: a global PreToolUse hook. A delete outside the agent's own scratch
   needs the owner's typed approval of a numbered list with a reason per item
   and a one-time code. An exception list per project. Overwrites, `mv` onto a
   file and git commands that drop uncommitted work are guarded too. An off
   switch only the owner uses, and a pilot in one project first. Draft: section 4.
3. A lint for deletes written inside scripts, and a weekly report of files
   made outside scratch. The report deletes nothing.

Roots: `~/.lodestar/scratch-area` on the home drive; on Windows, for a project
on another drive, `<drive>:/.lodestar/scratch-area`. Each root holds `active`,
`trash` and its own ledger, so a move is always a rename on one drive.
`~/.lodestar/scratch-roots.txt` lists the roots.

Out of scope: files that exist on the machine today.

## 3. Phase 1 steps

Critic, tests (locked by a `Tests-First:` commit), build, reviewer, Windows
run, PR.

## Acceptance criteria

Phase 1.

- SC1. `new <name>`, run in a project, creates an empty folder with a unique
  id under `active` of the root on the project's own drive, records id,
  project folder, session id when known, and creation time in that root's
  ledger, and prints the path. Two calls with one name give two folders. The
  project is the resolved top level of the git worktree holding the current
  folder; without git, the resolved current folder. Two worktrees are two
  projects. Projects match only when equal, never by prefix.
- SC2. Unless SC3 or SC4 refuses, `done <id>` moves a recorded folder to the
  trash of the same root. The move deletes nothing. A successful `done` then
  runs `purge`; a purge failure is reported and does not undo the `done`.
- SC3. `done` refuses, and changes nothing, for an id not in the ledger, a
  damaged record, a recorded folder that does not resolve to a direct child of
  `active` (links, `..`, letter case, `C:/` and `/c/` treated as one), a
  folder recorded for another project, and a folder recorded for another or an
  unknown session, unless the command names that recorded session (`--session
  <recorded id>`, or `--session unknown`). A session continued after a clear
  uses this form.
- SC4. `done` refuses, and names it, for a folder holding at any depth: a
  linked git worktree; a repository, with or without a remote, bare ones
  included, that has a linked worktree registered; or a repository with a
  remote that has uncommitted changes, untracked files that git does not
  ignore, stashes, or commits on no remote. A repository with no remote is
  moved like other content and stays restorable for 7 days. If git cannot read
  a repository, `done` refuses.
- SC5. `restore <id>` puts a trashed folder back in `active` with the same
  content. It refuses to overwrite an existing path.
- SC6. `purge` deletes only recorded folders that have been in the trash for 7
  full days or more, by the time in the ledger, not by file dates. A missing,
  unreadable or future time means keep. `purge` and `restore` act only on a
  direct child of the trash folder, checked on the resolved path (links, `..`,
  letter case, `C:/` and `/c/` treated as one), whose id matches its ledger
  record. A damaged, duplicate or mismatched record means keep and report.
  Nothing else under a root, and nothing outside a listed root, is ever
  touched.
- SC7. `purge` never follows a symlink or a Windows junction: the target's
  content is intact afterwards.
- SC8. A root that is empty, relative, a drive, the home folder, a link, a
  folder whose `active` or `trash` is a link, or inside a git repository stops
  the command with an error. A root on a drive that is not connected is
  skipped and named; it does not stop work on other roots.
- SC9. Commands that change state hold one lock per root; a second waits or
  stops with an error, changing nothing. `done` and `restore` move by rename
  only, never by copy and delete; a failed move leaves the source complete and
  the ledger unchanged, except that an earlier trash time may be cleared.
  `purge` marks the record before it deletes. After an interrupted purge,
  `list` shows the folder as partly deleted, `restore` refuses it, and the
  next `purge` finishes it. A lock records process id and start time. It is
  stale only when that process is confirmed gone or its start time differs;
  then it does not block later commands. A live lock is never broken. If this
  cannot be determined, the command stops, changes nothing and names the lock.
  After a crash of `done` or `restore` at any point, the folder is whole in
  one place, `list` shows it, and `purge` keeps it unless a valid trash time
  was recorded. `restore` clears the trash time; `done` also clears any
  earlier one before it moves the folder, and records the new one after,
  starting a new 7 days. Every ledger change is written to a new file beside
  it and renamed over it. A crash or failed write in any command leaves the
  old or the new ledger complete, with all other records intact. If `new`
  cannot record a folder, it fails and prints no path. Changes to
  `scratch-roots.txt` hold their own lock and use the same write-and-rename.
  `new` lists the root before it creates a folder in it. Two first calls on
  different drives leave both roots listed.
- SC10. `run <id> -- <command>` runs the command with `TMPDIR`, `TMP` and
  `TEMP` set to a folder inside that scratch folder, in a form Windows
  programs can read, and returns the command's exit code. `run` refuses an id
  that is not active or that SC3 would refuse. It does not hold the root lock
  while the command runs. `done` refuses, and names it, while a `run` for that
  folder is alive or cannot be confirmed gone, by the process rule of SC9. A
  test shows a pytest or Python temp folder lands there.
- SC11. At session start a hook starts `purge` for every listed root in the
  background. It delays the session by at most 2 seconds, and a failure never
  blocks the session.
- SC12. `list` shows, for every root, each active and trashed folder with id,
  project, age and size, and marks an active folder older than 7 days as left
  over. Nothing active is ever trashed or deleted because of its age.
- SC13. Installing keeps every other hook and setting, and running it twice
  changes nothing the second time. Invalid settings JSON, an existing empty
  file included, stops the install with an error and leaves the file
  unchanged.
- SC14. The tests run in a scratch home and roots, never the real ones. Before
  merge they run on Windows, junctions and drive spellings included, with none
  skipped, and the PR records the result. A skipped test prints that it was
  skipped.
- SC15. The global bootstrap tells agents to put test and temporary files in a
  scratch folder, to use `run` for test commands, and to call `done` when the
  task ends.

Accepted limits: work in a scratch repository with no remote is gone after 7
days in the trash (SC4); trashed files use space until then.

## Criteria review

- Run 1 (full, 2026-12-25): did not read `enforcement/test.sh`, `auto-clear.sh`.
- BLOCKER: SC6 trusted the path in the ledger; check a direct child of the trash. Fixed.
- BLOCKER: races and crashes between move and ledger; lock and rename only. Fixed (SC14).
- BLOCKER: SC10 allowed a hand-written `build/` not yet in git; must be ignored too. Fixed.
- BLOCKER: SC4 refused every throwaway repository and passed a linked worktree. Fixed.
- BLOCKER: SC9 left "outside the project" undefined and blocked `mktemp` cleanup. Fixed.
- MAJOR: SC9 command forms and path spellings too narrow. Fixed.
- MAJOR: SC10 did not state single-file deletes. Fixed, with an accepted limit.
- MAJOR: SC11 flags and the harmless preview. Fixed.
- MAJOR: guard failure undefined. Fixed (SC15).
- MAJOR: nothing ran `purge`. Fixed (SC2).
- MINOR: SC13 installed may not mean active. Fixed.
- Run 2 (full, 2026-12-25): did not read `rules/`, the other global hooks, or most of `enforcement/test.sh`.
- BLOCKER: SC9 passed a delete through a `mktemp` variable that is empty or reassigned. Fixed.
- BLOCKER: SC9 allowed inside a scratch folder what SC4 protects. Fixed.
- BLOCKER: SC14 could not hold for an interrupted `purge`, and a leftover lock was undefined. Fixed.
- MAJOR: SC9 and SC12 missed newlines, full paths, pipes and shell heredocs. Fixed.
- MAJOR: SC15 a slow guard fails open at the hook timeout. Fixed.
- MAJOR: SC10 blocked `dist/*` and `.next/cache`. Fixed.
- MAJOR: SC13 Windows behaviour is never run in CI. Fixed: a recorded Windows run before merge.
- MAJOR: SC9 a plain `rm` of the ledger passed. Fixed.
- Run 3 (narrowed, 2026-12-25): SC9, SC10, SC12 to SC15; did not read `enforcement/`, `rules/`, `router/`.
- BLOCKER: SC9 a literal variable can be empty too (`[ -d dist ] && d=dist; rm -rf "$d"/*`). Fix: every variable needs an assignment in the command, each `mktemp -d` or a literal path that itself passes; one set by `for`, `read` or other means is blocked; only quoted `"$d"` itself or a path that stays under `"${d:?}"` passes, in PowerShell only `$d` itself. Left to the owner (run limit); the owner chose the fix on 2026-12-25. Fixed.
- BLOCKER: SC9 follows only `cd`. Fix: start from the shell's current folder in the hook input; follow `cd`, `chdir`, `pushd`, `popd`, `Set-Location`, `Push-Location`, `Pop-Location` and aliases, or block the relative delete; the `&&` sentence covers every folder change. Left to the owner (run limit); the owner chose the fix on 2026-12-25. Fixed.
- BLOCKER: SC10 an ignored `dist/` can be a repository with unpushed commits. Fix: neither it nor a direct child is a linked worktree or a repository for which SC4 makes `done` refuse. Left to the owner (run limit); the owner chose the fix on 2026-12-25. Fixed.
- MAJOR: SC14 lock ownership when a process id is reused or not visible. Fix: record id and start time; stale only when the process is confirmed gone or the start time differs; if unknown, stop, change nothing and name the lock. Left to the owner (run limit); the owner chose the fix on 2026-12-25. Fixed.
- MAJOR: SC14 an old trash time can survive two crashes. Fix: `done` clears any earlier time before the move and records the new one after. Left to the owner (run limit); the owner chose the fix on 2026-12-25. Fixed.
- Run 4 (narrowed, 2026-12-25): SC9, SC10, SC14; did not read `enforcement/`, `rules/`, `router/`, `workflows/`.
- BLOCKER: SC9 an assignment in the command may not have taken effect (`[ -d out ] && TMPDIR=out; rm -rf "$TMPDIR"`, `HOME=dist rm -rf "$HOME"`). Proposed by the author: allow no variable at all in a covered delete. Left to the owner (run limit).
- BLOCKER: SC10 a build folder can hold a repository with no remote, or one deeper than a direct child. Proposed: block when the folder, a direct child, the target or a folder between them is any repository or worktree. Left to the owner (run limit).
- MAJOR: SC9 a folder change in a subshell is carried on too far. Proposed: a covered delete with a relative path after any folder change in the command is blocked. Left to the owner (run limit).
- MINOR: SC14 "ledger unchanged" against clearing an earlier trash time. Proposed: "except that an earlier trash time may be cleared". Left to the owner (run limit).
- Runs 1 to 4 covered the first draft of all phases, with its numbers. The criteria were then split; run 5 is a full run on phase 1.
- Run 5 (full, 2026-12-25): phase 1, SC1 to SC15; did not read `enforcement/test.sh`, `setup-machine.sh`, `rules/`. Every fix is stricter, so the owner's words of 2026-12-25 cover it.
- BLOCKER: SC4 passed a scratch repository that owns a worktree outside. Fixed.
- MAJOR: SC3 let a session trash another session's folder. Fixed.
- MAJOR: SC1 "project folder" undefined. Fixed.
- MAJOR: SC10 `done` during a `run`, `run` on any id, `run` and the lock. Fixed.
- MAJOR: SC9 a cut-short ledger loses every record. Fixed.
- MAJOR: SC9 `scratch-roots.txt` had no lock. Fixed.
- MINOR: SC8 `active` or `trash` as a link. Fixed.
- MINOR: SC13 an empty settings file reported success. Fixed.

## Phase 1 review (f284bd4): changes required

Answers (tests in `enforcement/test-scratch-2.sh`):

- 1: fixed. Windows itself lists the plain folders (`robocopy /L /XJ`); a
  folder `find` would enter that is not on that list means keep and report.
  Not tried: a junction to a whole volume.
- 2, 3, 4, 5, 6, 10: fixed as proposed. 7: the error names the process and the
  way out. 9: fixed with a reserve file.
- 8: accepted. The locked test for SC2 uses a read-only folder as its purge
  failure on Linux and macOS. Such a folder is kept and reported, never lost.

Second review (d8e2ea4), all fixed with tests unless noted:

- BLOCKER: a folder list by `find` that failed counted as "all plain". Now only
  a complete list counts; every failure means keep.
- MAJOR: on Linux a bind mount from the same disk was entered. A folder with a
  mount in it is now kept.
- MAJOR: a refused folder was marked first and could not be restored. The check
  now comes before the mark.
- MINOR: a colon in a name, a user's own `reserve` file, tests for finding 9:
  fixed. The caller's own shell function `jq`: renamed ours; an exported
  function with the name of another one of ours is not passed on (accepted).

Third review (8a35536), all fixed with tests:

- MAJOR: when an active folder is itself a junction to a volume id, `done`
  emptied its target, because `mv` copies there. Windows is now asked for every
  folder before `run`, `done`, `restore` and `purge`.
- MAJOR: a junction with a line break in its name passed as plain. Such a name
  now means keep.
- MINOR: no test for a folder trashed anew during the check. Added.

The findings of the first review as reported:

Lines are in `scratch.sh`. "Rep." means the reviewer reproduced it.

1. BLOCKER, rep.: `purge` deletes originals through a junction whose target is a volume GUID (`mklink /J j \\?\Volume{guid}\...`): `[ -L ]` is false, the device is the same, `find -xdev` walks in (`erase`, also `child` and `use_root`). Fix: before each erase on Windows list reparse points natively (`cmd /c dir /AL /S /B` shows it); keep and report the folder if any entry is not `-L` or the listing fails. Same check for root, `active`, `trash`.
2. MAJOR, rep.: `run` sets `TMPDIR=C:/...`; `PATH="$tmp/bin:$PATH"` then splits at the colon, test stubs vanish and the real `gh` runs. Fix: pass the `/c/...` form (MSYS converts it for native programs).
3. MAJOR, rep.: a long purge or `done` holds the root lock; others fail "busy" after 30 s (8,000 files took 11 s). Fix: mark `purging` under the root lock, delete under a separate purge lock; a second purge exits at once; `done` does not wait for the delete.
4. MAJOR, rep.: a live lock or run in another Linux PID namespace counts as dead. Fix: record `readlink /proc/self/ns/pid`; if it differs, return 2.
5. MAJOR: the tests pass with a live lock removed after 30 s, with `purge` taking no lock, and with an unjudgeable run marker taken as gone. Fix: a test for each, in a new test file (the locked one stays as it is).
6. MINOR, rep.: `run` leaks script globals and calls script functions (`jq`, `erase`). Fix: prefix globals, `command "$@"`.
7. MINOR, rep.: a reused Windows pid keeps a dead lock. Fix: compare the Windows process start time, or name the pid and the way out.
8. MINOR, rep.: read-only folders are never purged on Linux and macOS. Fix: `chmod u+rwx` on real directories only.
9. MINOR, rep.: a full disk stops `purge` at the lock. Fix: a small reserve file per root, deleted when the write fails.
10. MINOR, rep.: parallel `done` reports a false "no usable trash time". Fix: read the time after `take`.

Accepted: a killed `run`; no hard links on exFAT (say so in the error). Not
checked: macOS (watch `find <path> -type d -delete` on the top folder), a
network drive, a clock set ahead.

## 4. Phase 2 draft (not approved for build)

Old numbers. The owner's later rules in the decision log win over this text;
rewrite it, with run 4's open findings, before phase 2 starts.

- SC9. The guard blocks a recursive or wildcard delete of a drive, the home
  folder, a project root, `.git`, a path outside the project, or a path the
  guard cannot resolve. The project is the git worktree holding the session's
  folder, plus the other worktrees `git worktree list` shows for that
  repository; without git, the session's folder. Relative paths start from the
  shell's current folder in the hook input. An earlier `cd`, `chdir`, `pushd`,
  `popd`, `Set-Location`, `Push-Location`, `Pop-Location` or alias of these is
  followed, or the relative delete is blocked. Allowed: paths strictly inside
  a recorded, active scratch folder, unless they hold or lie in a worktree or
  repository for which SC4 makes `done` refuse; and a variable with at least
  one assignment in the command, every one being `mktemp -d` or a literal path
  that itself passes; one set by `for`, `read` or any other means is blocked.
  For any variable only quoted `"$d"` itself, or a path that stays under
  `"${d:?}"`, passes; in PowerShell only `$d` itself. A relative or wildcard
  delete after a folder change passes only if the target passes and the folder
  change is joined to it by `&&`. Any delete command, also a non-recursive one
  on a single file, that targets the trash, the ledger or anything in them is
  blocked. Covered: `rm` with any recursive flag spelling or a wildcard;
  `find` with `-delete` or `-exec rm`; `xargs rm`; `Remove-Item` and its
  aliases with `-Recurse` or a wildcard; `rd` or `rmdir` with `/s`; `del` with
  `/s` or a wildcard; `Remove-Item` or an alias fed by a pipe; PowerShell
  flags also abbreviated (`-r`, `-rec`); each also by full path (`/bin/rm`),
  after a newline, `&&`, `||`, `;`, `|`, `(`, `$(`, `then`, `do`, `sudo`, or
  inside a heredoc fed to a shell, `bash -c`, `cmd /c`, `powershell -Command`.
  Paths compare after resolving links, `C:\`, `C:/`, `/c/` and `~`, ignoring
  case on Windows and macOS.
- SC10. Inside the project, the guard blocks a recursive or wildcard delete
  that covers a tracked file or an untracked file, ignored ones included.
  Allowed: these folders and any path or wildcard inside them, when the folder
  is named `node_modules`, `dist`, `build`, `.next`, `coverage`,
  `__pycache__`, `.pytest_cache` or `.ruff_cache`, git ignores it, it holds no
  tracked file, and neither it nor a direct child is a linked worktree or a
  repository for which SC4 makes `done` refuse. A non-recursive delete naming
  each file without a wildcard passes, tracked or not.
- SC11. The guard blocks `git clean` with `-f`, `--force` or a combined flag
  holding `f`, unless `-n` or `--dry-run` is present, and `git worktree
  remove` with `-f` or `--force`, also with `git -C <path>`. Plain `git
  worktree remove` passes.
- SC12. A blocked command says why and what to do instead. Commands that
  delete nothing, and deletes quoted as text in a commit message or a heredoc
  written to a file, pass; the same text inside `bash -c` or a heredoc fed to
  a shell is blocked.
- SC15. If the guard cannot read its input or check a path, it blocks commands
  containing a covered delete form, says the check failed, and lets all others
  pass. The guard limits its own checks to 10 seconds, below the installed
  hook timeout; running out counts as a failed check. A command with no
  covered delete word or git form exits before any git call or path check.
  Tests cover missing `jq`, failing git, a git that hangs, and malformed
  input.

## Progress log

| Date | Phase | PR |
|---|---|---|
| 2026-12-25 | Owner approved route and first criteria; critic runs 1 to 3 changed them; owner approved the new criteria with the 5 fixes of run 3 | |
| 2026-12-25 | Phase 1: failing tests for SC1 to SC15 written (`enforcement/test-scratch.sh`) | |
| 2026-12-25 | Phase 1: `scratch.sh`, session-start sweep and bootstrap rule built; Windows run 0 failed, 0 skipped | |
| 2026-12-25 | Phase 1: failing tests for the review findings (`enforcement/test-scratch-2.sh`) | |
| 2026-12-25 | Phase 1: review findings fixed; Windows runs 0 failed, 0 skipped except the Linux-only case | |
| 2026-12-25 | Phase 1: second review (d8e2ea4) found 1 BLOCKER, 2 MAJOR, 4 MINOR; failing tests for them, then fixed | |
| 2026-12-25 | Phase 1: third review (8a35536) found 2 MAJOR, 1 MINOR; tests for them, then fixed | |

## Decision log

| Date | Decision |
|---|---|
| 2026-12-25 | Ownership comes from a ledger, not from names, places or gitignore (section 1) |
| 2026-12-25 | Owner: "duyệt scratch-cleanup, vá cả 5". Build goes on without a new question if critic run 4 finds no BLOCKER or MAJOR |
| 2026-12-25 | Critic run 4 found 2 BLOCKER and 1 MAJOR, so the build waits. Proposed to the owner: a simpler, stricter guard (literal paths only) instead of more shell parsing |
| 2026-12-25 | Owner's rule: an agent may delete in its own recorded scratch folder; any delete outside it needs the owner's approval, and the list shown for approval gives a reason for each item. This replaces the guard's allowances in SC9 and SC10; criteria not changed yet, two exceptions asked (rebuildable folders, files committed in git) |
| 2026-12-25 | Weekly report (step 5) wanted right after the tool: finds files made outside scratch from a record of file writes, a before/after comparison if it is fast enough, and a weekly scan; it deletes nothing |
| 2026-12-25 | Owner's rule: files a task surely needs to create and delete go on an exception list; deleting a listed file needs no question. Must not mix up two projects. Proposed: one list per project, full paths inside that project only, each entry approved once by the owner with a reason; a delete also needs a record that this project's agent created that very file (absent before, unchanged by others since). Shared places are never listed, they use scratch folders with unique ids |
| 2026-12-25 | Proposed, waits for approval: check that an approved item did not change since approval; lint for deletes written inside scripts; single committed, unmodified files named one by one may be deleted without asking |
| 2026-12-25 | Whole-design review, proposed to the owner: (a) scratch and trash per drive, since moves are rename only; (b) test tools get their temp folder inside scratch (`TMPDIR`), else pytest keeps filling Temp; (c) overwriting, `mv` onto a file, `git reset --hard`, `git checkout .` and `git restore` lose untracked or uncommitted work too: guard them; (d) scratch of a dead session goes to the report, `purge` also runs at session start; (e) approval lists carry a one-time code, approve in batches, work goes on meanwhile; (f) an off switch for the owner and a pilot in one project; (g) three PRs: scratch and trash, then guard with approvals and lists, then lint and report |
| 2026-12-25 | Owner: "duyệt scratch-cleanup, làm 3 đợt": the 7 review points and three phases. The agent fixes critic findings that make a rule stricter, and asks only when a fix loosens one or a file loss cannot be closed |
