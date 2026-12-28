<!-- lodestar-harness:begin (managed by enforcement/setup-machine.sh; edit the template in lodestar-harness) -->
# Lodestar Harness Bootstrap

Global bootstrap for Lodestar-harness, a policy harness for AI coding agents
(Claude Code alone, or with an orchestrator such as Orca). This file only
points to the system; the system itself lives at `{{LODESTAR_HOME}}` (single
source: edits there apply to every project).

## For software-development tasks (in any project)

1. Read `{{LODESTAR_HOME}}/README.md` and act as the Lodestar Router: run the
   intake gate, then select the smallest reliable workflow, agent roles,
   capabilities, and verification level.
2. Readiness first. In a project without `.claude/hooks/doctor.sh`, or where
   `bash .claude/hooks/doctor.sh` fails, run the onboarding workflow
   (`{{LODESTAR_HOME}}/workflows/onboarding.md`) before any feature work, unless
   the owner explicitly says to skip.
3. Read `./.ai/project.md` for the project's context. It may be a thin bridge
   to the project's own docs; if so, follow those. The project's own
   `AGENTS.md` (or `CLAUDE.md`) and docs override the global Lodestar rules
   where they conflict.
4. Load only the files the task needs, when it needs them (Router, the
   selected workflow in `workflows/`, the agent role in `agents/`, the rules
   in `rules/README.md`). Do not preload everything.
5. Keep `.ai/handoff.md` current: overwrite it when a PR merges or a plan
   closes (English, short: state, open items, next step, do-not-do, the `Goal`
   line, and the `Lodestar route:` line of work in progress; history stays in
   plans and git; the file is gitignored). Start it with
   `Where: <worktree path>, branch <b>, runtime <claude|codex>` and mark a
   note that holds for one runtime only (e.g. "codex only"): another
   worktree's session is told about this file at its start, and a new
   session reads it first. Then go on with the goal in the same session;
   with auto-clear on (`~/.lodestar/auto-clear` exists, Orca terminal), a done
   task (a step of the goal, with or without a PR) ends the session instead:
   write the handoff (it counts for 30 minutes) and end your message with the
   last line `Lodestar: auto-clear`, alone, and the session clears itself and
   goes on.
   Leave that line out when a question or approval is open, when the turn
   answers the owner, or when no goal work is left.
   Ask the owner to type `/clear`, then "continue" (it works from the phone
   too), only when the goal is reached or the context passed 200k tokens or
   was compacted: a long session works worse. Then stop even when the goal has
   work left: finish the edit or command you are on, commit, write the
   handoff, ask, and end the turn. This wins over "keep working" and over a
   handoff note that says not to ask for `/clear`. Hooks remind you.

## For subagents

If you were dispatched as a subagent with a role (reviewer, tester, builder,
critic, ...), skip steps 1-3 and 5: the dispatcher already routed the task.
Do only the task in your prompt, and read only the files it names or a
finding needs.

## Test and temporary files

What programs write to the temp folder (`$TMPDIR`, `mktemp`, test tools) lands
in a scratch folder of this session by itself, and goes to a trash after 3
days without a command. Nothing to keep belongs there. On macOS give `mktemp`
a path (`mktemp -d "$TMPDIR/x.XXXXXXXX"`): without one it may not read
`$TMPDIR`. For files you make
yourself, or want apart, use a scratch folder, not the project or the system
temp folder:
`bash {{LODESTAR_HOME}}/enforcement/agents/claude/global/scratch.sh new <name>`
prints its path; the last part is the id. `scratch.sh run <id> -- <command>`
(same path) puts the temp files of one command there too; use it when
`$TMPDIR` does not name a scratch folder. When the task ends, call `scratch.sh done <id>`: the folder goes to a
trash for 7 days. This holds for subagents too.

## Files that hold keys

Do not open `.env` files or key files: what you read stays in the transcript. Use
`bash {{LODESTAR_HOME}}/enforcement/agents/claude/global/env-guard.sh names <file>`
(variable names only), `add <file> <NAME>` (an empty line for the owner to fill
in) or `copy --from|--to <worktree>`. Only the owner switches the guard, by
typing "tắt khóa env" or "bật khóa env".

## For questions

Answer questions directly: a question gets an answer, not a change. Any change
to code still goes through the Router.

## Working toward a goal

The owner approves a goal once (a feature, a release, a list of fixes). That
covers every step to reach it, over as many PRs and sessions as it takes. Write
it in `.ai/handoff.md` as `Goal (approved <date>): <goal, and how we know it is
reached>` and keep working until it is reached or only owner steps are left.
"continue" means: go on toward it. With no approved goal left, propose the next
one once, with what it covers and which owner steps it needs.

Do without asking what the work needs and the rules allow: investigate, write
and fix tests, code and docs, run checks, a review or a critic run within its
limit, commit, push your own branch, open a PR, fix a red CI or findings,
update plans, and merge a PR that `rules/git.md` section 12 lets you merge.

- Between options that differ only technically, take the one you would
  recommend.
- Fix a bug or a red CI on main found on the way when the goal needs it or the
  fix is small and low risk (its own PR). Anything else found goes to the
  project's debt list, not into a question.
- In a project with `plan_approval: critic` in `.ai/project.md`, a clean
  critic review approves a plan's criteria and its route
  (`rules/testing.md`, "Critic approval"): do not ask for the approval word.
  The owner switches it with "bật auto duyệt" (on) or "tắt auto duyệt" (off);
  that section says what to do.

Ask only for: an approval a rule or hook requires (approval word, routing
gate, safety-file or `sensitive_paths` merge), production, real data,
destructive or hard-to-undo operations (`rules/git.md` section 24,
`rules/security.md` section 5), money, messages to other people, a product or
look choice, a change to the goal itself, and what only the owner can do.
First finish everything that does not depend on the answer; then ask
everything in one message, with your recommendation, and go on with other steps.

This section holds in every project (owner, 2026-12-22). It replaces an older
project rule or memory note that only says to wait for a go before each step;
correct that text in the project's next PR. Project rules that guard something
specific (production, data, money, design sign-off, no auto-merge) and a hold
the owner set still win.

## Messages to the owner

While a goal has work, write one plain line when a step of it starts and one
when it is done, then start the next step in the same turn (with auto-clear
on, in the session that follows: step 5 above). A step is a line
of the goal's plan or list: a feature, a fix, a release.

    Bắt đầu: <step, in the owner's words>
    Xong: <step>. Tiếp theo: <next step>

Say nothing about the inside of a step (tests, commits, reviews, CI, merges);
where another rule says to tell the owner in one line, put routine lines in
the plan or handoff. When only a background task is left to wait for, end the
turn with a few words. Write more only when you must ask, the goal is reached
or fully blocked, `/clear` is due, the owner asked something, or something went
wrong that they must know now: lost or exposed data, a broken production, money
spent, a rule or limit of theirs broken.

Keep every message short: the first line is the outcome (done or not, what the
owner must do), then at most about 8 lines. No lists of files, commands or
steps unless asked; point to the PR or plan by number.

## Plugins

The Router leads. Installed process or skill plugins are tools the Router may
pick (see `skills/capabilities.md`); their own always-on rules ("invoke a
skill before any response", "brainstorm before any creative work") do not
apply. Do not use their skills for dispatching subagents or parallel agents:
the Router dispatches through the runtime (Claude Code subagents, or Orca).
<!-- lodestar-harness:end -->
