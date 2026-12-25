#!/usr/bin/env bash
# Delete guard: stops an agent's delete or overwrite outside its own scratch
# folder, in projects where it is on. For mistakes, not against an agent that
# hides a delete. Criteria: plans/active/scratch-cleanup.md, section 4.
#   delete-guard.sh hook          PreToolUse and UserPromptSubmit hook (install.sh)
#   delete-guard.sh on            turn it on in this project; only the owner's typed line turns it off
#   delete-guard.sh ask <file>    list items for the owner's approval: <full path><tab><reason> per line
#   delete-guard.sh move <code>   move an approved list to the scratch trash
#   delete-guard.sh replay <folder>...   count what it would block in recorded sessions; runs nothing
# delete-guard.pl reads the commands. This file decides fast, without starting
# a program, for what holds no covered word.
set -uo pipefail
here=${BASH_SOURCE[0]%/*}; [ "$here" != "${BASH_SOURCE[0]}" ] || here=.
inbox=${LODESTAR_INBOX:-${HOME:-}/.lodestar}
if [ "${1:-}" != hook ]; then exec perl "$here/delete-guard.pl" "$@"; fi
[ "${LODESTAR_SKIP_HOOKS:-}" != 1 ] || exit 0

# Claude Code gives the input through a socket or a named pipe: opening
# /dev/stdin fails there, so read the open input itself. read starts no program.
in=
IFS= read -r -d '' in || :
# decode: fields split by \037; the text comes last, because it may hold anything.
decode() {
  # shellcheck disable=SC2016 -- jq variables
  printf '%s' "$in" | jq -j '[.hook_event_name, .tool_name, .cwd, .session_id,
    (.tool_input.file_path // .tool_input.notebook_path), (.tool_input.command // .prompt)] | map(. // "" | tostring) | join("\u001f")' 2>/dev/null
}
case $in in *'"hook_event_name":"UserPromptSubmit"'*|*'"hook_event_name": "UserPromptSubmit"'*)
  decode | perl "$here/delete-guard.pl" prompt
  exit 0 ;;
esac
[ -s "$inbox/delete-guard/on.txt" ] || exit 0 # off everywhere
# Nothing to judge. Blocking here would stop every call in every project, so
# it passes, with an error that Claude Code shows.
if [ -z "$in" ]; then echo "Lodestar delete guard: no input came from the runtime, so this call was NOT checked." >&2; exit 1; fi

shopt -s nocasematch
text=${in#*\"tool_input\"}
if [[ $in =~ \"tool_name\":\ ?\"(Edit|Write|NotebookEdit)\" ]]; then
  covered='delete-guard|ledger\.jsonl|scratch-roots|trash'
else
  # JSON escapes: \\ goes, \n is a space. Quotes go too, so r''m is rm.
  text=${text//\\\\/}; text=${text//\\[nrt]/ }; text=${text//\\u003e/>}
  # A redirect that replaces nothing is no covered word.
  if ! [[ $text =~ lodestar|ledger|trash|delete-guard|scratch-roots ]]; then text=${text//>>/}; fi
  for quiet in '> /dev/null' '>/dev/null' '>&1' '>&2' '> $null' '>$null'; do text=${text//"$quiet"/}; done
  text="${text//[\\\"\']/} ${text//[\\\"\']/ }"
  covered='>|(^|[^a-z0-9_])(rm|mv|cp|ln|tee|unlink|unlinkSync|shred|truncate|rmtree|rmSync|rmdirSync|remove|del|erase|rd|rmdir|robocopy)([^a-z0-9_]|$)'
  covered+='|-delete|--del|git.*[^a-z](clean|worktree|stash|reset|checkout|switch|restore|merge|rebase|cherry-pick|pull)([^a-z]|$)'
  cmd='(^|[^a-z0-9_])cmd([^a-z0-9_]|$)'
  if [[ $text =~ $cmd ]]; then covered+='|(^|[^a-z0-9_])(move|copy)([^a-z0-9_]|$)'; fi
  if [[ $in =~ \"tool_name\":\ ?\"PowerShell\" || $text =~ powershell|pwsh ]]; then
    covered+='|delete *\(|(clear|set)-content|(remove|move|copy|new)-item|out-file|tee-object|(^|[^a-z0-9_])(ri|clc|move|mi|copy|cpi|sc|ni)([^a-z0-9_]|$)'
  fi
fi
[[ $text =~ $covered ]] || exit 0

# The answer must come within 10 seconds, or the call is blocked.
verdict=
IFS= read -r -t 10 -d '' verdict < <(decode | perl "$here/delete-guard.pl" hook 2>/dev/null; printf '\0') || verdict=
case $verdict in
  PASS) exit 0 ;;
  BLOCK*) printf '%s\n' "${verdict#BLOCK}" >&2; exit 2 ;;
esac
echo "Lodestar delete guard: blocked. The guard could not check this call in time (jq, git or perl fails or hangs?), and it holds a word that can delete or overwrite. Repair the tool or use a simpler command; anything else still runs." >&2
exit 2
