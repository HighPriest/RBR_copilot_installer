#!/usr/bin/env bash
# Builds the server image, runs it with the hardening options and the
# healthcheck of deploy/pacenotes.container, and does what the operator and
# the installers do: publish, mint a key, download, report, back up.
#
#   deploy/test-container.sh            needs podman and curl

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
quadlet="$here/pacenotes.container"
image=localhost/pacenotes-server:container-test
container=pacenotes-container-test
address=127.0.0.1:18090
data="$(mktemp -d)"

cleanup() {
    podman rm --force --time 0 "$container" > /dev/null 2>&1 || true
    podman unshare rm -rf "$data"
}
trap cleanup EXIT

fail() {
    echo "FAIL  $*" >&2
    podman logs --tail 40 "$container" >&2 || true
    exit 1
}

# The value of a key the Quadlet must set, so the test cannot drift from what the host runs.
quadlet_value() {
    local value
    value="$(sed -n "s/^$1=//p" "$quadlet")"
    [[ -n "$value" ]] || { echo "FAIL  $quadlet does not set $1" >&2; exit 1; }
    printf '%s' "$value"
}

expect_status() {
    local what="$1" expected="$2" actual
    shift 2
    actual="$(curl --silent --output /dev/null --write-out '%{http_code}' "$@")" || true
    [[ "$actual" == "$expected" ]] || fail "$what: status $actual, expected $expected"
    echo "PASS  $what"
}

wait_answering() {
    for _ in $(seq 30); do
        curl --fail --silent --output /dev/null "http://$address/health" && return 0
        sleep 1
    done
    fail "the server never answered"
}

server() {
    podman exec "$container" pacenotes-server "$@"
}

read_only="$(quadlet_value ReadOnly)"
no_new_privileges="$(quadlet_value NoNewPrivileges)"
dropped_capabilities="$(quadlet_value DropCapability)"
health_command="$(quadlet_value HealthCmd)"

podman build --build-arg "CARGO_BUILD_JOBS=$(nproc)" -f "$here/Containerfile" -t "$image" "$here/.."

mkdir -p "$data/rbr/packages/public/language" "$data/rbr/packages/premium/language"
cp "$here/../schemas/rbr.toml" "$data/rbr/schema.toml"
echo "public bytes" > "$data/rbr/packages/public/language/polish.zip"

podman run --detach --name "$container" --publish "$address:8080" \
    --read-only="$read_only" \
    --security-opt "no-new-privileges=$no_new_privileges" \
    --cap-drop "$dropped_capabilities" \
    --health-cmd "$health_command" \
    --volume "$data:/data:Z" \
    "$image" > /dev/null

wait_answering
podman healthcheck run "$container" > /dev/null || fail "the healthcheck does not pass"
[[ "$(podman container inspect --format '{{.Image}}' "$container")" == "$(podman image inspect --format '{{.Id}}' "$image")" ]] \
    || fail "a container's .Image is not its image's .Id, which pacenotes-update compares"
echo "PASS  the Quadlet's healthcheck"

expect_status "a public download" 200 "http://$address/download/rbr/public/language/polish"

echo "premium bytes" > "$data/rbr/packages/premium/language/czech.zip"
server manifest gen --data /data > /dev/null || fail "publishing beside the running server"
echo "PASS  publishing beside the running server"

key="$(server token mint --label test --grant premium 2> /dev/null)" || fail "token mint"
protected="http://$address/download/rbr/premium/language/czech"
expect_status "a protected download without a key" 401 "$protected"
expect_status "a protected download with a minted key" 200 --header "Authorization: Bearer $key" "$protected"

expect_status "a conflict report" 202 --header "Content-Type: application/json" \
    --data '{"game":"rbr","installer":"2.0.1","conflicts":[{"file":"a.ini","packages":["public/language/polish","premium/language/czech"]}]}' \
    "http://$address/report/conflict"
podman exec "$container" sh -c 'ls /data/reports/conflicts-*.jsonl' > /dev/null || fail "the report was not stored"

server token backup /data/auth-backup.db > /dev/null || fail "token backup"
echo "PASS  token backup"

if podman exec "$container" sh -c 'touch /usr/local/bin/x' 2> /dev/null; then
    fail "the root filesystem is writable"
fi
echo "PASS  nothing outside /data is writable"

rm "$data/rbr/schema.toml"
podman restart "$container" > /dev/null
wait_answering
if podman healthcheck run "$container" > /dev/null 2>&1; then
    fail "a start whose publish was refused passed the healthcheck"
fi
expect_status "the old catalogue survives a refused publish" 200 "http://$address/download/rbr/public/language/polish"

podman stop --time 30 "$container" > /dev/null
[[ "$(podman inspect --format '{{.State.ExitCode}}' "$container")" == 0 ]] || fail "it did not stop cleanly"
echo "PASS  it stops on SIGTERM"
