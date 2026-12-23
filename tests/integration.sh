#!/bin/bash
# Runs the real image the way the README describes, in a throwaway folder.
#   deploy     fresh install: everything starts and the setup wizard is waiting
#   recreate   update Network, lose UniFi OS's saved update, recreate the container:
#              the guard has to hold the old version back and restore the new one
# usage: tests/integration.sh deploy|recreate [VERSIONS_DIR]
# Needs a Linux Docker host with the compose.yaml ports free. Removes what it created.
set -uo pipefail

mode=${1:-}
case "$mode" in deploy | recreate) ;; *) echo "usage: $0 deploy|recreate [VERSIONS_DIR]" >&2; exit 2 ;; esac
versions_dir=${2:-}
repo=$(cd "$(dirname "$0")/.." && pwd)
# Newer than the Network version bundled in the image. Raise it when the image catches up.
newer=${TEST_NETWORK:-11.1.61-38169-1}
c=unifi-os-server
fail=0

if [ -n "$(docker ps -aq -f "name=^$c$")" ]; then
    echo "A container named $c already exists here. Not touching it." >&2
    exit 3
fi

dir=$(mktemp -d)
cp -r "$repo/compose.yaml" "$repo/fixes" "$repo/.env.example" "$dir/"
cd "$dir" || exit 3
image=$(docker compose --env-file /dev/null config --images 2>/dev/null || sed -n 's/^ *image: //p' compose.yaml)

cleanup() {
    docker compose down -t 15 >/dev/null 2>&1
    docker run --rm --network none --entrypoint /bin/rm -v "$dir:/t" "$image" -rf /t/data >/dev/null 2>&1
    rm -rf "$dir"
}
trap cleanup EXIT

x() { docker exec "$c" "$@"; }
installed() { x dpkg-query -W -f='${Version}' unifi 2>/dev/null; }
remembered() { x cat /persistent/uos-fixes/network-version 2>/dev/null; }
active() { x systemctl is-active unifi 2>/dev/null; }
guard_log() { x journalctl -u uos-network-guard --no-pager -o cat 2>/dev/null; }
ok() {
    if [ "$2" = "$3" ]; then echo "pass  $1 ($2)"; else echo "FAIL  $1: got [$2] want [$3]"; fail=1; fi
}
wait_network() {
    local start=$SECONDS
    until [ "$(active)" = active ]; do
        if [ $((SECONDS - start)) -ge "$1" ]; then
            echo "FAIL  Network not running after $1 s (now: $(active))"
            guard_log | tail -20
            x systemctl --failed --no-legend --plain
            x journalctl -u unifi --no-pager -o cat | tail -30
            docker logs --tail 20 "$c"
            exit 1
        fi
        sleep 3
    done
    echo "pass  Network running after $((SECONDS - start)) s"
}

# README, "Install": copy .env.example, fill it in, start.
address=$(hostname -I | awk '{print $1}')
sed -e "s|^UOS_SYSTEM_IP=.*|UOS_SYSTEM_IP=$address|" -e "s|^DATA_DIR=.*|DATA_DIR=$dir/data|" .env.example > .env
echo "info  Docker $(docker version -f '{{.Server.Version}}'), Compose $(docker compose version --short), kernel $(uname -r), $(uname -m)"
docker compose pull --quiet || exit 1
docker compose up -d || exit 1
wait_network 300

if [ "$mode" = deploy ]; then
    ok "one container, no database service" "$(docker compose ps -q | wc -l)" 1
    ok "guard remembered the bundled Network version" "$(remembered)" "$(installed)"
    ok "no failed services" "$(x systemctl --failed --no-legend --plain | wc -l)" 0
    ok "device address configured" "$(x sed -n 's/^system_ip=//p' /data/unifi/data/system.properties)" "$address"
    ok "device inform port answers on the host" "$(curl -s -o /dev/null -w '%{http_code}' "http://$address:8080/status")" 200
    ok "web UI is waiting for first-run setup" "$(curl -sk "https://$address:11443/api/system" | jq -r .isSetup)" false
    for _ in {1..30}; do
        health=$(docker inspect -f '{{.State.Health.Status}}' "$c")
        [ "$health" = healthy ] && break
        sleep 5
    done
    ok "container health check" "$health" healthy
    docker stats --no-stream --format 'info  memory in use: {{.MemUsage}}' "$c"
    if [ -n "$versions_dir" ]; then bash "$repo/scripts/versions.sh" "$versions_dir" "$c" || fail=1; fi
else
    bundled=$(installed)
    if ! x dpkg --compare-versions "$bundled" lt "$newer"; then
        echo "FAIL  image already bundles $bundled, set TEST_NETWORK to something newer"
        exit 1
    fi
    url=$(x sh -c '. /etc/os-release; curl -fsS "https://fw-update.ubnt.com/api/firmware?filter=eq~~product~~unifi&filter=eq~~platform~~uos-deb${VERSION_ID}-$(dpkg --print-architecture)&filter=eq~~version~~v'"$newer"'&limit=1"' |
        jq -r '._embedded.firmware[0]._links.data.href // empty')
    echo "info  updating Network $bundled to $newer from $url"
    x uos runnable install unifi --direct-url "$url" || exit 1
    wait_network 180
    ok "Network updated" "$(installed)" "$newer"
    ok "guard remembered the update" "$(remembered)" "$newer"

    x mv /persistent/dpkg /persistent/dpkg.off
    docker compose up -d --force-recreate || exit 1
    sleep 15
    ok "recreated container came back with the old version" "$(installed)" "$bundled"
    ok "old version is held back" "$(active)" inactive
    wait_network 480
    ok "guard restored the newer version" "$(installed)" "$newer"
    guard_log | grep 'UniFi Network' | tail -3
fi

[ "$fail" = 0 ] && echo "RESULT $mode passed" || echo "RESULT $mode FAILED"
exit "$fail"
