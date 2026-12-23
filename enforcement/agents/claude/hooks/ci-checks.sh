#!/usr/bin/env bash
# Managed by lodestar-harness. Edit in lodestar-harness/enforcement, not by hand.
# Pull-request checks (rules/testing.md, rules/enforcement.md):
#   1. A change to sensitive_paths needs a test change, or a commit trailer
#      "No-Test-Reason: <reason>". Each commit changing it must come after
#      the approved plan and the locked tests (tests-first order).
#   2. A new lint suppression (noqa, eslint-disable, ts-ignore...) needs a
#      reason on the same line: "# noqa: F401 -- <reason>".
#   3. Every "Tests-First:" commit includes a plan whose criteria the owner
#      approved (.ai/approvals.log). Tests it locks (.ai/test-lock) must not
#      change later, except in a valid round with freshly approved criteria
#      or a freshly approved fix of that one test.
#   4. New TODO/FIXME/HACK comments are listed for the reviewer (no failure).
#   5. A plain-English summary of the criteria and their approval goes to
#      the PR's check summary, so the owner can read it without code.
#   6. Mutation testing (`make test-mutation`) on changed sensitive code, only when
#      LODESTAR_TEST_MUTATION=true (CI: the PR label "test-mutation"): score and surviving
#      mutants go to the summary (no failure).
#   7. The PR text has the route line; SIMPLE stays small and below high
#      risk; BUILD_REVIEW and up name their independent review.
# Usage: ci-checks.sh <base-ref>     (for example origin/main)
base=${1:?usage: ci-checks.sh <base-ref>}
from=$(git merge-base "$base" HEAD) || { echo "ci-checks: cannot find merge base with $base" >&2; exit 1; }
# Where to read a plan this PR changed: HEAD, or the commit before the one
# that deleted it (a merged plan is deleted in its final commit).
plan_ref() {
  local c
  git cat-file -e "HEAD:$1" 2>/dev/null && { echo HEAD; return 0; }
  c=$(git log -1 --format=%H --diff-filter=D "$from..HEAD" -- "$1") && [ -n "$c" ] && echo "$c^"
}
# Plans this PR touched: changed at HEAD, or deleted on the way (a plan
# added and deleted in one PR is not in the net diff).
pr_plans() {
  { grep '^\.ai/plans/.*\.md$' <<<"$changed"
    git -c core.quotepath=off log --diff-filter=D --name-only --format= "$from..HEAD" -- .ai/plans/
  } | sed '/^$/d' | sort -u
}
. "$(dirname "$0")/lodestar-lib.sh" || { echo "ci-checks: lodestar-lib.sh missing" >&2; exit 1; }
fails=0
fail() { echo "❌ $*"; fails=$((fails + 1)); }

is_test() {
  [[ $1 =~ (^|/)(tests?|__tests__)/ || $1 =~ (^|/)test_[^/]*\.py$ || $1 =~ _test\.(py|go)$ || $1 =~ \.(test|spec)\.[cm]?[jt]sx?$ ]]
}
# Paths scanned for new suppressions and TODOs: code only. Docs, and the
# files Lodestar manages (they contain these patterns as text), are skipped.
SCAN=(. ":(exclude)*.md" ":(exclude).claude/hooks/*" ":(exclude).github/workflows/*")
# Keep this pattern in sync with lint-file.sh.
SUPPRESS='(#[[:space:]]*noqa|#[[:space:]]*type:[[:space:]]*ignore|#[[:space:]]*pylint:[[:space:]]*disable|eslint-disable|oxlint-disable|@ts-ignore|@ts-expect-error|//[[:space:]]*nolint)'

changed=$(git -c core.quotepath=off diff --name-only "$from" HEAD)

# 1. Sensitive paths need tests. The patterns are the merge base's list plus
#    this PR's, so a PR cannot drop a pattern to skip its check. Both are read
#    from commits, so an uncommitted edit (pre-push.sh) gives what CI gives.
patterns=$({ git show "$from:.ai/project.md" 2>/dev/null; echo .; git show HEAD:.ai/project.md 2>/dev/null; } |
  sed -n '/^sensitive_paths:/,/^[^[:space:]-]/p' | sed -n 's/^[[:space:]]*-[[:space:]]*//p' | tr -d "\"'\r" | sort -u)
sensitive() {
  local f=$1 pat
  is_test "$f" && return 1   # tests may live in sensitive paths; they are not the risky change
  while IFS= read -r pat; do
    [ -n "$pat" ] || continue
    case "$pat" in
      */) [[ $f == "$pat"* ]] && return 0 ;;
      *) [[ $f == $pat ]] && return 0 ;;
    esac
  done <<<"$patterns"
  return 1
}
# A "No-Test-Reason:" trailer excuses only the commit that carries it.
hits=()
for c in $(git rev-list --no-merges "$from..HEAD"); do
  msg=$(git log -1 --format=%B "$c")
  reason=$(sed -n 's/^No-Test-Reason:[[:space:]]*//p' <<<"$msg" | head -n1)
  while IFS= read -r f; do
    [ -n "$f" ] && sensitive "$f" || continue
    if [ -n "$reason" ]; then
      echo "⚠️  $(git log -1 --format=%h "$c") changes $f; No-Test-Reason: $reason"
    else
      hits+=("$f")
    fi
  done < <(git -c core.quotepath=off diff-tree --root --no-commit-id --name-only -r "$c")
done
mapfile -t hits < <(printf '%s\n' "${hits[@]}" | sed '/^$/d' | sort -u)
if [ ${#hits[@]} -gt 0 ]; then
  tests_changed=0
  while IFS= read -r f; do is_test "$f" && tests_changed=1; done <<<"$changed"
  # Tests-first mode: the owner-approved plan must be part of the PR.
  plan_ok=0
  while IFS= read -r f; do
    [[ $f == .ai/plans/*.md ]] && r=$(plan_ref "$f") && plan_approved_at "$r" "$f" && plan_ok=1
  done < <(pr_plans)
  if [ $tests_changed = 0 ]; then
    fail "Sensitive paths changed without any test change:"
    printf '     %s\n' "${hits[@]}"
    echo "   Add a test, or a commit trailer 'No-Test-Reason: <why no test is needed>'."
  elif [ $plan_ok = 0 ]; then
    fail "Sensitive paths changed without an owner-approved plan in this PR:"
    printf '     %s\n' "${hits[@]}"
    echo "   Add .ai/plans/active/<task>.md with the criteria, approved by the owner (they reply \"approve\", or \"duyệt\")."
  else
    echo "✅ sensitive paths changed, with tests and an approved plan"
  fi
else
  echo "✅ no sensitive paths changed"
fi
# Tests-first order, from history: whatever tool made the edit (Edit, a Bash
# script...), a commit changing sensitive code needs, at its parent, an
# owner-approved plan and a lock that lists a test changed on this branch
# (the sensitive-gate.sh rule), or a plan changed on this branch with a
# "No-Test-Reason:" line (an old plan from main does not excuse new code).
for c in $(git rev-list --reverse --no-merges "$from..HEAD"); do
  git log -1 --format=%B "$c" | grep -q '^No-Test-Reason:' && continue
  hit=""
  while IFS= read -r f; do [ -n "$f" ] && sensitive "$f" && { hit=$f; break; }; done \
    < <(git -c core.quotepath=off diff-tree --root --no-commit-id --name-only -r "$c")
  [ -n "$hit" ] || continue
  ok=0 before=$(git -c core.quotepath=off diff --name-only "$from" "$c^" 2>/dev/null)
  lock=$(git show "$c^:.ai/test-lock" 2>/dev/null | lock_paths)
  while IFS= read -r p; do
    [[ $p == .ai/plans/active/*.md ]] && plan_approved_at "$c^" "$p" || continue
    grep -qxF -- "$p" <<<"$before" && git show "$c^:$p" | grep -q '^No-Test-Reason:' &&
      ! git show "$c^:.ai/approvals.log" 2>/dev/null | critic_approved_only "$(git show "$c^:$p" | criteria_hash)" && { ok=1; break; }
    [ -n "$lock" ] && grep -qixFf <(printf '%s\n' "$lock") <<<"$before" && { ok=1; break; }
  done < <(git -c core.quotepath=off ls-tree --name-only "$c^" .ai/plans/active/ 2>/dev/null)
  if [ $ok = 0 ]; then
    fail "Commit $(git log -1 --format='%h %s' "$c") changes $hit before its tests were locked."
    echo "   Tests-first: commit the approved plan, the failing tests and .ai/test-lock first (trailer"
    echo "   'Tests-First: <task>'), then the code in a later commit (rules/testing.md, \"Tests-first mode\")."
  fi
done

# 2. New lint suppressions need a reason (" -- <reason>" on the same line).
new=$(git diff -U0 "$from" HEAD -- "${SCAN[@]}" | awk -v re="$SUPPRESS" '
  /^\+\+\+ b\// { file = substr($0, 7); next }
  /^\+/ && !/^\+\+\+/ && $0 ~ re { print file ": " substr($0, 2) }')
if [ -n "$new" ]; then
  echo "New lint suppressions (for the reviewer):"
  printf '     %s\n' "$new"
  missing=$(grep -vE -- '--[[:space:]]*[^[:space:]]' <<<"$new")
  if [ -n "$missing" ]; then
    fail "Lint suppressions without a reason. Fix the code, or add ' -- <reason>':"
    printf '     %s\n' "$missing"
  fi
else
  echo "✅ no new lint suppressions"
fi

# Step 3 asks about the same commits once per round, so each answer is kept:
# without it a branch with 10 rounds took 50 minutes on Windows.
declare -A round_valid=() round_fresh=()
used_all="" used_ready=0
is_round() {
  [ -n "${round_valid[$1]-}" ] || { valid_tests_first "$1"; round_valid[$1]=$?; }
  return "${round_valid[$1]}"
}

# A valid later round may revise old tests only with a fresh approval
# (fresh_approval) for a plan it changes: approval cannot be reused, while
# another plan's round in between does not use it up. Or the one test the
# owner freshly approved to fix ("duyệt sửa test <path>", fresh_test_fixes),
# compared with the preceding valid round.
fresh_relock_approval() {
  [ -n "${round_fresh[$1]-}" ] || { fresh_relock_check "$1"; round_fresh[$1]=$?; }
  return "${round_fresh[$1]}"
}
fresh_relock_check() {
  local c=$1 p used
  [ $used_ready = 1 ] || { used_all=$(used_table HEAD); used_ready=1; }
  used=$(awk 'NR == FNR { seen[$1]; next } $1 in seen { print $2 }' \
    <(git rev-list "$c^" 2>/dev/null) <(printf '%s\n' "$used_all"))
  while IFS= read -r p; do
    [[ $p == .ai/plans/active/*.md ]] && plan_approved_at "$c" "$p" || continue
    git show "$c:.ai/approvals.log" 2>/dev/null |
      fresh_approval "$(git show "$c:$p" 2>/dev/null | criteria_hash)" "$p" "$used" && return 0
  done < <(git -c core.quotepath=off diff-tree --root --no-commit-id --name-only -r "$c")
  return 1
}

# 3. Tests-First commits carry an approved plan; locked tests stay unchanged.
locked_ok=1
for c in $(git log --reverse --format=%H --grep='^Tests-First:' "$from..HEAD"); do
  if ! is_round "$c"; then
    fail "Commit $(git log -1 --format='%h %s' "$c") is marked Tests-First but has no owner-approved plan change."
    echo "   A Tests-First commit must include the plan whose criteria the owner approved (.ai/approvals.log):"
    echo "   add the plan file to this same commit, not a later one (rules/testing.md, \"Tests-first mode\")."
    locked_ok=0; continue
  fi
  lock=$(git show "$c:.ai/test-lock" 2>/dev/null | lock_paths)
  [ -n "$lock" ] || continue
  previous_round=$c
  for later in $(git rev-list --reverse "$c..HEAD"); do
    relock_ok=0 fixes=""
    if is_round "$later"; then
      fresh_relock_approval "$later" && relock_ok=1
      fixes=$(fresh_test_fixes "$later" "$previous_round")
      previous_round=$later
    fi
    [ "$relock_ok" = 1 ] && continue
    touched=$(git diff-tree --root --no-commit-id --name-only -r "$later" | grep -Fxf <(printf '%s\n' "$lock") |
      grep -vxFf <(printf '%s\n' "$fixes"))
    if [ -n "$touched" ]; then
      fail "Commit $(git log -1 --format='%h %s' "$later") changes locked tests:"
      printf '     %s\n' $touched
      locked_ok=0
    fi
  done
done
# A round merged before this branch still locks its tests while its plan is
# active: this branch may change them only in a freshly approved round.
if base_round=$(active_tests_first "$from"); then
  lock=$(git show "$base_round:.ai/test-lock" 2>/dev/null | lock_paths)
  previous_round=$base_round
  for later in $([ -n "$lock" ] && git rev-list --reverse "$from..HEAD"); do
    fixes=""
    if is_round "$later"; then
      fresh_relock_approval "$later" && { previous_round=$later; continue; }
      fixes=$(fresh_test_fixes "$later" "$previous_round")
      previous_round=$later
    fi
    touched=$(git diff-tree --root --no-commit-id --name-only -r "$later" | grep -Fxf <(printf '%s\n' "$lock") |
      grep -vxFf <(printf '%s\n' "$fixes"))
    if [ -n "$touched" ]; then
      fail "Commit $(git log -1 --format='%h %s' "$later") changes tests locked by $(git log -1 --format='%h' "$base_round") (a plan with a round is still active):"
      printf '     %s\n' $touched
      locked_ok=0
    fi
  done
fi
[ $locked_ok = 1 ] && echo "✅ tests-first rounds approved; locked tests unchanged"

# 4. New TODO/FIXME/HACK: list them; debt left on purpose belongs in tech-debt.md.
todos=$(git diff -U0 "$from" HEAD -- "${SCAN[@]}" | awk '
  /^\+\+\+ b\// { file = substr($0, 7); next }
  /^\+/ && !/^\+\+\+/ && /(TODO|FIXME|HACK)/ { print file ": " substr($0, 2) }')
if [ -n "$todos" ]; then
  echo "⚠️  New TODO/FIXME/HACK (reviewer: each needs an entry in .ai/tech-debt.md):"
  printf '     %s\n' "$todos"
  grep -q '^\.ai/tech-debt\.md$' <<<"$changed" || echo "   Note: .ai/tech-debt.md did not change in this PR."
fi

# 5. Owner-readable summary of the criteria in this PR (English, like all PR text).
summary=""
while IFS= read -r f; do
  [[ $f == .ai/plans/*.md ]] && r=$(plan_ref "$f") || continue
  h=$(git show "$r:$f" | criteria_hash) || continue      # the template and empty plans have no criteria
  crit=$(git show "$r:$f" | criteria_lines)
  [ -n "$crit" ] || continue
  when=$(git show HEAD:.ai/approvals.log 2>/dev/null | tr -d '\r' | grep -E "[[:space:]]$h\$" | head -n1 | cut -d' ' -f1-2)
  byowner=$(git show HEAD:.ai/approvals.log 2>/dev/null | tr -d '\r' | grep -E "[[:space:]]$h\$" | grep -vE '^[^ ]+ [^ ]+\+critic ' | head -n1 | cut -d' ' -f1-2)
  if [ -n "$when" ] && [ -z "$byowner" ]; then
    status="🤖 Approved by a clean critic review at ${when%+critic}, not by the owner (plan_approval: critic)"
    critic_mode "$from" || fail "The criteria of $f have only the critic's approval, but .ai/project.md on the base branch has no 'plan_approval: critic'. Ask the owner to approve them."
  elif [ -n "$when" ]; then status="✅ The owner approved exactly these criteria at $byowner"
  else status="❌ Not approved by the owner, or changed after approval"; fi
  summary+=$(printf '### Acceptance criteria: `%s`\n%s\n\n%s\n\n' "$f" "$status" "$crit")$'\n\n'
done < <(pr_plans)
tf=$(fresh_test_fixes HEAD "$from" | sed 's/.*/- `&`/')
[ -n "$tf" ] && summary+=$(printf '### Locked tests the owner approved to fix (criteria unchanged)\n%s\n' "$tf")$'\n\n'
if [ -n "$summary" ]; then
  printf '%s\n' "$summary"
  [ -n "${GITHUB_STEP_SUMMARY:-}" ] && printf '## Summary for the owner\n\n%s\n' "$summary" >> "$GITHUB_STEP_SUMMARY"
fi

# 6. Mutation testing on changed sensitive files: report only, never fails.
mfiles=$(while IFS= read -r f; do [ -f "$f" ] && sensitive "$f" && echo "$f"; done <<<"$changed")
# time_limit SECONDS CMD...: GNU timeout, named gtimeout on macOS (brew install
# coreutils). Without either, the run has no time limit.
time_limit() {
  local s=$1; shift
  if command -v timeout >/dev/null; then timeout -k 10 "$s" "$@"
  elif command -v gtimeout >/dev/null; then gtimeout -k 10 "$s" "$@"
  else "$@"; fi
}
if [ "${LODESTAR_TEST_MUTATION:-}" != true ]; then
  mut="Mutation testing off (add the PR label 'test-mutation' to run it)."
elif [ -z "$mfiles" ]; then
  mut="No sensitive code changed; mutation testing skipped."
elif ! make -n test-mutation FILES=x >/dev/null 2>&1; then
  mut="Mutation testing not set up (no 'make test-mutation' target)."
else
  # ponytail: paths with spaces split here and in the Makefiles; quote them if a project needs it.
  mut=$(time_limit "${LODESTAR_TEST_MUTATION_TIMEOUT:-900}" make -s test-mutation FILES="$(echo $mfiles)" 2>&1); rc=$?
  # A run stopped mid-mutation leaves a broken file; later CI steps need the real code.
  git checkout -q -- $mfiles
  [ $rc = 0 ] || mut+=$'\n'"Mutation testing did not finish (exit $rc; 124 = time limit)."
  [ -n "$mut" ] || mut="No part of the repo ran mutation testing (no 'make test-mutation' in the part)."
fi
echo "Mutation testing (report only):"; sed 's/^/     /' <<<"$mut"
[ -n "${GITHUB_STEP_SUMMARY:-}" ] &&
  printf '## Mutation testing (report only)\n\n```\n%s\n```\n' "$(head -n 300 <<<"$mut")" >> "$GITHUB_STEP_SUMMARY"

# 7. The PR text names its route (router/ROUTER.md, "Lodestar route:") and,
#    for a reviewed workflow, the review. Read live from GitHub, so a rerun
#    after `gh pr edit` sees the fixed text. Tests pass LODESTAR_PR_BODY.
# The rules are route_problem in lodestar-lib.sh, shared with merge-pr.sh
# and the guard on `gh pr create`.
route_check() {
  local p
  p=$(route_problem "$1" "$(git rev-list "$from..HEAD")" "$changed")
  if [ -n "$p" ]; then
    fail "$p"
    [[ $p == "The PR text has no "* ]] &&
      echo "   Fix it with 'gh pr edit <n> --body-file <file>', then rerun this job ('gh run rerun <run-id> --failed')."
    return
  fi
  p=$(route_line "$1"); echo "✅ route: ${p% *} risk=${p#* }"
}
if [[ ${PR_AUTHOR:-} == *'[bot]' ]]; then
  echo "✅ route line skipped: PR opened by $PR_AUTHOR"
elif [ -n "${LODESTAR_PR_BODY+x}" ]; then
  route_check "$LODESTAR_PR_BODY"
elif [ -n "${PR_NUMBER:-}" ]; then
  if body=$(gh api "repos/$GITHUB_REPOSITORY/pulls/$PR_NUMBER" --jq '.body // ""' 2>/dev/null); then
    route_check "$body"
  else
    fail "Cannot read the PR text to check its route line (gh api repos/$GITHUB_REPOSITORY/pulls/$PR_NUMBER)."
  fi
fi

[ $fails = 0 ] || { echo "PR checks failed: $fails"; exit 1; }
echo "PR checks passed."
