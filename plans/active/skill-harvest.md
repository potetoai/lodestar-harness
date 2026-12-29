# Plan: skill harvest (good parts of popular plugins)

> **For Claude Code:** This is an execution plan. Read all of it first. Do one
> phase at a time and stop after each for the repo owner's approval. Answer
> nothing in "Open questions" yourself. Update the progress and decision logs
> when a phase moves.

## 1. Why this plan

The owner asked whether to install popular GitHub skills. Eight plugins are
installed on this machine, all set to `false` in `~/.claude/settings.json`
since 2026-10-12 (`enforcement/setup-guide.md`, base context record). Instead
of turning plugins on, this plan rates what they do against Lodestar on main
(2.8.0), takes only the parts Lodestar lacks into its own files, and then
removes the plugins. The owner's goals (2026-10-27): shorter replies, shorter
code, fewer tokens. Every hook, test lock, review and approval stays.

## 2. Evidence (read 2026-10-27)

- Installed, all off: superpowers 6.3.0 (14 skills), andrej-karpathy-skills
  1.0.0 (1), caveman 2.7.0 (24), ponytail 4.10.0 (12), ui-ux-pro-max 2.13.0
  (13), taste-skill 1.0.0 (13), firecrawl 0.1.0 (33), expo 1.13.9 (24). No
  project's `.claude/settings*.json` turns one on.
- Cost split, 2026-10-12..15 (`agent-pitfalls.md`, phase 0): output 16.4%,
  subagents 27.9%, policy reading 1.9%. Subagent reports return to the main
  session as input and are re-read on every later turn there.
- Lodestar already holds most of the karpathy and superpowers content:
  `rules/coding.md` sections 2 (minimal change) and 21 (scope discipline),
  `rules/architecture.md` section 10 (anti-overengineering),
  `skills/investigate.md`, `skills/explore-options.md`, tests-first,
  `verify-before-stop.sh`, `merge-pr.sh`, the Router intake gate.
- Not in Lodestar: a rule for reply length or style (to the owner or between
  agents); a review pass that hunts code to delete; a rule that a builder
  checks a review finding against the code before fixing it; "remove what
  your own change left unused".
- `agents/reviewer.md` asks four fields per finding (location, problem, why,
  fix); no line format, no count of lines that could go.
- gstack (Garry Tan, read 2026-10-27 from github.com/garrytan/gstack):
  `plan-ceo-review` (1,275 lines) and `plan-design-review` (1,229) run their
  own tools, telemetry and question logs. The CEO review defaults to scope
  expansion ("completeness is cheap ... prefer ~150 LOC over ~80"), against
  the owner's short-code goal. Useful parts: the premise challenge (real
  problem, proxy or not, cost of doing nothing) and the UI principles (screen
  hierarchy, "don't make me think", cut words, visible tap targets of 44px on
  mobile, a 0-10 rating that says what a 10 needs).
- `skills/explore-options.md` already restates the goal and lists a "do
  less or do nothing" option, but only when the goal is open; it does not ask
  whether the request fixes the real pain or a proxy. `agents/frontend.md`
  covers loading, error and empty states and accessibility; it has no rule
  on hierarchy, word count or mobile tap targets.
- Matt Pocock's skills (github.com/mattpocock/skills, MIT, read 2026-10-27,
  about 20 core skills of 35): `grilling` asks in numbered rounds, each
  question with a recommended answer that "yes" accepts, and looks facts up
  itself; `diagnosing-bugs` ranks 3-5 hypotheses before testing any, tags
  temporary debug logs for one-grep cleanup, and names the confirmed cause in
  the PR; `code-review` has a spec axis (missing, not asked for, done wrong);
  `tdd` bans tautological tests; `pr` states one-way or two-way door and
  blast radius. `skills/investigate.md` asks for one hypothesis; the reviewer
  compares the diff to the criteria only in tests-first tasks.
- Popular lists (2026) rank superpowers, karpathy, frontend-design,
  agent-browser, claude-mem, ui-ux-pro-max, everything-claude-code highest.
- Owner's idea plan "Lodestar OS" (2026-11-03, now
  `plans/completed/ideas/lodestar-os/`): a Core (runtime adapters, model
  router, orchestration engine, schema contracts, memory), an Engineering OS
  and a Design OS, 35 tasks. Most of Core and Engineering OS exist here
  (Router, runtime parity, `.ai/project.md`, hooks, roles, tests-first);
  the adapters and engine are orchestration, which `AGENTS.md` forbids.
- DESIGN:OS (github.com/jangtrinh/design-os, read 2026-11-03): an npm CLI
  plus skills for Claude, Codex and Gemini, about 100 UI lint checks, 551
  commits, 36 stars, 55 open issues, one maintainer. License PolyForm Shield
  1.0.0: use and change allowed, a competing product not. No "Code OS".
- A consuming project's report (2026-11-03): installed in its
  `.claude/skills/` (not committed): impeccable, ui-ux-pro-max,
  vercel-react-native-skills, vercel-composition-patterns, pinned by commit
  in `SOURCES.txt`. Used as checklists against `docs/design/`; they found
  missing state tokens, RN shadow and font-loading rules, gray text on color.
  Commands that write their own design files and the impeccable hook are off.
  The keep-or-drop trial was not run. Gaps it names: no place to record why a
  skill was chosen, no trial step, no warning about skills that write their
  own source files or start hooks or subagents.
- Design and coding lists (2026-11-03): frontend-design (Anthropic) is the
  most named UI skill (web); Vercel agent-skills for React; LSP plugins
  (pyright, typescript) report type errors during edits; LibreUIUX (152
  agents) and designer-skills (63 skills) are large bundles, and one list
  warns that many skills slow agents and make them erratic.

## 3. Rating of every idea

Rating: **Do** · **Check** (measure first, act only if the number says so) ·
**Optional** (owner's choice) · **Covered** (Lodestar has it) · **Drop**.

| # | Source | Idea | Lodestar today | Rating |
|---|---|---|---|---|
| 1 | caveman (lite) | Replies to the owner: result first, short sentences, no filler, no narration between tool calls, quote only the decisive error line | Owner memory only; no rule | **Do**, phase 1 |
| 2 | caveman (full) | Subagent reports terse: fragments allowed, never drop not/only/except, numbers and errors exact | Nothing | **Do**, phase 2 |
| 3 | caveman-review, ponytail-review | One line per finding: `file:Lline: SEVERITY tag problem. fix.` | Four fields per finding | **Do**, phase 2 |
| 4 | ponytail-review, karpathy | Over-engineering pass: tags `delete`, `stdlib`, `native`, `yagni`, `shrink`; ends with `net: -N lines possible` | Anti-overengineering rules, no review step | **Do**, phase 3 |
| 5 | karpathy | Every changed line traces to the request | `rules/coding.md` section 2 | **Do** as a builder self-check, phase 3 (one line) |
| 6 | karpathy | Remove imports and functions your change made unused; leave older dead code (report it) | Section 21 covers the second half | **Do**, phase 3 (one line) |
| 7 | superpowers receiving-code-review | Builder checks each finding against the code; if any finding is unclear, ask before fixing any | Disputed findings escalate (`workflows/build-review.md`) | **Do**, phase 3 (two lines) |
| 8 | ponytail-audit | Whole-repo over-engineering audit | Maintenance scans size, not complexity | **Optional** (Q3), phase 4 |
| 9 | karpathy | Surface assumptions, ask when unclear | Router intake gate | **Covered** |
| 10 | karpathy | Verifiable goal per step | Acceptance criteria, tests-first | **Covered** |
| 11 | superpowers | Debugging, TDD, brainstorming, plans, verify before done, worktrees, finishing a branch | `investigate.md`, tests-first, `explore-options.md`, plans, Stop hook, PROTOTYPE, `merge-pr.sh` | **Covered** |
| 12 | superpowers | Parallel and subagent-driven development | Runtime dispatch (AGENTS.md: never build orchestration) | **Covered** |
| 13 | ponytail-debt | Ledger of shortcut comments | `.ai/tech-debt.md`, reviewer checks it | **Covered** |
| 14 | migration skill | Reversible migrations | `agents/database.md` | **Covered** |
| 15 | caveman-compress | Compress CLAUDE.md and memory files | Policy reading 1.9% of cost; shortening dropped 2026-10-12 | **Drop** |
| 16 | caveman-commit | Terse commit messages | `rules/git.md` commit format | **Drop** |
| 17 | caveman cloud, stats, optimize | Token tracking through an outside gateway | `scripts/usage-report.py`, no outside service | **Drop** |
| 18 | claude-mem, supermemory | Extra memory store | Memory files and `.ai/handoff.md`; a second store drifts | **Drop** |
| 19 | agent-browser | Browser control | Playwright MCP (`skills/capabilities.md`) | **Covered** |
| 20 | everything-claude-code | Full config bundle | Would override the Router | **Drop** |
| 21 | ui-ux-pro-max, taste-skill, frontend-design | UI design guidance | Not covered | **Optional** (Q4): plugin on per project, no Lodestar text; ui-ux-pro-max now in the idea 43 trial |
| 22 | expo, firecrawl | Expo apps, web scraping (paid key) | Not covered | **Optional** (Q4) |
| 23 | gstack plan-ceo-review | Premise check before a new user-facing feature: the real problem, does the plan fix it or a proxy, cost of doing nothing, smallest version that gives most of the value | `explore-options.md` steps 1 and 3, only when the goal is open | **Do**, phase 3b |
| 24 | gstack plan-design-review, design-review | UI checklist: screen hierarchy, cut words, conventions, visible tap targets (44px), every state designed; rate 0-10 and name what a 10 needs | `agents/frontend.md` states and accessibility | **Do**, phase 3b |
| 25 | gstack | Scope expansion modes, "boil the ocean", 12-month dream state | Minimal change rules | **Drop**: against the short-code goal |
| 26 | gstack | Mockup generation, own browser, telemetry, question tuning | Playwright capability; Router asks | **Drop**: heavy, sends usage data out |
| 27 | pocock grilling | For a large or unclear task: questions in numbered rounds, each with a recommended answer worded so "yes" accepts it; ask only decisions the owner can make, look facts up | Intake gate asks once | **Do**, phase 3b |
| 28 | pocock diagnosing-bugs | 3-5 ranked hypotheses, each with the observation that would disprove it; temporary debug logs carry one tag, removed by one grep; the confirmed cause goes in the PR text | `investigate.md` step 4: one hypothesis | **Do**, phase 3 |
| 29 | pocock code-review | Reviewer spec check on every diff: what was asked and is missing, what was not asked for, what looks done but is wrong | Criteria check only in tests-first | **Do**, phase 3 |
| 30 | pocock tdd | No tautological test: the expected value comes from the criteria or a known example, never computed the way the code does | Not covered | **Do**, phase 3 |
| 31 | pocock pr | PR text says whether the change can be undone (one-way or two-way door) and what it can affect | Route and review lines only | **Do**, phase 1 |
| 32 | pocock writing-for-agents | Cut rule lines that change no behaviour; state the wanted behaviour rather than only a ban | Rewording rules needs review; docs-tidy only moves text | **Optional**, owner's call after docs-tidy |
| 33 | pocock prototype | Logic prototype as one HTML file the owner can click | `workflows/prototype.md` | **Check**: decide when PROTOTYPE use is counted (agent-pitfalls phase 5) |
| 34 | pocock (rest) | Git guardrails, handoff, glossary and ADRs, wayfinder map, retro | `guard-install.sh`, `.ai/handoff.md`, Domain Terms, plans, maintenance | **Covered** |
| 35 | pocock (rest) | Parallel implementers and merger agents, architecture HTML report, smell list, questionnaire, wizard, teach, re-pitch | Runtime dispatch; idea 8; idea 4 | **Drop**: orchestration, overlap, or rare use |
| 36 | Lodestar OS idea (Core) | Runtime adapters, model router, orchestration engine, schema contracts, memory store | Router, `ORCA-INTEGRATION.md`, runtime parity, `.ai/project.md`, hooks, feedback-check | **Drop**: covered, or orchestration (`AGENTS.md`) |
| 37 | Lodestar OS idea (Engineering OS) | Codebase profiling, spec and plan, TDD, debugging, review, quality gates; a knowledge base of patterns (MVC, DDD, SOLID) | Onboarding, plans, tests-first, `investigate.md`, reviewer, CI | **Covered**; knowledge base **Drop** (the model knows it; agents would read more) |
| 38 | Lodestar OS idea (Design OS) | Design-system discovery, UI workflow, design checks, visual QA, design-to-code handoff | `agents/frontend.md` states, Playwright capability, template section 8 | **Do**, phase 5c, as a thin bridge to tried skills; no Lodestar design knowledge base |
| 39 | Lodestar OS idea | Each check is machine-checked, rule-based or expert opinion; an AI opinion is never proof; never claim a design is user-validated without user tests | Not covered | **Do**, phase 5c |
| 40 | Lodestar OS idea | Project facts marked verified or assumed, with source and date | Not covered | **Do**, phase 5c |
| 41 | A consuming project's report | Record why a skill or plugin was chosen; read-only trial before adopting; turn off parts that write their own source files, start hooks or dispatch subagents | `skills/capabilities.md`: Router leads, no always-on rules | **Do**, phase 0b |
| 42 | DESIGN:OS (jangtrinh) | Design CLI and skills, about 100 UI lint checks | Overlaps impeccable (idea 43) | **Check**: only if impeccable fails the mobile trial; take no text (license) |
| 43 | impeccable, ui-ux-pro-max, vercel-react-native-skills, vercel-composition-patterns | Design critique and audit, palettes and fonts, RN rules, component API | Installed in a consuming mobile project, not committed | **Check**: that project's trial (phase 5b), keep or drop each |
| 44 | frontend-design (Anthropic) | Web UI taste guide | Not covered | **Optional**: web projects; the trial project is mobile |
| 45 | LSP plugins (pyright, typescript) | Type and compile errors while editing | `lint-file.sh` after each edit | **Drop** (2026-11-03): Python project pre-check too noisy, 0 real bugs |
| 46 | LibreUIUX, designer-skills, superdesign | Large design bundles; vendor skill | Ideas 42-44 | **Drop**: too many skills, overlap, vendor-written ranking |
| 47 | spec-kit, Feature Dev (Anthropic) | Spec-driven development; 7-phase feature workflow with parallel agents | Plans, acceptance criteria, Router workflows | **Covered** |
| 48 | A consuming project's report `lodestar-no-design-review-step` (`plans/completed/ideas/design-review-step.md`) | Review every change people see: UI code, design tokens, design docs, user-facing text | Idea 24 (phase 3b) checks UI files only; that project added its own rule (its #142) | **Do**, in phase 3b: widen the trigger and add measured checks; no new role or workflow |
| 49 | pstack (Lauren Tan) create-verification-skill | Per-project file on how to start the app, use it as a user does, and bring back proof, with a short map of its features | Browser tool named in `skills/capabilities.md`; no per-project steps | **Check**: trial in one project, phase 5d |
| 50 | pstack interrogate | A reviewer finding carries a run that shows the failure (failing test, command output); one without it is marked unproven | Location, problem, why, fix; no proof asked | **Check**: after gate SH-12 and phase 3a, it raises reviewer cost |
| 51 | pstack correct, model-the-domain | Stop a repeated mistake at the highest level that works: design (one owner, one way), then types, then lint, then a test, docs last; states written as one explicit set, not several booleans | `rules/enforcement.md` section 7 starts at lint | **Do**, phase 3d |
| 52 | pstack blast-radius | Small diff with high risk: name the one fact that makes it safe and prove it by running code | Blast radius named in `skills/capabilities.md`, no method | **Do**, phase 3d |
| 53 | Lauren Tan phrase list (property based testing, fuzzing) | Random and broken inputs against a stated property, for parsers, money and data from outside | Edge cases by hand (`rules/testing.md` section 7) | **Do**, phase 3d, high risk only |
| 54 | pstack (rest) | Router-like `poteto-mode`, model fan-out, auto-merge fleets, 99% comment ban, TLA+ and Lean proofs | Router; runtime dispatch; `rules/coding.md` section 12 | **Drop**: overlap, orchestration, or too heavy |

## 4. Phases

All phases change text that agents read live from this repo (rules, roles,
Router), so no template release is needed. A phase that changes
`enforcement/` bumps `enforcement/VERSION` with the next batch.

Start only after `agent-pitfalls.md` phase 5 and `docs-tidy.md` phases 2-3
are recorded (Q1): phase 1 changes output length, phases 2-3 change roles
that those plans measure or move. The start and each measure rest on data
gates (`rules/documentation.md`, section 6; set 2026-10-28), not on a date:

| Gate | Measure (source) | Minimum | Check | Stop | Status |
|---|---|---|---|---|---|
| SH-0 Start | `agent-pitfalls.md` P5-a..c met or stopped; `docs-tidy.md` phases 2-3 merged | Both recorded | 2026-11-05 | 2026-11-26 (P5 stop) | met 2026-11-24 (P5-a stopped, P5-b and P5-c met; docs-tidy phases 2-3 merged, #135, #139) |
| SH-base Phase 0 baseline | Days since the batch release; reviewer and critic runs in that window, all projects (`usage-report.py`, transcripts) | 7 days and 10 runs of each role | Start day | Start + 14 days | waiting (0) |
| SH-12 Phases 1-2, before phase 3 merges | Owner-facing turns and subagent reports after phases 1-2 merge (phase 6 bars) | 7 days, 50 owner-facing turns, 10 reports of each of reviewer, tester, critic | Merge + 7 days | Merge + 21 days | waiting (0) |
| SH-6 Phase 6 | Phase 0 measures after phase 3 merges (phase 6 bars) | 14 days, 10 builder PRs, 10 reviewer runs | Merge + 14 days | Merge + 35 days | waiting (0) |

Write phase 3
edits against the file layout docs-tidy phase 3 leaves (it moves text
between `rules/testing.md` and `agents/reviewer.md`).

Merge and measure in steps, not all at once: phase 2 shortens subagent
reports while phases 3 and 3b give the reviewer more to report, so one
combined count cannot tell which phase worked. Phase 1 and 2 numbers are
taken (phase 6 bars) when gate SH-12 is met, before phase 3 merges.

Phases 0b, 5b and 5c do not wait for gate SH-0: they change how a project
adopts a tool, not reply length, report length or the roles phases 1-3
measure. Phase 5c waits for gate DS-1 instead:

| Gate | Measure (source) | Minimum | Check | Stop | Status |
|---|---|---|---|---|---|
| DS-1 Design bridge | Mobile project trial (phase 5b): keep or drop recorded for each design skill | All four of idea 43 decided | Its components step | 2026-12-31 (then drop phase 5c, note it in the decision log) | waiting (0) |

### Phase 0 — Baseline (read only)

- Window: from the batch release (not before 2026-11-02) to the start day
  only, so the release's own changes (critic run limit and the rest) do not
  count as this plan's effect. Enough data: gate SH-base.
- `python scripts/usage-report.py --since <release day>` for all projects:
  output share, subagent share, cost per owner-facing turn.
- Throwaway script in the session scratchpad (not committed): per subagent
  role, the median and 90th percentile length (tokens) of the final report,
  and how often the dispatcher sent a follow-up to the same subagent.
- Reviewer findings in the last 20 BUILD_REVIEW PRs: count, how many named
  code to delete or simplify, how many the builder fixed.
- Lines added per merged builder PR (median), as a rough code-size number.
- Reviewer cost per run (median tokens) and explore-options runs per week,
  for the phase 3 and 3b cost bars.

Done when: the numbers are in the progress log.

### Phase 0b — How a project adopts a skill or plugin (idea 41)

Closed 2026-11-03 (#131): moved to `plans/completed/skill-harvest-closed.md`.

### Phase 1 — Reply style to the owner (ideas 1, 31)

- New short section in `rules/documentation.md` (next to section 5,
  Language), about 10 lines: result first; short sentences, one idea each;
  no filler, praise or hedging; one line before the first tool call, no
  narration between calls; quote the shortest error line that decides; keep
  "not", "only", "except" and numbers exact; plain words in the owner's
  language. Full sentences stay: the owner is a non-coder (Q2).
- One pointer line in `router/ROUTER.md` where the final report is described.
- `rules/git.md` PR body (idea 31): one plain line, can it be undone (and
  how) and what it can affect. Text only; `merge-pr.sh` does not check it.

Done when: merged; two live sessions read by the owner.

### Phase 2 — Terse agent reports (ideas 2, 3)

- `router/ORCA-INTEGRATION.md` section 8 (Subagent cost): a report-format
  line every brief carries: terse fragments, never drop negations or
  numbers, errors quoted exact, no restating the brief.
- `agents/reviewer.md`, `agents/critic.md`, `agents/tester.md` Output: one
  line per finding, `file:Lline: SEVERITY problem. fix.`; severity names
  unchanged; "why it matters" only for BLOCKER and MAJOR.
- Report text reaching the owner is rewritten by the main session in the
  phase 1 style; subagent text is never pasted to the owner.

Done when: merged; first 5 subagent runs checked by hand for lost meaning.

### Phase 3 — Shorter code and review checks (ideas 4-7, 28-30)

- `agents/reviewer.md`: an over-engineering pass on every diff with the five
  tags (idea 4) and a closing `net: -N lines possible` (or "lean").
  Findings rate MINOR or SUGGESTION unless they hide a bug.
  A `delete` or `shrink` finding never targets handling of errors that can
  happen (network, empty data, bad input), tests, or security checks
  (`rules/security.md`): missing those is unfinished code, not short code.
- `agents/builder.md` Must Not / Responsibilities: every changed line traces
  to the request (idea 5); remove what your change made unused, report older
  dead code (idea 6); check each review finding against the code, ask about
  unclear ones before fixing any, push back with a reason (idea 7).
- `agents/reviewer.md` (idea 29): a spec check on every diff against the
  request or plan: missing, not asked for, done wrong; findings quote the
  request line.
- `skills/investigate.md` (idea 28): step 4 lists 3-5 ranked hypotheses,
  each with its disproving observation; debug lines carry one tag and are
  removed by grep before the fix commit; the report's cause goes in the PR.
- `rules/testing.md` and `agents/tester.md` (idea 30): one line against
  tautological tests.
- No hook, no CI check: these are judgment rules a script cannot verify.
- Two PRs: 3a the reviewer passes (ideas 4, 29); 3c builder, investigate
  and testing lines (ideas 5-7, 28, 30).

Done when: merged; a dry run on one recent diff from a consuming project (read only)
shows the pass output.

### Phase 3b — Product, UI and intake checks (ideas 23, 24, 27)

- `skills/explore-options.md` step 1: add the premise check (real problem;
  does the request fix it or a proxy; cost of doing nothing; smallest version
  that gives most of the value). The Router selects explore-options for a new
  user-facing feature even when the goal looks clear (one line in
  `router/ROUTER.md`), except a small change to an existing screen (copy,
  one field, styling). It recommends; it never adds scope without the owner.
- `agents/frontend.md`: a UI checklist of about 10 lines (idea 24), mobile
  rules included. The reviewer applies it when the diff touches UI files and
  reports a 0-10 rating with the gaps to a 10, as MINOR or SUGGESTION.
- Idea 48 widens that trigger: UI code, design tokens, design docs, and
  text the user sees (labels, messages, usage notes in design docs). Pure
  code with no visible change gets none. The checklist adds what can be
  measured: the reviewer computes it from the tokens or code, not by eye
  (no new hook or CI step): text contrast 4.5:1 (large text and controls
  3:1), every state against what is around it, touch area 44px. A language
  check uses the app's languages in `.ai/project.md`, not the owner's chat
  language. A state that cannot be told apart from what is around it is a
  MAJOR finding to fix, not an option to offer.
- Router intake gate (idea 27): for COMPLEX tasks or requirements still
  unclear after one question, ask in numbered rounds, each question with a
  recommended answer that "yes" accepts; only decisions the owner can make,
  facts are looked up. A small task keeps the single question.
- ui-ux-pro-max stays an optional plugin for deep design work; Lodestar text
  carries only the checklist.

Done when: merged; a dry run on one recent mobile diff from a consuming project (read
only) shows the checklist output, and a dry run on that project's PR #141 (tokens and
their usage notes only) shows the trigger fires.

### Phase 3d — Prevention and proof lines (ideas 51-53)

- `rules/enforcement.md` section 7: before the linter step, try design and
  types (idea 51), in about 4 lines.
- `skills/investigate.md` or the reviewer's brief: the one-fact proof for a
  small high-risk diff (idea 52), about 3 lines.
- `rules/testing.md` section 7: random inputs for high-risk parsing, money and
  outside data (idea 53), about 3 lines; no new tool is required.
- One PR, after gate SH-6 is met or stopped, so it stays out of the phase 6 numbers.

Done when: merged.

### Phase 4 — Repo audit in maintenance (idea 8, only if Q3 is yes)

- `workflows/maintenance.md`: one step that runs the phase 3 pass over the
  largest or most-changed files (top 10 by `git log` churn), output into the
  maintenance report; the owner picks what to cut.

Done when: one maintenance run shows the list.

### Phase 5 — Remove plugins (machine, not repo)

- Uninstall the plugins Q4 does not keep (`claude plugin uninstall`), record
  the list in `enforcement/setup-guide.md` under the base context record.
- Set a kept UI plugin to `true` only in the project that needs it.

Done when: `installed_plugins.json` matches Q4.

### Phase 5b — Trials in projects (ideas 42, 43, 45; no PR here)

- Mobile project design skills (idea 43), at its components step, on one real
  component (share-sheet flow or the first shared component):
  - Before the first skill runs, the project commits the known issues of that
    component (open bugs, the design-system gaps found 2026-11-02) in its
    plan, dated; the skills do not see the list.
  - All runs use the same commit, model and request, each alone, read
    only, in a fresh session. A baseline run has no skill: "review this
    component's design, UX, code and props API; list the issues". Each
    skill run adds one skill to that request: impeccable `critique` and
    `audit`; ui-ux-pro-max search for that component's palette, type and
    UX rules; vercel-react-native-skills rule check of its code;
    vercel-composition-patterns review of its props API.
  - Run order is randomized and recorded (baseline included). Tokens per
    run come from `usage-report.py`.
  - Cap: 30k tokens per run. A run expected to pass it asks the owner
    before it starts.
  - Each finding gets one tag. New: correct, actionable (it names what to
    change), and missed by the baseline, the known list and the project's
    checks (tests, lint, existing reports). Known: correct, but the
    baseline, the list or the checks found it too. Rejected: not an issue,
    not actionable, taste only, or against `docs/design/`. Only new
    findings count as the skill's value.
  - KEEP: 2 or more new (or 1 the owner rates major), under 40% of its
    findings rejected, no file, hook or setting written, within the cap. If
    two skills qualify and half or more of their new findings match, keep
    the cheaper.
  - MODIFY only when the new findings come from a named part (a command or
    reference file) and the unwanted behavior has a named limit (commands
    banned in that project's `.ai/project.md`, or only those reference files kept).
  - DROP every other result, including a skill whose value was not shown;
    a skill is never kept by default.
  - The project commits a skill only after the owner approves its result.
  - Context cost, read 2026-11-03: skill descriptions load every session
    (about 500 tokens for all four); a body loads when used (impeccable
    12 KB, ui-ux-pro-max 16 KB, react-native 4.5 KB, composition 3 KB,
    about 4 bytes a token); reference files load on demand (impeccable
    `critique.md` alone is about 800 lines).
  - DESIGN:OS is tried only if impeccable is dropped.
- Python LSP (idea 45): closed 2026-11-03 (#133), dropped; moved to
  `plans/completed/skill-harvest-closed.md`.
- Each project records the result in its `.ai/project.md` table (phase 0b)
  and commits kept skills through its own PR (`.claude/` is a safety path
  there: the owner's "duyệt merge PR <n>"). This repo sends prompts only.

Done when: the mobile project reports (the Python trial is closed); results in the progress log.

### Phase 5c — Design bridge (ideas 38-40; after gate DS-1)

- Only parts the phase 5b trial showed useful: the Router names design work
  and picks the kept skills as a capability; a designer role or a section in
  `agents/frontend.md`; the three check classes of idea 39; a design-to-code
  handoff template (screens, states, tokens, components, limits); onboarding
  fills template section 8 from the code (tokens, theme, component library);
  verified or assumed marks on project facts (idea 40).
- No Lodestar design knowledge base: the kept skills carry that.

Done when: merged; a dry run on one mobile project screen (read only) shows the
handoff and the check classes.

### Phase 5d — Drive-the-app file, trial (idea 49)

Does not wait for gate SH-0: it adds a file in one project and changes no role.

- Here: `skills/drive-app.md` (method and template) and its pointer in
  `skills/capabilities.md`.
- The mobile project writes `.ai/drive-app.md` in its own PR, from what its
  sessions already know, with 3 to 5 features; a step that did not run is marked so.
- It then uses the file on its next 5 PRs that change what a user sees or
  does, each time after the tests and the review passed, in a subagent of its
  own. For each it notes in its plan or handoff: features driven, real bugs
  found (tests and review had missed them, by that order), the tokens the
  runtime reports for that subagent, and whether a step of the file was wrong.
- The result, first line that fits:
  1. DROP: no such bug in 5 uses, whatever the cost.
  2. KEEP (offer it to every project with a user interface): 1 or more such
     bugs, a median under 60k tokens per use, the file wrong in at most 2 uses.
  3. Anything else: the owner decides on the numbers.
- Stop: 2027-02-12. With fewer than 5 uses by then, the owner decides.

Done when: the result is in the progress log, and the "on trial" lines in
`skills/drive-app.md` and `skills/capabilities.md` are removed or the file is.

### Phase 6 — Measure and close

When gate SH-6 is met, rerun phase 0. Keep a phase if:

- phase 1: output tokens per owner-facing turn down 20% or more, and the
  owner finds replies clear;
- phase 2: median subagent report down 30% or more, with no rise in
  follow-ups to the same subagent;
- phase 3: lines added per builder PR do not rise, over half of the
  `delete`/`shrink` findings are fixed (the rest are noise: tighten or drop),
  and median reviewer cost per run rises no more than 15%;
- phase 3b: in the features it ran on, the owner took a smaller or no-build
  option at least once, or found the check useful; over half of the UI
  checklist findings in the mobile project are fixed; grilling rounds per task stay at
  3 or fewer (median) and the owner finds them easier than open questions;
  the extra explore-options runs cost under 3% of the projects' total;
- ideas 28-31: over half of the spec-check findings are fixed, and no
  owner complaint about PR text length.

Otherwise change or revert, with the number in the decision log. Then move
this plan to `plans/completed/`, once phase 5c is merged or dropped, phase 3d
is merged and phase 5d has its result.

## 5. Open questions

- **Q1 (start):** start after `agent-pitfalls.md` phase 5 and `docs-tidy.md`
  phases 2-3 (about 2026-11-02), or now? Recommended: after; starting now
  mixes their numbers. **Answered 2026-10-27: after 2026-11-02.** The start now
  rests on gate SH-0 (2026-10-28).
- **Q2 (phase 1):** reply level for the owner. (a) Lite: full sentences,
  no filler. Recommended for a non-coder. (b) Full caveman: fragments.
  **Answered 2026-10-27: (a).**
- **Q3 (phase 4):** add the repo audit to maintenance? It costs one reviewer
  run per maintenance. Recommended: decide after phase 3 numbers.
  **Answered 2026-10-27: decide after phase 3 numbers.**
- **Q4 (phase 5):** which plugins stay. Recommended: keep ui-ux-pro-max (off,
  per project); expo only if a project builds an Expo app; remove the other
  six. **Answered 2026-10-27: as recommended; keep expo (the mobile project
  is Expo), on only for that project via its gitignored
  `.claude/settings.local.json` (its own session sets it).**

## 6. Not in scope

- Turning any plugin on for all projects.
- Shortening policy files for tokens (dropped 2026-10-12).
- New hooks or CI checks for style: judgment rules stay review text.
- Any orchestration; the runtime dispatches.
- Relaxing any hook, test lock, review or approval.
- Building a Lodestar Core, Engineering OS or Design OS as software
  (ideas 36-37).
- Large refactors only to make the repo match the idea plan's layout.
- Adding external skills to Lodestar wholesale; each one passes phase 0b in
  a project first.
- Growing the design bridge (phase 5c) before gate DS-1.

## 7. Progress log

| Date | Phase | Note |
|---|---|---|
| 2026-10-27 | — | Plan written; 22 ideas from 8 installed plugins and 2026 popular lists rated against main 2.8.0 |
| 2026-10-27 | — | Ideas 23-26 added from gstack (owner asked) |
| 2026-10-27 | — | Phase 3 guard: the over-engineering pass never cuts real error handling, tests or security checks |
| 2026-10-27 | — | Ideas 27-35 added from Matt Pocock's skills (owner asked) |
| 2026-10-27 | — | Review fixes: real start about 11-06, measure phases 1-2 before 3, cost bars, baseline after the release, phase 3 in two PRs |
| 2026-11-03 | 5b | Skill trial with baseline, KEEP / MODIFY / DROP bars, Python project LSP pre-check, #132 |
| 2026-11-04 | 3b | Idea 48 (a consuming project's design-review report) rated: folded into phase 3b, #140 |
| 2026-12-29 | 5d | Ideas 49-54 from pstack and Lauren Tan's talk rated; `skills/drive-app.md` written for the trial |

## 8. Decision log

| Date | Decision | Why |
|---|---|---|
| 2026-10-27 | Harvest ideas into Lodestar files instead of turning plugins on | Owner; plugins add base context every session and their always-on rules conflict with the Router |
| 2026-10-27 | Q1 after 2026-11-02; Q2 (a); Q3 after phase 3; Q4 keep ui-ux-pro-max and expo, remove superpowers, karpathy, caveman, ponytail, taste-skill, firecrawl | Owner; a consuming project builds an Expo app |
| 2026-10-27 | From gstack take only the premise check and the UI checklist; no gstack install | Owner asked; the rest overlaps Lodestar, expands scope, or sends telemetry |
| 2026-10-27 | From Matt Pocock's skills take grilling rounds, ranked hypotheses, the spec check, the tautological-test ban and the undo line in PRs; no install | Owner asked; the rest is covered, is orchestration, or is rare use |
| 2026-10-27 | Measure phases 1-2 before phase 3 merges; add reviewer and explore-options cost bars; baseline only after the batch release | Plan review: phases 2 and 3 pull report length opposite ways; owner watches tokens; the release changes agent runs |
| 2026-10-28 | Start and measures on data gates SH-0, SH-base, SH-12, SH-6 instead of "about 11-06", "a short window" and "about one week" | Owner: plans start on data, not only a date; a baseline or a bar on a few runs cannot tell a change from noise |
| 2026-11-03 | Build no Core or Engineering OS as software; design work uses third-party skills that pass a project trial, plus a thin Lodestar bridge (phase 5c) | Owner ("làm đi" after the review); most of the idea exists here, the rest is orchestration; a tried skill is cheaper than a Lodestar design knowledge base |
| 2026-11-03 | DESIGN:OS only as a fallback to impeccable; no text copied from it | They overlap; PolyForm Shield bars a competing product; one maintainer |
| 2026-11-03 | The mobile project commits its design skills only after the trial | An untried skill adds reading cost in every session |
| 2026-11-03 | Router eval: all 13 pass fully with Lodestar, 10 of 13 without is evidence for routing only, not for code or design quality | One run per case, 13 cases written with the policy, regex on the route line; limits in `evals/router/scores.md` |
| 2026-11-04 | Idea 48: a design review is phase 3b's checklist with a wider trigger and measured checks; no designer role, no new workflow, no skill pick before gate DS-1 | Evidence in the idea file; a checklist costs tokens only on PRs people see, a new role costs a run each; skills wait for the phase 5b trial |
| 2026-11-03 | The Python project's LSP starts with a read-only pyright count; no TypeScript LSP | Owner; its frontend is JavaScript; a noisy LSP costs tokens on every edit |
| 2026-11-03 | Skill trials compare with a no-skill baseline run; only new, correct, actionable findings count; unproven value means DROP; 30k tokens per run cap | Owner's review of #132; a finding the plain model also makes is not the skill's value |
| 2026-11-03 | Drop idea 45 (pyright LSP) and a `reportOptional*`-only CI step | Owner; 226 noisy errors would enter context after each edit; the 20 Optional errors were all safe, so CI would only make agents add asserts |
| 2026-11-27 | Phase 3b dry run also replays a consuming project's visual mistakes of 2026-11-23 to 11-25 (text overflow, uneven illustration size, style mismatch, an empty state that was not empty); the checklist must name each | That project logged these in three days, all caught by the owner, not the reviewer; they are the cases the checklist must pass |
| 2026-12-29 | From pstack take ideas 49-53, no install; idea 49 first, as a trial in the mobile project with KEEP and DROP bars | Owner ("làm đi"); the owner does not read code, so proof from the running app helps most; the file costs upkeep, so it must show a bug tests missed |
