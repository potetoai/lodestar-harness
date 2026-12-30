#!/usr/bin/env bash
# SessionStart: the check of the key keeper in the agent's session (KK2 c): a saved login or
# administrator rights would get around the keeper. Silent without a keeper and when all is well.
# Its output reaches the agent, which tells the owner. Never stops the session.
folder=${ProgramFiles:-${PROGRAMFILES:-}}
if [ -z "$folder" ]; then
  case $(uname -s) in MINGW*|MSYS*|CYGWIN*) echo 'Key keeper: not checked, the folder of the programs is not known. Tell the owner, and send the keeper no request.' ;; esac
  exit 0
fi
[ -d "$folder/LodestarKeeper" ] || exit 0
client="$(cd "$(dirname "$0")/../../../keeper/client" 2>/dev/null && { pwd -W 2>/dev/null || pwd; })/ask.mjs"
if ! command -v node >/dev/null 2>&1; then
  echo 'Key keeper: not checked, node is missing. Tell the owner, and send the keeper no request.'
  exit 0
fi
out=$(node "$client" check 2>&1 </dev/null) && exit 0
printf '%s\n' "${out:-Key keeper: not checked. Tell the owner, and send the keeper no request.}"
exit 0
