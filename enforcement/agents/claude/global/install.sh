#!/usr/bin/env bash
# Register check-readiness.sh in ~/.claude/settings.json: on SessionStart, and
# on UserPromptSubmit (--prompt) so the readiness gate sits next to every
# owner message. Register context-nudge.sh on PostToolUse, and auto-clear.sh
# (does nothing until switched on) on Stop and SessionStart, and scratch.sh
# (its sweep deletes trashed scratch folders that are due; its session gives all
# commands of the session a temp folder in scratch) on SessionStart, and
# delete-guard.sh (does nothing in a project where it is off) on PreToolUse and
# UserPromptSubmit, and its lint on PostToolUse for Edit and Write, and
# env-guard.sh (keeps the content of files that hold keys out of the session) on
# PreToolUse, UserPromptSubmit and SessionStart, and keeper-check.sh (silent on a
# machine without the key keeper) on SessionStart. Writes to $CLAUDE_SETTINGS, else to the profile in use
# ($CLAUDE_CONFIG_DIR), else to ~/.claude. Drops entries for
# these scripts at another path (the folder moved or was renamed). Keeps every
# other setting and hook. Backs up the file first.
# Safe to re-run.
set -euo pipefail
here=$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })
settings=${CLAUDE_SETTINGS:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json}
base="bash \"$here/check-readiness.sh\""
nudge="bash \"$here/context-nudge.sh\""
clear="bash \"$here/auto-clear.sh\""
sweep="bash \"$here/scratch.sh\" sweep"
temp="bash \"$here/scratch.sh\" session"
guard="bash \"$here/delete-guard.sh\" hook"
lint="bash \"$here/delete-guard.sh\" lint-hook"
envguard="bash \"$here/env-guard.sh\" hook"
envstart="bash \"$here/env-guard.sh\" session"
keeper="bash \"$here/keeper-check.sh\""

mkdir -p "$(dirname "$settings")"
[ -f "$settings" ] || echo '{}' > "$settings"
jq -es 'length == 1 and (.[0] | type == "object")' "$settings" >/dev/null 2>&1 ||
  { echo "Not installed: $settings is empty or not valid JSON. It was not changed; repair it first." >&2; exit 1; }
new=$(jq --arg s "$base" --arg p "$base --prompt" --arg n "$nudge" --arg k "$clear" --arg ks "$clear --started" --arg w "$sweep" --arg t "$temp" --arg g "$guard" --arg l "$lint" --arg e "$envguard" --arg es "$envstart" --arg kc "$keeper" '
  def add($ev; $c; $group; $limit): if ([.hooks[$ev][]?.hooks[]?.command] | index($c)) != null then .
    else .hooks[$ev] = ((.hooks[$ev] // []) + [$group + {hooks: [{type: "command", command: $c, timeout: $limit}]}]) end;
  def add($ev; $c; $group): add($ev; $c; $group; 30);
  def stale($c): ($c | test("(check-readiness|context-nudge|auto-clear)\\.sh\"( --prompt| --started)?$|/claude/global/scratch\\.sh\" (sweep|session)$|/claude/global/delete-guard\\.sh\" (lint-)?hook$|/claude/global/env-guard\\.sh\" (hook|session)$|/claude/global/keeper-check\\.sh\"$")) and ([$s, $p, $n, $k, $ks, $w, $t, $g, $l, $e, $es, $kc] | index($c)) == null;
  # An older installation has another matcher: that entry goes, the new one comes.
  def tools($c; $m): (if .hooks.PreToolUse then .hooks.PreToolUse |= (map(if .matcher == $m then . else .hooks |= map(select(.command != $c)) end) | map(select(.hooks | length > 0))) else . end)
    | add("PreToolUse"; $c; {matcher: $m});
  .hooks |= (if . == null then . else map_values(map(.hooks |= map(select(stale(.command // "") | not))) | map(select(.hooks | length > 0))) end)
  | add("SessionStart"; $s; {}) | add("UserPromptSubmit"; $p; {}) | add("PostToolUse"; $n; {matcher: "*"}) | add("PostToolUse"; $l; {matcher: "Edit|Write"})
  | add("Stop"; $k; {}) | add("SessionStart"; $ks; {}) | add("SessionStart"; $w; {}) | add("SessionStart"; $t; {}; 15)
  | tools($g; "Bash|PowerShell|Monitor|Edit|Write|NotebookEdit") | add("UserPromptSubmit"; $g; {})
  | tools($e; "Read|Grep|Edit|Write|Bash|PowerShell|Monitor") | add("UserPromptSubmit"; $e; {}) | add("SessionStart"; $es; {}) | add("SessionStart"; $kc; {})' "$settings" | tr -d '\r')
if [ "$new" = "$(jq . "$settings" | tr -d '\r')" ]; then
  echo "Already installed in $settings"
  exit 0
fi
cp "$settings" "$settings.bak"
printf '%s\n' "$new" > "$settings"
echo "Installed in $settings. Backup: $settings.bak"
