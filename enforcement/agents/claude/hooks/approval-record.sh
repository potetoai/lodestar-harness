#!/usr/bin/env bash
# Managed by lodestar-harness. Edit in lodestar-harness/enforcement, not by hand.
# UserPromptSubmit: when the OWNER types an approval ("duyệt", "approve"),
# record which acceptance criteria were approved: one line per active plan in
# .ai/approvals.log with the criteria hash. The agent cannot produce this by
# assuming approval; the sensitive-code gate and CI accept only criteria whose
# hash is recorded here. Editing a plan's criteria afterwards needs a new
# approval. A plan without a filled "## Criteria review" (the critic's
# findings), or whose review covers other criteria than the current ones, is
# never recorded. Stdout goes into the agent's context.
[ "$LODESTAR_SKIP_HOOKS" = "1" ] && exit 0
cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0

prompt=$(jq -r '.prompt // empty' | tr -d '\r')
[ -n "$prompt" ] || exit 0
# A message from another Claude session, a subagent's hand-back or a task
# notification arrives as a prompt too; only the owner approves.
grep -qE '<(cross-session-message|agent-message|teammate-message|task-notification)([[:space:]>]|$)' <<<"$prompt" && exit 0
low=${prompt,,}
# Only a line that STARTS with the approval word approves: "để mình duyệt"
# or "chờ duyệt" inside a line asks for approval, it does not give it. The
# owner may answer other questions first, so the approval line may come later.
# $own keeps the lines the owner typed: a quoted line ("> duyệt merge PR 9")
# or a line inside a code block (from a pasted prompt) is dropped, leading
# spaces are cut, and the first non-blank line also loses leading punctuation.
# A code block closes only on a line of its own mark, at least as long.
own=$(first=1 fence=; while IFS= read -r line; do
  ls=${line#"${line%%[![:space:]]*}"}
  if [ -n "$fence" ]; then
    c=${fence:0:1}; m=${ls%%[!$c]*}; rest=${ls#"$m"}
    [ ${#m} -ge ${#fence} ] && [ -z "${rest//[[:space:]]/}" ] && fence=
    continue
  fi
  case $ls in '```'*|'~~~'*) c=${ls:0:1}; fence=${ls%%[!$c]*}; continue ;; '>'*) continue ;; esac
  if [ $first = 1 ]; then
    ls=${ls#"${ls%%[![:space:][:punct:]]*}"}
    [ -z "$ls" ] && continue
    first=0
  fi
  printf '%s\n' "$ls"
done <<<"$low")
start=$own
grep -qE '^(duyệt|duyet|approve|approved)([^[:alpha:]]|$)' <<<"$start" || exit 0
# "chưa duyệt", "không duyệt", "not approve"... are not approvals.
grep -qE '(chưa|chua|không|khong|đừng|dung|not|don.t|do not)[[:space:]]+(duyệt|duyet|approve)' <<<"$low" && exit 0
# A question is not an approval: "duyệt gì thế?", "duyệt gì", "approve what?".
# Only approval lines that ask: a line ending in "?" or with "gì"/"what"
# right after the word. Seen in a consuming project: "duyệt gì thế" recorded.
askre='\?[[:space:]]*$|^(duyệt|duyet|approve|approved)[^[:alnum:]]*(gì|gi|what)([[:space:]]+(thế|the|vậy|vay|đấy|day))?[[:space:][:punct:]]*$'
if ! grep -E '^(duyệt|duyet|approve|approved)([^[:alpha:]]|$)' <<<"$own" | grep -qvE "$askre"; then
  echo "Lodestar: the owner's approval word reads as a question, so nothing was recorded. Answer it; if the"
  echo "owner then approves, they type the approval word again without a question."
  exit 0
fi

# "duyệt merge PR 52": the owner approves merging that PR as it is now (its
# head commit). merge-pr.sh lets a PR that changes sensitive code or a
# safety file merge only with this line. It approves no plan; "merge"
# without a PR number falls through to the plan approval below.
# Only numbers right after "merge PR"/"merge #", or listed straight after one
# ("merge PR 9, PR 10", "merge #9 và #10"): "see issue #12" or "but not
# PR 6" approve nothing. Only the first "merge" of a line counts ("không
# merge PR 6"). Each line that itself starts with the approval word is one
# approval ("duyệt merge PR 1" / "duyệt merge PR 2" on two lines approves both);
# other lines approve nothing. A quoted or bulleted line ("> duyệt merge PR
# 9", from a pasted prompt) is not the owner's own words ($own drops it).
# The message's other approval lines are then read as below.
nums=$(while IFS= read -r ls; do
  grep -qE '^(duyệt|duyet|approve|approved)([^[:alpha:]]|$)' <<<"$ls" || continue
  grep -qE '(chưa|chua|không|khong|đừng|dung|not|don.t|do not)[[:space:]]+(duyệt|duyet|approve)' <<<"$ls" && continue
  grep -oE '(^|[^[:alpha:]])merge[[:space:]]+(pr[[:space:]]*#?|#)[0-9]+([[:space:]]*(,|and|và|&)[[:space:]]*(pr[[:space:]]*#?|#)?[0-9]+)*' <<<"$ls" |
    head -n1 | sed -E 's/^[^m]*merge//' | grep -oE '[0-9]+'
done <<<"$own" | awk '!seen[$0]++')
if [ -n "$nums" ]; then
  now=$(date '+%Y-%m-%d %H:%M')
  mkdir -p .ai
  # All PRs at once and at most 15 s each: Claude Code stops this hook after
  # 30 s. Seen in a consuming project: one slow gh after the other, so the
  # second of two approvals was lost without a word. macOS has no timeout.
  limit=; command -v timeout >/dev/null 2>&1 && limit='timeout -k 1 15'
  oids=$(for n in $nums; do
    { oid=$($limit gh pr view "$n" --json headRefOid -q .headRefOid 2>/dev/null | tr -d '\r'); printf '%s %s\n' "$n" "$oid"; } &
  done; wait)
  for n in $nums; do
    oid=$(sed -n "s/^$n //p" <<<"$oids")
    if [ -z "$oid" ]; then
      echo "Lodestar: gh could not read PR #$n, so the owner's merge approval was not recorded."
      echo "Check gh (gh auth status; it may only have been slow), then ask the owner to type the approval again."
      continue
    fi
    echo "$now merge-pr $n $oid" >> .ai/approvals.log
    echo "Lodestar: recorded the owner's approval to merge PR #$n at ${oid:0:7}. A new push needs a new approval."
  done
  # Other approval lines of the same message ("duyệt merge PR 322" then
  # "duyệt my-plan") go on below, on their own: a merge line approves no plan.
  rest=$(while IFS= read -r ls; do
    grep -qE '^(duyệt|duyet|approve|approved)([^[:alpha:]]|$)' <<<"$ls" || continue
    grep -qE '(^|[^[:alpha:]])merge[[:space:]]+(pr[[:space:]]*#?|#)[0-9]+' <<<"$ls" && continue
    printf '%s\n' "$ls"
  done <<<"$own")
  [ -n "$rest" ] || exit 0
  own=$rest start=$rest
fi

# Plan approvals need the Lodestar library; the lodestar-harness source repo
# has none and records only merge approvals (its AGENTS.md).
[ -f .claude/hooks/lodestar-lib.sh ] || exit 0
. .claude/hooks/lodestar-lib.sh || exit 0

# The owner names a plan by its file name, with or without the date prefix
# ("2026-10-31-share-sheet-android" or "share-sheet-android").
short_name() { local n; n=$(basename "$1" .md); n=${n,,}; echo "${n#[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-}"; }
named_in_prompt() {
  local full short; full=$(basename "$1" .md); full=${full,,}; short=$(short_name "$1")
  full=$(sed 's/[][\.^$*+?(){}|]/\\&/g' <<<"$full"); short=$(sed 's/[][\.^$*+?(){}|]/\\&/g' <<<"$short")
  grep -qE "(^|[^[:alnum:]-])($full|$short)([^[:alnum:]-]|\$)" <<<"$own"
}

fixre='^(duyệt|duyet|approve|approved)[[:space:]]+((sửa|sua|fix)[[:space:]]+([0-9]+[[:space:]]+)?tests?|tests?[[:space:]]+fix(es)?)([^[:alnum:]_-]|$)'

# The session may be open in one worktree while the work is in another (the
# owner on the phone cannot switch folders). When the message names a locked
# test or an active plan that is not in this worktree, but in exactly one
# other worktree of the repo, the approval is recorded there.
fixnamed=$(grep -E "$fixre" <<<"$own" | sed -E "s/$fixre/ /" | tr ",;\`\"'[:blank:]\n" ' ' | sed -E 's/[.:]( |$)/ /g')
named_here() {
  local p
  # One awk pass: a lock may list hundreds of tests.
  if [ -n "$fixnamed" ] && [ -s .ai/test-lock ] &&
     lock_paths < .ai/test-lock | tr '[:upper:]' '[:lower:]' | awk -v names="$fixnamed" '
       BEGIN { n = split(names, a, " "); for (i = 1; i <= n; i++) want[a[i]] }
       { b = $0; sub(/.*\//, "", b); c = b; sub(/\..*/, "", c); if ($0 in want || b in want || c in want) hit = 1 }
       END { exit !hit }'; then
    lock_active && return 0
  fi
  for p in .ai/plans/active/*.md; do [ -f "$p" ] && named_in_prompt "$p" && return 0; done
  return 1
}
if ! named_here; then
  top=$(git rev-parse --show-toplevel 2>/dev/null) others=()
  while IFS= read -r wt; do
    [ "$wt" != "$top" ] && [ -d "$wt/.ai" ] && (cd "$wt" && named_here) && others+=("$wt")
  done < <(git worktree list --porcelain 2>/dev/null | tr -d '\r' | sed -n 's/^worktree //p')
  if [ ${#others[@]} = 1 ]; then
    cd "${others[0]}" || exit 0
    echo "Lodestar: what the owner named is not in this worktree but in ${others[0]}; the lines below are about that worktree."
  elif [ ${#others[@]} -gt 1 ]; then
    echo "Lodestar: what the owner named is not in this worktree but in ${#others[@]} others, so nothing was recorded:"
    printf '  %s\n' "${others[@]}"
    echo "Ask the owner to type the approval in a session opened in the right one."
    exit 0
  fi
fi

# "duyệt #243" or "duyệt PR 243" (no "merge") approves that PR or its
# result, never a plan's criteria: record nothing and ask for no critic run,
# unless the line also names an active plan. A bare "#2" counts only right
# after the word: "duyệt AC #2" or "duyệt, see #12" may approve criteria.
if grep -qE '^(duyệt|duyet|approve|approved)([^[:alpha:]].*)?(^|[^[:alnum:]])pr[[:space:]]*#?[0-9]+|^(duyệt|duyet|approve|approved)[^[:alnum:]]*#[0-9]+' <<<"$own"; then
  named_plan=
  for p in .ai/plans/active/*.md; do [ -f "$p" ] && named_in_prompt "$p" && named_plan=1; done
  if [ -z "${named_plan:-}" ]; then
    echo "Lodestar: the owner's approval names a PR, so no plan's criteria were recorded; no critic run is needed."
    echo "If that PR needs the owner's merge approval (sensitive code or a safety file), ask for the line"
    echo "\"duyệt merge PR <n>\" (\"approve merge PR <n>\" when owner_language is not vi)."
    exit 0
  fi
fi

if ! ls .ai/plans/active/*.md >/dev/null 2>&1; then
  echo "Lodestar: the owner approved, but no plan exists in .ai/plans/active/, so nothing was recorded."
  echo "If this approves acceptance criteria: write them under '## Acceptance criteria' in a plan"
  echo "file first, then ask the owner again for the approval word (\"duyệt\" when owner_language"
  echo "is vi, else \"approve\"). Always write the plan before asking."
  exit 0
fi

# "duyệt sửa test <path>...": the owner approves fixing locked tests that are
# wrong while the criteria are right (rules/testing.md, "When a test or
# criterion turns out wrong"). It approves no criteria and uses no critic run.
# The names come from each line that itself starts with "duyệt sửa test",
# wherever it is in the message (one line per test, as the hint below asks;
# a quoted or bulleted line does not). Each name must match one locked path:
# the whole path, its file name, or the file name up to its first dot; "*",
# "?" and "[" match nothing. "duyệt sửa 3 test" without names opens no test
# and lists the lines. A message that names no locked test but names an
# active plan ("approve fix tests for plan login") goes on to the plan
# approval below.
if grep -qE "$fixre" <<<"$own" && [ -s .ai/test-lock ] && lock_active; then
  # A path listed twice (a later round locks it again) is one test.
  mapfile -t lockp < <(lock_paths < .ai/test-lock | awk '!seen[tolower($0)]++')
  now=$(date '+%Y-%m-%d %H:%M') bad=() n=0
  fixnames=$(while IFS= read -r ls; do
    grep -qE "$fixre" <<<"$ls" || continue
    grep -qE '(chưa|chua|không|khong|đừng|dung|not|don.t|do not)[[:space:]]+(duyệt|duyet|approve)' <<<"$ls" && continue
    sed -E "s/$fixre//" <<<"$ls"
  done <<<"$own")
  read -ra toks <<<"$(tr ",;\`\"'\n" '      ' <<<"$fixnames" | awk '{for (i = 1; i <= NF; i++) { t = $i; sub(/[.:]$/, "", t); if (!seen[t]++) printf "%s ", t } }')"
  for tok in "${toks[@]}"; do
    tok=${tok%[.:]}
    case $tok in và|va|and|'&'|'') continue ;; *[][*?]*) bad+=("$tok"); continue ;; esac
    hits=()
    for lp in "${lockp[@]}"; do
      b=${lp##*/}; b=${b,,}
      [ "${lp,,}" = "$tok" ] || [ "$b" = "$tok" ] || [ "${b%%.*}" = "$tok" ] && hits+=("$lp")
    done
    if [ ${#hits[@]} = 1 ]; then
      echo "$now test-fix ${hits[0]}" >> .ai/approvals.log; n=$((n + 1))
      echo "Lodestar: recorded the owner's approval to fix the locked test ${hits[0]} (criteria unchanged)."
    else
      bad+=("$tok")
    fi
  done
  if [ $n = 0 ] || [ ${#bad[@]} -gt 0 ]; then
    [ ${#bad[@]} -gt 0 ] && echo "Lodestar: these names match no single locked test, so nothing was recorded for them: ${bad[*]}"
    [ $n = 0 ] && echo "Lodestar: the owner approved fixing tests, but named none that is locked, so no test was opened."
    echo "If a locked test is wrong, ask the owner to type one line per test, with its path from"
    echo ".ai/test-lock (\"duyệt sửa test\" when owner_language is vi, else \"approve test fix\"), e.g.:"
    echo "  duyệt sửa test ${lockp[0]}"
  fi
  if [ $n -gt 0 ]; then
    echo "The tester fixes only those tests (they must still test their criterion) and commits a new"
    echo "Tests-First round with the plan and .ai/approvals.log."
    exit 0
  fi
  # A mistyped test name must not approve criteria (that opens every locked
  # test): go on only when the message names an active plan.
  for p in .ai/plans/active/*.md; do named_in_prompt "$p" && named_plan=1; done
  [ -n "${named_plan:-}" ] || exit 0
fi

# "duyệt critic <plan>": the owner allows one more critic run of a plan past
# the run limit (agents/critic.md; critic-limit.sh counts it). It approves no
# criteria. With several active plans the owner names the plan. Only
# "critic" as the word right after the approval word counts: "duyệt, critic
# ổn rồi" and "duyệt critic-limit" (a plan's name) approve criteria as usual.
if grep -qE '^(duyệt|duyet|approve|approved)[[:space:]]+critic([^[:alnum:]-]|$)' <<<"$start"; then
  all=() said=()
  for p in .ai/plans/active/*.md; do
    all+=("$p"); named_in_prompt "$p" && said+=("$p")
  done
  [ ${#said[@]} = 0 ] && [ ${#all[@]} = 1 ] && said=("${all[@]}")
  if [ ${#said[@]} = 0 ]; then
    echo "Lodestar: the owner allowed another critic run, but ${#all[@]} plans are active, so nothing was recorded."
    echo "Ask the owner to type one of these lines (the plan's name, with or without its date; \"duyệt critic\" when owner_language is vi):"
    for p in "${all[@]}"; do echo "  approve critic $(short_name "$p")"; done
    exit 0
  fi
  now=$(date '+%Y-%m-%d %H:%M')
  for p in "${said[@]}"; do
    # The run count now: this approval allows the next run, however many came before.
    echo "$now critic-run $p $(critic_runs < "$p")" >> .ai/approvals.log
    echo "Lodestar: recorded the owner's approval of one more critic run for $p (no criteria approved)."
  done
  exit 0
fi

# Plans whose current criteria are not approved yet. With several waiting, the
# owner names each one ("approve my-plan"), so one word never approves a
# plan they have not read.
# A named plan already approved as it is now is reported, never swapped for
# another waiting plan the owner did not name.
pending=() named=() named_done=()
for p in .ai/plans/active/*.md; do
  h=$(criteria_hash < "$p") || continue
  said=0; named_in_prompt "$p" && said=1
  if [ -f .ai/approvals.log ] && hash_approved "$h" < .ai/approvals.log; then
    [ $said = 1 ] && named_done+=("$p"); continue
  fi
  pending+=("$p")
  [ $said = 1 ] && named+=("$p")
done
if [ ${#named[@]} = 0 ] && [ ${#named_done[@]} -gt 0 ]; then
  for p in "${named_done[@]}"; do
    echo "Lodestar: the owner approved $p, but its criteria as they are now were already approved, so nothing was recorded."
  done
  echo "An approval opens a relock window only for changed criteria (rules/testing.md, 'When a test or"
  echo "criterion turns out wrong'). If a locked test is wrong while its criterion is right, ask the owner to"
  echo "type \"duyệt sửa test <path>\" (\"approve test fix <path>\"). If the criterion is wrong, update it,"
  echo "run the critic on the change, show the owner, then ask for the approval word again."
  exit 0
fi
# No plan named: when this branch changes active plans, the plain word is
# about them, never about a plan waiting for other work. Seen in a consuming
# project: the approval of a branch's criteria change went to another plan.
if [ ${#named[@]} = 0 ] && [ ${#pending[@]} -gt 0 ]; then
  base=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) || base=origin/main
  onbr=$( { from=$(git merge-base "$base" HEAD 2>/dev/null) && git -c core.quotepath=off diff --name-only "$from" HEAD -- .ai/plans/active
    git -c core.quotepath=off status --porcelain -uall -- .ai/plans/active | cut -c4-; } 2>/dev/null | tr -d '\r' | sort -u | sed '/^$/d')
  if [ -n "$onbr" ]; then
    mine=()
    for p in "${pending[@]}"; do grep -qxF "$p" <<<"$onbr" && mine+=("$p"); done
    if [ ${#mine[@]} = 0 ]; then
      echo "Lodestar: the owner approved without naming a plan, and the plans this branch changes have no"
      echo "criteria waiting for approval, so nothing was recorded. Branch plans:" $onbr
      echo "If the owner approved a criteria change: write it into the plan, run the critic on it, show the"
      echo "owner, then ask for the approval word again. A plan of other work needs its name:"
      for p in "${pending[@]}"; do echo "  $(short_name "$p")"; done
      exit 0
    fi
    pending=("${mine[@]}")
  fi
fi
if [ ${#named[@]} = 0 ] && [ ${#pending[@]} -gt 1 ]; then
  echo "Lodestar: the owner approved, but ${#pending[@]} plans are waiting, so nothing was recorded."
  echo "Ask the owner to reply with the approval word (\"duyệt\" when owner_language is vi, else"
  echo "\"approve\") followed by the plan's name, once for each plan they approve. Waiting plans:"
  for p in "${pending[@]}"; do echo "  $(short_name "$p")"; done
  exit 0
fi
[ ${#named[@]} -gt 0 ] && pending=("${named[@]}")
# The plain word with no plan named may approve something else (a look, a
# result, a step), not this plan's criteria: say so with each refusal below.
other=
[ ${#named[@]} = 0 ] && other="If the owner approved something else (a look, a result, a step) and not these criteria, nothing is needed for this plan; go on with the work."

now=$(date '+%Y-%m-%d %H:%M')
for p in "${pending[@]}"; do
  if ! criteria_reviewed < "$p"; then
    echo "Lodestar: the owner approved, but $p has no '## Criteria review', so nothing was recorded for it."
    echo "Run the critic first (lodestar-harness agents/critic.md, in a fresh subagent), fix the criteria,"
    echo "fill that section, show the owner the result, then ask for the approval word again."
    [ -z "$other" ] || echo "$other"
    continue
  fi
  h=$(criteria_hash < "$p")
  if ! review_covers "$h" < "$p"; then
    echo "Lodestar: the owner approved, but the '## Criteria review' in $p does not cover the criteria as"
    echo "they are now (no '- Reviewed criteria:' line with their hash), so nothing was recorded for it."
    echo "Run the critic on the change first (lodestar-harness agents/critic.md, 'Re-run after a criteria"
    echo "change' and 'Output'), show the owner the result, then ask for the approval word again."
    [ -z "$other" ] || echo "$other"
    continue
  fi
  echo "$now $p $h" >> .ai/approvals.log
  echo "Lodestar: recorded the owner's approval of the acceptance criteria in $p ($h)."
  echo "If you change those criteria later, the owner must approve them again."
done
exit 0
