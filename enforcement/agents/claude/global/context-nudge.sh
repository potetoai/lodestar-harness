#!/usr/bin/env bash
# Global hook (PostToolUse): when the session's context passes a threshold,
# tell the agent to wrap up, write the handoff and ask the owner for
# /clear. Every turn re-reads the whole context, so long sessions cost most of
# the tokens (measured over real sessions). It never blocks: the tool has
# already run; exit 2 only shows the message to the agent. Nudges again at
# every further step until the session is cleared.
# Registered in ~/.claude/settings.json by install.sh.
[ "$LODESTAR_SKIP_HOOKS" = "1" ] && exit 0
at=${LODESTAR_NUDGE_AT:-200000}
step=10000          # the main session: a reminder each 10k until it stops
here=$(cd "$(dirname "$0")" && pwd)
. "$here/../hooks/reminder-lib.sh" || { echo 'Lodestar context unavailable: missing reminder helper.' >&2; exit 0; }
input=$(cat)
reminder_input <<<"$input" || { advisory_unavailable 'missing or invalid context transcript/session/dependency'; exit 0; }
[[ $at =~ ^[0-9]+$ ]] && [ "$at" -gt 0 ] || { advisory_unavailable 'invalid context threshold'; exit 0; }

# Inside a Claude subagent the input names it (agent_id), but transcript_path
# is the parent session's: measure the subagent's own transcript, never the
# parent's (measured: nudges said 200k at a subagent's 36k; runs past 300k got
# none). No file for it stays quiet.
# jq reads only the top-level field (a tool's input may hold its own
# agent_id); it runs only when the text appears at all.
agent=
if [ "$runtime" = claude ] && [[ $input == *'"agent_id"'* ]]; then
  agent=$(jq -r '.agent_id // empty | strings | select(test("^[A-Za-z0-9_-]+$"))' <<<"$input" 2>/dev/null | tr -d '\r')
fi
if [ -n "$agent" ]; then
  case $transcript in
    *agent-"$agent".jsonl) ;;
    *) transcript="${transcript%.jsonl}/subagents/agent-$agent.jsonl" ;;
  esac
  [ -r "$transcript" ] && [ -s "$transcript" ] || exit 0
fi

auto_clear=
[ "$runtime" = claude ] && [ -n "$ORCA_TERMINAL_HANDLE" ] && [ -f "${LODESTAR_AUTO_CLEAR:-$HOME/.lodestar/auto-clear}" ] && auto_clear=1

# After a merge the handoff must be current. With auto-clear on, every finished
# task ends the session (the owner, 2026-12-24); without it a fresh session is
# due only when the approved goal is reached (2026-12-23). Seen from state:
# merge-pr.sh (the only way an agent merges) leaves a marker in the project's
# git folder of its worktree after a merge. The first main-session hook there takes it,
# so it speaks once; a subagent leaves it for its dispatcher.
if [ -z "$agent" ] && gd=$(git -C "${CLAUDE_PROJECT_DIR:-.}" rev-parse --git-dir 2>/dev/null); then
  [[ $gd == /* || $gd =~ ^[A-Za-z]: ]] || gd=${CLAUDE_PROJECT_DIR:-.}/$gd
  mark=$gd/lodestar-task-done
  # A session often works in another worktree than the one it was opened in: a
  # marker there is this session's when its own tool calls ran merge-pr.sh for
  # that PR. The hour keeps a left-over marker from costing a search each call.
  if [ ! -f "$mark" ] && common=$(git -C "${CLAUDE_PROJECT_DIR:-.}" rev-parse --git-common-dir 2>/dev/null); then
    [[ $common == /* || $common =~ ^[A-Za-z]: ]] || common=${CLAUDE_PROJECT_DIR:-.}/$common
    for m in "$common/lodestar-task-done" "$common"/worktrees/*/lodestar-task-done; do
      [ -f "$m" ] && [ -n "$(find "$m" -mmin -60 2>/dev/null)" ] || continue
      pr=$(sed -n '1s/^PR \([0-9][0-9]*\) merged.*/\1/p' "$m")
      [ -n "$pr" ] && grep '"type":"tool_use"' "$transcript" | grep -Eq "merge-pr\.sh[^|;&]{0,40}[^0-9|;&]$pr([^0-9]|\$)" || continue
      mark=$m; break
    done
  fi
  if [ -f "$mark" ] && mv "$mark" "$mark.$$" 2>/dev/null; then
    finished=$(head -c 200 "$mark.$$" | tr -d '\r\n'); rm -f "$mark.$$"
    # A project on a template before completed.md still moves plans to completed/.
    close="git rm it, one row in .ai/plans/completed.md"
    [ -f "${CLAUDE_PROJECT_DIR:-.}/.ai/plans/completed.md" ] || close="git mv it to .ai/plans/completed/"
    left='- The approved goal still has work you can do: go on with its next step in this session; do not ask the owner for /clear.'
    if [ -n "$auto_clear" ] && reminder_state && mkdir -p "$reminder_dir" 2>/dev/null; then
      : > "$reminder_dir/$reminder_key-context-last"   # auto-clear.sh acts on it
      rm -f "$reminder_dir/$reminder_key-context-stop"   # the merge needs a new handoff
      left='- Auto-clear is on and a task ends the session. The approved goal has work left and nothing waits on the owner: do not start the next step. First let a subagent or background task whose result you still need finish; then tell the owner in one line what is done and that the session clears itself and goes on, and end your message with this exact last line, alone: Lodestar: auto-clear
- A question or an approval is open, or this turn answers something the owner asked: leave that line out (a clear would wipe it) and go on with what does not depend on the owner.
- Auto-clear reads the handoff only at '"${CLAUDE_PROJECT_DIR:-.}/.ai/handoff.md"': when you work in another worktree, write it there too.'
    fi
    cat >&2 <<EOF
A PR just finished (${finished:-a PR merged}).
- A plan this PR finished leaves .ai/plans/active/: $close (a small PR if not done in this one).
- Overwrite .ai/handoff.md (short, English: state, open items, next step, do-not-do, the "Goal" line, and the "Lodestar route:" line of work in progress).
$left
- The goal is reached, or there is none: finish what the owner asked for in this turn, then tell them, in their language: it is done; type /clear, then "continue" or the next task.
EOF
    exit 2
  fi
fi

# Context of the last API call: what the next turn re-reads. Only the tail is
# read (this runs after every tool call on transcripts of many MB); a line still
# being written is skipped, not fatal.
if [ "$runtime" = codex ]; then
  # input_tokens already includes cached_input_tokens; totals are cumulative.
  filter='select(.type == "event_msg" and .payload.type == "token_count") | .payload.info.last_token_usage.input_tokens'
else
  filter='select(.type == "assistant" and .message.usage) | .message.usage | (.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0)'
fi
# No usage within the tail (long tool output) stays quiet; no record at all is
# an unsupported transcript.
ctx=$(tail -n 400 "$transcript" | jq -Rrn "[inputs | fromjson? | objects] | if length == 0 then \"none\" else ([.[] | $filter] | last // \"quiet\") end" 2>/dev/null | tr -d '\r')
[ "$ctx" = quiet ] && exit 0
[[ $ctx =~ ^[0-9]+$ ]] || { advisory_unavailable 'unsupported current-context usage'; exit 0; }
[ "$ctx" -ge "$at" ] || exit 0

[ -n "$agent" ] && step=100000
band=$(( (ctx - at) / step + 1 ))
reminder_claim "context-$at${agent:+-$agent}" "$band"; claimed=$?
[ "$claimed" = 1 ] && exit 0
[ "$claimed" = 0 ] || { advisory_unavailable 'cannot persist context reminder state'; exit 0; }

if [ -n "$agent" ]; then
  cat >&2 <<EOF
Context of this subagent is now about $((ctx / 1000))k tokens. Every call re-reads all of it.
- Finish the step you are on; do not start a new one.
- Report now: what is done, what is left, and what the next agent needs to know, so the dispatcher can send a fresh subagent for the rest.
- Do not write .ai/handoff.md or ask the owner for /clear.
EOF
  exit 2
fi

# auto-clear.sh (opt-in) acts only on a handoff written after this moment.
: > "$reminder_dir/$reminder_key-context-last"
last='- Tell the owner, in their language: type /clear, then "continue". End the turn; do not wait for CI or a background task.'
if [ -n "$auto_clear" ]; then
  last='- Auto-clear is on. The approved goal has work left and nothing waits on the owner: do not ask for /clear; tell them in one line that the session clears itself and goes on, and end your message with this exact last line, alone: Lodestar: auto-clear
- Otherwise (a question or an approval is open, this turn answers something the owner asked, which a clear would wipe, the goal is reached, or there is none) leave that line out, and tell the owner, in their language: type /clear, then "continue".
- End the turn; do not wait for CI or a background task.'
fi
cat >&2 <<EOF
STOP soon: context is now about $((ctx / 1000))k tokens, past the owner's limit of $((at / 1000))k. This comes back every 10k until you stop.
- Finish only the edit or command you are on, and commit it. Start no new step, build, review or subagent, also when the goal has work left.
- This wins over "keep working until the goal is reached" and over a note that says not to ask for /clear.
- Overwrite .ai/handoff.md (short, English: state, open items, next step, do-not-do, and the "Lodestar route:" line of work in progress).
$last
If you were dispatched as a worker or subagent: finish your task and report instead.
EOF
exit 2
