#!/usr/bin/env bash
# shellcheck disable=SC2034
. "$(cd "$(dirname "$0")" && pwd)/lib/harness.sh"
SUITE_NAME=xray-release-api
setup_sandbox
trap teardown_sandbox EXIT

colorized_echo() { :; }
curl() {
    case "${STUB_REQUEST:-}" in
        timeout) return 28 ;;
        forbidden)
            [[ " $* " != *' -fsSL '* ]] || return 22
            printf '{"message":"API rate limit exceeded"}\n'
            ;;
        tagged) printf '{"tag_name":"v1.2.3"}\n' ;;
        list)
            if [[ "$*" == *" --connect-timeout "* && "$*" == *" --max-time "* ]]; then
                return 28
            fi
            printf '[\n{"tag_name": "v1.2.3",\n"prerelease": false}\n]\n'
            ;;
    esac
}

for script in remnanode.sh remnanode-xray-update.sh; do
    eval "$(awk '
        /^[[:blank:]]*(validate_version|fetch_versions)\(\) \{$/ {
            end=$0; sub(/[^[:blank:]].*/, "", end); end=end "}"; inside=1
        }
        inside { print }
        inside && $0 == end { inside=0 }
    ' "$REPO_ROOT/$script")"

    it "$script does not validate a version after a network failure"
    assert_eq "$(STUB_REQUEST='timeout' validate_version v1.2.3)" invalid
    it "$script rejects the GitHub rate-limit response"
    assert_eq "$(STUB_REQUEST=forbidden validate_version v1.2.3)" invalid
    it "$script accepts a successful response for the requested tag"
    assert_eq "$(STUB_REQUEST=tagged validate_version v1.2.3)" valid
    it "$script applies deadlines to release listing"
    STUB_REQUEST=list fetch_versions false > "$SANDBOX/fetch.log" 2>&1
    assert_rc "$?" 1
done
finish_suite
