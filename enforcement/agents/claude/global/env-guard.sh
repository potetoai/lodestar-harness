#!/usr/bin/env bash
# Env guard: stops an agent's call that would print, copy or lose a file that
# holds keys (.env, *.key, ...). For mistakes, not against an agent that hides a
# read. Criteria: plans/completed/env-guard.md.
#   env-guard.sh hook      PreToolUse and UserPromptSubmit hook (install.sh)
#   env-guard.sh session   SessionStart hook: says when the guard is off here
#   env-guard.sh names <file>        the variables of an environment file: set or empty
#   env-guard.sh add <file> <NAME>   an empty variable for the owner to fill in
#   env-guard.sh copy --from|--to <worktree>   environment files of another worktree
# Only a line that the owner types switches it: "tắt khóa env" (env guard off),
# "bật khóa env" (env guard on).
# env-guard.pl reads the calls. This file decides fast, without starting a
# program, for what cannot concern a secret file.
if [ "${1:-}" = session ] && { [ "${LODESTAR_SKIP_HOOKS:-}" = 1 ] || [ ! -s "${LODESTAR_INBOX:-${HOME:-}/.lodestar}/env-guard/off.txt" ]; }; then exit 0; fi # on everywhere
case ${1:-} in
  hook) ;;
  *) case ${BASH_SOURCE[0]} in */*|*\\*) exec perl "${BASH_SOURCE[0]%[/\\]*}/env-guard.pl" "$@" ;; *) exec perl ./env-guard.pl "$@" ;; esac ;;
esac
set -uo pipefail
LC_ALL=C
[ "${LODESTAR_SKIP_HOOKS:-}" != 1 ] || exit 0
here=${BASH_SOURCE[0]%[/\\]*}; [ "$here" != "${BASH_SOURCE[0]}" ] || here=.
shopt -s nocasematch

# Claude Code gives the input through a socket or a named pipe, so read the open
# input itself. read starts no program.
# It takes a pipe byte by byte, so cat gets the rest of a large input.
in= large=
IFS= read -r -d '' -n 102400 in || :
if [ ${#in} -ge 102400 ]; then large=1; in+=$(cat); fi

note() { echo "Lodestar env guard: $1, so this call was NOT checked." >&2; exit 1; }

# A name of a secret file, in a text without quotes. Wider than the rule: it only
# decides who looks closer.
names='\.(env|envrc|dev\.vars|pgpass|git-credentials|netrc|key|p8|p12|pfx|jks|keystore|pem)([^a-z0-9_]|$)|id_(rsa|dsa|ecdsa|ed25519)|credentials|service-account|env~[0-9]'

# What sends a call to the full check, and what the fallback looks at.
word='(^|[^a-z0-9_.-])'
closer="lodestar|env-guard|vercel.*pull|${word}(rg|xargs)[[:space:]]|grep.*[[:space:]](-[a-z]*r|--(recursive|deref|no-index|untracked))|findstr.*/s|-exec|recurse"
closer="$closer|${word}git[[:space:]].*(diff|show|log|stash|clean|worktree)|compose.*(config|convert)"
closer="$closer|${word}(rm|rmdir|rd|del|erase|ri|remove-item)[[:space:]](.*[[:space:]])?([-/][a-z]*[rs]|--rec)|-delete"
closer="$closer|${word}(get-childitem|gci|ls|dir)([[:space:]].*)?[|].*${word}(select-string|sls|get-content|gc|cat|type|copy-item|cpi|cp|move-item|mi|mv|remove-item|ri|rm|del)"
closer="$closer|env.guard|off\.txt|kh[^[:space:]]{1,12} env" # the switch (EG11)
reader="${word}(cat|tac|nl|bat|less|more|head|tail|[ef]?grep|rg|findstr|sed|g?awk|cut|sort|diff|strings|base64|xxd|od|hexdump|jq|yq|cp|mv|tee|truncate|curl|scp|get-content|gc|type|select-string|sls|copy-item|move-item|copy|move|cpi|mi|set-content|add-content|clear-content|out-file|sc|ac|clc|rm|unlink|shred|del|erase|ri|remove-item|source|\.)[[:space:]]|[<>]"

# plain <JSON text>: sets text, without quotes, escapes and the expressions
# process.env and import.meta.env; twice, with \ as / and with \ left out.
plain() {
  local a=${1//\\\\//} b=${1//\\\\/} c
  text=
  for c in "$a" "$b"; do
    c=${c//\\[nrtu]/ }; c=${c//[\\\"\'\`]/}
    c=${c//process.env/}; c=${c//import.meta.env/}
    text="$text $c "
  done
}

# deletes_left: is the delete guard on for the session's project or the current
# folder (EG3)? Read by hand, since git and perl may be what fails. An entry
# "git <folder>" is the common git folder, "dir <folder>" a folder without one.
deletes_left() {
  local list=${LODESTAR_INBOX:-$HOME/.lodestar}/delete-guard/on.txt dir top git line x at=pwd
  [ -s "$list" ] || return 1
  pwd -W >/dev/null 2>&1 && at='pwd -W' # Windows: C:/... as in the list
  for dir in "${CLAUDE_PROJECT_DIR:-.}" .; do
    dir=$(cd -P -- "$dir" 2>/dev/null && $at) || continue
    top=$dir git=
    while [ -n "$top" ] && [ ! -e "$top/.git" ]; do [[ $top == */* ]] || { top=; break; }; top=${top%/*}; done
    if [ -d "$top/.git" ]; then git=$top/.git
    elif [ -f "$top/.git" ]; then
      IFS= read -r x < "$top/.git" || :
      x=${x%$'\r'}; x=${x#gitdir: }; case $x in /*|?:*) ;; *) x=$top/$x ;; esac
      git=${x%/worktrees/*}
    fi
    [ -z "$git" ] || git=$(cd -P -- "$git" 2>/dev/null && $at)
    while IFS= read -r line || [ -n "$line" ]; do
      line=${line%$'\r'}
      case $line in
        'git '?*) [[ -z $git || ${line#git } != "$git" ]] || return 0 ;;
        'dir '?*) [[ $dir/ != "${line#dir }"/* ]] || return 0 ;;
      esac
    done < "$list"
  done
  return 1
}

# risky <text>: sets why when a part of the command is one that must not run
# unchecked (EG12). The parts are cut at line breaks and ; | & ( ).
risky() {
  local all=${1#*\"command\":} part off=
  all=${all//\\\\//}; all=${all//\\\"/ }; all=${all# }; all=${all#\"}; all=${all%%\"*} # the command, without the fields after it
  all=${all//\\[nr]/$'\n'}; all=${all//\\t/ }; all=${all//[\\\"\'\`]/}; all=${all//[;|&()]/$'\n'}
  local s='[[:space:]]' names_only='[[:space:]](-[a-zA-Z]*[lLcq][a-zA-Z]*|--(files|files-with-matches|files-without-match|name-only|count|count-matches|quiet|silent))([[:space:]]|$)'
  local no_values='[[:space:]](-q|--quiet|--services|--volumes|--images|--profiles|--networks|--hash)([[:space:]=]|$)' dry='[[:space:]](-[a-zA-Z]*n[a-zA-Z]*|--dry-run)([[:space:]]|$)' m
  why=
  while IFS= read -r part; do
    part=" $part "
    if [[ $part =~ ${word}rg$s || $part =~ grep$s(.*$s)?(-[a-z]*r|--(recursive|deref|directories=rec|no-index|untracked)|-d\ *recurse) ]]; then
      shopt -u nocasematch; m=; [[ $part =~ $names_only ]] && m=1; shopt -s nocasematch
      [ -n "$m" ] || { why='is a search of folders that prints lines'; return; }
    fi
    if [[ $part =~ findstr$s.*/s && ! $part =~ /[a-z]*m$s ]]; then why='is a search of folders that prints lines'; return; fi
    if [[ $part =~ $reader && $part == *[*?{[]* ]]; then why='reads or changes files by a wildcard'; return; fi
    if [[ $part =~ ${word}xargs$s && $part =~ $reader ]]; then why='reads files that another command names'; return; fi
    if [[ $part =~ compose$s(.*$s)?(config|convert)$s && ! $part =~ $no_values ]]; then why='prints the values of environment files'; return; fi
    m=
    if [[ $part =~ ${word}git$s(.*$s)?clean$s.*$s?-[a-z]*x && ! $part =~ $dry ]]; then m=1
    elif [[ $part =~ ${word}git$s(.*$s)?worktree$s+remove$s ]]; then m=1
    elif [[ $part =~ ${word}rm$s(.*$s)?(-[a-z]*r|--recursive) || $part =~ ${word}(rmdir|rd|del|erase|ri|remove-item)$s(.*$s)?[-/](s|r|rec[a-z]*)$s ]]; then m=1
    elif [[ $part =~ ${word}find$s.*-delete$s ]]; then m=1; fi
    if [ -n "$m" ]; then
      [ -n "$off" ] || { off=1; ! deletes_left || off=0; }
      [ "$off" = 0 ] || { why='deletes whole folders or ignored files'; return; }
    fi
  done <<<"$all"
  # PowerShell: the search is one part, the folders are another.
  if [[ $all =~ ${word}(select-string|sls|get-content|gc)$s && $all =~ $s-(r|rec[a-z]*|s)$s ]]; then why='is a search of folders that prints lines'; fi
}

# fallback <reason>: the guard cannot check the call (EG12).
fallback() {
  local rest why= w a
  if [ -n "$large" ]; then # cutting such a text takes minutes, a search in it does not
    if [[ $in =~ \"tool_name\"[[:space:]]*:[[:space:]]*\"(Read|Edit|Write)\" ]]; then
      [[ $in =~ \"file_path\"[[:space:]]*:[[:space:]]*\"([^\"]*) ]] && [[ ${BASH_REMATCH[1]} =~ $names ]] && why='names a file that may hold keys'
    elif [[ $in =~ $names || $in =~ $closer ]]; then why='may read or delete files that hold keys'; fi
    refuse_or_note "$1"
  fi
  rest=${in#*\"tool_input\"}
  case $in in
    *'"tool_name":"Read"'*|*'"tool_name":"Edit"'*|*'"tool_name":"Write"'*|*'"tool_name": "Read"'*|*'"tool_name": "Edit"'*|*'"tool_name": "Write"'*)
      rest=${rest#*\"file_path\":}; rest=${rest# }; rest=${rest#\"}; rest=${rest%%\"*}; plain "$rest" ;;
    *'"tool_name":"Grep"'*|*'"tool_name": "Grep"'*)
      plain "$rest"; [[ ! $rest =~ \"output_mode\":\ ?\"content ]] || why='is a search that prints lines' ;;
    *) plain "$rest"; risky "$rest" ;;
  esac
  a=$text; for w in example sample template; do a=${a//.env.$w/}; done; a=${a//.pub/_}
  if [[ $a =~ $names ]]; then why='names a file that may hold keys'; fi
  refuse_or_note "$1"
}
refuse_or_note() { # refuse_or_note <reason>: with why set the call must not run
  if [ -n "$why" ]; then
    echo "Lodestar env guard: blocked. $1, and the call $why. Repair the tool or use a simpler command; anything else still runs." >&2
    exit 2
  fi
  note "$1"
}

ask() { # the full check; the answer must come within 10 seconds
  local verdict=
  IFS= read -r -t 10 -d '' verdict < <({ printf '%s' "$in" | perl "$here/env-guard.pl" hook; printf '\0'; } 2>/dev/null) || verdict= # nothing in it may hold the hook's stderr
  case $verdict in
    PASS) exit 0 ;;
    BLOCK*) printf '%s\n' "${verdict#BLOCK}" >&2; exit 2 ;;
    NOTE*) note "${verdict#NOTE}" ;;
  esac
  fallback 'The guard could not read this call in time (perl or git fails or hangs, or the command is not complete)'
}

[ -n "$in" ] || note 'no input came from the runtime'
case $in in *'"hook_event_name":"UserPromptSubmit"'*|*'"hook_event_name": "UserPromptSubmit"'*) # the owner's lines (EG11)
  [[ $in == *env* ]] || exit 0
  printf '%s' "$in" | perl "$here/env-guard.pl" hook 2>/dev/null || echo 'Lodestar: the env guard could not read this message. If it was to switch the guard, nothing was switched.'
  exit 0 ;;
esac

# The end of the input: a cut one does not close its object.
end=${in:${#in}<20?0:${#in}-20}
while [[ $end == *[[:space:]] ]]; do end=${end%[[:space:]]}; done
[[ $end == *'}' ]] || fallback 'The input of this call was cut off'

[ -z "$large" ] || ask # what follows is slow on a large call
head=${in%%\"tool_input\"*}
[[ $head =~ \"tool_name\":\ ?\"([^\"]+)\" ]] || ask # written in another way: perl reads any JSON
tool=${BASH_REMATCH[1]}

case $tool in
  Read|Edit|Write)
    path=${in#*\"file_path\":}; [ "$path" != "$in" ] || ask
    path=${path# }; [[ $path == \"* ]] || ask; path=${path#\"}; path=${path%%\"*}
    path=${path//\\\\//}
    [[ $path != *\\* ]] || ask # a quote or another sign in the name
    short='~[0-9]'
    if [[ $path =~ $names || $path =~ $short || $path =~ env-guard/|off\.txt ]] || [ -L "$path" ]; then ask; fi
    exit 0 ;;
  Grep)
    [[ $in =~ \"output_mode\"[[:space:]]*:[[:space:]]*\"content\" ]] || exit 0
    ask ;;
  Bash|PowerShell|Monitor) ;;
  *) exit 0 ;;
esac

body=${in#*\"tool_input\"}; body=${body#*\{}
plain "$body"
[[ $text =~ $names ]] && ask
[[ $text =~ $closer ]] && ask
[[ $text =~ $reader ]] || exit 0
[[ $text == *[*?{[]* ]] && ask
# A link with a harmless name may lead to a secret file.
[ ${#text} -le 8000 ] || ask
text=${body//\\\\//}; text=${text//\\[nrt]/ }; text=${text//[\\\"\'\`<>()]/ }
set -f
base= last=
for w in $text; do
  w=${w%%[;|&)]*}
  if [ -n "$w" ]; then
    if [ -L "$w" ] || { [ -n "$base" ] && [ -L "$base/$w" ]; }; then ask; fi
    case $last in cd|pushd|set-location) case $w in /*|?:*) base=$w ;; *) base=${base:-.}/$w ;; esac ;; esac
  fi
  last=$w
done
exit 0
