#!/usr/bin/env bash
# Opt-in, Claude Code in an Orca terminal only: after the 200k reminder
# (context-nudge.sh) the session clears itself and goes on from the handoff.
#   auto-clear.sh on | off | status    the owner's switch for this machine
#   auto-clear.sh                      Stop hook
#   auto-clear.sh --started            SessionStart hook
# A session cannot run /clear itself, so a detached worker types it into the
# session's OWN terminal once the turn is over. It types two fixed texts only,
# "/clear" and "continue": typed text counts as the owner's words, so nothing
# from a file, a message or an argument may ever reach send_fixed.
# Every doubt means: do nothing, the owner types /clear as before.
self=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
flag=${LODESTAR_AUTO_CLEAR:-$HOME/.lodestar/auto-clear}
marker='Lodestar: auto-clear'
handle=${ORCA_TERMINAL_HANDLE:-}

case ${1:-} in
  on) mkdir -p "$(dirname "$flag")" && : > "$flag" && echo "Auto-clear is on (Orca terminals only)."; exit ;;
  off) rm -f "$flag" && echo "Auto-clear is off."; exit ;;
  status)
    [ -f "$flag" ] && echo on || echo off
    [ ! -f "$flag.last" ] || cat "$flag.last"
    exit 0 ;;
esac

[ "$LODESTAR_SKIP_HOOKS" = "1" ] && exit 0
[ -f "$flag" ] || exit 0
[[ $handle =~ ^[A-Za-z0-9_-]+$ ]] || exit 0
command -v orca >/dev/null && command -v jq >/dev/null || exit 0
pending=$flag.pending-$handle

note() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M')" "$*" > "$flag.last"; }
send_fixed() {
  case $1 in clear) set -- /clear ;; continue) set -- continue ;; *) return 1 ;; esac
  # Git Bash would turn /clear into a Windows path.
  MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' orca terminal send --terminal "$handle" --text "$1" --enter --json 2>/dev/null |
    jq -e '.ok == true' >/dev/null
}
idle() { orca terminal wait --terminal "$handle" --for tui-idle --timeout-ms "$1" --json 2>/dev/null | jq -e '.ok == true and .result.wait.satisfied == true' >/dev/null; }
# The owner has text in the input box: never add to it or send it.
no_draft() { orca terminal read --terminal "$handle" --screen --json 2>/dev/null | jq -e '.ok == true and ((.result.terminal.draft // "") == "")' >/dev/null; }
# The last message of the conversation is the agent's, and its last line is
# the marker. A new owner message or a Stop hook that sent the agent back to
# work comes after it.
turn_over() {
  tail -n 200 "$1" | jq -Rrn --arg m "$marker" '
    [inputs | fromjson? | objects | select(.type == "user" or .type == "assistant")] | last
    | if .type != "assistant" then false
      else ([.message.content[]? | select(.type == "text") | .text] | last // "" | gsub("\\s+$"; "") | split("\n") | last) == $m end' 2>/dev/null |
    tr -d '\r' | grep -qx true
}
detach() { ( nohup bash "$self" "$@" </dev/null >/dev/null 2>&1 & ); }
wait_s=${LODESTAR_AUTO_CLEAR_WAIT:-2}

case ${1:-} in
  '')
    input=$(cat)
    [ -z "$(jq -r '.agent_id // empty' <<<"$input" 2>/dev/null)" ] || exit 0
    . "$(dirname "$self")/../hooks/reminder-lib.sh" || exit 0
    reminder_input <<<"$input" || exit 0
    [ "$runtime" = claude ] && reminder_state || exit 0
    first=$reminder_dir/$reminder_key-context-first
    handoff=${CLAUDE_PROJECT_DIR:-.}/.ai/handoff.md
    # Only after the reminder, with a handoff written since.
    [ -f "$first" ] && [ -s "$handoff" ] && [ "$handoff" -nt "$first" ] || exit 0
    detach --send-clear "$transcript"
    ;;
  --send-clear)
    # Other Stop hooks may still run (a full verify takes minutes).
    sleep "$wait_s"
    idle 540000 || { note "not cleared: the terminal did not become idle"; exit 0; }
    sleep "$wait_s"
    turn_over "$2" || { note "not cleared: the agent did not end with the marker, or a new turn started"; exit 0; }
    no_draft || { note "not cleared: text in the input box"; exit 0; }
    [ -f "$flag" ] || exit 0
    date +%s > "$pending"
    send_fixed clear || { rm -f "$pending"; note "not cleared: Orca refused the input"; }
    ;;
  --started)
    [ "$(jq -r '.source // empty' 2>/dev/null | tr -d '\r')" = clear ] && [ -f "$pending" ] || exit 0
    at=$(cat "$pending"); rm -f "$pending"
    # An old mark is from a /clear that never ran; this one is the owner's.
    [[ $at =~ ^[0-9]+$ ]] && [ $(($(date +%s) - at)) -le 120 ] || exit 0
    detach --send-continue
    ;;
  --send-continue)
    sleep "$wait_s"
    # Not idle soon: the owner already typed something else.
    idle 20000 && no_draft && send_fixed continue && note "cleared and continued" || note "cleared, but \"continue\" was not sent"
    ;;
esac
exit 0
