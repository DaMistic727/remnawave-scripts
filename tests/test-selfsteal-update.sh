#!/usr/bin/env bash
# shellcheck disable=SC2034
. "$(cd "$(dirname "$0")" && pwd)/lib/harness.sh"
SUITE_NAME="selfsteal-update"
setup_sandbox
trap teardown_sandbox EXIT

awk '
    /^(update_script|install_selfsteal_script_update)\(\) \{$/ { inside=1 }
    inside { print }
    inside && /^}$/ { inside=0 }
' "$REPO_ROOT/selfsteal.sh" > "$SANDBOX/functions.sh"

installed="$SANDBOX/selfsteal"
printf '#!/usr/bin/env bash\nSCRIPT_VERSION="2.12.0"\n' > "$SANDBOX/old.sh"
cp "$SANDBOX/old.sh" "$installed"

run_update() {
    TMPDIR="$SANDBOX" bash -c '
        . "$1"
        WHITE="" GRAY="" GREEN="" YELLOW="" RED="" NC=""
        APP_NAME=${SANDBOX##*/}
        UPDATE_URL=https://example.invalid/selfsteal.sh
        curl() {
            while [ "$#" -gt 1 ]; do
                if [ "$1" = -o ]; then
                    cat "$SANDBOX/incoming.sh" > "$2"
                    return
                fi
                shift
            done
            return 1
        }
        mv() {
            [ "${STUB_SWAP_FAIL:-0}" != 1 ] || return 1
            command mv "$@"
        }
        update_script "${STUB_EXPECTED_VERSION:-}" <<< n
    ' "$installed" "$SANDBOX/functions.sh"
}

printf '#!/usr/bin/env bash\nSCRIPT_VERSION="2.12.1"\nif true; then\n' > "$SANDBOX/incoming.sh"
OUT=$(run_update 2>&1); RC=$?
it "selfsteal rejects a truncated update and preserves the installed script"
if [ "$RC" -eq 1 ] && cmp -s "$installed" "$SANDBOX/old.sh"; then pass
else fail "rc=$RC" "$OUT"; fi

cp "$SANDBOX/old.sh" "$installed"
printf '#!/usr/bin/env bash\nSCRIPT_VERSION="2.12.1"\nexit 0\n' > "$SANDBOX/incoming.sh"
OUT=$(STUB_SWAP_FAIL=1 run_update 2>&1); RC=$?
it "selfsteal reports an installation failure and keeps the previous script"
if [ "$RC" -eq 1 ] && cmp -s "$installed" "$SANDBOX/old.sh"; then pass
else fail "rc=$RC" "$OUT"; fi

OUT=$(run_update 2>&1); RC=$?
it "selfsteal installs a valid update as an executable"
if [ "$RC" -eq 0 ] && [ -x "$installed" ] && cmp -s "$installed" "$SANDBOX/incoming.sh"; then pass
else fail "rc=$RC" "$OUT"; fi

cp "$SANDBOX/old.sh" "$installed"
OUT=$(STUB_EXPECTED_VERSION=2.12.2 run_update 2>&1); RC=$?
it "selfsteal preserves the installed file if the downloaded version differs from the accepted offer"
if [ "$RC" -eq 1 ] && cmp -s "$installed" "$SANDBOX/old.sh"; then pass
else fail "rc=$RC" "$OUT"; fi

source_options=$(awk '/^SCRIPT_URL=/{inside=1} /^# Only enable strict mode/{exit} inside' "$REPO_ROOT/selfsteal.sh")
it "selfsteal sends update checks and downloads to the explicitly selected source"
OUT=$(bash -c "$source_options"$'\nprintf "%s" "$UPDATE_URL"' _ --source https://example.invalid/selfsteal.sh)
assert_eq "$OUT" https://example.invalid/selfsteal.sh
finish_suite
