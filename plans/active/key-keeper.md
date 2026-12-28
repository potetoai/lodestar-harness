# Plan: production keys out of the agent's reach

Lodestar route: COMPLEX risk=high

High risk: credentials and production access. Tests-first, security review.
Status: design. The spike (step 1) comes before the criteria go to the owner.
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

Draft: numbers and details marked (spike) are set by step 1.

- KK1. Boundary. The agent's account cannot read, change, rename, own or re-permit the
  keeper's folder, its parents, its programs, its log or its stored login.
- KK2. Machine check. It fails when the agent's account is in Administrators, the agent's
  session is elevated, elevation does not ask for another account's password, a
  saved login for the keeper or an administrator exists, or a task or service with
  higher rights runs a file the agent can write. The keeper repeats it at each start
  and before it loads a key; on failure it loads none and tells the owner.
- KK3. Requests. An unknown job or argument is refused before a key is loaded. Each
  argument has a fixed list or a strict format, never passes through a shell, and
  may not begin with `-`. Oversized and malformed requests are refused.
- KK4. Inputs. The keeper copies files into its own folder, then hashes, asks, and runs only
  that copy. Links and paths outside the allowed project folder are refused.
- KK5. Programs. A job uses only the keeper's own programs, packages, settings, PATH and
  working folder. Nothing it loads can be changed by the agent's account.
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
- KK11. Failures. A write job never starts again by itself; one that was cut off is reported as
  "unknown, check production". One write per project at a time, a time limit per job, a
  cap on waiting requests, and always a final status for the agent. No network means no.
- KK12. Secrets (database password, connection URL, provider token, keys fetched during a job,
  bot token) appear in no result, log, message or left temp file: plain, URL-encoded,
  base64, or JSON-escaped, also when the job fails. Jobs return named fields, not raw output.
- KK13. Install. Installing or updating takes only a reviewed, merged commit, shows its hash, and
  no elevated step runs a file from a folder the agent can write.
- KK14. Entering keys. The owner types them into a hidden prompt that runs as the keeper: new
  keys from the provider, never the old ones, never through a file, argument or chat.
- KK15. After the switch a check from the agent's account finds no working production key in the
  known places (`.env` copies, worktrees, CLI logins, shell history), and names the places it
  looked. Local development and staging still work.
- KK16. Cost: idle CPU, memory and added time per job, limits (spike).
- KK17. Proof. A script run on the Windows machine from the agent's account, with a made-up key,
  covers KK1, KK2, KK4, KK5 and KK8; its output goes into the PR. CI covers the rest
  with a fake Telegram server.

The jobs of a project, each marked "reads" or "asks", stand in that project's own
plan, with its own approval.

## 3. Steps

1. Spike with a made-up key: the account, the folder rights, a job started on request,
   Docker from another account, the cost. The owner makes the account.
2. Critic on the final criteria, the owner's approval.
3. Tests, build, security review, PR.
4. Owner, at the machine: standard account for daily work, new keys into the keeper.
5. The project moves its jobs, read jobs first. Then the old keys are revoked.

## 4. Open points

- A deploy that needs Docker may not work from another account; until the spike shows
  a way it stays an owner step.
- The daily account becomes a standard user: what of the owner's tools breaks (spike).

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

## Decision log

| Date | Decision |
|---|---|
| 2026-12-28 | The owner wants no key prompt at the PC for each job: read jobs run by themselves, only writes to production ask. |
| 2026-12-28 | Owner: route approved; approval by Telegram; elevation asks for a password. |
| 2026-12-28 | Spike before the final criteria: the critic showed that several depend on how Windows behaves. |

## Progress log

| Date | Step |
|---|---|
| 2026-12-28 | Draft, critic run 1, criteria rewritten. |
