#!/usr/bin/env bash
# shellcheck disable=SC2034
. "$(cd "$(dirname "$0")" && pwd)/lib/harness.sh"
SUITE_NAME="backup-utc"

before=$(date -u '+%Y-%m-%d %H:%M')
stamp=$(TZ=UTC+11 bash -c '
    eval "$(awk "/^BACKUP_DATE=/{print; exit}" "$1")"
    printf "%s" "$BACKUP_DATE"
' _ "$REPO_ROOT/remnawave-backup.sh")
after=$(date -u '+%Y-%m-%d %H:%M')

it "Telegram backup caption reports real UTC when the host uses another timezone"
if [[ "$stamp" == *" UTC" ]] && { [ "${stamp%:*}" = "$before" ] || [ "${stamp%:*}" = "$after" ]; }; then pass
else fail "expected UTC minute $before or $after" "$stamp"; fi
finish_suite
