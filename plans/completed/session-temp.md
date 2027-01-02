# Plan: a temp folder per session, without the agent having to ask

Lodestar route: BUILD_REVIEW risk=high

High risk: folders are moved to the trash without a call by the agent.
Tests-first.

## 1. Why this plan

Agents forget `scratch.sh run`, so tests still fill the system temp folder
(2026-12-27: about 1,900 entries on the owner's machine). Changing the test
config of every project would fix one tool at a time. A SessionStart hook can
fix all of them at once: Claude Code puts what the hook writes to
`$CLAUDE_ENV_FILE` in front of every Bash command of the session.

Measured on 2026-12-27 (Windows, Claude Code 2.1.358, a real session): with
`TMPDIR`, `TEMP` and `TMP` set there, Bash `mktemp`, Node `os.tmpdir()` and
Python `tempfile.gettempdir()` all gave the new folder. The text is evaluated
for each command: with `if [ -d <folder> ]` around it, a command after the
folder was gone got the normal temp folder. The `session_id` in the hook's
input equals `CLAUDE_CODE_SESSION_ID` in the commands. `scratch.sh new` took
3.8 s.

## 2. Design

- `scratch.sh session`: a SessionStart hook. It makes a recorded scratch
  folder with `"auto": true` in its ledger record (an auto folder) and writes
  one line to `$CLAUDE_ENV_FILE`: if the folder is there and writable, renew
  its use mark and export the three variables. The use mark is an empty file
  outside the folder, `<root>/used/<id>`; its file date says when the session
  last ran a command.
- `scratch.sh sweep`, already a SessionStart hook in the background, first
  moves unused auto folders to the trash, then purges as before.
- `install.sh` registers the hook. The global `CLAUDE.md` says that temp files
  land in scratch by themselves; `new` and `run` stay for named folders.

For auto folders only, ST6 replaces two rules of `scratch-cleanup.md`: "nothing
active is ever trashed because of its age" (SC12) and the project and session
match of `done` (SC3). The owner's goal of 2026-12-27 asks for it ("the files
are cleaned up by themselves"). All other scratch folders keep both rules.

Known limits: a background program that runs on for 3 days after the last
Bash command of its session loses its temp folder to the trash (Windows
refuses the move while a file is open). The folder stays with the project the
session started in. A folder that `done` refuses for its content (a
repository with unsaved work, a linked worktree) stays until someone looks;
the sweep log names it, and `list` marks it as left over. As with `done`
(SC4), a repository without any remote does not count as unsaved work: made in
the temp folder and forgotten there, it is deleted after about 10 days. The
`mktemp` of macOS, called without a path, does not read `TMPDIR`: such files
still land in the system temp folder there (seen in CI on 2026-12-27).

A home folder with a path over about 55 characters gets no session temp folder
(ST1's length limit): its temp files go to the system temp folder. On Windows
the folder's path is 6 characters longer than that of the system temp folder.

A session that was open when the root became `~/.lodestar/t` gets a new, empty
folder there when it is resumed; the sweep takes the old one after 3 days.

The lock of that root is shared by all projects, and a purge holds it while it
checks each folder that is due (about 0.2 s each). With very many due folders a
session start may run into its 15 seconds; it then has the system temp folder.

Out of scope: commands the owner types in their own terminal, CI, Codex, and
the files in the system temp folder today.

## Acceptance criteria

- ST1. After `session` ran in a git repository, a Bash command that has the
  text of `$CLAUDE_ENV_FILE` in front gets `TMPDIR`, `TMP` and `TEMP` naming
  one existing folder under `active` of the scratch root `~/.lodestar/t`, which
  all projects share (also when the project is on another drive; `new` keeps
  the root and the drive of the project), usable by
  Bash, Node and Python, in the `/c/...` form on Windows (a `PATH` entry made
  from it must work). Paths with spaces or quotes work. Its full path has at
  most 80 characters: `mktemp -d` adds 15, and a Unix socket path may have
  about 104. It adds at most 25 characters to the home folder, whatever the
  project's name: Windows programs fail at 260 characters, and tests nest deep
  folders in it. For a path over 80 nothing is written, and the
  session log (`~/.lodestar/scratch-session.log`) says so.
- ST2. The folder has a ledger record with the hook input's session id, the
  project and `"auto": true`. The delete guard's `check` treats it as this
  session's own scratch.
- ST3. `session` for a session that already has an active auto folder for the
  same project (resume, compact) uses that folder again and renews its use
  mark. It takes only a real, writable direct child of `active`, the one made
  last when there are two; otherwise it makes a new one. Running it twice with one `$CLAUDE_ENV_FILE` still gives ST1 and ST4.
  Two sessions never share a folder, also when they start at the same time.
- ST4. When the folder is gone or not writable later in the session, or its use
  mark cannot be renewed, commands
  get the temp variables they would have had without the hook, and no error
  text. The line changes no other variable, no shell option and not `$?` of a
  later command, and starts no process. It works, and renews the use mark,
  under `set -e`, `set -u` and `set -C`, and in zsh as in Bash.
- ST5. `session` always exits 0, prints nothing to stdout, and changes nothing
  when `LODESTAR_SKIP_HOOKS=1`, `CLAUDE_ENV_FILE` is unset, the input has no
  session id (missing, empty, `unknown`, or with a control character), or the
  folder is not in a git repository. The same holds when `scratch.sh` cannot
  work at all (no `jq`, no `HOME`, a Bash that is too old). When no folder can be made or recorded,
  it writes nothing to `$CLAUDE_ENV_FILE`. It keeps what other hooks wrote
  there. Killed at any point, it leaves no lock that blocks later commands and
  no half-written line.
- ST6. The sweep moves an auto folder to the trash only when its record is
  good and active and its use mark is 3 full days old or more (a session left
  open over a weekend keeps its folder). Without a mark the time it was made
  counts. A time in the future or not readable means keep. The mark and the
  record are checked again under the root lock directly before the move, so a
  folder that `session` takes again at that moment stays. A sweep that was
  killed after the move is finished by the next one: the folder counts as
  trashed from then on. `restore` renews the
  mark, so the next sweep leaves the folder. The 7 days in the trash work as
  for any other folder.
- ST7. The sweep never moves a folder without `"auto": true`, whatever its
  name or age, and keeps an auto folder that `done` would refuse for its
  content, a live `run`, or not being a real direct child of `active`. It
  names each one it keeps for such a reason in the sweep log, and one does not
  stop the others or the purge.
- ST8. The sweep still delays a session by at most 2 seconds and never blocks
  it. It does not search a folder's content while it holds the root lock.
- ST9. Ledger records written before this change keep working in every
  command, and `new`, `run`, `done`, `restore`, `list` and `purge` treat an
  auto folder like any other. Duplicate and damaged records are found as
  before, and reading a ledger of 1,500 records takes at most 2 seconds
  (5.2 s with the old comparison).
- ST10. `install.sh` registers `session` once on SessionStart with a time
  limit of 15 seconds, drops an entry for it at an older
  path, and changes nothing on a second run. A normal start takes at most 5
  seconds on the owner's machine (`new` took 3.8 s), measured before merge.
  Its time does not grow with the number of listed roots: a start checks only
  its own root, not the others (SC8 holds for `new`).

## Criteria review

- Run 1 (full, 2026-12-27): not read: scratch-cleanup.md from SC15 on, most of the delete guard, the test files, Claude Code's docs; nothing tried on Linux or macOS.
- BLOCKER: ST6 contradicts SC12 and SC3 of scratch-cleanup.md. Fixed: section 2 says what it replaces, for auto folders only; SC12 gets a pointer.
- MAJOR: a resume and the sweep can race. Fixed: ST3, ST6 (mark renewed, checked again under the lock).
- MAJOR: file changes do not prove a session is idle. Fixed: a use mark renewed by each Bash command replaces the search for changed files; the background program limit is stated.
- MAJOR: a restored folder is trashed again at once. Fixed: ST6.
- MAJOR: folders with a repository `done` refuses stay forever, silently. Fixed in part: the sweep log names them (ST7); they stay, as losing work is worse than a leftover.
- MAJOR: a search under the root lock starves other commands. Fixed: ST8.
- MAJOR: path length. Fixed: ST1, 90 characters (80 since run 2).
- MAJOR: a folder that is there but not writable. Fixed: ST4.
- MAJOR: ledger growth and the quadratic comparison. Fixed: ST9.
- MINOR: the guard blocks variables also in own scratch. Kept: ST2 speaks of `check` only; the guard's literal path rule does not change here.
- MINOR: a second run appends again. Fixed: ST3.
- MINOR: "valid session id" undefined. Fixed: ST5.
- MINOR: 15 s without a reason, no `timeout` on macOS. Fixed: the limit is the hook's own in the settings, ST10; ST5 says what a kill leaves.
- MINOR: subagents not measured. Goes into the live check before merge; the limit for another project is stated.
- Run 2 (full, 2026-12-27): not read: scratch-cleanup.md outside lines 48 to 140, the delete guard, install.sh, the test files; nothing tried on Linux, macOS or zsh.
- MAJOR: 90 characters leaves no room for `mktemp -d` and a socket, and is silent. Fixed: ST1.
- MAJOR: a sweep killed between move and ledger leaves a folder in the trash forever. Fixed: ST6.
- MAJOR: a recorded folder that is missing, a link or not writable is used again. Fixed: ST3.
- MAJOR: the mark is not renewed under `set -C`. Fixed: ST4.
- MAJOR: zsh. Fixed: ST4, tested where zsh is installed.
- MAJOR: an old Bash, no `jq`, no `HOME`. Fixed: ST5.
- MINOR: the sweep log is overwritten. Kept: `list` marks such a folder as left over after 7 days.
- MINOR: a live run is not checked again under the lock. It is: the move uses the checks of `done`, which run under the lock (ST7).
- MINOR: nothing removes a use mark. Goes into the build: the move to the trash removes it.
- MINOR: a repository without a remote is not kept. Fixed: stated as a limit.
- MINOR: the time of a start. Fixed: ST10.
- Run 3 (narrowed, 2026-12-27): the criteria changed after run 2; not read: scratch-cleanup.md; no tests run.
- MINOR: ST4 did not name a use mark that cannot be renewed. Fixed.

## Decision log

| Date | Decision |
|---|---|
| 2026-12-27 | One hook for all projects instead of a test-config change in each: the owner prefers general causes, and it covers every tool that reads the temp variables. |
| 2026-12-27 | The session temp folder is on the home drive, not the project's (ST1). Goal check: on a slow project drive one database commit took about 90 ms instead of 3, and 5 test files 41 s instead of 9. |
| 2026-12-27 | One short root for the session folders of all projects, `~/.lodestar/t`, and an id of 5 characters (ST1). Goal check: with 59 characters instead of the 30 of the system temp folder, 42 tests of one project broke at the Windows limit of 260; with 30 they passed. `active` keeps its name: the delete guard and the report know it. |

## Progress log

| Date | Step |
|---|---|
| 2026-12-27 | Three critic runs, tests, build. |
| 2026-12-27 | PR #290: review found 5 points (a lock left behind, `done` reading a variable of the caller, BSD sed, restore after a kill, a small race); all fixed, tests first. |
| 2026-12-27 | Goal check, a new session with a plain test run in three projects: each got its own temp folder and nothing traced to the tests landed in the system temp folder. It also showed the slow drive; fixed. |
| 2026-12-27 | A start took 8 to 11 s with 11 listed roots: it checked each one. It now checks only its own (ST10). |
| 2026-12-27 | Goal check, second round: one project passed; another showed the path limit (decision log). Fixed, tests first. |
| 2026-12-27 | Goal reached (PR #292). Closed on 2027-01-02, in release 2.9.25. |
