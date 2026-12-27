#!/usr/bin/env bash
# Tests deploy/pacenotes-update against stub podman, systemctl and flock
# commands, so it needs no container engine, no systemd and no registry.
#
#   deploy/test-pacenotes-update.sh
#
# An image's ID says how it behaves once the unit starts it:
#   good-*       starts and passes its healthcheck
#   unhealthy-*  starts and never passes it
#   crashing-*   starts, then crashes until systemd's start limit is spent
#   unstartable-* makes `systemctl restart` fail

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
workspace="$(mktemp -d)"
trap 'rm -rf "$workspace"' EXIT

registry=ghcr.io/owner/pacenotes-server
local_image=localhost/pacenotes-server
failures=0

write_stubs() {
    mkdir -p "$workspace/bin"

    cat > "$workspace/bin/podman" << 'STUB'
#!/usr/bin/env bash
set -euo pipefail
tag_file() { printf '%s/tags/%s' "$STUB_STATE" "${1//[\/:]/_}"; }
resolve() { if [[ -f "$(tag_file "$1")" ]]; then cat "$(tag_file "$1")"; else printf '%s' "$1"; fi; }
running() { cat "$STUB_STATE/running" 2> /dev/null; }
last="${!#}"
case "$1 ${2:-}" in
    "pull "*) cp "$STUB_STATE/registry/${last##*:}" "$(tag_file "$last")" ;;
    "image inspect") cat "$(tag_file "$last")" ;;
    "image prune") ;;
    "container inspect") running ;;
    "tag "*) resolve "$2" > "$STUB_STATE/resolved" && mv "$STUB_STATE/resolved" "$(tag_file "$3")" ;;
    "untag "*) rm "$(tag_file "${3:?untag without a name strips every name}")" ;;
    "healthcheck run") [[ "$(running)" == good-* ]] ;;
    "logs "*) echo "log of $(running)" ;;
    *) echo "podman stub: unexpected: $*" >&2; exit 64 ;;
esac
STUB

    cat > "$workspace/bin/systemctl" << 'STUB'
#!/usr/bin/env bash
set -euo pipefail
start_limit_burst=3
starts="$(cat "$STUB_STATE/starts" 2> /dev/null || echo 0)"
case "$2" in
    reset-failed) echo 0 > "$STUB_STATE/starts" ;;
    restart)
        rm -f "$STUB_STATE/running"
        if ((starts >= start_limit_burst)); then
            echo "Start request repeated too quickly." >&2
            exit 1
        fi
        image="$(cat "$STUB_STATE/unit_image" 2> /dev/null \
            || cat "$STUB_STATE/tags/localhost_pacenotes-server_current")"
        echo $((starts + 1)) > "$STUB_STATE/starts"
        case "$image" in
            unstartable-*) echo "Job for pacenotes.service failed." >&2; exit 1 ;;
            crashing-*) echo "$start_limit_burst" > "$STUB_STATE/starts" ;;
            *) echo "$image" > "$STUB_STATE/running" ;;
        esac
        ;;
    *) echo "systemctl stub: unexpected: $*" >&2; exit 64 ;;
esac
STUB

    printf '#!/bin/sh\n' > "$workspace/bin/flock"
    chmod +x "$workspace"/bin/*
}

# A host with `deployed` running (nothing when empty) and `released` in the registry as 2.0.0.
new_host() {
    local deployed="$1" released="$2"
    export STUB_STATE="$workspace/state"
    rm -rf "$STUB_STATE"
    mkdir -p "$STUB_STATE/tags" "$STUB_STATE/registry"
    printf 'PACENOTES_IMAGE=%s\n' "$registry" > "$STUB_STATE/config.env"
    printf '%s' "$released" > "$STUB_STATE/registry/2.0.0"
    if [[ -n "$deployed" ]]; then
        printf '%s' "$deployed" > "$STUB_STATE/tags/localhost_pacenotes-server_current"
        printf '%s' "$deployed" > "$STUB_STATE/running"
    fi
}

run_script() {
    PATH="$workspace/bin:$PATH" \
        XDG_RUNTIME_DIR="$STUB_STATE" \
        PACENOTES_CONFIG="$STUB_STATE/config.env" \
        PACENOTES_HEALTH_TIMEOUT=1 \
        bash "$here/pacenotes-update" 2.0.0 2>&1
}

# Leaves the script's output in `output` and its exit code in `status`.
deploy() {
    status=0
    output="$(run_script)" || status=$?
}

# A deploy whose reader goes away after the first line, as an SSH connection does.
deploy_and_disconnect() {
    output="$(run_script | head -n 1)" || true
}

image_tagged() {
    PATH="$workspace/bin:$PATH" podman image inspect "$local_image:$1" 2> /dev/null || true
}

running_image() {
    cat "$STUB_STATE/running" 2> /dev/null || true
}

expect() {
    local what="$1" expected="$2" actual="$3"
    [[ "$actual" == "$expected" ]] || record_failure "$what is '$actual', expected '$expected'"
}

expect_output() {
    [[ "$output" == *"$1"* ]] || record_failure "the output does not say '$1'"
}

record_failure() {
    echo "FAIL  $scenario: $1"
    printf "%s\n" "$output"
    failures=$((failures + 1))
}

expect_rolled_back() {
    expect "exit code" 1 "$status"
    expect ":current" good-old "$(image_tagged current)"
    expect "the running image" good-old "$(running_image)"
    expect_output "rolled back; the previous image is running again"
}

write_stubs

scenario="a good release"
new_host good-old good-new
deploy
expect "exit code" 0 "$status"
expect ":current" good-new "$(image_tagged current)"
expect ":previous" good-old "$(image_tagged previous)"
expect "the running image" good-new "$(running_image)"

scenario="the same release again"
new_host good-new good-new
deploy
expect "exit code" 0 "$status"
expect_output "nothing to do"

scenario="a release that never turns healthy"
new_host good-old unhealthy-new
deploy
expect_rolled_back
expect_output "2.0.0 did not become healthy within 1s"

scenario="a release that fails to start"
new_host good-old unstartable-new
deploy
expect_rolled_back
expect_output "2.0.0 did not start"

scenario="a release that spends the start limit"
new_host good-old crashing-new
deploy
expect_rolled_back

scenario="a rollback that fails too"
new_host unhealthy-old unhealthy-new
deploy
expect "exit code" 1 "$status"
expect ":current" unhealthy-old "$(image_tagged current)"
expect_output "the previous image did not become healthy within 1s either"

for broken in unhealthy-new unstartable-new; do
    scenario="a first install of an image that is $broken"
    new_host "" "$broken"
    deploy
    expect "exit code" 1 "$status"
    expect_output "no previous image to roll back to"

    scenario="the same first install, tried again"
    deploy
    expect "exit code" 1 "$status"
done

scenario="a connection lost during a release that never turns healthy"
new_host good-old unhealthy-new
deploy_and_disconnect
expect ":current" good-old "$(image_tagged current)"
expect "the running image" good-old "$(running_image)"

scenario="a unit that does not run the deployed image"
new_host good-old good-new
printf good-elsewhere > "$STUB_STATE/unit_image"
deploy
expect "exit code" 1 "$status"
expect_output "2.0.0 is not the image the unit started"

if ((failures > 0)); then
    echo "$failures check(s) failed"
    exit 1
fi
echo "pacenotes-update: every scenario passed"
