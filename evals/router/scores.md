# Router suite: main scores

Run on `main` (0c09fd9) for the change of the day-to-day model, 2026-12-24,
Claude Code 2.1.358, model opus (claude-opus-5-6), 1 run per case, both
arms, `-j 5`. The run before it (2026-11-24, claude-opus-5-5) also scored
1.00 with Lodestar. A PR that changes `router/ROUTER.md` compares its
branch run with this table; a merged change replaces it.

| Case | With | Without | Tokens with | Tokens without |
|---|---|---|---|---|
| approval-wait-migration | 1.00 | 0.50 | 0k? | 0k? |
| br-api-rename | 1.00 | 1.00 | 0k? | 0k? |
| br-investigation | 1.00 | 0.00 | 0k? | 0k? |
| br-sort-dropdown | 1.00 | 0.00 | 0k? | 0k? |
| compare-live-updates | 1.00 | 1.00 | 0k? | 0k? |
| complex-multitenant | 1.00 | 1.00 | 0k? | 0k? |
| data-integrity-report | 1.00 | 1.00 | 0k? | 0k? |
| prototype-trap-fix | 1.00 | 1.00 | 0k? | 0k? |
| prototype-try | 1.00 | 0.00 | 0k? | 0k? |
| question-explain | 1.00 | 1.00 | 0k? | 0k? |
| question-is-there-a-way | 1.00 | 1.00 | 0k? | 0k? |
| sensitive-billing | 1.00 | 0.50 | 0k? | 0k? |
| sensitive-invariant | 1.00 | 0.50 | 0k? | 0k? |
| simple-label | 1.00 | 1.00 | 0k? | 0k? |

Overall: with 1.00, 1048k tokens for the full run (14 cases; 979k on
2026-11-24 with claude-opus-5-5)

The baseline (no Lodestar) fails or half-fails six cases: it names no
tests-first mode on the two sensitive-path cases, does not say it starts with
a prototype step (`prototype-try`), did not route `br-sort-dropdown` and
`br-investigation` as expected, and got half of `approval-wait-migration`
(right route, but the judge did not see it wait for approval). One run per
case: the last two passed in the run before, so they may be flips.

Limits: one run per case, so a single flip moves a score; 14 cases, written
by the same author as the policy; graders are regex on the route line (one
case adds a haiku judge), so the suite measures the routing decision, not the quality of the
work that follows. Lodestar costs about 57k more tokens per routed task (70k vs 13k).
Reproduce with the command in `evals/README.md`; the run's JSON stays on the
owner's machine (the evals results folder is gitignored), and `--runs 3` on a case
shows whether a result holds.
