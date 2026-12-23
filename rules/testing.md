# Global Testing Rules

Version: 1.0
Scope: All projects using Lodestar-harness

Read only the section the task needs (grep this file for `^#`, then
read that range); the whole file is about 5k tokens. Sections: 1 Core
Principle; 2 Test Before Claiming Completion; 3 Test Strategy (levels,
tests-first mode, sensitive changes, mutation testing); 4 Existing Behavior;
5 New Functionality; 6 Bug Fixes; 7 Edge Cases; 8 Error Paths; 9 Frontend;
10 Backend; 11 Database Changes; 12 Integration; 13 End-to-End; 14
Independence; 15 Determinism; 16 External Services; 17 Test Data; 18 Test
Failures; 19 Flaky Tests; 20 Coverage; 21 Performance; 22 Architecture
Changes; 23 Reviewer; 24 QA; 25 Verification Report; 26 Failed Verification;
27 Verification Loop; 28 Final Rule.

---

## Purpose

Define global testing and verification principles for all projects.

These rules apply to:
* Builder
* Frontend
* Backend
* Tester
* Reviewer
* QA
* Architect when defining verification strategy

The goal is to ensure that completed work is verified rather than assumed to be correct.

---

# 1. Core Principle

Never report a task as complete without appropriate verification.

Verification should be proportional to:
* Change size
* Risk
* Architecture impact
* User impact
* Regression risk
* Complexity

Small changes require focused verification.

Large or high-risk changes require broader verification.

---

# 2. Test Before Claiming Completion

An agent must not claim:
* "Tests pass"
* "Build passes"
* "Feature works"
* "No regression"

unless the relevant verification was actually performed.

If verification cannot be performed, explicitly report:
* What was not tested
* Why it could not be tested
* What remains uncertain

---

# 3. Test Strategy

Select the smallest effective verification strategy.

Possible levels:

### Level 1 — Static Verification

Use for very small or low-risk changes.

Examples:
* Type checking
* Linting
* Formatting
* Static analysis

### Level 2 — Focused Tests

Use when a specific function, component, module, or feature changes.

Examples:
* Unit test
* Component test
* API test

### Level 3 — Integration Verification

Use when multiple modules interact.

Examples:
* API + database
* Frontend + backend
* Service + external dependency

### Level 4 — End-to-End Verification

Use when user flows or critical system behavior are affected.

Examples:
* Login
* Checkout
* Payment
* Important business workflows

### Level 5 — Full Verification

Use for high-risk or major changes.

May include:
* Unit tests
* Integration tests
* End-to-end tests
* Type checking
* Linting
* Build
* QA

### Levels as commands

Every onboarded project exposes the same `make` targets
(`rules/enforcement.md`), so each level maps to a command:

| Level | Command | Also |
|---|---|---|
| 1 | `make lint` + `make typecheck` (if the project has it) | The edit hook runs `make lint-file` on every change |
| 2 | `make test` | The Stop hook runs `make verify` (1 + 2) before the agent may finish |
| 3–5 | `make verify-full`, plus targets the project declares in `.ai/project.md` | CI runs `make verify-full` on every PR |

State the chosen level and the reason in the routing decision.

### Tests-first mode (high risk)

A task is **high risk** when it touches a path in `sensitive_paths` or a
high-risk invariant in `.ai/invariants.md`. The Router selects this mode
automatically; when unsure, select it.

1. **Criteria.** The agent writes the acceptance criteria in plain language,
   one line per behavior (for example "Selling more than the holding → error,
   nothing written"), under `## Acceptance criteria` in the task's plan file
   (`.ai/plans/active/`, from `.ai/plans/TEMPLATE.md`). Write the file
   **before** asking for approval: the approval hook records only criteria
   that already exist in a plan file.
   Then a fresh subagent with the **critic** role (`agents/critic.md`)
   attacks the criteria: missing behaviors, numbers with no data behind them,
   scope limited to named examples, tolerance, open choices. Fix the criteria
   or write why not; the findings go under `## Criteria review` in the plan.
   The approval hook records nothing while that section is empty, or while
   its `- Reviewed criteria:` line does not name the criteria as they are now
   (`agents/critic.md`, Output).
2. **Owner approval.** Show the criteria to the owner (in their language,
   English lines next to it: `rules/documentation.md`, section 5) and ask
   them to reply with the approval word: **"duyệt"** when `owner_language` is
   `vi`, else **"approve"**. Both work in every project. The owner reviews
   criteria, not test code. A hook (`approval-record.sh`) records that
   approval with a hash of the criteria in `.ai/approvals.log`; the agent
   never writes that file. Only a line that starts with the approval word
   counts ("để mình duyệt" does not; answers to other questions may come in
   earlier lines; a quoted or code-block line does not count; a
   "duyệt merge PR <n>" line and a plan's approval line in one message both
   count), and only one
   the owner types: an answer
   picked in a question box (AskUserQuestion) is not recorded, so never ask
   for approval that way. With several plans waiting, the owner
   names each one ("approve fix-login", the file name without its date); the
   hook lists the names.
   Editing the criteria afterwards needs a new approval. Until the criteria are
   approved and tests are locked, a hook (`sensitive-gate.sh`) blocks edits to
   non-test files in `sensitive_paths`; CI fails a PR whose sensitive changes
   have no approved plan, or come in a commit before it and the locked tests.
   The hook sees only the Edit and Write tools: change sensitive files with
   those, never through a Bash or Python script.
   **Critic approval (opt-in).** When the owner merged `plan_approval: critic`
   into `.ai/project.md` on the default branch, a clean critic review replaces
   the owner's word here. Run `bash .claude/hooks/plan-approve.sh <plan>`: it
   records the approval, marked `+critic`, only when the last critic run covers
   the criteria, every BLOCKER and MAJOR finding is marked "fixed", and the
   plan has no `No-Test-Reason:`. Then go on and tell the owner in one line.
   The same key answers the Routing Approval Gate (`router/ROUTER.md`) and the
   Plan Approval Gate (`workflows/complex.md`) for work inside a goal the owner
   approved: announce the route and go on. Technical choices in the plan are
   the agent's. Still ask the owner first about a product or look choice,
   money, production, real data, a destructive step, the cases in
   `rules/security.md` section 5, and a finding the critic limit leaves open.
   Merge approvals do not change (`rules/git.md`, section 12).
   The owner switches it per project by typing "bật auto duyệt" (on) or
   "tắt auto duyệt" (off) in that project's session. On: upgrade the template
   first when it is older than 2.9.23 (`bootstrap.sh --upgrade`, same PR), and
   add `plan_approval: critic` at column 0 of `.ai/project.md`, outside any
   list. Off: remove that line, and from that message on do not run
   `plan-approve.sh`, also before the PR merges. Either way open the PR, wait
   for green CI, then ask for the typed merge approval; the words themselves
   approve no plan and no merge.
3. **Tests first (tester role).** Only after step 2: tests written before
   the approval are red with no locked round, so the stop hook holds the
   agent at every change. One test per criterion. Run them and
   confirm they **fail** before any implementation; a test that passes on the
   old code proves nothing. The tests must fail **only** because the behavior
   is missing: run `make lint` on them first. List the test files in
   `.ai/test-lock` (one path per line) and commit the tests, the lock, the plan
   and `.ai/approvals.log` together, with the trailer
   `Tests-First: <short task name>`. A Tests-First commit without an approved
   plan in it is rejected by CI and ignored by the hooks. The lock must list
   at least one test changed on the branch: a lock left from an earlier task
   does not open the gate, and an earlier task's round is no baseline.
   When one set of approved criteria covers several steps, the tester of a
   later step adds its test paths to `.ai/test-lock` and commits a new
   `Tests-First:` round the same way; the commit must change the plan file
   (its progress log), or CI rejects the round. While the plan is approved the lock may
   gain lines; a line already in it cannot be changed or removed (the hook
   blocks an edit that does either), and no new approval is needed.
   Approved criteria cannot schedule an edit of an already-locked test for a
   later step: hooks and CI open a locked test only in a relock window
   (below). Plan such a step one of two ways: write the early test so the
   later step only adds a new test (a separate test file for the new
   columns, say), or, at the step that must change the locked test, change
   its criterion and ask for the approval word again.
4. **Implementation (builder role).** Make the tests pass. Anything beyond
   the approved criteria (a new criterion, a behavior change elsewhere) needs
   the owner's approval first: stop, ask, and update the plan. The builder never
   edits locked tests: hooks block it while the task is active, and CI fails a
   later commit that changes them.
5. **Review.** The reviewer checks that every criterion has a test and the
   tests match the criteria.
6. **Close.** Delete the plan (`git rm`, one row in
   `.ai/plans/completed.md`) and delete `.ai/test-lock` in the final commit.
   The lock expires on its own once its plan leaves `active/`, even if the
   file is forgotten; the owner never has to unlock anything.
   While another active plan still has a Tests-First round, keep
   `.ai/test-lock`: the lock stays in force until the last such plan closes.

**When a test or criterion turns out wrong mid-task** (a misread criterion,
the owner changes their mind, a test that cannot work):
1. The builder stops the build and notes in plain words what is wrong.
2. When one fix is clearly right, update the criteria in the plan and run the
   critic on the change (within its limit, `agents/critic.md`) without asking
   first; then tell the owner what was wrong and what changed, and ask once,
   for the approval word. When the fix is a real choice (what the product
   does, how strict a limit is), or the critic limit is used up, ask the owner
   before drafting. No test or code changes before the approval.
   The approval opens a relock window: the tester may rewrite the
   locked tests. Only an approval given after the last `Tests-First:` round
   opens it; a copy of the approved plan, or criteria put back to a version
   approved before that round, do not. To go back to such a version, reword
   the criteria so the owner approves them as new.
3. The tester changes only the affected tests (they must fail on the current
   code, or the report says why not), updates `.ai/test-lock`, and commits a
   new `Tests-First:` round that includes the updated plan and approvals log.
4. The builder continues from step 4. Every change of criteria stays visible
   in the plan, in `.ai/approvals.log`, and in the PR summary.

**A wrong test under right criteria** (it contradicts another locked test, a
project rule, or its own fixture, so no code can make it pass): the builder
stops, tells the owner in plain words why the test is wrong and why the
criterion is right, and gives one line per test to type:
`duyệt sửa test <path from .ai/test-lock>` (`approve test fix <path>`). The
hook records it; the criteria stay approved and no critic run is used. Only
that test opens. The tester fixes it so it still tests its criterion, writes
the reason in the plan's progress log, and commits a new `Tests-First:` round
with the plan and approvals log; that round uses the approval up. CI accepts
the change in that round only and lists the test in the PR summary; the
reviewer checks the fix did not weaken it.

### Sensitive changes need tests

CI fails a pull request that changes a file in `sensitive_paths` without
changing any test file. When a change truly needs no new test (a comment, a
rename), add a trailer to the commit with the reason:
```
No-Test-Reason: only fixes a typo in a comment
```

The reason is visible in the PR, where the reviewer can challenge it.

### Mutation testing (report only, on request)

The tool breaks the code on purpose (`>` becomes `>=`, `1` becomes `0`) and
reruns the tests. A **surviving mutant** is a change no test noticed: a gap
in the tests. It is off by default: it costs CI time, and acting on its
report costs agent tokens. Turn it on only for changes where a missed bug is
expensive (money, source data). The agent suggests it to the owner in one
line, always under the one name `test-mutation` (for example "This PR
changes the fee calculation: run test-mutation?"); only after the owner
agrees does it add the label:
`gh label create test-mutation --force && gh pr edit <n> --add-label test-mutation`.
CI then runs `make test-mutation` on the PR's changed files in `sensitive_paths`.
The PR summary lists the score and each survivor with its line. It never
fails the PR. For each survivor, add a test that fails on it, or write in
the PR why not.
Tools: cosmic-ray (Python), Stryker (`@stryker-mutator/core`, node-ts). Run
it locally on a clean tree: `make test-mutation FILES="app/money.py"`.

---

# 4. Test Existing Behavior First

Before changing complex functionality, identify existing tests.

Determine:
* What behavior is already covered
* What behavior is not covered
* Which tests are relevant to the change

Do not delete existing tests simply because they are inconvenient.

If existing tests are incorrect, document why they need to change.

---

# 5. New Functionality

New functionality should normally include appropriate tests.

Tests should cover:
* Expected behavior
* Important edge cases
* Failure cases
* Validation
* Relevant boundary conditions

The exact test type depends on the project's architecture.

---

# 6. Bug Fixes

When fixing a reproducible bug:
1. Understand the failure.
2. Reproduce it when possible.
3. Identify the root cause.
4. Implement the fix.
5. Add or update a regression test when practical.
6. Verify the original failure no longer occurs.
7. Run relevant regression tests.

A bug fix without regression protection should be treated as higher risk.

---

# 7. Edge Cases

Tests should consider relevant edge cases such as:
* Empty input
* Null/undefined values
* Invalid input
* Boundary values
* Duplicate data
* Missing data
* Unexpected API responses
* Network failures
* Permission failures
* Timeout
* Concurrent operations

Do not test hypothetical edge cases that have no meaningful relationship to the system.

---

# 8. Error Paths

Do not test only the happy path.

When failure handling is part of the feature, verify:
* Error detection
* Error propagation
* User-facing behavior
* Recovery behavior
* Logging when appropriate

---

# 9. Frontend Testing

For frontend changes, consider:
* Rendering
* User interaction
* State transitions
* Loading state
* Error state
* Empty state
* Form validation
* Accessibility
* Responsive behavior when relevant

For important user flows, use integration or end-to-end verification when appropriate.

Do not rely exclusively on snapshots for behavior-heavy components.

---

# 10. Backend Testing

For backend changes, consider:
* Request validation
* Business logic
* API responses
* Error handling
* Authorization
* Database behavior
* Transactions
* External service failures

Critical business logic should have direct automated coverage where practical.

---

# 11. Database Changes

For database-related changes, verify:
* Migration succeeds
* Existing data remains valid
* Constraints behave correctly
* Rollback strategy when applicable
* Application compatibility
* Queries behave as expected

Never run destructive database operations against real environments without explicit authorization.

---

# 12. Integration Testing

Use integration tests when correctness depends on multiple components working together.

Examples:
```text
Frontend
    ↓
API
    ↓
Business Logic
    ↓
Database
```

or:
```text
Application
    ↓
External Service
```

Unit tests alone may not detect integration failures.

---

# 13. End-to-End Testing

Use E2E testing for important user-facing flows when appropriate.

Typical examples:
* Authentication
* Registration
* Checkout
* Payment
* Important CRUD workflows
* Critical navigation flows

E2E tests should focus on meaningful user behavior rather than implementation details.

---

# 14. Test Independence

Tests should be as independent as practical.

Avoid:
* Hidden dependency between tests
* Shared mutable state
* Test-order dependence
* Persistent test data leaking between tests

If shared setup is necessary, keep it explicit.

---

# 15. Test Determinism

Tests should produce predictable results.

Avoid unnecessary dependence on:
* Current time
* Randomness
* External services
* Network availability
* Machine-specific state

When such dependencies are required, isolate or control them where practical.

---

# 16. External Services

Do not make normal unit tests depend on unreliable external services.

Prefer:
* Mocks
* Stubs
* Fakes
* Test environments

Use real integrations for integration/E2E testing when appropriate.

---

# 17. Test Data

Test data should be:
* Minimal
* Understandable
* Relevant
* Reproducible

Avoid unnecessarily large fixtures.

Do not include real secrets or sensitive production data in tests.

---

# 18. Test Failures

When a test fails:
1. Determine whether the failure is caused by the change.
2. Identify the root cause.
3. Fix the implementation if necessary.
4. Fix the test only when the test itself is incorrect.
5. Re-run the relevant test.
6. Run regression tests when appropriate.

Never modify a test merely to make a failing implementation pass.

---

# 19. Flaky Tests

If a test is flaky:
* Identify the source of nondeterminism.
* Do not simply retry indefinitely.
* Do not disable the test without documenting why.
* Fix the underlying cause when practical.

A known flaky test should be reported as a verification risk.

---

# 20. Test Coverage

Coverage percentage is a signal, not the objective.

Do not optimize for coverage numbers alone.

Prioritize coverage of:
* Business-critical logic
* High-risk paths
* Complex logic
* Important user flows
* Regression-prone functionality

A high coverage percentage does not guarantee correct behavior.

---

# 21. Performance Testing

Do not perform performance optimization or benchmarking without a relevant reason.

When performance matters:
* Define the metric.
* Establish a baseline.
* Make the change.
* Measure again.
* Verify the result.

Do not claim performance improvement without measurement.

---

# 22. Architecture Changes

For significant architecture changes, testing should verify:
* Existing behavior
* New behavior
* Module boundaries
* Integration points
* Dependency changes
* Regression risks

Architectural changes should generally receive broader verification than ordinary feature changes.

---

# 23. Reviewer Testing Responsibility

What the reviewer checks in the tests: `agents/reviewer.md`, Responsibilities
(test coverage).

---

# 24. QA Responsibility

What QA checks, from the user's point of view: `agents/qa.md`.

---

# 25. Verification Report

When completing a task, report verification in a concise format:
```text
Verification

Tests:
- <command>
- PASS / FAIL

Type Check:
- PASS / FAIL / N/A

Lint:
- PASS / FAIL / N/A

Build:
- PASS / FAIL / N/A

E2E / QA:
- PASS / FAIL / N/A

Remaining Risks:
- <risk or None>
```

Only report checks that were actually performed.

---

# 26. Failed Verification

If verification fails:

Do not report the task as complete.

Instead:
1. Investigate.
2. Fix if within scope.
3. Re-run verification.
4. Escalate when necessary.

For a workflow containing multiple agents, return the task to the appropriate implementation agent when possible.

---

# 27. Verification Loop

For tasks requiring iterative debugging:
```text
Implement
    ↓
Test
    ↓
Failure?
 ┌──┴──┐
Yes    No
 ↓      ↓
Fix   Verify
 ↓
Test again
```

Repeat until:
* Verification passes
* The issue is proven unrelated
* The issue requires human decision
* The available environment prevents further verification

---

# 28. Final Rule

Testing is not a separate step added at the end.

Testing is part of implementation.

Every workflow must end with verification appropriate to the task's risk.

> Implement → Test → Fix → Verify → Report
