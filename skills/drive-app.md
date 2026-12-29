# Drive the App

Version: 1.0
Scope: Global Lodestar-harness
Status: on trial in one project (`plans/active/skill-harvest.md`, phase 5d).
Other projects do not add the file yet, unless the owner asks.

---

## Purpose

A project keeps one short file, `.ai/drive-app.md`, that tells an agent who
has never seen the app how to start it, use it as a user does, and bring back
proof. Without it, each session finds this out again, or stops at "the tests
pass". The Router selects it with the Product / QA / Release capability
(`skills/capabilities.md`).

The idea comes from pstack's `create-verification-skill`
(github.com/cursor/plugins, folder `pstack`); the text here is our own.

---

## Write the file

1. **Collect before you invent.** Look for what earlier sessions learned:
   runbooks, the handoff, finished plans, scratch notes and helper scripts.
   Ask the owner only what cannot be found.
2. **Run the commands you write down**, but only those the Limits below
   allow. Any other command, and any step that did not run, is marked
   `not run`, with the reason. Never write one from memory as if it worked.
3. **Start with 3 to 5 features**, the ones users touch most. Add another
   only when a task changes it.
4. **Keep it under 150 lines.** Link to a runbook instead of copying it. A
   helper script the file needs is committed with the project's scripts, not
   left in a scratch folder.
5. **No secrets.** Name the variable or the test account's label, never a
   password, key, token or a real user's data.

Template:

```markdown
# Drive the app

Last run: <date>, <commit>, <device or browser>

## Start
<command>. Ready when: <what is seen on the screen, not only "process is up">.
Test account and data: <label, how to create or reset it>.

## Check first
<read-only checks: the build and the worktree its code comes from; the backend
it talks to; the device by its serial or name. One does not match: stop>

## Drive
<how to tap, type, scroll, go back; how to find an element by its label>

## Proof
<how to take a screenshot, read logs or a database row; where files go>

## Stop
<how to stop only what this run started>

## Features
### <name, in the user's words>
- Get there: <steps from the first screen>
- Do: <the action>
- Expect: <what the user sees, and what is stored or sent>
- Also try: <empty, offline, very long text, wrong input: those that apply>

## Traps
- <what wasted time before, and the way around it>
```

---

## Use the file

1. Use it when a change alters what a user sees or does. Skip it for docs
   and refactors with no visible change.
2. Drive only the features the change touches, plus one neighbor that shares
   its code.
3. Use the real path: tap and type as a user. Calling an internal function or
   writing the state directly proves nothing about the screen.
4. Capture the action and its result, and check the side effect (row written,
   message sent), not only the last screen. Database queries are read only.
5. Report each feature as `pass`, `fail` or `not run`, with its proof. Not
   being able to reach the screen is `not run`, never `pass`.
6. Screenshots and logs go to the session's scratch folder, not into git. Put
   no token, key or real user's data in a report or PR: cut or mask it.
7. A step in the file is wrong: fix the file in the same PR.

---

## Limits

- Use a development or staging build with test data. Production, real
  accounts, payments and messages to other people need the owner's word each
  time.
- Stop only what you started. Do not take over a device or an app instance
  that another session or the owner is using. With more than one device
  connected, name the device in every command.
- Do not uninstall the app, wipe its data or restart the shared device server
  (`adb kill-server`) unless the owner asked, or you created that device or
  test account for this run.
- It adds to the tests and replaces none: a bug found this way still gets a
  failing test first when a test can catch it (`rules/testing.md`, section 6).
