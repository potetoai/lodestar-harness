#!/usr/bin/env bash
# Opt-in, Claude Code in an Orca terminal only: when a task is done, at the
# latest after the 200k reminder (context-nudge.sh), the session clears itself
# and goes on from the handoff.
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

# Claude Code's grey suggestion in the input box reads exactly like typed text
# in Orca, so it would hold every clear: "on" turns it off, "off" gives it back.
# The flag file lists the settings files that "on" changed.
edit() { cp "$1" "$1.bak-auto-clear" && jq "$2" "$1" > "$1.tmp" && mv "$1.tmp" "$1"; }

case ${1:-} in
  on)
    command -v orca >/dev/null || { echo "orca is not on the PATH; auto-clear stays off." >&2; exit 1; }
    mkdir -p "$(dirname "$flag")"
    changed=$(cat "$flag" 2>/dev/null)
    # Without the hooks the agent would announce a clear that never comes.
    for s in "${CLAUDE_SETTINGS:-$HOME/.claude/settings.json}" ${CLAUDE_CONFIG_DIR:+"${CLAUDE_CONFIG_DIR//\\//}/settings.json"}; do
      CLAUDE_SETTINGS=$s bash "$(dirname "$self")/install.sh" || exit 1
      if jq -e '.promptSuggestionEnabled != false' "$s" >/dev/null; then
        edit "$s" '.promptSuggestionEnabled = false' || exit 1
        changed+=${changed:+$'\n'}$s
      fi
      [ -z "$CLAUDE_SETTINGS" ] || break
    done
    printf '%s\n' "$changed" > "$flag" && echo "Auto-clear is on (Orca terminals only; sessions started from now on). Prompt suggestions are off."; exit ;;
  off)
    if [ -f "$flag" ]; then
      while IFS= read -r s; do
        [ -f "$s" ] && edit "$s" 'if .promptSuggestionEnabled == false then del(.promptSuggestionEnabled) else . end'
      done < "$flag"
    fi
    rm -f "$flag" && echo "Auto-clear is off."; exit ;;
  status)
    [ -f "$flag" ] && echo on || echo off
    # This terminal's own outcome; outside one, the latest of all terminals.
    last=$flag.last-$handle
    [ -n "$handle" ] && [ -f "$last" ] || last=$flag.last
    [ ! -f "$last" ] || cat "$last"
    exit 0 ;;
esac

[ "$LODESTAR_SKIP_HOOKS" = "1" ] && exit 0
[ -f "$flag" ] || exit 0
[[ $handle =~ ^[A-Za-z0-9_-]+$ ]] || exit 0
command -v orca >/dev/null && command -v jq >/dev/null || exit 0
pending=$flag.pending-$handle
stamp=$flag.session-$handle   # the session this terminal runs now

note() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M')" "$*" | tee "$flag.last-$handle" > "$flag.last"; }
send_fixed() {
  case $1 in clear) set -- /clear ;; continue) set -- continue ;; *) return 1 ;; esac
  # Git Bash would turn /clear into a Windows path.
  MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' orca terminal send --terminal "$handle" --text "$1" --enter --json 2>/dev/null |
    jq -e '.ok == true' >/dev/null
}
idle() { orca terminal wait --terminal "$handle" --for tui-idle --timeout-ms "$1" --json 2>/dev/null | jq -e '.ok == true and .result.wait.satisfied == true' >/dev/null; }
# The owner has text in the input box: never add to it or send it. A screen
# Orca could not render tells nothing about the box. With "marked", the marker
# must also be on the screen: this terminal still shows the message that ended.
screen_ok() {
  orca terminal read --terminal "$handle" --screen --json 2>/dev/null | jq -e --arg m "${1:+$marker}" '
    .ok == true and (.result.terminal | .source == "screen" and (.draft // "") == ""
      and ($m == "" or any(.tail[]?; gsub("^[\\s●]+|\\s+$"; "") == $m)))' >/dev/null
}
same_session() { [ "$(cat "$stamp" 2>/dev/null)" = "$1" ]; }
# The last message of the conversation is the agent's, and its last line is
# the marker. A new owner message or a Stop hook that sent the agent back to
# work comes after it. Prints "ended" once Claude Code has closed the turn (its
# turn_duration record, written after the last Stop hook), "closing" before
# that, "no" for anything else. Orca calls the terminal idle while Stop hooks
# still run; a /clear typed then waits in the queue until they are done.
turn_state() {
  tail -n 200 "$1" | jq -Rrn --arg m "$marker" '
    [inputs | fromjson? | objects | select(.type == "user" or .type == "assistant" or .subtype == "turn_duration")]
    | (map(select(.type != "system")) | last) as $said
    | if $said.type != "assistant" then "no"
      elif ([$said.message.content[]? | select(.type == "text") | .text] | last // "" | gsub("\\s+$"; "") | split("\n") | last) != $m then "no"
      elif last.type == "system" then "ended" else "closing" end' 2>/dev/null |
    tr -d '\r'
}
# The handoff belongs to the last reminder. The reminder comes back every 10k
# tokens, also right after the very call that wrote the handoff, so one written
# up to 5 minutes before it counts too. It is also at most 30 minutes old: a
# later task may have had no reminder of its own. A turn that a Stop hook sent
# back to work after its marker is measured by the reminder of its first stop
# (the third file): the fix brings reminders of its own, and minutes may pass.
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }
handoff_fresh() {
  local h r
  [ -s "$1" ] && h=$(mtime "$1") || return 1
  [ "$h" -ge $(($(date +%s) - 1800)) ] || return 1
  r=$(cat "$3" 2>/dev/null)
  [[ $r =~ ^[0-9]+$ ]] || r=$(mtime "$2") || return 0   # no reminder yet
  [ "$h" -ge $((r - 300)) ]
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
    # The session that ends a turn is the one this terminal runs. A nested
    # "claude -p" inherits the handle and stamped itself when it started.
    printf '%s\n' "$session" > "$stamp"
    reminded=$reminder_dir/$reminder_key-context-last
    handoff=${CLAUDE_PROJECT_DIR:-.}/.ai/handoff.md
    first=$reminder_dir/$reminder_key-context-stop   # see handoff_fresh
    ended=
    jq -e --arg m "$marker" '.last_assistant_message // "" | strings | gsub("\\s+$"; "") | split("\n") | last == $m' <<<"$input" >/dev/null 2>&1 && ended=1
    asked=$reminder_dir/$reminder_key-handoff-asked
    if ! jq -e '.stop_hook_active == true' <<<"$input" >/dev/null 2>&1; then
      rm -f "$first" "$asked"
      if [ -n "$ended" ]; then
        mkdir -p "$reminder_dir" 2>/dev/null   # no reminder has made it yet
        { mtime "$reminded" || echo 0; } > "$first"
      fi
    fi
    # Only after a reminder, or when the message itself ends with the marker;
    # the worker checks the rest and notes why it held.
    [ -f "$reminded" ] || [ -n "$ended" ] || exit 0
    mkdir -p "$reminder_dir" 2>/dev/null
    # The worker would hold without a word: send the agent back to write the
    # handoff, once per turn. If it is still not there, the owner is told.
    if [ -n "$ended" ] && ! handoff_fresh "$handoff" "$reminded" "$first"; then
      if reminder_create "$asked"; then
        jq -nc --arg h "$handoff" --arg m "$marker" '{decision: "block", reason: ("Lodestar: this session was not cleared: \($h) is missing, or older than 30 minutes or than the last reminder. Overwrite it now with the current state and next step (also when nothing changed), then end your message again with this exact last line, alone: " + $m)}'
        exit 0
      fi
      jq -nc '{systemMessage: "Lodestar: the session did not clear itself, the handoff is not up to date. Type /clear, then \"continue\"."}'
    fi
    detach --send-clear "$transcript" "$session" "$reminder_dir/$reminder_key-auto-cleared" "$handoff" "$reminded" "$first"
    ;;
  --send-clear)
    # Other Stop hooks may still run (a full verify takes minutes).
    sleep "$wait_s"
    idle 540000 || { note "not cleared: the terminal did not become idle"; exit 0; }
    sleep "$wait_s"
    until=$(($(date +%s) + ${LODESTAR_AUTO_CLEAR_TURN_WAIT:-900}))
    while state=$(turn_state "$2"); [ "$state" = closing ]; do
      [ "$(date +%s)" -lt "$until" ] || { note "not cleared: the checks at the end of the turn did not finish"; exit 0; }
      sleep 1
    done
    [ "$state" = ended ] || { note "not cleared: the agent did not end with the marker, or a new turn started"; exit 0; }
    # A message the owner sent meanwhile starts its turn right after this one.
    sleep "$wait_s"
    handoff_fresh "$5" "$6" "$7" || { note "not cleared: no handoff written for this task or the last reminder"; exit 0; }
    screen_ok marked || { note "not cleared: text in the input box, or the screen could not be read"; exit 0; }
    same_session "$3" || { note "not cleared: the terminal runs another session now"; exit 0; }
    [ "$(turn_state "$2")" = ended ] || { note "not cleared: a new turn started"; exit 0; }
    [ -f "$flag" ] || exit 0
    # One clear per session: each stop of a turn starts its own worker.
    ( set -C; : > "$4" ) 2>/dev/null || exit 0
    date +%s > "$pending"
    send_fixed clear || { rm -f "$pending"; note "not cleared: Orca refused the input"; }
    ;;
  --started)
    { IFS= read -r source && IFS= read -r session && IFS= read -r transcript; } < <(jq -r '.source // "", .session_id // "", .transcript_path // ""' 2>/dev/null | tr -d '\r')
    printf '%s\n' "$session" > "$stamp"   # stops a worker that waits for the former session
    [ "$source" = clear ] && [ -f "$pending" ] || exit 0
    at=$(cat "$pending"); rm -f "$pending"
    # An old mark is from a /clear that never ran; this one is the owner's.
    [[ $at =~ ^[0-9]+$ ]] && [ $(($(date +%s) - at)) -le 120 ] || { note "cleared, but \"continue\" was not sent: the clear came too late"; exit 0; }
    detach --send-continue "$transcript" "$session"
    ;;
  --send-continue)
    sleep "$wait_s"
    # Not idle, or an answer already there: the owner typed something else.
    idle 20000 && ! grep -qs '"type":"assistant"' "$2" && screen_ok && same_session "$3" && send_fixed continue && note "cleared and continued" || note "cleared, but \"continue\" was not sent"
    ;;
esac
exit 0
