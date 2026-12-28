#!/usr/bin/env bash
# Env guard: stops an agent's call that would print, copy or lose a file that
# holds keys (.env, *.key, ...). For mistakes, not against an agent that hides a
# read. Criteria: plans/active/env-guard.md.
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
in=
IFS= read -r -d '' in || :

note() { echo "Lodestar env guard: $1, so this call was NOT checked." >&2; exit 1; }

# A name of a secret file, in a text without quotes. Wider than the rule: it only
# decides who looks closer.
names='\.(env|envrc|dev\.vars|pgpass|git-credentials|netrc|key|p8|p12|pfx|jks|keystore|pem)([^a-z0-9_]|$)|id_(rsa|dsa|ecdsa|ed25519)|credentials|service-account|env~[0-9]'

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

# fallback <reason>: the guard cannot check the call (EG12).
fallback() {
  plain "${in#*\"tool_input\"}"
  if [[ $text =~ $names ]]; then
    echo "Lodestar env guard: blocked. $1, and the call names a file that may hold keys. Repair the tool or use a simpler command; anything else still runs." >&2
    exit 2
  fi
  note "$1"
}

ask() { # the full check; the answer must come within 10 seconds
  local verdict=
  IFS= read -r -t 10 -d '' verdict < <({ printf '%s' "$in" | perl "$here/env-guard.pl" hook; } 2>/dev/null; printf '\0') || verdict=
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

head=${in%%\"tool_input\"*}
[[ $head =~ \"tool_name\":\ ?\"([A-Za-z]+)\" ]] || exit 0
tool=${BASH_REMATCH[1]}

case $tool in
  Read|Edit|Write)
    path=${in#*\"file_path\":}; [ "$path" != "$in" ] || exit 0
    path=${path# }; path=${path#\"}; path=${path%%\"*}
    [[ $path != *\\ && $path != *\\u* ]] || ask # a quote or another sign in the name
    path=${path//\\\\//}
    short='~[0-9]'
    if [[ $path =~ $names || $path =~ $short || $path =~ env-guard/|off\.txt ]] || [ -L "$path" ]; then ask; fi
    exit 0 ;;
  Grep)
    [[ $in =~ \"output_mode\":\ ?\"content\" ]] || exit 0
    ask ;;
  Bash|PowerShell|Monitor) ;;
  *) exit 0 ;;
esac

[ ${#in} -le 102400 ] || ask # what follows is slow on a large call
body=${in#*\"tool_input\"}; body=${body#*\{}
plain "$body"
[[ $text =~ $names ]] && ask
word='(^|[^a-z0-9_.-])'
closer="lodestar|env-guard|vercel.*pull|${word}(rg|xargs)[[:space:]]|grep.*[[:space:]](-[a-z]*r|--(recursive|deref|no-index|untracked))|findstr.*/s|-exec|-recurse"
closer="$closer|${word}git[[:space:]].*(diff|show|log|stash|clean|worktree)|compose.*(config|convert)"
closer="$closer|${word}(rm|rmdir|rd|del|erase|ri|remove-item)[[:space:]].*[[:space:]][-/][a-z]*[rs]|-delete"
closer="$closer|env.guard|off\.txt|kh[^[:space:]]{1,12} env" # the switch (EG11)
[[ $text =~ $closer ]] && ask
reader="${word}(cat|tac|nl|bat|less|more|head|tail|[ef]?grep|findstr|sed|g?awk|cut|sort|diff|strings|base64|xxd|od|hexdump|jq|yq|cp|mv|tee|truncate|curl|scp|get-content|gc|type|select-string|sls|copy-item|move-item|copy|move|cpi|mi|set-content|add-content|clear-content|out-file|sc|ac|clc)[[:space:]]|[<>]"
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
