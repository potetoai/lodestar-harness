# Plan: production keys out of the agent's reach

Lodestar route: COMPLEX risk=high

High risk: credentials and production access. Tests-first, security review.
Status: spike done; the fixes of critic run 3 are in the criteria (owner, 2026-12-29), so are those of run 4; criteria approved, build in progress.
The guard on `.env` files is its own plan: `env-guard.md`.

## 1. Why this plan

As long as a key lies in a file the agent's account can read, no guard is
complete. So production keys belong to another account of the operating system,
the keeper. The agent asks for a job from a fixed list and gets the result,
never the key.

The threat is an agent that is careless, too helpful, or follows text it read
somewhere. Malware on the machine is out of scope.

## 2. Design (Windows first)

- A local standard account holds the keys. The agent puts a request in an inbox;
  the keeper runs its own copy of the job and writes a result.
- Jobs that only read run at once. Jobs that write to production wait for the
  owner, function deploys too: deployed code can read its project's secrets and data.
- The owner approves through a Telegram bot whose token only the keeper holds.
  Telegram is polled only while a request waits.
- An administrator can open everything. So the account that agents run in must be
  a standard user, and elevation asks for the password of another account.

## Acceptance criteria

Revised after the spike (step 1); its results are in section 5.

- KK1. Boundary. The agent's account cannot read, change, own or re-permit the keeper's keys,
  log, Windows profile, temp folder or stored login, and cannot change, rename or own its
  folder, the parents or its programs. The folder stands where only administrators can make
  one. The agent reads only the results folder and writes only the inbox, which it cannot
  delete, rename or turn into a link. The keeper's account can read its keys and programs
  but not change them.
- KK2. Machine check, in three places; what a place cannot see it reports as "not checked",
  never as passed. (a) The elevated install and update check everything: the agent's account
  in Administrators, elevation that does not ask for another account's password, a task or
  service with higher rights that runs a file the agent can write. They refuse on a failure
  and on "not checked", and name each item with its fix.
  (b) The keeper checks administrators and elevation settings at each start and before it
  loads a key, and the services too in its run at boot. On failure, or when it cannot read
  them, it loads no production key, gives the agent that status and tells the owner. For that
  warning and for the report of a cut-off write (KK11) it may load the bot token alone; both are
  fixed texts, the report with project, job and short hash from the keeper's own record.
  A failure at boot holds for every later start until a check of the services passes. A start
  that finds no finished check since the last boot makes it itself. A warning that could not be
  sent is sent at the next start.
  (c) A check in the agent's session, at its start and before each request, looks for a saved
  login for the keeper or an administrator, and an elevated session. On a failure or "not
  checked" no request is sent and the owner is told in the session. The login that Task Scheduler stores is exempt.
- KK3. Requests. An unknown job or argument is refused before a key is loaded. Each
  argument has a fixed list or a strict format, never passes through a shell, and
  may not begin with `-`. Oversized and malformed requests are refused.
- KK4. Inputs. The keeper copies files into its own folder, then hashes, asks, and runs only
  that copy. Links and paths outside the allowed project folder are refused.
- KK5. Programs. A job uses only the keeper's own programs, packages, settings, PATH and
  working folder. Nothing it loads can be changed by the agent's account. Each program and
  package has its version and checksum in the merged commit and is checked after the copy into
  the keeper's folder; none is taken from PATH, a user's folder or an existing `node_modules`.
  No job uses Docker: access to its engine equals administrator rights.
- KK6. SQL never reaches a client that has its own commands (`\!`, `\copy`, `\getenv`).
  A function bundle uses only files under the approved hash; an import that is not
  pinned is refused.
- KK7. Read jobs. Their queries are fixed in the keeper. They use a login that cannot write
  and cannot read secret tables; a job that needs a stronger key lists its exact calls.
  Each lists the fields it returns and a row limit; personal data only by the owner's choice.
- KK8. Approval. Only a press by the owner's Telegram user id in the private chat counts. The
  button is bound to one request and its hash, and works once. The owner's Telegram is not
  logged in on this machine; the check looks for the desktop app and says that it cannot
  see a browser login.
- KK9. The message is built by the keeper from its own copy: project, job, target, short hash,
  and for SQL the kinds of statements and the tables, with deletes, drops and permission
  changes marked. Names from the agent are escaped and shortened.
- KK10. A request ends 30 minutes after its message was sent, by the keeper's clock when the
  press arrives. A late press is refused and the owner is told.
- KK11. Failures. The agent's account cannot end, change or directly start a running job: it
  may only start a starter, which starts the worker. A write is recorded on disk before its
  first call to production and never starts again by itself. One that was cut off is reported
  to the owner and the agent as "unknown, check production" by a run that starts by itself
  after a crash and at boot. A job's time limit counts from its own start, and no other limit
  ends it sooner. A write that reaches its own limit is reported as unknown at once. The child
  processes of a write that was cut off or reached its limit are ended before it is reported,
  and before any other write, update or uninstall. One write per project at a time; read jobs
  run while a write waits or runs. After an unknown write the waiting writes of that project end
  with a final status, also approved ones; a new one needs a new request and press, and its
  message says that the last write is unknown. There is a cap on waiting requests, no accepted request is lost, and each gets a final
  status. No network means no.
- KK12. Secrets (database password, connection URL, provider token, keys fetched during a job,
  bot token) appear in no result, log, message or left temp file: plain, URL-encoded,
  base64, or JSON-escaped, also when the job fails. Jobs return named fields, not raw output.
- KK13. Install. Installing or updating takes only a reviewed, merged commit, shows its hash, and
  no elevated step runs or copies a file that the agent could change after it was checked. It
  refuses when a folder, account or task of that name exists that it did not make. The keeper
  account's password is random, never shown and never on a command line. Update and uninstall
  refuse while a write runs, end waiting requests with a final status, and take no new ones
  until done; a cut-off write that was reported no longer blocks them, and
  showing it to the owner in the elevated update or uninstall counts as reported. An update keeps the keys
  and the records; one that fails leaves the old version working or the keeper off, and says
  which. Uninstall removes the account, its profile, its right, the tasks and the
  folder, and asks before it deletes keys.
- KK14. Entering keys. The owner types them into the hidden prompt of an installed program in
  the keeper's folder, started with administrator rights, that writes straight into the key
  store: new keys from the provider, never the old ones, never through another file, an
  argument or chat.
- KK15. After the switch a check from the agent's account finds no working production key in the
  known places (`.env` copies, worktrees, CLI logins, shell history), and names the places it
  looked. Local development and staging still work.
- KK16. Cost. No process of the keeper runs while no request is open and no cut-off write is
  unreported, apart from one short run at boot. On an idle machine a read job starts, and the message of a write is sent, within
  10 seconds of the request with the check of KK2 (b) included (measured 0.3 to 5; the first
  after install or boot: 30, measured 10). The keeper itself stays under 100 MB (measured 36).
- KK17. Proof. With a made-up key, on a Windows CI runner, in each PR that changes the keeper:
  (a) A probe run as a standard user covers KK1, KK4, KK5, KK11, KK14 and KK16. Each attempt
  names the refusal it expects (access denied, folder not empty, the keeper's own refusal). It
  is red when the attempt succeeds, did not run, or ends in anything else. Each kind of attack
  succeeds on an unprotected copy.
  (b) Each failure of KK2 that can be made there is made, with the expected result of each
  place written down, and no production key is loaded. A read request after a failed check at boot gets
  none either.
  (c) A fake Telegram server covers KK8 (wrong user, second press, changed hash), KK9 and KK10.
  (d) Tests cover KK3, KK6, KK7, KK12 and KK13, with a failing job whose output holds the
  made-up key in each encoding, an update and an uninstall during a write, and an update that is
  broken halfway: keys and records are kept, and the old version works or the keeper is off, as
  it reported.
  (e) An elevated step kills the worker before, during and after a made-up write: the write runs
  at most once, the report comes by itself, a second write waits, a read job runs. A second write
  that was already approved ends without running. A write past its time limit is reported at
  once. No child process is left after a kill or a time limit. The run at boot is started by its trigger.
  (f) An elevated step enters a made-up key and finds it only in the key store.
  The times of the run at boot, of a read job and of a message are measured and shown.
  On the owner's machine the probe, a real press and one restart run after the install and
  before the first real key; after each update a check that only reads rights runs. Its output,
  without names of accounts or projects, goes into the plan.
- KK18. Function files outside one folder. A `function-deploy` job may name more folders that the
  functions import from. A named folder may not contain, or lie in, the folder of any function;
  a shared folder beside the functions may be named. A request holds files of the function's own
  folder and of those folders. A file that no import leads to from the entry is refused; exempt is one
  `deno.json` or `import_map.json` directly beside the entry, and one in any other folder is
  refused. Imports are followed through that map too, and each local target must be a file of the
  request. The job lists the function names it may deploy; a format is refused when the jobs are
  entered. The question names the function, the number of files, each folder they come from and
  whether the function checks the caller's sign-in, marked when it does not. A job without
  more folders takes files of the function's own folder only.
- KK19. Migrations. A job type of its own takes one file named `<version>_<name>.sql` and asks each
  time, with the message of KK9. It runs the file and writes its version, name and text into the
  provider's migration history (`supabase_migrations.schema_migrations`) in one transaction: both
  happen or none.
  (a) A version has exactly 14 digits; a history with any other form is refused. Without the table
  or one of its columns version, name, statements the job refuses and creates nothing.
  (b) The request names the version directly before the file in the project's migration folder; the
  agent's client reads it there. The keeper locks the table against every other writer, waits
  shortly for that, else refuses. Under the lock it refuses when the version is there already or
  the newest one there is not the named one. Only for an empty history may the request say "none".
  The question shows both versions.
  (c) Refused before the question: BEGIN, START, COMMIT, END, ROLLBACK, ABORT, SAVEPOINT, RELEASE
  and PREPARE TRANSACTION as statements, a file that names the schema `supabase_migrations`, and a
  file too large for one question; only a migration that no database has applied may be split.
  DO and CALL are allowed: a commit inside them fails and nothing stays. A statement that cannot
  run in a transaction fails with nothing left.
  (d) The result gives the version and the number of statements. After an unknown result a read job
  shows whether the version is in the history: there means all of it was applied; not there, once
  no session of that job is left on the server, means none.
- KK20. Provider settings. A read job type calls only fixed GET addresses that stand in the
  keeper's code, for the one project of the job: the function list, the sign-in settings, the
  third-party sign-in list, the API settings. The fields it returns stand in the code; the job's
  settings cannot add or name any, and a job that tries is refused when it is entered. A field taken by a name
  pattern is returned only when its value is true or false, any other only when its full name
  stands in the code. A secret comes back as "set" (a non-empty text), "not set" (empty or null) or
  "missing" (no such field). Nothing else of an answer leaves the job, also on an error.
- KK21. One token, one project. Each provider token reaches one project only. The keeper may hold
  one for staging and one for production, as two projects of the keeper; the agent keeps only a
  staging one. The old account-wide token is revoked before the keeper's first function deploy to
  production. Then, and again after the switch of KK15, a check from the agent's account shows that
  its token is refused for production and works for staging.
- KK22. Proof of KK18 to KK20. Tests use a fake provider and a real Postgres of the provider's
  major version, whose history table has the exact definition the provider's CLI makes. Each
  refusal is seen with nothing written. Tested too: a protected function name sent to the job without the sign-in
  check; a migration that fails half way; a DO block that works and one that tries to commit; a
  skipped version; two migrations at once, of which one is applied. Every field of each fake
  answer that is not on the list, also unknown and nested ones and the body of an error, holds
  its own made-up secret, and none appears in the result, log or message. An answer that is refused, cut
  short or of another form gives a failed job, never an empty or partial result.
  The first real function deploy and the first real migration go to staging through the keeper
  before one goes to production. The same fixed calls before and after that deploy, one with and
  one without a sign-in, give the same status codes, and the sign-in setting is equal. After that
  migration the CLI's own list shows it as applied and the project's own compare passes.

The jobs of a project, each marked "reads" or "asks", stand in that project's own
plan, with its own approval.

## 3. Steps

1. Spike with a made-up key: the account, the folder rights, a job started on request,
   Docker from another account, the cost. Done: section 5.
2. Critic on the final criteria, the owner's approval.
3. Tests, build, security review, PR. First try the start after a crash in CI. Before the build
   ends, the owner runs a list, elevated and reading only, of what would fail KK2 (a) on the
   machine; it judges the rights as if the daily account were a standard user.
4. Owner, at the machine: standard account for daily work, install, probe, new keys into the keeper.
5. Extension for the first consuming project (KK18 to KK22): a trial on staging (done, section 5),
   critic, the owner's approval, tests, build, security review, PR, one update of the keeper by the owner.
   The build and its tests also cover (critic run 6): before the question, a file version that is
   not later than the named one is refused; the read job of KK19 (d) also shows whether a session holds a
   write lock on the history table, and "not there" counts as none only without such a lock.
6. The project moves its jobs in its own plan: read jobs, then writes to staging, then the agent's
   scripts use the staging token and the old account-wide token is revoked, then writes to production,
   then the other old keys are revoked.

## 4. Open points

- The daily account becomes a standard user: which of the owner's tools break is seen only on
  the machine. Step 4 therefore starts with a second administrator account that has a
  password, tested, before the daily account loses its rights; going back is one command.
- Function deploys go through the provider's API without Docker (`--use-api` of the Supabase
  CLI). Not tried with a real project: that needs a key, so the project's first job shows it.

## 5. Spike results (2026-12-28)

Branch `spike/key-keeper` (never merged), on a GitHub Windows runner with a new keeper account
and a standard user as the agent; the owner's machine was not needed.

- 25 attempts of the standard user all failed: reading or owning the key, changing programs,
  rights, tasks or answers, ending a job, killing the process. The keeper could not write its
  own keys or programs, had no administrator rights and no access to Docker; the network worked.
- An empty folder the agent may add files to can be turned into a junction (done). One file in
  it that the agent cannot delete prevents that. KK1.
- A user who may start a task may also end it (done). A starter task that starts a worker task
  prevents that; the worker then finished its job. KK11.
- From the keeper's account the administrators, the elevation settings and all 687 services are
  visible, but only 195 of 295 tasks: a full check needs elevation. The first two take 80 ms,
  tasks and services 1.4 s. KK2.
- Registering a task with a password does not give the right "log on as a batch job": the
  install must set it, or nothing starts.
- A request during a run was queued and answered. Time from request to answer: mostly 0.3 s, in
  one run up to 5 s, the first one 10 s (Windows makes the profile). Memory 36 MB; no process while idle.

Crash experiment (step 3, 2026-12-29, same branch, `spike/crash.ps1`), a worker killed by an administrator:

- The task setting "restart on failure" (1 minute, 3 times) did not start it again in 100 s.
- A trigger on event 201 with a result other than 0 started it after 1.1 s. It needs the
  Operational log of the Task Scheduler, which the install must turn on.
- A second task that holds a pipe to the worker started it after 0.1 s, at the cost of a process
  while a write runs. Choice: the event trigger; it needs no process.
- The child and the grandchild, started by Node, were gone at once (last sign of life within
  0.25 s of the kill). KK17 (e) checks it for the real job programs.
- Ending the Task Scheduler service, which came back by itself, did not fire a boot trigger, and
  a runner cannot restart. So the last sentence of KK17 (e) cannot pass in CI as written. Proposal
  to the owner: CI checks that the task has the boot trigger and starts it by hand; the restart
  on the owner's machine, already in KK17, proves the trigger.

Trial for KK18 and KK21 (2027-01-02), on the staging project of the first consuming project: a
provider token limited to staging gets 200 there and 403 for production (function list, sign-in
settings, API settings). A throwaway function with files of three folders outside the functions
folder and one package through its `deno.json` was deployed with the keeper's own code and that token,
answered right on the first call, and was removed (404 afterwards). So the limit "cannot read files outside
`backend/`" belongs to the CLI, not to the provider's API.
On 2027-01-01 the newest of that project's 29 migrations was on staging and production, so none of its
three large ones has to go through the keeper or be split.

## 6. Design of the build (2026-12-29)

Code in `enforcement/keeper/` (a safety path: every change needs the owner's merge approval).

- Programs: `node.exe` from nodejs.org and the package `postgres` (no dependencies), both with a
  pinned checksum. No Supabase CLI: a function deploy is one call of the provider's API
  (`functions/deploy`), so no job starts a program of others.
- Tasks: the starter (the agent may start it) starts the worker. The worker has the boot trigger
  and the event trigger, and a queue, so no start is lost. It is one process: intake, approvals,
  time limits. Each job runs in a child process of its own that alone loads the production key and
  removes secrets from the result; the worker loads only the bot token.
- Folders: `app` programs, `config.json` settings, `keys`, `inbox`, `outbox` results, `work` (records,
  copies of the files, state, log, temp).
- A request is one JSON file with project, job, arguments and the text of its files. So the keeper
  never opens a path of the agent; the names must lie in the job's folder. The agent's client
  refuses links and paths outside the project before it sends.
- Records: `accepted`, `asked`, `approved`, `running`, then a final state: `done`, `failed`, `refused`,
  `rejected`, `expired`, `cancelled`, `unknown`. Written to disk before the step they name. At a start
  a write in `running` becomes `unknown`; a read in `running` starts again once.
- The hash covers the job's definition, the arguments and the files. It is computed again from the
  keeper's copy when the press arrives and before the job starts.
- Whether a job asks is fixed by its type in the code, not by the settings. Types: `sql-read` (a fixed
  query, a read-only transaction, refused when the login can write or read a secret table),
  `sql-write` (one file), `function-deploy`.
- An error text never leaves the job: only a code from a list, for SQL also its state and position.
- Time limit or crash of a write: all other processes of the keeper's account are ended (not only
  known children), then it is reported. Read jobs that were hit start again once.
- A worker that crashes 5 times in 10 minutes ends all open requests and stays off until the next
  request, so the event trigger cannot loop.
- Tests: `test/*.test.mjs` run the real worker with a fake Telegram server and made-up job types, on
  Linux and Windows; `test/windows/` holds the probe, crash, install and update steps for KK17.

Added by the build and the first security review (2026-12-30):

- The install: `app/setup.ps1` (check, install, update, uninstall), downloaded from main by the owner's
  elevated window. Only a commit that is the merge of a pull request into main counts; its number and
  title are shown before the yes.
- `machine.json` holds what the install saw: commit, accounts, administrators, services. The check at
  each start compares with it. `about.json`, in the keeper's root and readable by the agent, names the
  commit and the accounts the session check looks for.
- The session check (KK2 (c)) is `client/ask.mjs`, called by a hook at the session start and by itself before each request.
- The install makes the project `test` with a made-up key and two jobs that touch nothing, `test-read`
  and `test-write`: the probe and a first real press work before a real key is in.
- Who may change a service (its key and its rights) is checked at each install and update. At boot the
  keeper checks the programs of the services, not these rights: it cannot read all of them.
- The SQL reader names each table a statement changes or reads (rather one name too many), and marks each
  copy of a table. Tried on a consuming project: all 21 migrations are read, 7 functions pass; three
  large migrations (over 45 marked lines) do not fit into one question and must be split.
- Every install and update ends with a run of the keeper that also checks the services.
- `client/leftover.mjs` searches for production keys that are left (KK15). It ends with 1 when it
  found something or has something it cannot judge.
- The machine check accepts one key that Windows itself leaves open: users may add keys below
  `embeddedmode\Parameters`; the program of that service is a value and stays closed.

Measured on the CI runner (2026-12-30): read jobs 0.3 to 0.5 s; the message of a write 0.3 s after the
request; a killed write reported 2 s after the kill; first read after a boot, with the check of the
services, 2 s. Probe (KK17 (a)): 52 attempts, 0 wrong.

Design of the extension (2027-01-02, KK18 to KK22; built, see the progress log):

- `app/settings.mjs` (new): `checkJobs` moves out of `admin.mjs`, which runs on import, so that
  `parts.test.mjs` can test each refusal at entry. A type with fields of its own (`type.fields`)
  refuses `fields` in the settings, and `runner.mjs` takes `type.fields` before `def.fields`.
- function-deploy: `files.more` is a list of folders. Below the functions folder one may be named only when its
  first part begins with `_` (a function's name never does); none may equal or contain the functions
  folder. `args.name` must be a list of values. `request.mjs` accepts the folder and `more`; `check` of the type
  narrows it to `<folder>/<name>/` and `more`.
- `bundle.mjs`: one map file directly beside the entry, none elsewhere, never both kinds; map keys that begin with `.` or `/`
  or hold `:` are refused; a prefix key is resolved and its target checked like any import; then
  every other file must be reached from the entry. Try it on the real functions of the first project.
- `describe(files, args, def)` may give lines that are always shown (not cut by the limit of 25) with words in both
  languages: function, number of files, folders, sign-in check (marked when off); for a migration
  both versions. File names of a deploy are no longer listed.
- Type `migration`: argument `after` with a new format `version` (14 digits or `none`), file name
  `<14 digits>_<name>.sql`. Refused at intake: a version not later than `after`, the transaction
  statements (PREPARE only as PREPARE TRANSACTION), any text with `supabase_migrations`. Run: `sql.begin` of the
  package (a broken connection cannot continue outside the transaction), read committed, time limits as in
  `sql-write`; look for table and columns; `lock table ... in share row exclusive mode` with
  `lock_timeout` 5 s, then back to default; compare versions; the file; the history row with
  `pg_catalog.text[]`; commit. Unsure only when the commit was sent and no ERROR came back.
- Type `migration-state`: `sql-read` with a fixed query: version in the history, and whether a session holds a write
  lock on that table (`pg_locks`).
- Type `provider-read`: argument `what` with the values functions, auth, third-party-auth, api. Functions: slug, version,
  status, verify_jwt. Auth: site_url, uri_allow_list, the two Google client id fields, the switches of the
  project's check, the two refresh token settings, `external_*_enabled` and `hook_*_enabled`; the Google secret as set,
  not set or missing. Third party: id. API: max_rows, db_schema. A field that is missing or of another type
  gives `bad-answer`. Check the field names on staging first, printing names and types only.
- `client/ask.mjs`: `after=folder` reads the version before the file from its folder; `+<file>` sends a function's entry with
  all files its imports lead to.
- CI: the SQL tests run against `postgres:17` in Docker on Linux. The test table: version text primary key, statements text[],
  name text; compare it with the definition in the provider's CLI.
- Tests to change because of KK18: `fn/_shared` needs `more` (jobs.test.mjs), `format: 'name'` needs
  `values` (windows.test.mjs).

## Criteria review

- Run 1 (full, 2026-12-28, as KS8 to KS14 of the common draft): not read: consuming projects, the machine's accounts, provider docs; Windows and Telegram behaviour from knowledge, to confirm in the spike.
- BLOCKER: who may press yes; Telegram open on the same machine. Fixed: KK8.
- BLOCKER: SQL clients and bundlers run commands from "data". Fixed: KK6.
- BLOCKER: programs, packages and settings a job loads. Fixed: KK5.
- BLOCKER: the file can change between hash and use; links. Fixed: KK4.
- BLOCKER: nothing made a read job read-only. Fixed: KK7.
- BLOCKER: an owner account in Administrators is no boundary. Fixed: KK2.
- BLOCKER: the folder's owner can give itself access again. Fixed: KK1.
- BLOCKER: installing from a folder agents can write. Fixed: KK13.
- MAJOR: approval not bound to content, unclear end, no failure behaviour. Fixed: KK8 to KK11.
- MAJOR: "hold no key" not testable; other ways to production; drift; arguments; personal data; entering keys; no proof on Windows. Fixed: KK12, KK15, KK2, KK3, KK7, KK14, KK17.
- MINOR: idle cost, log place, job list. Fixed: KK16, KK1, the line under the criteria.
- Run 2 (narrowed, 2026-12-28): not read: `spike/rights.ps1`, the CI log, `env-guard.md`, consuming projects, provider and Microsoft docs.
- BLOCKER: a prompt that runs as the keeper cannot exist with a random password and read-only keys. Fixed: KK14, KK1.
- BLOCKER: the keeper cannot see saved logins of others or all tasks; its own stored login always exists. Fixed after a measurement: KK2.
- MAJOR: failing cases of the machine check never shown; proof of KK8 unclear. Fixed: KK17.
- MAJOR: the probe did not say when it fails and took any error for a denial. Fixed: KK17.
- MAJOR: the probe on the owner's machine could run after real keys are in, and only once. Fixed: KK17, step 4.
- MAJOR: an elevated copy of a program from PATH. Fixed: KK5, KK13.
- MAJOR: the task limit could cut off an approved write. Fixed: KK11.
- MAJOR: a cut-off write was reported only at the next request. Fixed: KK11, KK16.
- MAJOR: read jobs waited behind a write that waits for approval. Fixed: KK11.
- MAJOR: update and uninstall during a write. Fixed: KK13.
- MAJOR: the start time was measured without the machine check. Fixed after a measurement: KK16.
- MINOR: results folder, profile and temp folder not named. Fixed: KK1, KK13.
- Run 3 (narrowed, 2026-12-28): not read: the CI log, `env-guard.md`, consuming projects, the owner's machine, provider docs.
- BLOCKER: on a failed check the keeper loads no key, yet must tell the owner, which needs the bot token (KK2, KK11, KK12). Fix: no production key; the bot token alone, only for a fixed warning or the cut-off report; the agent gets the status too. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed, KK2.
- BLOCKER: some right refusals are not "access denied" (folder not empty, the keeper's own refusal) and would turn the probe red (KK17). Fix: each attempt names its expected refusal; anything else is red. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed, KK17.
- MAJOR: KK3, KK6, KK7, KK12, KK13 lost their proof (KK17). Fix: CI tests cover them too, with a failing job whose output holds the made-up key in each encoding, and update and uninstall during a write. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed, KK17.
- MAJOR: a standard user cannot prove what KK11 says of writes. Fix: an elevated CI step kills the worker before, during and after a made-up write: it runs at most once, the report comes by itself, a second write waits, a read job runs; the boot start by its trigger in CI and one restart on the owner's machine. Try the start after a crash first in step 3. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed, KK17, step 3.
- MAJOR: KK2 (c) says neither when it runs nor what follows. Fix: at each session start and before each request; on a failure no request is sent and the owner is told in the session; KK17 names the expected result per place. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed, KK2, KK17.
- MINOR: a write that hits its own time limit, and its child processes. Fix: reported as unknown at once, children ended before the next write (KK11). Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed, KK11, KK17.
- MINOR: an old record could block an update; what an update keeps. Fix: a cut-off write is reported and then no longer blocks; keys and records stay; a failed update leaves the old version or the keeper off, and says which (KK13). Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed, KK13.
- MINOR: programs of others on the machine may fail KK2 (a) with no way on. Fix: name each item and its fix; "not checked" refuses in (a); list them read-only on the owner's machine before the build ends. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed, KK2, step 3.
- MINOR: services are not checked again after the install. Fix: also in the boot run (KK2). Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed, KK2.
- MINOR: the boot run itself is a process (KK16). Fix: allow one short run at boot; measure boot and message times. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed, KK16, KK17.
- MINOR: entering a key needs an elevated proof (KK14, KK17). Fix: a CI step enters a made-up key and finds it only in the store. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed, KK17.
- Run 4 (narrowed, 2026-12-29): not read: the spike branch, the CI log, `env-guard.md`, consuming projects, the owner's machine, provider and Microsoft docs.
- BLOCKER: child processes are ended only after a time limit (KK11). When the worker crashes or is killed, its child can go on writing to production; the write is reported as cut off, and then a second write, an update or an uninstall starts beside it. Fix: KK11 "The child processes of a write that was cut off or reached its limit are ended before it is reported, and before any other write, update or uninstall"; KK17 (e) checks after a kill and after a time limit that no child is left. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed.
- BLOCKER: a second write that the owner approved while the first ran starts by itself after the first ended as "unknown" (KK11). A migration then runs on a half-done one, or beside a statement the database server is still running, and can corrupt production data. Fix: KK11 "After an unknown write, waiting writes of that project end with a final status, also approved ones; a new one needs a new request and press, and its message says that the last write is unknown"; KK17 (e) tests it with a second write already approved. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed.
- MAJOR: a service that fails the check at boot stops nothing (KK2 (b)): the boot run warns, but the next request checks only administrators and elevation and loads the production key. The same when the boot run did not finish; a warning at boot without network is lost. Fix: KK2 (b) "A failure at boot holds for every later start until a check of the services passes; a start that finds no finished check since the last boot makes it itself; a warning that could not be sent is sent at the next start"; KK17 (b) sends a read request after a failed boot check and expects no production key. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed.
- MINOR: the fixed text of the cut-off report does not say which write it means; with two projects the owner does not know where to look (KK2, KK11). Fix: fixed text plus project, job and short hash from the keeper's own record. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed.
- MINOR: KK2 (c) does not say whether "not checked" stops a request. Fix: it does, as in (a) and (b). Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed.
- MINOR: a cut-off write that cannot be reported (no network, dead bot token) blocks update and uninstall without end (KK13). Fix: showing it to the owner in the elevated update or uninstall counts as reported. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed.
- MINOR: the list in step 3 is incomplete without elevation (195 of 295 tasks seen), and while the daily account is an administrator every file counts as writable. Fix: the owner runs it elevated, and it judges the rights as if the account were a standard user. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed.
- MINOR: KK17 (d) does not name an update that fails halfway. Fix: break one halfway, then check that keys and records are kept and that the old version works or the keeper is off, as reported. Left to the owner (run limit); the owner asked for the fix on 2026-12-29: fixed.
- Run 5 (full, 2027-01-02): not read: the consuming project's own files, `setup.ps1`, `check.ps1`, `machine.mjs`, `client/`, most test bodies, the CI log, the owner's machine, provider docs.
- BLOCKER: KK21 against KK22 and step 6: a production-only token cannot make the first deploy, which goes to staging; and the old token is revoked too late. Fix, KK21: each provider token reaches one project only. The keeper may hold one for staging and one for production, as two projects of the keeper; the agent keeps only a staging one. The agent gets its limited token and the old account-wide token is revoked before the keeper's first function deploy to production. Then, and again after the switch of KK15, a check from the agent's account shows that its token is refused for production and works for staging. Step 6 in the same order. Left to the owner (run limit); the owner agreed to the fix on 2027-01-02: fixed.
- BLOCKER: KK18 refuses the function's own `deno.json`, to which no import leads. Fix: exempt is one `deno.json` or `import_map.json` directly beside the entry; one in any other folder is refused. Imports are followed through that map too, and each local target must be a file of the request. Left to the owner (run limit); the owner agreed to the fix on 2027-01-02: fixed.
- MAJOR: KK19 "own transaction commands": the existing test also counts DO and CALL, common in migrations. Fix: refused before the question are BEGIN, START, COMMIT, END, ROLLBACK, ABORT, SAVEPOINT, RELEASE and PREPARE TRANSACTION as statements. DO and CALL are allowed: a commit inside them fails and nothing stays. A statement that cannot run in a transaction fails with nothing left. KK22 tests a DO block that works and one that tries to commit. Left to the owner (run limit); the owner agreed to the fix on 2027-01-02: fixed.
- MAJOR: KK19 does not notice a skipped migration. Fix: the request names the version directly before the file in the project's migration folder; the agent's client reads it there. Under the lock the keeper refuses when the newest version in the history is another one. The question shows both versions. Only for an empty history may the request say "none". KK22 tests a skipped version. Left to the owner (run limit); the owner agreed to the fix on 2027-01-02: fixed.
- MAJOR: KK19 is silent on a missing or different history table, the lock and how versions compare. Fix: a version has exactly 14 digits; a history with any other form is refused. The lock is on the table itself, blocks every other writer, waits shortly, then the job refuses. Without the table or a column version, name or statements the job refuses and creates nothing. A file that names the schema `supabase_migrations` is refused. KK22 tests each, and two migrations at once, of which one is applied. Left to the owner (run limit); the owner agreed to the fix on 2027-01-02: fixed.
- MAJOR: KK19, migrations too large for one question: splitting one that staging already has breaks the compare. Fix: such a file is refused before anything runs; only a migration that no database has applied may be split. Before the build a read-only check lists which migrations are not yet in production. Left to the owner (run limit); the owner agreed to the fix on 2027-01-02: fixed.
- MAJOR (security): KK18, a job with the sign-in check off and a free function name can deploy a protected function without that check. Fix: a function-deploy job lists the function names it may deploy; a format is refused when the jobs are entered. The question says whether the function checks the caller's sign-in and marks it when it does not. KK22 tests a protected name sent to the job without the check. Left to the owner (run limit); the owner agreed to the fix on 2027-01-02: fixed.
- MAJOR: KK18 and KK21 rest on two things nobody tried. Fix, step 5, before the tests, on staging: (a) a throwaway function that imports one file of each named folder and one package through `deno.json` is deployed with the keeper's exact call, answers, and is removed; (b) a token limited to staging is made and tried against both projects. Results in section 5. If (b) fails, the owner decides before the build. Left to the owner (run limit); the owner agreed to the fix on 2027-01-02: fixed.
- MAJOR (security): KK20, the runner takes the fields of the settings before those of the code. Fix: the settings cannot add or name fields; a job that tries is refused when it is entered. A field taken by a name pattern is returned only when its value is true or false; any other only when its full name stands in the code. A secret is "set" (non-empty text), "not set" (empty or null) or "missing" (no such field). Left to the owner (run limit); the owner agreed to the fix on 2027-01-02: fixed.
- MAJOR: KK22 tests only secrets in the fields the author thought of. Fix: every field of each fake answer that is not on the list, also unknown and nested ones and the body of an error, holds its own made-up secret; none appears in the result, log or message. An answer that is refused, cut short or of another form gives a failed job, never an empty or partial result. Left to the owner (run limit); the owner agreed to the fix on 2027-01-02: fixed.
- MINOR: KK19 "the CLI sees the migration as applied" has no test. Fix, KK22: the history table of the test has the exact definition the provider's CLI makes; after the first migration on staging the CLI's own list shows it as applied. Left to the owner (run limit); the owner agreed to the fix on 2027-01-02: fixed.
- MINOR: KK19, how an unknown result is cleared up. Fix: a read job shows whether the version is in the history: there means all of it was applied; not there, once no session of that job is left on the server, means none. Left to the owner (run limit); the owner agreed to the fix on 2027-01-02: fixed.
- MINOR: KK18 "one of another function" and "more folders" are not defined. Fix: a named folder may not contain, or lie in, the folder of any function; checked when the jobs are entered. A shared folder beside the functions may be named. Left to the owner (run limit); the owner agreed to the fix on 2027-01-02: fixed.
- MINOR: KK22 "answers as before" has nothing to compare with. Fix: the same fixed calls before and after the deploy, one with and one without a sign-in; the status codes and the sign-in setting are equal. Left to the owner (run limit); the owner agreed to the fix on 2027-01-02: fixed.
- Run 6 (narrowed, 2027-01-02): not read: the consuming project's own files, `setup.ps1`, `check.ps1`, `machine.mjs`, most of `worker.mjs` and `client/`, the tests, the CI log, provider and PostgreSQL docs.
- MINOR: KK19 (b) no longer refuses a file version older than the named one. Fix: refuse it before the question. Kept as written (past run 3): in step 5, for the build and its tests.
- MINOR: KK19 (d): a read-only login may not see the job's session behind a pooler. Fix: also show whether a session holds a write lock on the history table. Kept as written (past run 3): in step 5, for the build and its tests.
- MINOR: run 5 asked which migrations are not yet in production; the plan did not say. Fixed: section 5.
- Reviewed criteria: afd9bdc4a774c6b3650652cede8e2903ea4a0dc1

## Decision log

| Date | Decision |
|---|---|
| 2026-12-28 | The owner wants no key prompt at the PC for each job: read jobs run by themselves, only writes to production ask. |
| 2026-12-28 | Owner: route approved; approval by Telegram; elevation asks for a password. |
| 2026-12-28 | Spike on a CI runner instead of the owner's machine: same system calls, no owner step. Keeper runs on request as a scheduled task, not as a service: no idle cost. |
| 2026-12-28 | Spike before the final criteria: the critic showed that several depend on how Windows behaves. |
| 2026-12-29 | Build: function deploys call the provider's API directly instead of its CLI; requests carry the file text, so the keeper opens no path of the agent. |
| 2026-12-29 | Owner typed "duyệt key-keeper": all 8 fixes of critic run 4, then tests and build without another critic run. So these last fixes have no critic run; the security review of the code covers them. |
| 2026-12-30 | From the security review: one write at a time over all projects (stricter than KK11: ending a write ends every process of the keeper); a question that does not fit into one message is refused; `sql-read` must name its secret tables as schema.table; only the merge of a pull request can be installed. |

## Progress log

| Date | Step |
|---|---|
| 2026-12-28 | Draft, critic run 1, criteria rewritten. |
| 2026-12-28 | Step 1 (spike) done on a CI runner; KK1, KK5, KK11, KK13, KK16, KK17 revised. |
| 2026-12-28 | Critic runs 2 and 3; the findings of run 3 wait for the owner. |
| 2026-12-29 | Fixes of run 3 in the criteria (owner); critic run 4: 2 BLOCKER, 1 MAJOR, 5 MINOR wait for the owner. |
| 2026-12-29 | Criteria approved; crash experiment done (section 5): event trigger chosen, one open point for KK17 (e). |
| 2026-12-29 | Design of the build written (section 6). |
| 2026-12-29 | Step 3, part 1: worker, job types and tests green on Linux and Windows (PR #296, draft). Next: the Windows part. |
| 2026-12-30 | Step 3, part 2: Windows part, client, first security review (15 findings) fixed; CI green on Linux and Windows (PR #296). |
| 2026-12-30 | Second security review, of the fixes only: 1 BLOCKER, 3 MAJOR, 5 MINOR in the SQL reader, the import check, the machine check and the search; fixed. |
| 2026-12-31 | Step 4: daily account is a standard user, keeper installed from the merge of PR #298, probe on the owner's machine: 50 attempts, 0 wrong, read jobs 0.4 to 0.5 s. |
| 2027-01-01 | Bot and owner entered; real presses: "yes" ran, "no" gave rejected and did not run. |
| 2027-01-02 | Restart (KK17): the worker was started by its boot trigger 8 s after boot, ended with code 0 after 45 s; then the session check passed, a read job took 1.6 s, a made-up write ran after a press. Step 4 done but for the real keys. |
| 2027-01-02 | The first project's jobs compared with the job types: three gaps, KK18 to KK22 drafted. |
| 2027-01-02 | Critic run 5, its 14 fixes in the criteria (owner); trial on staging passed (section 5). |
| 2027-01-02 | Critic run 6: 3 MINOR. Owner typed "duyệt key-keeper": KK18 to KK22 approved. Design of the extension written (section 6); next: tests first. |
| 2027-01-02 | Step 5: field names checked on staging (names and types only); tests, then code of KK18 to KK20. Tried on the first project's main branch: its 7 functions, and 27 of 29 migrations fit into one question (the other two are applied already). Next: CI, security review, PR. |
| 2027-01-02 | Security review of the extension (32ea7cd): 2 MAJOR (an address with `..` passed as pinned; the client needed a file that the Windows test does not copy), 6 MINOR; all fixed with tests. PR #301. |
| 2027-01-02 | Review of the fixes (6e354fa): 1 MAJOR (white space that only the provider's parser knows hid an import), 3 MINOR; fixed with tests (c8ce6c4). Second look: 1 MAJOR, HTML-style comments hid one in the same way; fixed with tests. |
