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
5. One big task per session: a long session fills the context window and the
   agent gets worse. When a big task ends (PR merged, plan closed), or the
   session holds several finished tasks or was auto-compacted, overwrite
   `.ai/handoff.md` (English, short: state, open items, next step, do-not-do,
   and the `Lodestar route:` line of work in progress; history stays in
   plans and git; the file is gitignored). Start it with
   `Where: <worktree path>, branch <b>, runtime <claude|codex>` and mark a
   note that holds for one runtime only (e.g. "codex only"): another
   worktree's session is told about this file at its start. Then tell the
   owner: type `/clear` (it works from the phone too), then type "continue".
   A new session is told to read that file first. A hook also reminds you
   after `merge-pr.sh` merges a PR, and once the context passes 200k
   tokens; follow it the same way.

## For subagents

If you were dispatched as a subagent with a role (reviewer, tester, builder,
critic, ...), skip steps 1-3 and 5: the dispatcher already routed the task.
Do only the task in your prompt, and read only the files it names or a
finding needs.

## For questions

Answer questions directly. Any change to code still goes through the Router.

## When to act and when to ask

Work the task needs, and that the rules allow, is done without asking: do it,
then report it in one line. "Do you want me to...?" about the next step of a
task the owner gave only costs the owner an "ok".

- The owner approves a goal once (a feature, a release, a list of fixes).
  That covers every step to reach it, over as many PRs and sessions as it
  takes: keep working until it is reached or only owner steps are left. Write
  it in `.ai/handoff.md` as `Goal (approved <date>): <goal, and how we know it
  is reached>`, and keep that line until then.
- A bug or red CI on main found on the way is fixed too when the goal needs it
  or the fix is small and low risk (its own PR). Anything else found goes to
  the project's debt list and the report, not into a question.
- With no approved goal left, propose the next goal once, with what it covers
  and which owner steps it will need; not one small step at a time.
- Do not ask before: investigating, writing or fixing tests, code and docs,
  running checks, a review or a critic run within its limit, commit, push of
  your own branch, opening a PR, fixing a red CI or review findings, updating
  a plan or `.ai/handoff.md`, and merging a PR that `rules/git.md` section 12
  lets you merge.
- When a step is done and the task or its approved plan has a next step, start
  it in the same turn, unless step 5 above says to hand off. "continue"
  means: go on toward the goal in the handoff.
- Between options that differ only technically, take the one you would
  recommend and say so in the report.
- In a project with `plan_approval: critic` in `.ai/project.md`, a clean
  critic review approves a plan's criteria and its route
  (`rules/testing.md`, "Critic approval"): do not ask for the approval word.
  The owner switches it with "bật auto duyệt" (on) or "tắt auto duyệt" (off);
  that section says what to do.
- Ask only for: an approval a rule or hook requires (approval word, routing
  gate, safety-file or `sensitive_paths` merge), production, real data,
  destructive or hard-to-undo operations (`rules/git.md` section 24,
  `rules/security.md` section 5), money, messages to other people, a product
  or look choice, a change to the goal itself, and what only the owner can do.
  One blocked step does not stop the rest: go on with the other steps.
- When you must ask, first finish everything that does not depend on the
  answer, then ask everything in one message, with your recommendation.
- A question from the owner still gets an answer, not a change.
- This section holds in every project (owner, 2026-12-22). It replaces an
  older project rule or memory note that only says to wait for a go before
  each step or before the handoff's next step; correct that text in the
  project's next PR. Project rules that guard something specific (production,
  data, money, design sign-off, no auto-merge) and a hold the owner set still
  win.

## Replies to the owner

Keep replies to the owner short: the first line is the outcome (done or not,
what the owner must do), then at most about 8 lines. No lists of changed
files, commands run or steps taken unless asked; point to the PR or plan by
number instead of repeating it. The owner asks when they want more.

Step notices only (owner, 2026-12-23). While an approved goal still has work,
keep working. For each step of the goal (a feature, a fix, a release: a line
of its plan or list) write one plain line when it starts and one when it is
done, then start the next step in the same turn:

    Bắt đầu: <step, in the owner's words>
    Xong: <step>. Tiếp theo: <next step>

Nothing about the inside of a step: no tests, commits, reviews, CI, merges or
fixes on the way. This replaces "tell the owner in one line" in the rules for
routine work; those lines go to the plan or `.ai/handoff.md`. A notice never
ends a turn while work is left. When only a background task is left to wait
for, end the turn with a few words. Write more than a notice only when:

- they must decide or do something: gather it, ask it all in one message, and
  go on with the work that does not depend on it;
- the goal is reached, or nothing more can go on without them;
- something went wrong that they must know now: lost or exposed data, a broken
  production, money spent, or a rule or limit of theirs that was broken;
- step 5 above calls for `/clear`: one line;
- they asked a question.

## Plugins

The Router leads. Installed process or skill plugins are tools the Router may
pick (see `skills/capabilities.md`); their own always-on rules ("invoke a
skill before any response", "brainstorm before any creative work") do not
apply. Do not use their skills for dispatching subagents or parallel agents:
the Router dispatches through the runtime (Claude Code subagents, or Orca).
<!-- lodestar-harness:end -->
