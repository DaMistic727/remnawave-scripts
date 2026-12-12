#!/usr/bin/env bash
# Simulate Telegram upload timeout through the generated standalone backup.
# shellcheck disable=SC2034
. "$(cd "$(dirname "$0")" && pwd)/lib/harness.sh"
SUITE_NAME="backup-delivery"
setup_sandbox
trap teardown_sandbox EXIT

cat > "$SANDBOX/bin/docker" <<'STUB'
#!/usr/bin/env bash
case "$1" in
    ps) echo remnawave-db ;;
    exec) echo 'CREATE TABLE example (id int);' ;;
    *) exit 1 ;;
esac
STUB
cat > "$SANDBOX/bin/curl" <<'STUB'
#!/usr/bin/env bash
cat >/dev/null
touch "$SANDBOX/upload-attempted"
connect='' total='' output=''
while [ "$#" -gt 0 ]; do
    case "$1" in
        --connect-timeout) connect="$2"; shift ;;
        --max-time) total="$2"; shift ;;
        -o) output="$2"; shift ;;
    esac
    shift
done
if [ "${connect:-0}" -gt 0 ] && [ "${total:-0}" -gt 0 ]; then
    exit 28
fi
printf '{"ok":true}\n' > "$output"
STUB
chmod +x "$SANDBOX/bin/"{docker,curl}
printf 'services: {}\n' > "$SANDBOX/docker-compose.yml"
printf 'POSTGRES_USER=postgres\nPOSTGRES_DB=postgres\nPOSTGRES_PASSWORD=fixture\n' > "$SANDBOX/.env"
printf '3\n%s\n2\n123:fixture\n-123\n\n' "$SANDBOX" | bash "$REPO_ROOT/remnawave-backup.sh" >/dev/null || exit 1

OUT=$(bash "$SANDBOX/backup.sh" 2>&1)
RC=$?
it "Telegram delivery has both deadlines and a timed-out upload keeps the archive"
archives=("$SANDBOX"/backups/backup_*.tar.gz)
if [ "$RC" -eq 1 ] && [ -s "${archives[0]}" ]; then pass; else fail "rc=$RC" "$OUT"; fi

rm -f -- "$SANDBOX/upload-attempted" "$SANDBOX"/backups/backup_*.tar.gz
printf '#!/bin/sh\nprintf "50\\t%%s\\n" "$2"\n' > "$SANDBOX/bin/du"
cat > "$SANDBOX/bin/split" <<'STUB'
#!/usr/bin/env bash
printf 'partial chunk' > "${4}aa"
exit 1
STUB
chmod +x "$SANDBOX/bin/"{du,split}
OUT=$(bash "$SANDBOX/backup.sh" 2>&1); RC=$?
it "split failure retains the complete archive and skips Telegram"
archives=("$SANDBOX"/backups/backup_*.tar.gz)
if [ "$RC" -eq 1 ] && [ -s "${archives[0]}" ] && [ ! -e "$SANDBOX/upload-attempted" ]; then pass
else fail "rc=$RC" "$OUT"; fi
finish_suite
