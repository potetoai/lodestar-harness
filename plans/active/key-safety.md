# Plan: agents work without seeing the keys

Lodestar route: COMPLEX risk=high

High risk: credentials and production access. Tests-first, security review.
Status: draft. The criteria have had no critic run and no owner approval.

## 1. Why this plan

The rules tell agents not to write secrets into code or logs, and CI scans for
leaked ones. Nothing in the template stops an agent from opening a `.env`
file. What it prints goes to the model and stays in the session's transcript.

The threat is an agent that is careless or too helpful, or that follows text
it read somewhere. Malware on the machine is out of scope.

Two parts, each useful alone:

- **Part A, the env guard**: a hook that refuses to open secret files. It stops
  mistakes. Code that an agent runs can still read the file.
- **Part B, the key keeper**: production keys belong to another account of the
  operating system. The agent asks for a job from a fixed list and gets the
  result, never the key.

## 2. Design

### Part A: env guard

A global PreToolUse hook next to `delete-guard.sh`, registered by
`install.sh`. A helper prints the names in a secret file, never the values.
Programs that load the file themselves (`make`, `node`, a test run) still work.

### Part B: key keeper (Windows first)

- A local standard account without administrator rights holds the keys. Its
  folder can be read by that account, the system and administrators only.
- The agent puts a request (job name and checked arguments) in an inbox folder.
  A program of the keeper account runs the job and writes a masked result.
- **The keeper never runs code from the project folder with a key.** An agent
  can edit that folder, so it could make a script print the key. The keeper
  runs its own copy of the job scripts, which only the owner installs.
- Jobs that only read run at once. Jobs that write to production wait for the
  owner. This includes function deploys: deployed code can read the secrets
  and data of its project, so a deploy is as strong as a key.
- An approval must come from a channel the agent cannot write to. A file in
  the user's profile or a line in the chat log does not qualify. The channel is
  a Telegram bot whose token only the keeper holds. Its message names the project,
  the job and a short summary, and has a yes and a no button. It holds no key.

### What Part B needs from the machine

An agent runs with the rights of the owner's account. If that account can
become administrator without a question, the agent can too, and can then read
the keeper's folder. So the setup check refuses to call the keeper safe until
elevation asks for the password of another account. A plain yes/no question is
weaker, and is reported as such.

## Acceptance criteria

Part A:

- KS1. Read, Edit, Write and Grep on a secret file are blocked. Secret files are
  `.env`, `.env.*`, `.dev.vars` and private key files; `.env.example`,
  `.env.sample` and `.env.template` are not.
- KS2. A shell command that names a secret file as input of a command that prints
  or copies it (`cat`, `grep`, `sed`, `head`, `cp`, `source`, a redirect and the
  like) is blocked, also with quotes, a full path or a wildcard that matches it.
- KS3. A recursive search that would print lines of a secret file is blocked, and
  the message gives the option that leaves the file out.
- KS4. Listing file names, `git status`, `git check-ignore`, and programs that load
  the file themselves are not blocked.
- KS5. The helper prints the variable names of a secret file and whether each is
  set. It never prints a value, part of one, or its length.
- KS6. The block message says what to do instead and holds no content of the file.
- KS7. A call without a word that concerns the guard gets at most 50 ms more on the
  owner's machine, measured before merge.

Part B:

- KS8. From the agent's account, reading the keeper's folder, its job scripts or its
  stored login fails, and so does changing them.
- KS9. A request with an unknown job, an unknown argument or a value outside its
  allowed list is refused, and no key is loaded.
- KS10. No job runs a file that the agent's account can change while a key is loaded.
  Input from the project (a migration, function code) is data with a recorded
  hash; what the owner approved is what runs.
- KS11. Results and logs hold no key, also when a job fails. Each request, decision
  and result is logged with its time.
- KS12. A job that writes to production runs only after the owner approved that one
  request. An approval works once and ends after 30 minutes. No answer means no.
- KS13. The setup check fails when the agent's account can become administrator
  without a password, and says which setting to change.
- KS14. While nothing is requested the keeper uses no measurable CPU. Its memory and
  the added time per job are measured and reported.

## 3. Steps

1. Critic run, then the owner approves the criteria.
2. Part A: tests, build, security review, PR.
3. Part B: a spike with a fake key, to prove KS8, KS10 and KS13 on the machine.
4. Part B: tests, build, security review, PR. Job list of the first project: the
   read-only checks first, the writing jobs later.
5. Owner, once, at the machine: make the account, enter the keys, turn on the
   elevation password.
6. Owner: replace the old keys at the provider, since transcripts may hold them.
   Then remove them from the project's `.env`.

## 4. Open points

- A job that needs Docker may not work from another account. The spike shows it;
  until then such deploys stay an owner step.

## Criteria review

None yet.

## Decision log

| Date | Decision |
|---|---|
| 2026-12-28 | The owner wants no key prompt at the PC for each job. So the keeper runs read-only jobs by itself, and only writes to production ask. |
| 2026-12-28 | Owner: route approved, both parts; approval by Telegram; elevation asks for a password (the owner sets it at step 5). |

## Progress log

| Date | Step |
|---|---|
| 2026-12-28 | Draft written. |
