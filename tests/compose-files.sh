#!/bin/bash
# Checks the Compose files without starting anything. Needs Docker Compose and jq.
# usage: tests/compose-files.sh
cd "$(dirname "$0")/.." || exit 1
export UOS_SYSTEM_IP=192.0.2.10
unset COMPOSE_FILE UI_BIND_ADDRESS DEVICE_BIND_ADDRESS DATA_DIR
failed=0
expect() { # what, got, wanted
    if [ "$2" = "$3" ]; then echo "pass  $1"; else echo "FAIL  $1: got [$2] want [$3]"; failed=1; fi
}
render() { docker compose "$@" config --format json; }
service='.services["unifi-os-server"]'

base=$(render -f compose.yaml) || exit 1
private=$(render -f compose.yaml -f compose.private-cgroup.yaml) || exit 1

expect "one service, and its image is pinned by tag and digest" \
    "$(jq -r '[(.services | length), (.services[].image | test("^ghcr\\.io/lemker/unifi-os-server:v[0-9.]+@sha256:[0-9a-f]{64}$"))] | join(" ")' <<< "$base")" "1 true"
expect "ports are open on every address unless told otherwise" "$(jq -r "[$service.ports[].host_ip // \"any\"] | unique | join(\" \")" <<< "$base")" any
bound=$(UI_BIND_ADDRESS=127.0.0.1 DEVICE_BIND_ADDRESS=192.0.2.5 render -f compose.yaml)
expect "UI_BIND_ADDRESS moves the web UI" "$(jq -r "$service.ports[] | select(.target == 443) | .host_ip" <<< "$bound")" 127.0.0.1
expect "DEVICE_BIND_ADDRESS moves the device ports" "$(jq -r "[$service.ports[] | select(.target != 443) | .host_ip] | unique | join(\" \")" <<< "$bound")" 192.0.2.5

expect "every fix file is mounted" "$(jq -r "[$service.volumes[] | select(.read_only == true) | .source | sub(\".*/\"; \"\")] | sort | join(\" \")" <<< "$base")" \
    "$(cd fixes && printf '%s\n' * | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
# Compose 2.38 leaves "create_host_path" out when it is false, newer versions print it.
expect "a missing fix file stops Docker instead of becoming an empty folder" \
    "$(jq -r "[$service.volumes[] | select(.read_only == true) | .bind.create_host_path == true] | unique | join(\" \")" <<< "$base")" false
expect "a shutdown gets 5 minutes" "$(jq -r "$service.stop_grace_period" <<< "$base")" 5m0s

# compose.private-cgroup.yaml repeats the volume list. Apart from the cgroup settings the
# two must describe the same server.
same() { jq -S "$service |= (del(.cgroup, .security_opt) | .volumes |= map(select(.target != \"/sys/fs/cgroup\")))"; }
expect "compose.private-cgroup.yaml changes the cgroup settings and nothing else" "$(same <<< "$private")" "$(same <<< "$base")"
expect "with it the host's cgroup tree is not mounted" \
    "$(jq -r "$service | [.cgroup, (.security_opt | join(\",\")), ([.volumes[] | select(.target == \"/sys/fs/cgroup\")] | length)] | join(\" \")" <<< "$private")" \
    "private writable-cgroups=true 0"

exit $failed
