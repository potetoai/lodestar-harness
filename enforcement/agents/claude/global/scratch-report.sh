#!/usr/bin/env bash
# Weekly list of files that agents left outside the scratch folders, for the
# owner. It reads the session records and the projects of projects.txt, and
# deletes nothing. Criteria: plans/completed/scratch-cleanup.md, section 5.
#   scratch-report.sh make      write ~/.lodestar/scratch-report.txt now
#   scratch-report.sh session   called by check-readiness.sh in the Lodestar repository:
#                               show a finished report once, start "make" when one is due
# scratch-report.pl does the work; delete-guard.pl holds the readers it uses.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) || exit 1
case ${1:-} in
  make) exec perl "$here/delete-guard.pl" scratch-report make ;;
  session) ;;
  # The background run: silent, and only when a report is still due.
  if-due) exec perl "$here/delete-guard.pl" scratch-report make if-due ;;
  *) echo "usage: scratch-report.sh make | session" >&2; exit 2 ;;
esac
[ "${LODESTAR_SKIP_HOOKS:-}" != 1 ] || exit 0
inbox=${LODESTAR_INBOX:-${HOME:-}/.lodestar}
[ -d "$inbox" ] || exit 0
perl "$here/delete-guard.pl" scratch-report session 2>/dev/null
[ $? = 3 ] || exit 0
# The background shell itself must not keep the output of the hook open.
{ ( cd / && exec nohup bash "$here/scratch-report.sh" if-due ) </dev/null >> "$inbox/scratch-report.log" 2>&1 & } 2>/dev/null
exit 0
