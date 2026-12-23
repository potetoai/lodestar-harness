#!/usr/bin/env bash
# Managed by lodestar-harness. Edit in lodestar-harness/enforcement, not by hand.
# Approve a plan's criteria on a clean critic review, without the owner
# (opt-in). Usage, from the project folder:
#   bash .claude/hooks/plan-approve.sh .ai/plans/active/<plan>.md
# Works only when the owner merged "plan_approval: critic" into .ai/project.md
# on the default branch (a safety file, so that merge needed their word). The
# line it writes into .ai/approvals.log carries "+critic" after the time, so
# the log never claims the owner approved. Exit 1: nothing recorded, and the
# message says whether to fix the plan or ask the owner.
cd "${CLAUDE_PROJECT_DIR:-.}" || exit 1
. .claude/hooks/lodestar-lib.sh || exit 1
no() { echo "plan-approve: not approved: $1" >&2; exit 1; }
p=${1//\\//}; p=${p#./}
[[ $p == .ai/plans/active/*.md && $p != *..* && -f $p ]] || no "name one plan as .ai/plans/active/<plan>.md."
critic_mode || no "this project has no 'plan_approval: critic' in .ai/project.md on the default branch (as last fetched). Ask the owner for the approval word."
h=$(criteria_hash < "$p") || no "$p has no acceptance criteria."
[ -f .ai/approvals.log ] && hash_approved "$h" < .ai/approvals.log && { echo "plan-approve: these criteria of $p are already approved."; exit 0; }
[ "$(critic_runs < "$p")" -gt 0 ] || no "$p has no critic run ('- Run <n> (full, <date>):' under '## Criteria review'). Run the critic first."
review_covers "$h" < "$p" || no "the last critic run does not cover the criteria as they are now ('- Reviewed criteria: $h' is missing). Run the critic on the change."
grep -q '^No-Test-Reason:' "$p" && no "$p skips tests (No-Test-Reason:); only the owner may agree to that. Ask the owner."
open=$(open_findings < "$p")
[ -z "$open" ] || no "these BLOCKER or MAJOR findings are not marked fixed. Fix them and run the critic again within its limit; at the limit, ask the owner:
$open"
echo "$(date '+%Y-%m-%d %H:%M')+critic $p $h" >> .ai/approvals.log
echo "plan-approve: recorded the critic's approval of $p ($h). Go on; tell the owner in one line."
