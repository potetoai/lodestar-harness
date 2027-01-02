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
   switch only the owner uses, and a pilot in one project first. Criteria: section 4.
3. A lint for deletes written inside scripts, and a weekly report of files
   made outside scratch. The report deletes nothing.

Roots: one per project (owner, 2026-12-27): `~/.lodestar/scratch/<project>` on
the home drive; on Windows, for a project on another drive,
`<drive>:/.lodestar/scratch/<project>`. The temp folders of the sessions of all
projects share the short root `~/.lodestar/t` (`session-temp.md`, ST1). The name is that of the repository's
main folder, so its worktrees share a root. Folders in the older shared root
`.lodestar/scratch-area` stay there until they are purged; approved deletes
still go to its trash. `check`, which the guard waits for, checks only the
root that holds the path (SC8 holds for all other commands). Each root holds
`active`, `trash` and its own ledger, so a move is always a rename on one drive.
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
  (Auto folders, one per session: `session-temp.md`, ST6.)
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

## 4. Phase 2: the guard

Rewritten 2026-12-25 from the owner's rules in the decision log; it replaces
the first draft (old numbers SC9 to SC12, SC15). Two PRs:

- 2a: the guard, approval lists, overwrites, the switch and the pilot (DG1 to
  DG15 below).
- 2b: the exception list per project, with a record that this project's agent
  created the file. Its criteria are written and reviewed after 2a. Until
  then a listed file needs an approval like any other.

What it is for: mistakes, such as a wrong path, an empty variable or work not
yet in git. It is not a defense against an agent that hides a delete on
purpose, or against deletes inside a script or program that a command starts
(phase 3 lints those).

How it stays simple: earlier critic runs kept finding shell forms that a
clever reader of commands got wrong. So the guard lets few, literal forms pass
and blocks the rest. What the
owner approves is not deleted by a shell command but moved to the trash by a
tool that checks the real paths, and can be restored for 7 days.

Measured on this machine, two weeks of 16,809 agent Bash commands: `rm` 531
(201 with a variable), `git rm` 21, `mv` 50, `cp` 196, `git checkout` or
`git restore` 141, `find -delete` 11, `git clean` 4, `git reset --hard` 3,
`xargs rm` 3.

Files: `enforcement/agents/claude/global/delete-guard.sh` (the hook, the owner's
typed lines, and `ask` and `move`) and `delete-guard.pl` beside it (reads the commands),
a read-only `check` in `scratch.sh`, state in `~/.lodestar/delete-guard/`.

### Phase 2a review

- Run 1 (full, 2026-12-25): did not read sections 1 and 3, the phase 1 review,
  the scratch tests; PowerShell and macOS not run.
- BLOCKER: an earlier command in the call changes the state the check saw. Fixed: such checks count only for the first command.
- BLOCKER: `mv` into scratch, then `rm`, avoids the approval. Fixed (DG5).
- BLOCKER: `git checkout <commit> -- f` and `git restore --source` overwrite an untracked file. Fixed (DG4).
- BLOCKER: `git worktree remove` deletes ignored files. Fixed (DG4).
- MAJOR: base folder after a leading `cd`. Fixed (Words).
- MAJOR: "covered word" undefined. Fixed (Words, DG3, DG13).
- MAJOR: other overwriting PowerShell forms. Fixed (DG6).
- MAJOR: who types the on and off lines. Fixed (DG1, DG11).
- MAJOR: which folder is the session's; worktrees and own scratch. Fixed (DG1, Words).
- MAJOR: a junction or mount inside own scratch. Fixed (Words).
- MAJOR: nothing measures what gets blocked. Fixed (DG15); DG7 and DG8 narrowed to real targets.
- MINOR: `ln -f`, `&>`, `2>`, `git stash push -u`. Fixed (DG5, DG9).

- Run 2 (full, 2026-12-25): did not read most of `scratch.sh`, `rules/`, the tests; PowerShell, Linux and macOS not run.
- BLOCKER: `scratch.sh run <id> -- rm ...` passed whole. Fixed (DG8).
- BLOCKER: `ln -sf` replaces an uncommitted file. Fixed (DG5).
- MAJOR: redirects later in a call contradicted Words. Fixed (DG5).
- MAJOR: `git checkout` of a path judged the whole tree. Fixed (DG4).
- MAJOR: git overwrites an ignored file another commit tracks. Fixed (DG4).
- MAJOR: `robocopy /MIR`. Fixed (DG3).
- MAJOR: which side is in own scratch; `-n` with `-f`. Fixed (DG5).
- MINOR: `cp` on a remote host blocked. Fixed (DG3).

- Run 3 (narrowed, 2026-12-25): Words, DG3, DG4, DG5, DG8; did not read sections 1 to 3, `rules/`, the tests. The last run of the limit; the owner's words of 2026-12-25 cover every fix that is stricter, so these were made as proposed, without a further run.
- BLOCKER: `mv "$OUT"/*` into own scratch, then `rm`. Fixed (DG5).
- MAJOR: "target" of `ln -sf` can be read as the file it points to. Fixed (DG5).
- MAJOR: `git merge`, `pull`, `rebase`, `cherry-pick` overwrite an ignored file too. Fixed (DG4).
- MAJOR: a switch passed anywhere against Words. Fixed: only as the first command (DG4).
- MINOR: `git checkout <commit> -- src/` looks at the whole tree. Kept as written, it is the stricter reading.
- MINOR: `docker exec web sh -c 'cp a b'` is blocked. Kept as written, it is the stricter reading.

### Phase 2a criteria

Words.

- A literal path has no variable, command substitution, backtick, brace or
  `..`; a leading `~/` is allowed. Wildcards count as not literal, except in
  the last part of a path in own scratch.
- The base folder is the shell's folder in the hook input, or one literal
  `cd <path>` at the start of the call, followed by `&&`, `;` or a line break,
  when that folder can be entered. After any other folder change in the call a relative
  path counts as not literal, for `rm`, `mv`, `cp`, git and redirects alike.
- The first command is the first one of the call, after that one `cd`. A check
  of the state on disk (saved in git, not there, nothing replaced, clean
  status) counts only for the first command, because an earlier command can
  change the state. Later in the call only targets in own scratch, `mv -n` or
  `cp -n`, and a redirect to a new file (DG5) pass.
- Own scratch: strictly inside an active folder that the ledger records for
  this session and for a project that is this one in the sense of DG1, and
  neither holding nor lying in what SC4 protects. A recursive `rm` there also
  needs the plain-folder check of `purge` (SC7) for a target that is a folder.
- Saved in git: a regular file whose content on disk is the content in the
  current commit.
- Paths compare after links are resolved, with `C:\`, `C:/` and `/c/` as one,
  without case on Windows and macOS.
- Covered words: `rm`, `mv`, `cp`, `ln`, `tee`, a redirect that DG5 covers, and
  every form named in DG3, DG4 and DG6.

- DG1. The guard acts only in a project where it is on; a project is a git
  repository with all its worktrees, or without git the folder. Elsewhere it
  passes everything. It acts when the project folder of the session
  (`CLAUDE_PROJECT_DIR`) or the shell's current folder lies in such a project.
  `delete-guard.sh on`, run in a project, or the owner's typed line `bật chốt
  xóa` (`delete guard on`) turns it on there. Only the owner's typed line
  `tắt chốt xóa` (`delete guard off`) turns it off there. What counts as a
  line the owner typed: DG11, for every line of the owner.
- DG2. In a Bash command, `rm` in any spelling (full path, `\rm`, after
  `sudo`, `env`, `command`, `nohup`, `time`, `timeout`, `exec`, an assignment;
  after a newline, `;`, `&`, `&&`, `|`, `||`, `(`, `{`, `$(`, a backtick, `!`,
  `then`, `do`, `else`) passes only if every target is a literal path that is
  in own scratch, or, in the first command and without a recursive flag, is
  saved in git or is not there while its parent folder is. Every other `rm`
  is blocked, single files included.
- DG3. Always blocked in a Bash command: `unlink`, `shred`, `truncate`,
  `find` with `-delete` or an `-exec`, `-execdir`, `-ok` or `-okdir` of a covered
  word, `xargs` or `parallel` with a covered word, `rsync` with a `--delete`
  flag, `robocopy` with `/MIR`, `/PURGE`, `/MOVE` or `/MOV`, `git clean` with a force flag and no dry run, `git worktree remove`
  with a force flag, `git stash drop` and `clear`, `git rm` with a force flag.
  Also text that another program will run when it holds a covered word (a
  redirect does not count here): the argument of `bash -c`, `sh -c`, `eval`,
  `cmd /c`, `powershell`, `pwsh`, `wsl`, `trap`, of `python -c` or `node -e`, and
  a heredoc or here-string fed to one of these. For `ssh`, `docker exec`,
  `docker run` and `adb shell` only `rm` and the forms of this criterion count,
  and the message says that the owner runs such a delete. For Python and Node the covered words are
  `rmtree`, `os.remove`, `os.unlink`, `.unlink(`, `rmSync`, `unlinkSync`,
  `fs.rm(`, `fs.unlink(`, `rmdirSync`.
- DG4. Git commands that drop uncommitted work pass only as the first command
  and in a repository the guard can name: that of the base folder or of a
  literal `git -C`.
  - `git reset --hard`, and `git checkout` or `git switch` with a force flag,
    need a `git status` with nothing uncommitted or untracked.
  - `git checkout` or `git restore` of paths (`--`, `.`, or an argument that
    names an existing path; not `git restore --staged` alone) needs every
    path to be literal and either not there, saved in git, or in a merge
    conflict and taken with `--ours` or `--theirs`. A folder or `.` needs no
    uncommitted change in a tracked file, and with a commit or `--source`
    named nothing uncommitted or untracked.
  - Every form that names another commit or branch, and a plain switch of
    branch, `git merge`, `git rebase`, `git cherry-pick` and `git pull` (checked
    against the upstream as last fetched), is blocked when that commit adds a
    path that is on disk and not tracked now, ignored files included; git
    would overwrite an ignored one without a word. The message names the
    paths. `git switch -c` and `git checkout -b` without a start point, and
    `--abort`, `--continue` and `--skip`, pass anywhere in the call.
  - `git worktree remove` without force needs a literal path to a worktree
    with no ignored file in it; the message names them.
- DG5. Overwrites in a Bash command.
  - `mv` and `cp` pass when the target is literal and in own scratch; with `-n`
    and no force flag; or as the first command when sources and target are
    literal and nothing is replaced but a file saved in git. `mv` needs a
    literal target also with `-n`.
  - `mv` into a scratch root passes only when every source is literal and in
    own scratch, so scratch is no way around an approval. `mv` of a link or junction is blocked
    on Windows.
  - `ln` with a force flag passes only when the link it creates is literal and
    in own scratch.
  - A redirect to a file (`>`, `>|`, `&>`, `2>`; not `>>`) and `tee` without `-a`
    pass when the path is literal and in own scratch, is a device such as
    `/dev/null`, was not there or empty at the check, or, in the first command,
    is a file saved in git. In a call that also holds `mv`, `cp` or `ln`
    outside own scratch, "not there" does not count. A relative path after any
    folder change but the leading `cd` is blocked. A path with a variable or
    substitution passes (accepted limit).
- DG6. In the PowerShell tool there is no allowed form. Blocked, in any letter
  case and with flags abbreviated: `Remove-Item` and its aliases (`ri`, `rm`,
  `rmdir`, `rd`, `del`, `erase`), `Clear-Content`, `clc`, `.Delete(`, `Move-Item`,
  `Copy-Item`, `Set-Content`, `Out-File` and their aliases, `New-Item` with
  `-Force`, a redirect `>` to anything but `$null`, and the forms of DG3 and
  DG4. The message points to Bash or the Write tool.
- DG7. No tool call may change the guard's records: blocked are a covered form
  whose target is, or a DG3 form that names, the state folder of the guard, a
  ledger, a trash or `scratch-roots.txt`, and an Edit or Write of a file in
  them. Reading them passes.
- DG8. What passes: commands that delete nothing; covered words as an
  argument of `echo`, `printf`, `grep`, `rg`, `git grep`, `git log`, `man`,
  `which`, `type`, or as the subcommand of another program (`npm rm`, `docker
  rm`, `git remote rm`); quoted text, such as a commit message; a heredoc that
  is not fed to a shell or interpreter; `rmdir` without `/s`; `delete-guard.sh
  ask` and `move`; and `scratch.sh`, except that what follows `run <id> --` is
  read as a command of its own, not the first one. `rm` standing alone as a word in a place
  the guard cannot read, and a command with a covered word that it cannot
  split (an open quote), are blocked.
- DG9. A blocked command says which part was blocked, why, and the way
  forward: a scratch folder, literal paths, one command per call, `git stash
  push -u`, `mv -n`, or an approval list.
- DG10. `ask <file>` reads one item per line, a path and a reason split by a
  tab. It prints a numbered list with full path, kind, size, number of files,
  whether git holds it, and the reason, then a one-time code and the exact
  line the owner types. It makes no code, and says which item, when a line has
  no reason or its path is not literal and full; is missing or twice; is a
  link or junction; is, holds or lies in a scratch root or the guard's state;
  is or holds a drive, the home folder, a project's top folder or a `.git`, or
  lies in a `.git`; holds what SC4 protects; or is on a drive or file system
  other than that of the root it would go to. An item inside another item is
  refused too.
- DG11. Only a line the owner types approves: `xóa <code>` or `delete <code>`,
  alone on its line, with `xoá` and `xoa` as spellings, any case. It does not
  start with the approval word, so no older hook takes it for a plan. Quoted
  lines, code blocks, and messages from other sessions, subagents or tasks do
  not count. The same rules on who types, and on spelling, hold for the lines
  of DG1. A code is used once and is valid for 7 days, as long as the
  trash keeps a folder. An unknown, used or old code records nothing and says so.
- DG12. `move <code>` works only after the approval. It first checks every
  item: same kind, size, modification time, and for a folder the same list of
  files with their sizes and times as when `ask` ran, and DG10 again. If one
  differs, nothing is moved, the changed items are named and a new list is
  needed. Else it makes one scratch folder per drive, writes a list of the
  original paths and reasons into it, renames each item into it and puts it
  in the trash. Never copy and delete. If a move fails, the item stays whole
  where it was, the others stay in the trash, and the result names both.
  `scratch.sh restore <id>` brings the folder back with the list. Each move is
  added to a log with time, path, reason and code.
- DG13. If the guard cannot read its input, `jq` or git fails or hangs, or its
  checks take more than 10 seconds, it blocks a command that holds a covered
  word and lets every other pass. The installed hook timeout is longer. A
  command without any covered word starts no other program from the guard.
- DG14. Installing keeps every other hook and setting and is safe to repeat
  (SC13). It installs the hook for the tools `Bash`, `PowerShell`, `Edit`,
  `Write` and `NotebookEdit`, and for the owner's lines. After it, the guard is
  off everywhere until DG1. The pilot is this repository. Tests run as in
  SC14.

- DG15. Before the pilot starts, a replay runs the guard's reading of commands
  over the agent Bash commands recorded on this machine in the last two
  weeks, runs none of them, and reports how many would be blocked, per form.
  Only counts leave the machine. The owner sees the number with the pilot.

DG2 and DG5 let "saved in git" pass without a question, which is looser than
the owner's rule of 2026-12-25 (any delete outside own scratch needs an
approval). The file comes back with one git command. The owner decides this
with the pull request. It is built behind one setting that is off until the
owner says yes; while it is off, `rm` of such a file and plain `git rm` need
an approval list.

Accepted limits: a file or link that appears between the check and the
command, and a folder in own scratch swapped for a link in the same call; programs
that overwrite through their own flags (`tar`, `unzip -o`, `curl -o`, `sed -i`);
Edit and Write of files outside DG7, which need a Read first; the owner sees
the list as the agent shows it; forms no criterion names, such as
`git reset --merge`, `git checkout-index -f`, `git submodule foreach`, `npx rimraf`,
`uv run python -c`, `su -c`, `flock`, `busybox mv`, `coproc`, and in PowerShell `iex`,
`return` or `&` before a covered form.

### Phase 2b review

- Run 1 (full, 2026-12-26): did not read parts of `delete-guard.pl` and `scratch.sh`, most of the tests; replay not run.
- BLOCKER: an agent can feed the owner's typed line to the hook itself, so it could approve its own list. Fixed (EX6).
- BLOCKER: `make dist -- mv -n public dist` or `git stash pop` records the owner's files as made. Fixed (EX6, limits).
- MAJOR: the checks of `allow` were not repeated by `make` and `drop`. Fixed (Words "fit", EX2 to EX4).
- MAJOR: a git failure read as "not tracked". Fixed (Words).
- MAJOR: without git, or with the home folder as a repository, projects mix. Fixed (Words).
- MAJOR: another project cloned to the same path inherits the entries. Fixed (Words).
- MAJOR: something there without a record was not stated. Fixed (EX3).
- MAJOR: a redirect outside `make` empties the file first. Fixed (EX3).
- MAJOR: lost updates between two commands. Fixed (EX8).
- MAJOR: EX10 would block valid input that ends in a line break, and the owner's messages. Fixed.
- MAJOR: EX11 left a choice open for `source`. Fixed: an accepted limit.
- MAJOR: EX9 contradicted DG13. Fixed, with the measured times.
- MINOR: killed `make`, its environment, a record that cannot be written, a half-failed `drop`, nested entries of two lists, what the owner reads, entries of a removed worktree, `CLAUDE_CONFIG_DIR` empty or in the tests. Fixed (EX1 to EX5, EX12).

- Run 2 (full, 2026-12-26): did not read parts of `delete-guard.pl` and `scratch.sh`, the tests; replay not run.
- BLOCKER: `delete-guard.sh prompt` also plays the owner's typed line, on main too. Fixed (EX6: only named subcommands pass).
- BLOCKER: the PowerShell tool was left out. Fixed (EX6).
- MAJOR: the hook script lets these commands pass before the full check. Fixed (EX6).
- MAJOR: the project of DG1 is only a path, so a new repository there inherits the entries. Fixed (Words, repository id).
- MAJOR: git compares names with case, so `Dist` passed while `dist` is tracked. Fixed (Words).
- MINOR: `make` with `bash -c`, `forget` from anywhere, the checkout of the second check, a path given twice, large text that cannot be split. Fixed (Words, EX2 to EX4, EX6, EX9).

- Run 3 (narrowed, 2026-12-26): the change after run 2; did not read `scratch.sh`, the tests; no probes. The last run of the limit; the owner's words of 2026-12-25 cover every fix that is stricter, so these were made as proposed, without a further run.
- BLOCKER: `G=...; bash "$G" hook` is not seen. Fixed (EX6).
- MAJOR: the Monitor tool runs shell commands without the guard, on main too. Fixed (EX6).
- MAJOR: an entry with another repository id could block a new one. Fixed (Words).
- MINOR: EX9 against EX10; syntax checks of the two files. Fixed (EX6, EX10).

### Phase 2b criteria

The exception list: files a task surely needs to make and delete again, such
as a build folder. It adds no new form of `rm` to the guard. The agent makes a
listed file through the guard's script, which records it, and deletes it
through the same script, which checks the record and moves it to the trash.
A blocked `rm` stays blocked and names that way.

Words.

- The checkout is the resolved top folder of the git worktree that holds the
  current folder. Two worktrees are two checkouts, and so are a project and a
  repository inside it. Exceptions work only in a checkout that git can read
  and whose top is not, and does not hold, the home folder; elsewhere every
  command of this section refuses and points to scratch folders, except
  `exceptions --all` and `forget`.
- The repository id is a random id in a file in the common git folder, made by
  the first `allow` there. Another repository at the same path has another id
  or none. An entry with another id, or any entry while the id is missing or
  damaged, does not count: `exceptions` shows it as not valid, `forget` removes
  it, it does not stop `allow`, and a new approval of the path replaces it.
- An entry is one full path of a file or folder, its checkout, the repository
  id, a reason and a date, approved by the owner. It counts only when a command names exactly that path (links resolved, `C:\`,
  `C:/` and `/c/` as one, letter case as in phase 2a) and runs in that checkout
  of the repository with that id. A record holds the id too. A path inside a listed folder is no entry of its own.
- A path is fit when it is literal and full, strictly inside the checkout, not
  in another repository inside it, not reached through a link, not and not
  holding a file git tracks, and not refused by DG10, except that it may be
  missing. Names compare with what git tracks as literal names, never as
  patterns, and without case on Windows and macOS. When git fails, no path is
  fit.
- The fingerprint is what DG12 compares: kind, size, time, and for a folder
  the same list of files with their sizes and times; for a single file also
  its content.

- EX1. `delete-guard.sh allow <file>`, run in a checkout, reads lines as `ask`
  does (DG10) and prints the project folder, a numbered list with full path,
  whether something is there now, and the reason, one plain sentence that the
  approval lasts and covers every later delete of what the agent made there,
  then a code and the line the owner types. It makes no code, and says which
  item, when a path is not fit, has no reason, is there twice, or is, holds or
  lies in another item or an existing entry of the checkout. The list stores
  its checkout and repository id.
- EX2. Only a line the owner types makes the entries: `cho phép <code>` or
  `allow <code>`, with the rules of DG11 on who types, spelling, one use and 7
  days. A message that also holds the printed list approves nothing. The check
  of EX1 is made again at that moment, for the checkout stored in the list,
  wherever the owner types; if an item fails, no entry is made and
  the message says why. `xóa <code>` for such a list, and `cho phép <code>` for
  a list of `ask`, approve nothing and say so. `move` refuses a list of `allow`.
- EX3. `delete-guard.sh make <path>... -- <command>` runs the command in the
  current folder, with the caller's environment, input and output unchanged,
  and returns its exit code. It runs nothing, and says why, when a path has no
  entry, is not fit, is given twice or lies in another given one, or when something is there that has no record or
  differs from its record. The command must write the file itself: for an
  empty file without a record the message says that a redirect outside `make`
  causes this. Before the command it removes the old records of these paths;
  after it, whatever its exit code, it records the fingerprint of each path
  that is there, is fit and still has an entry. If a record cannot be written,
  the exit code stays that of the command and an error says so. A `make` that
  is killed leaves no record; the refusal that follows names `ask`.
- EX4. `delete-guard.sh drop <path>...` moves each path to the scratch trash as
  DG12 does (rename only, a list of the original paths, the log,
  `scratch.sh restore`), without a question. It first checks every path: it has
  an entry, is given once, is fit, is there, and has a record whose fingerprint is the one on
  disk now. If one fails, nothing is moved and the message names it, says why,
  and names `ask`. A path that moved loses its record; one whose move failed
  stays whole, keeps its record and is named. So a file that was there before,
  or that anyone changed since, needs the owner's approval like any other.
- EX5. `delete-guard.sh exceptions` prints the entries of the checkout, with
  reason, date and whether a record exists; `exceptions --all` those of every
  checkout, with the checkout. `forget <path>`, with a full path from anywhere,
  removes an entry and its record; an agent may do that, because it only makes
  the rule stricter.
- EX6. Who may run the guard's own script. `delete-guard.sh` and
  `delete-guard.pl` are covered words for the hook script (this adds to DG13),
  so the full check sees each call that holds them.
  - Bash tool, where the guard is on: a run of `delete-guard.sh` passes only
    with one of these as its literal first argument: `make`, `drop`, `allow`,
    `exceptions`, `forget`, `ask`, `move`, `on`, `replay`. Every other one,
    `hook` and `prompt` included, a missing one, a run of `delete-guard.pl`, a run
    through `source` or `.`, and a run in text handed to another program (DG3) are
    blocked: they could play the owner's typed line. In a call that names one of
    the two files anywhere, a run whose program or script is not literal
    (`bash "$G"`, `"$G"`, `perl "$G"`, `. "$G"`) is blocked too. Reading the files,
    naming them for `git`, `grep` and the like, and a syntax check (`bash -n`,
    `perl -c`) pass.
  - The Monitor tool also takes a shell command. `install.sh` installs the hook for
    it as well, also over an older installation, and the guard reads its command
    as one of the Bash tool.
  - PowerShell tool, where the guard is on: a call that names one of the two
    files is blocked and pointed to the Bash tool.
  - `delete-guard.sh prompt` typed as a command does nothing but print an
    error; only the hook reads the owner's lines.
  - What follows `--` in `make` is read as DG8 reads `scratch.sh run`: a command
    of its own, not the first one. There, and in text it hands to `bash -c`,
    `sh -c` or `eval`, `mv` of a source outside own scratch, also with `-n`, `git
    stash pop` and `git stash apply` are blocked, so that files of the owner do
    not get a record.
  - Entries and records lie in the state folder, so DG7 protects them.
  - This is tested through the hook command as `install.sh` writes it.
- EX7. When a blocked `rm` names a literal path that has an entry in this
  checkout, the message says `delete-guard.sh drop <path>`.
- EX8. Each entry and each record is a file of its own, written new and renamed
  into place. A damaged one counts as none. Two commands at once on different
  entries both take effect. An entry that `forget` removed does not come back
  through a `make` or an approval of another list.

Small fixes of the guard in the same pull request:

- EX9. A tool call over 100 KB goes straight to the full check, without the
  word check of the hook script, when the guard is on somewhere on the
  machine. For such a call this replaces the last sentence of DG13: it starts
  programs, and if one fails or hangs the call is blocked, in any project. With
  working tools, a call in which the full check finds no covered form, also one
  it cannot split that holds no covered word, and one in a project where the
  guard is off still pass. Measured for the hook now: 0.96 s at 100 KB, 3.8 s
  at 300 KB, 21.8 s at 1 MB; the full check alone at most 4.2 s at 1 MB.
- EX10. A tool call whose input does not end in `}`, white space after it
  aside, was cut off. If it holds a covered word it is blocked; else it passes
  with the visible error of a missing input. Over 100 KB EX9 goes first. The owner's messages are not
  touched by this.
- EX11. A redirect on `eval` itself uses the folder from before the `eval`:
  `eval 'x' > new.txt` passes. A relative path in a command after it is still
  blocked.
- EX12. `install.sh` without `CLAUDE_SETTINGS` writes to the settings of the
  profile in use: `$CLAUDE_CONFIG_DIR/settings.json` when that is set and not
  empty, else `~/.claude/settings.json`. It prints which file.
  `setup-machine.sh`, which names its file, does not change. The tests never
  reach a real profile.

Accepted limits: a file another program writes at the same path while a `make`
runs is recorded as made by it, and so is a file of the owner that a script
inside the command moves there; a change inside a folder that keeps size and
time is not seen; dropped build folders use space for 7 days; a file made with
the Write tool gets no record, scratch folders are for those; after a killed
`make` the half-made files need an approval; `source` or `.` of a file that
changes the folder is not seen, because blocking it would stop
`source .venv/bin/activate && pytest > out.txt`.

## 5. Phase 3: the lint and the weekly report

Neither part deletes, moves or blocks anything. The lint is advice on a file
that is already written; the report is a list.

Measured on this machine, 7 days: 830 MB of session records are read in 11 s
with 6 readers side by side. They name 203 files made with the Write tool
outside scratch: 71 are gone, 120 tracked by git, 12 left (3 of them plans of
the runtime, 3 handoffs). `git status` with ignored files takes 16 s in one
project, so the report finds ignored files only through the records.

Full literal paths written with `>` in the same 7 days: 498, read in 9 s; about
110 still exist outside scratch, 87 of them in the system temp folders.

Files: `lint` in `delete-guard.sh` and `delete-guard.pl`, and a new
`enforcement/agents/claude/global/scratch-report.sh`.

### Phase 3 criteria

Words.

- A script is a file whose name ends in `.sh`, `.bash`, `.py`, `.js`, `.mjs`,
  `.cjs`, `.ts`, `.ps1`, a `Makefile` or `*.mk`, or a file whose first line is
  `#!` and names a shell, python or node.
- A wide delete takes a folder with its content, or many files: shell `rm`
  with a recursive flag or a wildcard, also behind `xargs`, `find` with
  `-delete` or `-exec rm`; python `shutil.rmtree`; node `rm`, `rmSync`,
  `rmdirSync` with `recursive`; PowerShell `Remove-Item` (`rm`, `ri`, `del`,
  `rd`) with `-Recurse` or a wildcard. In a Makefile `$(RM)` with a recursive
  flag or a wildcard counts too. In a shell script the text of `trap`, `eval`
  and `bash -c` is read as shell too.
- A dangerous place is `/`, a drive, the home folder, `~`, `.`, `..`, a bare
  `*`, a path that climbs out with `..`, or one of these followed by only a
  wildcard (`/*`, `~/*`, `./*`, `"$HOME"/*`, `C:/*`).

The lint.

- LR1. In every language a wide delete of a dangerous place is a finding,
  also when written with `$HOME`, `${HOME:?}`, `$PWD` or `${X:?}/../y`.
  `find .` is none when it also has a name or path filter. A literal path that
  is no dangerous place is no finding, whether below the current folder
  (`dist`) or in full (`/srv/app/cache`): it says what it deletes.
- LR2. Shell and Makefile: a target that starts with a variable or a
  substitution is a finding. It is none when written `${NAME:?}` or
  `${NAME:-/literal}` with a literal that is no dangerous place, or when it is
  the bare name (nothing after it) and every assignment of that name in the
  file is `mktemp`. It is also none when the target starts with a sure name, written
  `$X` or `${X}`, and does not climb out with `..`; LR1 goes first, so a bare
  `$HOME` stays a finding. A name is sure when each of its assignments in the
  file is one of:
  - a value with a literal part, so that with every name and substitution in it
    empty it is neither empty nor a dangerous place (`P=$H/app`). Text inside
    `$( )` or `${X...}` is no literal part. Behind a name that is not sure, a
    system folder (`$DESTDIR/usr`) does not count;
  - a value that starts with a sure name and does not climb out (`H=$tmp/$1`);
  - one `mktemp` call as the whole value, not behind `local`, `export` or the
    like, which hide its failure, with `|| exit` or `|| return` right behind it;
  - beside such a `mktemp`, exactly `$(cd "$X" && pwd)` of itself, with or
    without `-P`.

  `X=... command` is no assignment, nor is `local X` without a value. A name set
  in another way (`read`, `mapfile`, `for`, `getopts`, `printf -v`, `unset`,
  `+=`, an array) is not sure. When something follows the name in the target, one
  assignment must stand outside `if`, `case`, loops and `&&` or `||`; a function
  body counts as outside, a subshell or `$( )` does not, and `bash -c '...'` is
  a script of its own, where no name of the file is sure. A value with a blank in it counts only for a target in
  quotes. In a Makefile `$(NAME)` is a finding only when the file
  gives the name no literal value that is not empty.
- LR3. Python and node: a target is a finding only when it comes from outside
  the program, in the call itself or by an assignment of that name in the same
  file: the environment, the program's arguments, the home folder or the
  current folder, with nothing literal joined to it. PowerShell: a variable
  followed by a separator (`"$x\*"`), because an empty one then means the drive;
  `$PSScriptRoot` with a literal folder after it is none.
  Any other name is no finding: these languages have no short safe form, and a
  finding on every call would teach agents to silence it.
- LR4. Comments, and text that is only printed or searched for, are no
  finding. `delete-ok: <reason>` in a comment on the same line or the line
  above silences a finding; without a reason it does not.
- LR5. `delete-guard.sh lint <file>...` prints `<file>:<line>: <why> <fix>` per
  finding, and `<file>: not checked, <why>` for a file it cannot read or
  parse, and goes on with the others. Exit 2 when any file was not checked,
  else 1 with findings, else 0. It changes nothing. An agent can run it
  directly in a project where the guard is on.
- LR6. After Edit or Write of a script the hook shows the agent the findings on
  lines that this edit wrote, never on older lines. It works when the guard is
  on in the project of the session or of the file. It says that the file is
  written and what to change. No finding, a file it cannot parse, another file
  kind, or the guard off in both: silent.
- LR7. The hook starts no program when no word of a wide delete is anywhere in
  its input (the patch in it holds the whole changed line), or the guard is on
  nowhere. An edit that only turns `${X:?}` into `$X` in a delete line is found,
  also when the input does not hold the old file. An error or a hang (5 s) of the lint is silent and
  never fails the edit.
- LR8. `install.sh` adds the hook on PostToolUse for `Edit` and `Write`, keeps
  every other hook, is safe to repeat, and replaces its own entry at an old
  path.
- LR9. Before the merge the lint runs over all tracked scripts of this
  repository and of the projects on this machine, reading only. The plan gets
  the counts per language: findings, and how many of them are false alarms: the
  target cannot be empty or a dangerous place on any path through the script.
  When more than a third are false, the rule that causes most of them is
  narrowed first, with a narrowed critic run.

The report. Its period starts when the last report without a gap in the records
started, and is at least 7 and at most 30 days; the first one takes 7 days.

- LR10. `scratch-report.sh make` reads the session records of the period,
  subagents included, in `~/.claude`, `$CLAUDE_CONFIG_DIR` and the Orca profile
  folders. Links are followed and each real folder is read once.
- LR11. List "made by an agent": each file whose Write call has a result that
  says it was created. List "written by an agent, may have been there before":
  each full literal path that a Bash command writes with `>` (`>>` does not
  count). Both only for a regular file that still exists, lies outside every
  scratch root, and is in no git repository or worktree (listed in
  `projects.txt` or not), or is ignored by git there. A relative or variable
  target of `>` is counted, not listed.
- LR12. List "not committed yet, may be work in progress": for each project in
  `projects.txt`, the Lodestar repository, and each worktree of them, files
  that git neither tracks nor ignores and that changed in the period, also
  when an agent made them; and files that a Write call or `>` names (as in LR11)
  in any other repository, when git there neither tracks nor ignores them. List
  "scratch folders left over": active for more than 7 days.
- LR13. Not listed: `.ai/` files of a project, and files in a Claude profile. A
  path is in one list only, once, in full, with size and day (a folder with its
  day only), grouped by project or "no project". Spellings of one file (`D:\x`,
  `D:/x`, `/d/x`, `/tmp/x`) count as one. At most 40 lines per
  project, then "and N more". Control characters in a name are escaped. The
  report is the same with 1 reader and with 6.
- LR14. It deletes and changes nothing but its own files in `~/.lodestar`: a
  project's git index stays byte for byte the same. It sends nothing anywhere,
  copies no file content or command text, and does not run `scratch.sh list`.
- LR15. Reading the records may take 5 minutes and each project 60 s, also on
  a system without `timeout`. What could not be read (a project, a profile, a
  damaged record, a limit reached) is named at the top of the report, and then
  it never says that nothing is left. An unfinished last line of a record file
  is no damaged record. A folder of `projects.txt` that is gone
  or is not git is no failure; they are counted on one line.
- LR16. A report is good when it was written whole, also with named gaps. A
  session start in the Lodestar repository starts `make` in the background when
  the last good report is 7 days old or older, and does not wait for it. Two
  starts at once make one report. A run that was killed leaves the old report
  whole; its lock counts as left over once it is older than the longest run
  LR15 allows. When the last try is over (no lock, or one left over) and left no
  good report, the next session start
  says so in one line with the path of its log, and tries again.
- LR17. The next session start there shows a finished report once, at most 30
  lines: the totals of each list, one line with a count per kind of gap, then
  items as far as they fit, "and N more", and the path of the whole file. It says: tell the owner;
  delete nothing without their word; put no path or project name of it in a
  commit, a PR or a tracked file. An empty report without gaps is not shown.
- LR18. Tests run as in SC14: own home, profiles, roots, records and projects
  in one temp folder; no real one is read or written.

Accepted limits: the lint does not see a delete built from strings or hidden in
a helper, nor `git clean`, `rsync --delete` and `robocopy /MIR` in a script, and
in python and node it lets a wrong name pass (LR3); an edit that makes an older
delete line unsafe from another line is not told (LR6); files made by a program
(`mktemp`, a test run, `curl -o`) and relative targets of `>` are seen only when
they lie in a project and git does not ignore them.

### Phase 3 review

- Run 1 (full, 2026-12-26): did not read the phase 1 and 2 criteria but SC14, the tests, `rules/`; Linux and macOS not run.
- BLOCKER: an edit of only the target holds no delete word, so the hook would not start. Fixed (LR7).
- MAJOR: the live guard would block `lint`. Fixed (LR5).
- MAJOR: a file that cannot be parsed read as clean. Fixed (LR5).
- MAJOR: `mktemp` and `${X:?}` exempted too much. Fixed (LR1, LR2).
- MAJOR: full and home literals undefined. Fixed (Words, LR1).
- MAJOR: noise in python and node, no data on false alarms. Fixed (LR3, LR9).
- MAJOR: scripts in scratch missed. Fixed (LR6).
- MAJOR: files of the owner listed as made by an agent. Fixed (LR11).
- MAJOR: parallel readers mix lines. Fixed (LR13).
- MAJOR: `>` never measured, its folder unclear. Fixed: full paths only (LR11), measured below.
- MAJOR: days between two reports lost. Fixed (period).
- MAJOR: "good report" undefined, gone folders. Fixed (LR15, LR16).
- MAJOR: a leftover lock stops the report. Fixed (LR16).
- MAJOR: the shown lines can hide gaps. Fixed (LR17).
- MAJOR: `git status` writes the index. Fixed (LR14).
- MAJOR: the Lodestar repository was not looked at. Fixed (LR12).
- MINOR: work in progress, privacy, which profiles, no `timeout` on macOS, `trap` text, `xargs rm`. Fixed (LR10, LR12, LR15, LR17, Words).

- Run 2 (full, 2026-12-26): did not read the phase 2 criteria, the tests, `rules/`, `gh-sweep.sh`; Linux and macOS not run. No BLOCKER.
- MAJOR: `rm -rf /*` and `~/*` read as clean. Fixed (Words).
- MAJOR: unfinished work listed as leftovers. Fixed (LR11, LR12).
- MAJOR: a size per scratch folder is the slow walk again. Fixed (LR13).
- MINOR: old file in the hook input, what `>` counts, spellings, the period, a run that always fails, a lock by age, many gaps, safe forms, what a false alarm is. Fixed (LR2, LR3, LR7, LR9, LR11, LR13, LR16, LR17, period); an older line made unsafe is an accepted limit.

- Run 3 (narrowed, 2026-12-26): the criteria changed after run 2; nothing else read, no diff. The last run of the limit; its fixes only make the text stricter or clearer, so they were made as proposed (decision of 2026-12-25), without a further run. No BLOCKER.
- MAJOR: "project" undefined, so work in another repository was called a leftover. Fixed (LR11, LR12).
- MINOR: a run still at work read as failed; a half-written last record line read as damage. Fixed (LR16, LR15).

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
| 2026-12-25 | Phase 1 merged | #282 |
| 2026-12-25 | Phase 2: section 4 rewritten as criteria DG1 to DG15; critic runs 1 to 3 found 7 BLOCKER and 15 MAJOR, all fixed | |
| 2026-12-25 | Phase 2a: failing tests for DG1 to DG15 written (`enforcement/test-delete-guard.sh`) | |
| 2026-12-25 | Phase 2a: guard built, all test parts green on Windows; replay (DG15) over 14 days: 1506 of 16,599 Bash commands blocked (9%) | |
| 2026-12-25 | Phase 2a: review of 315b2d1 found 3 BLOCKER, 6 MAJOR, 5 MINOR; failing tests for them, then fixed; replay now 1518 of 16,622 (9%) | #283 |
| 2026-12-25 | Phase 2a: second review (b4648c9) approved, 3 MINOR false blocks fixed with tests; third (8dcd580) found 1 MAJOR in those fixes, fixed with tests | #283 |
| 2026-12-25 | Phase 2a merged, pilot started in this repository | #283 |
| 2026-12-25 | Phase 2a: a leading `cd` also counts before `;` or a line break; replay 1057 of 16,788 blocked (6%); review of 4bdd304 found 1 MAJOR, 3 MINOR, fixed with tests | #284 |
| 2026-12-26 | Phase 2a fix: the guard never saw its input in a real session (`/dev/stdin` cannot be opened on a socket), so it blocked nothing since the pilot began; fixed with tests; the guard is live since then | #285 |
| 2026-12-26 | Phase 2b: criteria EX1 to EX12 written; critic runs 1 to 3 found 5 BLOCKER and 15 MAJOR, all fixed | |
| 2026-12-26 | Phase 2b: failing tests, then built; review of da345d2 found 3 MAJOR, 7 MINOR, fixed with tests; replay 1126 of 17,783 blocked (6%) | #286 |
| 2026-12-26 | Phase 2b: review 2 found 2 MAJOR, 3 MINOR, fixed with tests but one MINOR (accepted); review 3 approved, its 3 MINOR are debt (PR text) | #286 |
| 2026-12-26 | Phase 3: criteria LR1 to LR15 written; critic run 1 found 1 BLOCKER, 16 MAJOR; rewritten as LR1 to LR18; run 2 found 3 MAJOR, run 3 found 1, all fixed | |
| 2026-12-26 | Phase 3: failing tests for LR1 to LR8 and LR10 to LR18; lint and report built; one test fixture is wrong and waits for the owner (a script with two quotes is no broken script) | |
| 2026-12-26 | Phase 3: owner typed "duyệt sửa test enforcement/test-delete-guard-3.sh". Fixture fixed in LR5 and LR6: the file "it cannot parse" had two quotes, so it was valid shell; now it has one and is really open. The checks are unchanged. Review 1: 3 MAJOR, 8 MINOR; failing tests for them in `test-delete-lint.sh` | |
| 2026-12-26 | Phase 3: all findings of review 1 fixed; `readers` that ran under `nohup` had the same signal fault and are fixed too | |
| 2026-12-26 | Phase 3, LR9, run by the owner over 2306 tracked scripts: 36 findings, all in shell, 33 of them false (names that the file itself gives a full path); python, node, PowerShell, Makefile: none. 8 files not checked (4 copies each of `merge-pr.sh` and `guard-install.sh`, quotes the reader cannot split). LR2 narrowed to names that are not sure | |
| 2026-12-26 | Phase 3: narrowed critic run on LR2: 1 BLOCKER, 6 MAJOR, 4 MINOR (failure hidden by `local`, `..` in a value, values of several words, `X=1 command`, assignments that may not run, system folders); all in the text and tested. Stricter than proposed: `D="build dist"; rm -rf $D` stays a finding | |
| 2026-12-26 | Phase 3: review 2 (of b53d224): 2 MAJOR, 4 MINOR, all fixed with tests (names after `case`, a line break after `&&`, `bash -c`, subshells, circles, an open comment) | |
| 2026-12-26 | Phase 3: review 3 (of a310315) approved, 1 MINOR (a false finding after `&& (cmd)`, also after `&& ((n++))`) fixed with tests; the test for the open comment came only now | |
| 2026-12-26 | Phase 3, LR9, second run by the owner (762fdbb, the same 2306 scripts): 13 findings, all in shell, 10 of them false: 6 in `test-delete-guard-2.sh` (names come from the file that sources it), 4 in `test.sh` (the same name is a loop variable elsewhere). In the projects: 1 finding, not false. The same 8 files not checked. Still more than a third false; a second narrowing or accepting it is the owner's choice | |
| 2026-12-27 | One scratch root per project instead of one per drive | |
| 2026-12-27 | Phase 3 merged; LR9 accepted with the second run (13 findings, the false ones explained above). One root per project merged | #287, #288 |
| 2027-01-02 | Closed: all three phases are in release 2.9.25 | |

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
| 2026-12-25 | Phase 2 in two PRs: 2a guard and approvals, 2b the exception list. The guard reads one delete form only; approved items are moved to the trash, not deleted |
| 2026-12-25 | Test fixtures corrected while building 2a: the DG1 state check uses `rm -rf src` (a missing file may be deleted by DG2), the age test finds the list by file name, the DG13 fake tools really stand on `PATH`, the long command is written to a file; and the 2 fixture fixes of bfd6f91 |
| 2026-12-25 | Proposed to the owner with the 2a PR: also take `cd <literal path>` followed by `;` or a new line as the base folder when that folder exists. It would lower the blocked share from 9% to about 6%. It loosens "Words", so it is not built |
| 2026-12-25 | The owner approved both: "saved in git" is on (a setting on the machine), and a literal leading `cd` before `;` or a line break names the base folder when that folder exists |
| 2026-12-25 | Review fix M6 follows DG1 over DG13: when git fails, the guard reads `.git` itself, and a project that is surely not on the list passes; one on the list or unclear is still blocked |
| 2026-12-25 | Review fix M5: a message that holds the output of `ask`, or a line indented by four spaces, does not approve; the owner types the code in a message of its own |
| 2026-12-26 | When no input arrives at all, the guard passes the call with a visible error instead of blocking: it cannot see which project or command it is, and a block would stop every call in every project, also the owner's line that turns it off |
| 2026-12-26 | Phase 2b: a listed file is made and dropped through `delete-guard.sh make` and `drop`, and goes to the trash. Watching every command for files it creates would start a program on each call and could not tell who made a file |
| 2026-12-27 | Owner: "cho mỗi dự án 1 folder riêng đi". A root per project, not a folder level under `active`: ledger, locks, trash and all safety checks stay as they are |
