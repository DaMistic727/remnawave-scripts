#!/usr/bin/env bash
# Two real generated scripts contend for the same installation lock.
# shellcheck disable=SC2034
. "$(cd "$(dirname "$0")" && pwd)/lib/harness.sh"
SUITE_NAME="backup-lock"
setup_sandbox
trap teardown_sandbox EXIT

if ! command -v flock >/dev/null 2>&1; then
    # macOS has flock(2) but no command-line wrapper.
    cat > "$SANDBOX/bin/flock" <<'STUB'
#!/usr/bin/env bash
exec perl -MFcntl=:flock -e 'open my $fd, ">&=$ARGV[0]" or die $!; exit !flock $fd, LOCK_EX|LOCK_NB;' "$2"
STUB
    chmod +x "$SANDBOX/bin/flock"
fi

cat > "$SANDBOX/bin/docker" <<'STUB'
#!/usr/bin/env bash
case "$1" in
    ps) echo remnawave-db ;;
    exec)
        if [ "${HOLD_BACKUP:-0}" = "1" ]; then
            touch "$SANDBOX/started"
            for _ in {1..100}; do
                [ -f "$SANDBOX/release" ] && break
                sleep 0.05
            done
            [ -f "$SANDBOX/release" ] || exit 1
        else
            touch "$SANDBOX/second-dump"
        fi
        echo 'CREATE TABLE example (id int);' ;;
    *) exit 1 ;;
esac
STUB
cat > "$SANDBOX/bin/curl" <<'STUB'
#!/usr/bin/env bash
cat >/dev/null
while [ "$#" -gt 1 ]; do
    if [ "$1" = -o ]; then
        printf '{"ok":true}\n' > "$2"
        exit
    fi
    shift
done
exit 1
STUB
chmod +x "$SANDBOX/bin/"{docker,curl}
printf 'services: {}\n' > "$SANDBOX/docker-compose.yml"
printf 'POSTGRES_USER=postgres\nPOSTGRES_DB=postgres\nPOSTGRES_PASSWORD=fixture\n' > "$SANDBOX/.env"
printf '3\n%s\n2\n123:fixture\n-123\n\n' "$SANDBOX" | bash "$REPO_ROOT/remnawave-backup.sh" >/dev/null || exit 1

HOLD_BACKUP=1 bash "$SANDBOX/backup.sh" > "$SANDBOX/first.log" 2>&1 &
first_pid=$!
for _ in {1..100}; do
    [ -f "$SANDBOX/started" ] && break
    sleep 0.05
done

OUT=$(bash "$SANDBOX/backup.sh" 2>&1)
RC=$?
it "parallel backup exits before taking a second dump"
if [ -f "$SANDBOX/started" ] && [ "$RC" -eq 1 ] && [ ! -e "$SANDBOX/second-dump" ]; then pass
else fail "rc=$RC" "$OUT"; fi
touch "$SANDBOX/release"
it "the first backup completes"
wait "$first_pid"
assert_rc "$?" 0
it "the lock is available again after the first backup exits"
bash "$SANDBOX/backup.sh" >/dev/null 2>&1
assert_rc "$?" 0
finish_suite
