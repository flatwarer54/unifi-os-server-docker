#!/bin/bash
# Runs the real image the way the README describes, in a throwaway folder, and checks
# what the README promises.
#
#   deploy    A fresh install comes up. First-run setup works. A simulated access point
#             is adopted. The server shuts down cleanly and comes back with the access
#             point still connected. An update that changes only a fix reaches the
#             container.
#   recreate  Network is updated, then the container is recreated in three situations:
#             UniFi OS still has the update and restores it itself; the update is lost
#             and the guard restores it; the version cannot be restored at all and
#             Network stays stopped until an administrator acts.
#   backup    scripts/backup.sh, then scripts/restore.sh into an empty folder and over
#             a running server. Each time the owner can sign in and the access point is
#             still adopted.
#   upgrade   An earlier release (UPGRADE_FROM) is installed and used, then updated the
#             way the README describes for that release. Owner and access point are
#             still there.
#
# usage: tests/integration.sh deploy|recreate|backup|upgrade [VERSIONS_DIR]
# Needs a Linux Docker host with the compose.yaml ports free, curl, jq, openssl, and
# python3 with the "cryptography" package (for tests/fake-ap.py). Removes what it made.
# COMPOSE_FILE is honoured, which is how CI tests compose.private-cgroup.yaml.
set -uo pipefail

mode=${1:-}
case "$mode" in deploy | recreate | backup | upgrade) ;; *) echo "usage: $0 deploy|recreate|backup|upgrade [VERSIONS_DIR]" >&2; exit 2 ;; esac
versions_dir=${2:-}
[ -n "${COMPOSE_FILE:-}" ] || unset COMPOSE_FILE # CI sets it to nothing when it is not testing an override
repo=$(cd "$(dirname "$0")/.." && pwd)
# Newer than the Network version bundled in the image. Raise it when the image catches up.
newer=${TEST_NETWORK:-11.1.61-38169-1}
# The release to update from, and the Compose project name it used. CI runs this mode
# once for each release the README gives update steps for. After a release:
# CONTRIBUTING.md, "Releasing".
from=${UPGRADE_FROM:-v1.1.1}
case "$from" in v1.0.0) from_project=unifi ;; *) from_project=unifi-os-server ;; esac
c=unifi-os-server
mac=02:15:6d:00:00:42 # the simulated access point, tests/fake-ap.py
fail=0

command -v jq > /dev/null || { echo "jq is missing" >&2; exit 3; }
python3 -c 'import cryptography' 2> /dev/null ||
    { echo "python3 with the cryptography package is missing (Debian, Ubuntu: python3-cryptography)" >&2; exit 3; }
if [ -n "$(docker ps -aq -f "name=^$c$")" ]; then
    echo "A container named $c already exists here. Not touching it." >&2
    exit 3
fi
if [ "$mode" = upgrade ] && [ -n "$(docker ps -aq -f "label=com.docker.compose.project=$from_project")" ]; then
    echo "A Compose project named $from_project already exists here. Not touching it." >&2
    exit 3
fi

dir=$(mktemp -d)
cp -R "$repo"/compose*.yaml "$repo/fixes" "$repo/scripts" "$repo/.env.example" "$dir/"
cd "$dir" || exit 3
image=$(sed -n 's/^ *image: //p' compose.yaml)
jar=$dir/cookies csrf='' ap=''
password=$(openssl rand -hex 12)Aa1

wipe_data() { # the data belongs to root and to other users inside the container
    docker run --rm --network none --entrypoint /bin/rm -v "$dir:/t" "$image" -rf /t/data /t/alone > /dev/null 2>&1
}
cleanup() {
    [ -n "$ap" ] && kill "$ap" 2> /dev/null
    [ "$mode" = upgrade ] && docker compose -p "$from_project" down > /dev/null 2>&1
    docker compose down > /dev/null 2>&1
    wipe_data
    rm -rf "${dir:?}"
}
trap cleanup EXIT

# ---------------------------------------------------------------- helpers

x() { docker exec "$c" "$@"; }
installed() { x dpkg-query -W -f='${Version}' unifi 2> /dev/null; }
remembered() { x cat /persistent/uos-fixes/network-version 2> /dev/null; }
active() { x systemctl is-active unifi 2> /dev/null; }
failed_units() { x systemctl --failed --no-legend --plain | wc -l; }
# journal UNIT EPOCH: what the unit logged since then. The journal is in the data folder
# and outlives the container, so "since" is what separates one start from the next.
journal() { x journalctl --no-pager -o cat -u "$1" --since "@$2" 2> /dev/null; }
info() { echo "info  $*"; }
ok() { # what, got, wanted
    if [ "$2" = "$3" ]; then echo "pass  $1 ($2)"; else echo "FAIL  $1: got [$2] want [$3]"; fail=1; fi
}
within() { # seconds, command...: retry until it succeeds
    local end=$((SECONDS + $1))
    shift
    until "$@" > /dev/null 2>&1; do
        [ $SECONDS -ge $end ] && return 1
        sleep 3
    done
}
diagnose() {
    echo "--- guard"; x journalctl --no-pager -o cat -u uos-network-guard | tail -n 25
    echo "--- failed units"; x systemctl --failed --no-legend --plain
    echo "--- unifi"; x journalctl --no-pager -o cat -u unifi | tail -n 30
    echo "--- container"; docker logs --tail 20 "$c"
}
wait_network() { # seconds
    local start=$SECONDS
    until [ "$(active)" = active ]; do
        if [ $((SECONDS - start)) -ge "$1" ]; then
            echo "FAIL  Network not running after $1 s (now: $(active))"
            diagnose
            exit 1
        fi
        sleep 3
    done
    echo "pass  Network running after $((SECONDS - start)) s"
}

# ---------------------------------------------------------------- the console's API

api() { curl -ks -m 120 -b "$jar" -c "$jar" -H "X-Csrf-Token: $csrf" -H 'Content-Type: application/json' "$@"; }
sign_in() {
    csrf=$(curl -ks -m 60 -c "$jar" -o /dev/null -D - -H 'Content-Type: application/json' "$ui/api/auth/login" \
        -d "{\"username\":\"owner\",\"password\":\"$password\"}" | tr -d '\r' | awk 'tolower($1) == "x-csrf-token:" { print $2 }')
    [ -n "$csrf" ]
}
unclaimed() { curl -ks -m 5 "$ui/api/system" | jq -e '.isSetup == false'; }

# What the setup wizard does: create the owner account. Any valid timezone and country do.
set_up() {
    local answer
    within 180 unclaimed
    answer=$(curl -ks -m 300 -H 'Content-Type: application/json' "$ui/api/setup" \
        -d "{\"username\":\"owner\",\"password\":\"$password\",\"localOnly\":true,\"name\":\"UniFi OS Server\",\"timezone\":\"Europe/Berlin\",\"country\":276}")
    if ! grep -q '"unique_id"' <<< "$answer"; then
        echo "FAIL  first-run setup: ${answer:0:300}"
        exit 1
    fi
    echo "pass  first-run setup created the owner account"
    sign_in
    ok "the owner can sign in (0 = yes)" $? 0
    ok "the console no longer offers first-run setup (0 = no longer)" "$(curl -ks -m 10 "$ui/api/system" | grep -c '"isSetup":false')" 0
}

# device FILTER: run a jq filter on the simulated access point as Network sees it.
device() { api "$ui/proxy/network/api/s/default/stat/device" | jq -e --arg mac "$mac" ".data[] | select(.mac == \$mac) | $1"; }
device_seen() { device . || grep -q 'HTTP 404' "$dir/ap.log"; }
device_connected() { device '.adopted == true and .state == 1'; }
uses_own_key() { grep -q 'answer .* adopted key' <<< "$(tail -n 1 "$dir/ap.log")"; }

adopt() {
    local began
    python3 "$repo/tests/fake-ap.py" "$dir/ap.json" "http://$address:8080/inform" 100000 >> "$dir/ap.log" 2>&1 &
    ap=$!
    if ! within 180 device_seen; then
        echo "FAIL  the server never noticed the access point"
        tail -n 5 "$dir/ap.log"
        exit 1
    fi
    sleep 5
    began=$SECONDS
    api "$ui/proxy/network/api/s/default/cmd/devmgr" -d "{\"cmd\":\"adopt\",\"mac\":\"$mac\"}" > /dev/null
    if ! within 240 device_connected; then
        echo "FAIL  the access point was not adopted"
        tail -n 5 "$dir/ap.log"
        api "$ui/proxy/network/api/s/default/stat/device" | cut -c1-600
        exit 1
    fi
    echo "pass  the simulated access point is adopted and connected ($((SECONDS - began)) s)"
    within 30 uses_own_key
    ok "it talks to the server with its own key (0 = yes)" $? 0
}

# After a restart or a restore: same owner, same device, same key.
still_there() { # what happened
    wait_network 300
    within 120 sign_in
    ok "the owner can sign in after $1 (0 = yes)" $? 0
    within 240 device_connected
    ok "the access point is still adopted and connected after $1 (0 = yes)" $? 0
    within 60 uses_own_key
    ok "the access point's key still works after $1 (0 = yes)" $? 0
    ok "no failed services after $1" "$(failed_units)" 0
}

# ---------------------------------------------------------------- start, as in the README

address=$(hostname -I | awk '{print $1}')
ui=https://$address:11443
sed -e "s|^UOS_SYSTEM_IP=.*|UOS_SYSTEM_IP=$address|" -e "s|^DATA_DIR=.*|DATA_DIR=$dir/data|" .env.example > .env
info "Docker $(docker version -f '{{.Server.Version}}'), Compose $(docker compose version --short), kernel $(uname -r), $(uname -m), files: ${COMPOSE_FILE:-compose.yaml}"
docker compose pull --quiet || exit 1

if [ "$mode" = deploy ]; then
    # compose.yaml copied without the fixes folder must be refused, not run without fixes.
    mkdir alone
    cp compose.yaml alone/
    sed "s|^DATA_DIR=.*|DATA_DIR=$dir/alone/data|" .env > alone/.env
    message=$(cd alone && env -u COMPOSE_FILE docker compose up --no-start 2>&1)
    ok "compose.yaml without the fixes folder is refused (not 0)" "$([ $? -ne 0 ] && echo refused)" refused
    ok "and Docker did not create a fixes folder" "$([ -e alone/fixes ] && echo created)" ""
    grep -iE 'fixes' <<< "$message" | head -n 2 | cut -c1-240
    (cd alone && env -u COMPOSE_FILE docker compose down > /dev/null 2>&1)
fi

if [ "$mode" = upgrade ]; then
    # The older release, the way someone installed it then: a copy of the repository.
    mkdir old
    git -C "$repo" archive "$from" | tar -x -C old ||
        { echo "FAIL  cannot read release $from from git (is the tag fetched?)"; exit 1; }
    cp .env old/
    (cd old && env -u COMPOSE_FILE docker compose up -d) || exit 1
else
    docker compose up -d || exit 1
fi
wait_network 300
project() { docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$c"; }

# ---------------------------------------------------------------- deploy

if [ "$mode" = deploy ]; then
    ok "one container, no database service" "$(docker compose ps -q | wc -l)" 1
    ok "the guard remembered the bundled Network version" "$(remembered)" "$(installed)"
    ok "the guard reports that Network may start" "$(x bash /opt/uos-fixes/network-guard.sh status | grep -c 'Network may start')" 1
    ok "no failed services" "$(failed_units)" 0
    ok "device address configured" "$(x sed -n 's/^system_ip=//p' /data/unifi/data/system.properties)" "$address"
    ok "device inform port answers on the host" "$(curl -s -o /dev/null -w '%{http_code}' "http://$address:8080/status")" 200
    ok "seconds allowed for a shutdown" "$(docker inspect -f '{{.Config.StopTimeout}}' "$c")" 300
    for _ in {1..30}; do
        health=$(docker inspect -f '{{.State.Health.Status}}' "$c")
        [ "$health" = healthy ] && break
        sleep 5
    done
    ok "container health check" "$health" healthy
    docker stats --no-stream --format 'info  memory in use: {{.MemUsage}}' "$c"
    if [ -n "$versions_dir" ]; then bash "$repo/scripts/versions.sh" "$versions_dir" "$c" || fail=1; fi

    echo "--- first-run setup and adoption"
    ok "the web UI is waiting for first-run setup" "$(curl -sk "$ui/api/system" | jq -r .isSetup)" false
    set_up
    adopt

    echo "--- shutdown and restart"
    stop_at=$(date +%s)
    began=$SECONDS
    docker compose stop > /dev/null 2>&1
    took=$((SECONDS - began))
    ok "the server shut down by itself (exit code, 137 = killed)" "$(docker inspect -f '{{.State.ExitCode}}' "$c")" 0
    info "the shutdown took $took s"
    docker compose start > /dev/null 2>&1 || exit 1
    still_there "a restart"
    ok "PostgreSQL found its data cleanly shut down" "$(x sh -c 'cat /var/log/postgresql/*.log' | grep -cE 'not properly shut down|was interrupted')" 0
    info "services in the order they finished stopping (docs/observations.md, \"Shutdown\"):"
    x journalctl --no-pager -o short-precise --since "@$stop_at" --until "@$((stop_at + took + 2))" |
        sed -n -E 's/^[A-Za-z]+ [0-9]+ ([0-9:]+)\.[0-9]+ [^ ]+ systemd\[1\]: Stopped ([^ ]+\.service).*/      \1 \2/p'

    echo "--- an update that changes only a fix"
    before=$(docker inspect -f '{{.Id}}' "$c")
    # git puts a new file in place of a changed one. Do the same.
    { cat fixes/network-guard.sh; echo "# changed by the test"; } > guard.new && mv guard.new fixes/network-guard.sh
    docker compose up -d > /dev/null 2>&1
    ok "with the old label Compose keeps the container" "$([ "$(docker inspect -f '{{.Id}}' "$c")" = "$before" ] && echo kept)" kept
    ok "and the container still has the old file (lines with the change)" "$(x grep -c 'changed by the test' /opt/uos-fixes/network-guard.sh)" 0
    scripts/fixes-hash.sh --write > /dev/null
    docker compose up -d > /dev/null 2>&1 || exit 1
    ok "with the new label Compose makes a new container" "$([ "$(docker inspect -f '{{.Id}}' "$c")" != "$before" ] && echo new)" new
    still_there "an update of a fix"
    ok "the new container has the new file (lines with the change)" "$(x grep -c 'changed by the test' /opt/uos-fixes/network-guard.sh)" 1
fi

# ---------------------------------------------------------------- recreate

if [ "$mode" = recreate ]; then
    bundled=$(installed)
    if ! x dpkg --compare-versions "$bundled" lt "$newer"; then
        echo "FAIL  the image already bundles $bundled, set TEST_NETWORK to something newer"
        exit 1
    fi
    url=$(x sh -c '. /etc/os-release; curl -fsS "https://fw-update.ubnt.com/api/firmware?filter=eq~~product~~unifi&filter=eq~~platform~~uos-deb${VERSION_ID}-$(dpkg --print-architecture)&filter=eq~~version~~v'"$newer"'&limit=1"' |
        jq -r '._embedded.firmware[0]._links.data.href // empty')
    info "updating Network $bundled to $newer from $url"
    x uos runnable install unifi --direct-url "$url" || exit 1
    wait_network 180
    ok "Network updated" "$(installed)" "$newer"
    ok "the guard remembered the update" "$(remembered)" "$newer"
    guard_installed() { journal uos-network-guard "$since" | grep -c 'Installing UniFi Network'; }

    echo "--- recreate while UniFi OS still has the update"
    since=$(date +%s)
    docker compose up -d --force-recreate || exit 1
    wait_network 300
    ok "UniFi OS put the newer version back itself" "$(installed)" "$newer"
    ok "the guard installed nothing (number of installs)" "$(guard_installed)" 0
    ok "no failed services" "$(failed_units)" 0

    echo "--- recreate after UniFi OS lost the update"
    x mv /persistent/dpkg /persistent/dpkg.off
    since=$(date +%s)
    docker compose up -d --force-recreate || exit 1
    held_back() { grep -q 'is older than its database' <<< "$(journal unifi "$since")"; }
    within 180 held_back
    ok "the old version was refused at start (0 = yes)" $? 0
    ok "the recreated container came back with the old version" "$(installed)" "$bundled"
    wait_network 900
    ok "the guard restored the newer version" "$(installed)" "$newer"
    installs=$(guard_installed)
    ok "the guard did the install (at least once)" "$([ "$installs" -ge 1 ] && echo yes)" yes
    ok "no failed services" "$(failed_units)" 0
    ok "the web UI answers" "$(curl -ks -o /dev/null -w '%{http_code}' -m 20 "$ui/")" 200
    journal uos-network-guard "$since" | grep 'UniFi Network' | tail -n 4

    echo "--- a version that cannot be restored"
    x sh -c 'echo 99.0.0-1-1 > /persistent/uos-fixes/network-version'
    since=$(date +%s)
    docker compose restart > /dev/null 2>&1 || exit 1
    gave_up() { grep -q 'Could not restore UniFi Network 99.0.0-1-1' <<< "$(journal uos-network-guard "$since")"; }
    if ! within 900 gave_up; then
        echo "FAIL  the guard never reported that it could not restore the version"
        diagnose
        exit 1
    fi
    echo "pass  the guard reported that it could not restore the version ($(($(date +%s) - since)) s after the restart)"
    ok "Network stays stopped" "$(active)" inactive
    ok "systemd will run the guard again" "$(x systemctl show -p SubState --value uos-network-guard | cut -c1-12)" auto-restart
    ok "the guard says what it is waiting for" "$(x bash /opt/uos-fixes/network-guard.sh status | grep -c 'held back until version 99.0.0-1-1')" 1
    # README, "Network stays stopped": the way out when the remembered version is wrong.
    x rm /persistent/uos-fixes/network-version
    x systemctl start unifi
    wait_network 300
    ok "after the documented way out the running version is remembered again" "$(remembered)" "$newer"
    x systemctl restart uos-network-guard
    sleep 5
    ok "no failed services" "$(failed_units)" 0
fi

# ---------------------------------------------------------------- backup

if [ "$mode" = backup ]; then
    set_up
    adopt

    echo "--- backup"
    began=$SECONDS
    scripts/backup.sh "$dir/out" || { echo "FAIL  scripts/backup.sh failed"; exit 1; }
    info "backup.sh took $((SECONDS - began)) s, and the console was away for most of it"
    archives=("$dir"/out/*.tgz)
    archive=${archives[0]}
    ok "one archive was written" "${#archives[@]}" 1
    ok "only its owner can read it (mode)" "$(stat -c %a "$archive")" 600
    info "archive size: $(du -h "$archive" | cut -f1)"
    still_there "the backup"

    echo "--- restore over a running server, without --replace"
    scripts/restore.sh "$archive" > restore.log 2>&1
    ok "restore.sh refuses (exit code)" $? 1
    tail -n 2 restore.log
    ok "and the server keeps running" "$(active)" active

    echo "--- restore into an empty folder, as on a new host"
    docker compose down > /dev/null 2>&1
    wipe_data
    began=$SECONDS
    scripts/restore.sh "$archive" || { echo "FAIL  scripts/restore.sh failed"; exit 1; }
    info "restore.sh took $((SECONDS - began)) s"
    still_there "a restore into an empty folder"

    echo "--- restore over a running server, with --replace"
    x touch /data/made-after-the-backup
    scripts/restore.sh "$archive" --replace || { echo "FAIL  scripts/restore.sh --replace failed"; exit 1; }
    still_there "a restore with --replace"
    ok "what was made after the backup is gone" "$(x sh -c '[ -e /data/made-after-the-backup ] && echo still there')" ""
fi

# ---------------------------------------------------------------- upgrade

if [ "$mode" = upgrade ]; then
    ok "release $from runs, in its Compose project" "$(project)" "$from_project"
    set_up
    adopt

    if [ "$from" = v1.0.0 ]; then
        echo "--- update, as the README describes it for release 1.0.0"
        docker stop -t 300 "$c" > /dev/null
        ok "the old server shut down by itself (exit code, 137 = killed)" "$(docker inspect -f '{{.State.ExitCode}}' "$c")" 0
        docker compose -p "$from_project" down > /dev/null 2>&1
        ok "the old container is gone (containers left)" "$(docker ps -aq -f "name=^$c$" | wc -l)" 0
        scripts/backup.sh "$dir/out" > backup.log 2>&1
        ok "backup.sh works while no server exists (exit code)" $? 0
        grep -m 1 '^Backup written' backup.log
        docker compose up -d || exit 1
        still_there "the update from $from"
        ok "the server is in the new Compose project" "$(project)" unifi-os-server
    else
        echo "--- update, as the README describes it: backup, git pull, docker compose up -d"
        before=$(docker inspect -f '{{.Id}}' "$c")
        # As the README writes it: by name. Release 1.1.0 did not mark its scripts as
        # executable, and the README says to put "bash" in front there.
        case "$from" in v1.1.0) with=bash ;; *) with='' ;; esac
        (cd old && $with scripts/backup.sh "$dir/out") > backup.log 2>&1
        ok "the backup script of $from works on its running server (exit code)" $? 0
        grep -m 1 '^Backup written' backup.log
        # What "git pull" does: this version's files take the place of the release's.
        rm -rf "${dir:?}/old/fixes" "${dir:?}/old/scripts"
        cp -R compose*.yaml fixes scripts old/
        (cd old && docker compose up -d) || exit 1
        still_there "the update from $from"
        ok "the server is still in its Compose project" "$(project)" unifi-os-server
        ok "the container has the label of this version's fixes" \
            "$(docker inspect -f '{{index .Config.Labels "io.github.flatwarer54.uos-fixes.sha256"}}' "$c")" "$(bash scripts/fixes-hash.sh)"
        if [ "$(docker inspect -f '{{.Id}}' "$c")" = "$before" ]; then
            info "Compose kept the container: nothing that it is made from changed since $from"
        else
            info "Compose made a new container: the image, a fix or a setting changed since $from"
        fi
    fi
    ok "seconds allowed for a shutdown" "$(docker inspect -f '{{.Config.StopTimeout}}' "$c")" 300
fi

[ "$fail" = 0 ] && echo "RESULT $mode passed" || echo "RESULT $mode FAILED"
exit "$fail"
