#!/usr/bin/env bash
# Delete guard: stops an agent's delete or overwrite outside its own scratch
# folder, in projects where it is on. For mistakes, not against an agent that
# hides a delete. Criteria: plans/completed/scratch-cleanup.md, section 4.
#   delete-guard.sh hook          PreToolUse and UserPromptSubmit hook (install.sh)
#   delete-guard.sh on            turn it on in this project; only the owner's typed line turns it off
#   delete-guard.sh ask <file>    list items for the owner's approval: <full path><tab><reason> per line
#   delete-guard.sh move <code>   move an approved list to the scratch trash
#   delete-guard.sh allow <file>  list paths for the exception list, same lines as ask; the owner approves once
#   delete-guard.sh make <path>... -- <command>   run a command that makes listed paths, and record them
#   delete-guard.sh drop <path>...   move listed paths that make recorded to the scratch trash, without a question
#   delete-guard.sh exceptions [--all]   print the exception list
#   delete-guard.sh forget <path>    take a path off it
#   delete-guard.sh lint <file>...   show deletes in scripts that can take more than was meant; changes nothing
#   delete-guard.sh lint-hook     PostToolUse hook for Edit and Write (install.sh): the same for the lines just written
#   delete-guard.sh replay <folder>...   count what it would block in recorded sessions; runs nothing
# delete-guard.pl reads the commands. This file decides fast, without starting
# a program, for what holds no covered word.
case ${1:-} in
  hook|lint-hook) ;;
  prompt) echo "delete-guard.sh: only the hook reads the lines of the owner; nothing was done." >&2; exit 2 ;;
  *) # No variable is set before this: "make" hands the environment on as it came.
    case ${BASH_SOURCE[0]} in */*|*\\*) exec perl "${BASH_SOURCE[0]%[/\\]*}/delete-guard.pl" "$@" ;; *) exec perl ./delete-guard.pl "$@" ;; esac ;;
esac
set -uo pipefail
here=${BASH_SOURCE[0]%[/\\]*}; [ "$here" != "${BASH_SOURCE[0]}" ] || here=.
inbox=${LODESTAR_INBOX:-${HOME:-}/.lodestar}
[ "${LODESTAR_SKIP_HOOKS:-}" != 1 ] || exit 0

# Claude Code gives the input through a socket or a named pipe: opening
# /dev/stdin fails there, so read the open input itself. read starts no program.
in=
IFS= read -r -d '' in || :

# The lint is advice on a file that is already written: any doubt is silent.
if [ "$1" = lint-hook ]; then
  [ -s "$inbox/delete-guard/on.txt" ] && [ -n "$in" ] || exit 0
  shopt -s nocasematch
  wide='-delete|rmtree|(^|[^a-z0-9_])(rm|rmsync|rmdir|rmdirsync|remove-item|ri|rd|del|erase)([^a-z0-9_]|$)'
  # JSON writes a tab or a line break as \t or \n, right before the word, and
  # a backslash as two: \rm is there as \\rm.
  if [ ${#in} -le 102400 ]; then text=${in//\\\\/ }; text=${text//\\[nrt]/ }; [[ $text =~ $wide ]] || exit 0; fi
  # The lines this edit wrote: all, their numbers from the patch, or "find".
  # shellcheck disable=SC2016 -- jq variables
  fields='(.tool_response | if type == "object" then . else {} end) as $r | [.cwd, .tool_input.file_path,
    (if ($r.structuredPatch | type) == "array" and ($r.structuredPatch | length) > 0 then
       [$r.structuredPatch[] | reduce (.lines[]?) as $l ({n: .newStart, out: []};
         if $l[0:1] == "+" then .out += [.n] | .n += 1 elif $l[0:1] == "-" or $l[0:1] == "\\" then . else .n += 1 end) | .out[]] | map(tostring) | join(",")
     elif .tool_name == "Write" then (if $r.type == "update" then "" else "all" end) else "find" end),
    .tool_input.new_string] | map(. // "" | tostring) | join("\u001f")'
  verdict=
  IFS= read -r -t 5 -d '' verdict < <({ printf '%s' "$in" | jq -j "$fields" | perl "$here/delete-guard.pl" lint-hook; } 2>/dev/null; printf '\0') || verdict=
  case $verdict in FOUND*) printf '%s\n' "${verdict#FOUND}" >&2; exit 2 ;; esac
  exit 0
fi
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
# The word check below is slow on a large call, so that goes to the full check.
big= cut=
if [ ${#in} -gt 102400 ]; then big=big; else
  end=$in; while [[ $end == *[[:space:]] ]]; do end=${end%[[:space:]]}; done
  [[ $end == *'}' ]] || cut=1
fi
text=${in#*\"tool_input\"}
if [ -n "$big" ]; then covered=
elif [[ $in =~ \"tool_name\":\ ?\"(Edit|Write|NotebookEdit)\" ]]; then
  covered='delete-guard|ledger\.jsonl|scratch-roots|trash'
else
  # JSON escapes: \\ goes, \n is a space. Quotes go too, so r''m is rm.
  text=${text//\\\\/}; text=${text//\\[nrt]/ }; text=${text//\\u003e/>}
  # A redirect that replaces nothing is no covered word.
  if ! [[ $text =~ lodestar|ledger|trash|delete-guard|scratch-roots ]]; then text=${text//>>/}; fi
  for quiet in '> /dev/null' '>/dev/null' '>&1' '>&2' '> $null' '>$null'; do text=${text//"$quiet"/}; done
  text="${text//[\\\"\']/} ${text//[\\\"\']/ }"
  covered='delete-guard|>|(^|[^a-z0-9_])(rm|mv|cp|ln|tee|unlink|unlinkSync|shred|truncate|rmtree|rmSync|rmdirSync|remove|del|erase|rd|rmdir|robocopy)([^a-z0-9_]|$)'
  covered+='|-delete|--del|git.*[^a-z](clean|worktree|stash|reset|checkout|switch|restore|merge|rebase|cherry-pick|pull)([^a-z]|$)'
  cmd='(^|[^a-z0-9_])cmd([^a-z0-9_]|$)'
  if [[ $text =~ $cmd ]]; then covered+='|(^|[^a-z0-9_])(move|copy)([^a-z0-9_]|$)'; fi
  if [[ $in =~ \"tool_name\":\ ?\"PowerShell\" || $text =~ powershell|pwsh ]]; then
    covered+='|delete *\(|(clear|set)-content|(remove|move|copy|new)-item|out-file|tee-object|(^|[^a-z0-9_])(ri|clc|move|mi|copy|cpi|sc|ni)([^a-z0-9_]|$)'
  fi
fi
if [ -z "$big" ] && ! [[ $text =~ $covered ]]; then
  if [ -z "$cut" ]; then exit 0; fi
  echo "Lodestar delete guard: the input of this call was cut off, so it was NOT checked." >&2; exit 1
fi

# The answer must come within 10 seconds, or the call is blocked.
verdict=
IFS= read -r -t 10 -d '' verdict < <({ decode | perl "$here/delete-guard.pl" hook $big; } 2>/dev/null; printf '\0') || verdict=
case $verdict in
  PASS) exit 0 ;;
  BLOCK*) printf '%s\n' "${verdict#BLOCK}" >&2; exit 2 ;;
esac
echo "Lodestar delete guard: blocked. The guard could not check this call in time (jq, git or perl fails or hangs?), and it holds a word that can delete or overwrite, or is very large. Repair the tool or use a simpler command; anything else still runs." >&2
exit 2
