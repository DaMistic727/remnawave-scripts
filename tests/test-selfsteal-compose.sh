#!/usr/bin/env bash
# shellcheck disable=SC2034
. "$(cd "$(dirname "$0")" && pwd)/lib/harness.sh"
SUITE_NAME=selfsteal-compose
setup_sandbox
trap teardown_sandbox EXIT

eval "$(awk '
    /^(compose_service_shm|check_shm_in_compose|uncomment_shm_volume|add_shm_volume_to_compose|configure_remnanode_socket)\(\) \{$/ { inside=1 }
    inside { print }
    inside && /^}$/ { inside=0 }
' "$REPO_ROOT/selfsteal.sh")"

COMPOSE_FILE="$SANDBOX/docker-compose.yml"
USE_SOCKET=true
SOCKET_PATH=/dev/shm/nginx.sock
CYAN='' GRAY='' WHITE='' GREEN='' YELLOW='' NC=''
cat > "$COMPOSE_FILE" <<'YAML'
services:
  helper:
    image: alpine:3.22
    volumes:
      - /dev/shm:/dev/shm
  node:
    image: remnawave/node:3
    restart: always
    volumes:
      - data:/data
volumes:
  data:
YAML
cp "$COMPOSE_FILE" "$SANDBOX/original"

log_info() { :; }
log_success() { :; }
log_warning() { :; }
log_error() { :; }
check_container_shm_volume() { return 1; }
# Upstream detection, used to drive the previous flow without a real /opt.
detect_remnanode_installation() { printf '%s\n' "$SANDBOX"; }
sleep() { :; }
docker() {
    case "$1 $2" in
        "ps --format") echo remnanode-fixture; return ;;
        "inspect --format")
            printf 'node|fixture|%s|%s|remnawave/node:3\n' "$SANDBOX" "$COMPOSE_FILE"
            return ;;
    esac
    [ "$1" = compose ] || return 1
    shift
    printf '%s\n' "$*" >> "$DOCKER_LOG"
    if [[ " $* " == *" up -d "* ]] && [ "${STUB_FAIL_RECREATE:-0}" = "1" ] && [ ! -e "$SANDBOX/recreate-failed" ]; then
        touch "$SANDBOX/recreate-failed"
        return 1
    fi
    if [[ " $* " == *" config "* ]]; then
        [ "${STUB_INVALID_CONFIG:-0}" != 1 ] || return 1
        if [ -n "${COMPOSE_VALIDATOR:-}" ]; then
            "$COMPOSE_VALIDATOR" "$@"
        fi
    fi
}

it "a shared-memory mount on another service does not count for the selected node"
assert_eq "$(check_shm_in_compose "$COMPOSE_FILE" node)" missing

it "Selfsteal adds the mount only to the selected node service"
configure_remnanode_socket <<< 1 > "$SANDBOX/socket.log"
awk '/^  node:/{node=1} node && /^      - data:/{print "      - /dev/shm:/dev/shm"} {print}' \
    "$SANDBOX/original" > "$SANDBOX/expected"
assert_files_identical "$COMPOSE_FILE" "$SANDBOX/expected"

it "Selfsteal recreates the selected Compose service without stopping the project"
log="$(cat "$DOCKER_LOG")"
if [[ "$log" == *"up -d --no-deps --force-recreate node"* && "$log" != *"down"* ]]; then pass
else fail "unexpected Docker commands" "$log"; fi

cp "$SANDBOX/original" "$COMPOSE_FILE"
it "invalid candidate configuration leaves the live Compose file intact"
STUB_INVALID_CONFIG=1 add_shm_volume_to_compose "$COMPOSE_FILE" node >/dev/null 2>&1
if [ "$?" -eq 1 ] && cmp -s "$COMPOSE_FILE" "$SANDBOX/original"; then pass
else fail "invalid candidate was accepted"; fi

: > "$DOCKER_LOG"
STUB_FAIL_RECREATE=1 configure_remnanode_socket <<< 1 > "$SANDBOX/socket.log"
it "failed recreation restores the previous YAML and reconciles only the selected service"
if cmp -s "$COMPOSE_FILE" "$SANDBOX/original" &&
   [ "$(grep -c 'up -d --no-deps --force-recreate node$' "$DOCKER_LOG")" -eq 2 ] &&
   ! grep -q ' down' "$DOCKER_LOG"; then pass
else fail "old Compose configuration and service were not recovered" "$(cat "$DOCKER_LOG")"; fi
finish_suite
