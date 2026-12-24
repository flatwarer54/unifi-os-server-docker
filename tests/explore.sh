#!/bin/bash
# TEMPORARY, not part of a release: measures facts about the image that the fixes depend on.
# usage: tests/explore.sh stop|cgroup
set -uo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
c=unifi-os-server
dir=$(mktemp -d); cp -r "$repo/compose.yaml" "$repo/fixes" "$repo/.env.example" "$dir/"; cd "$dir" || exit 1
address=$(hostname -I | awk '{print $1}')
sed -e "s|^UOS_SYSTEM_IP=.*|UOS_SYSTEM_IP=$address|" -e "s|^DATA_DIR=.*|DATA_DIR=$dir/data|" .env.example > .env
x() { docker exec "$c" "$@"; }
wait_net() { local s=$SECONDS; until [ "$(x systemctl is-active unifi 2>/dev/null)" = active ]; do [ $((SECONDS - s)) -ge "$1" ] && { echo "TIMEOUT waiting for Network ($1 s)"; return 1; }; sleep 3; done; echo "Network active after $((SECONDS - s)) s"; }
sec() { printf '\n######## %s\n' "$*"; }
pg() { x sh -c 'grep -hE "shut down|interrupted|not properly|ready to accept|aborted" /var/log/postgresql/*.log | tail -8'; }
stop_test() { # label, docker stop arguments...
    local label=$1 t; shift
    sec "$label"
    t=$SECONDS; docker stop "$@" "$c" > /dev/null
    echo "stop took $((SECONDS - t)) s, exit code $(docker inspect -f '{{.State.ExitCode}}' "$c")"
    docker logs --tail 6 "$c" 2>&1 | cut -c1-150
    docker start "$c" > /dev/null; wait_net 300
    echo "PostgreSQL said:"; pg
    echo "MongoDB said:"; x sh -c 'grep -rhiE "unclean shutdown|dbexit|shutting down with code|Detected unclean" /var/log /data/unifi/logs 2>/dev/null | tail -4 | cut -c1-200'
}

sec "host"
docker version -f 'docker {{.Server.Version}}'; docker compose version --short
python3 -c 'import cryptography,sys;print("python",sys.version.split()[0],"cryptography",cryptography.__version__)'
docker info -f 'cgroup driver {{.CgroupDriver}} v{{.CgroupVersion}}'
docker compose pull -q

if [ "$1" = stop ]; then
    docker compose up -d 2>&1 | tail -1; wait_net 300

    sec "unit facts"
    for u in unifi ubnt-dpkg-restore ubnt-dpkg-daemon uos-agent unifi-core postgresql@14-main unifi-mongodb rabbitmq-server uos-network-guard; do
        echo "--- $u"
        x systemctl show "$u.service" -p Type -p ActiveState -p SubState -p Result -p RemainAfterExit -p TimeoutStopUSec -p KillMode -p After -p Before -p WantedBy -p ExecMainStartTimestamp -p ExecMainExitTimestamp -p UnitFileState | cut -c1-400
    done
    x systemctl list-units --all --no-legend --plain 'ubnt-*' 'uos-*' | cut -c1-110
    sec "paths and tools"
    x sh -c 'ls -la /usr/local/lib/systemd/system /usr/local/lib/systemd 2>&1 | head -6; ls -la /etc/systemd/system/unifi.service.d; for t in timeout flock python3 perl jq curl sha256sum; do printf "%s: " $t; command -v $t || echo none; done; echo "postgres logs:"; ls /var/log/postgresql; echo "/var/log:"; ls /var/log | head -40 | paste -sd" "; echo "/data:"; ls /data | paste -sd" "; echo "/data/unifi:"; ls /data/unifi | paste -sd" "; echo "/persistent:"; ls -R /persistent | head -30 | paste -sd" "; echo "boot hooks:"; ls /usr/lib/ubnt/hooks/system/bootup-bottom 2>/dev/null | paste -sd" "'
    x sh -c 'echo "cgroup of pid 1:"; cat /proc/1/cgroup; ls -d /sys/fs/cgroup/system.slice/docker.service 2>&1'

    stop_test "clean stop, up to 10 minutes allowed" -t 600
    stop_test "second clean stop" -t 600
    stop_test "stop with Docker's default of 10 seconds"

    sec "timeline of a recreate with the update cache intact"
    newer=11.1.61-38169-1
    url=$(x sh -c '. /etc/os-release; curl -fsS "https://fw-update.ubnt.com/api/firmware?filter=eq~~product~~unifi&filter=eq~~platform~~uos-deb${VERSION_ID}-$(dpkg --print-architecture)&filter=eq~~version~~v'"$newer"'&limit=1"' | jq -r '._embedded.firmware[0]._links.data.href // empty')
    t=$SECONDS; x uos runnable install unifi --direct-url "$url" > /dev/null 2>&1; echo "install exit $? after $((SECONDS - t)) s"; wait_net 240
    x sh -c 'echo "/persistent/dpkg:"; ls -R /persistent/dpkg | paste -sd" "'
    docker compose up -d --force-recreate 2>&1 | tail -1
    s=$SECONDS; last=''
    while [ $((SECONDS - s)) -lt 200 ]; do
        line="restore=$(x systemctl show ubnt-dpkg-restore.service -p ActiveState -p SubState --value 2> /dev/null | paste -sd/) pkg=$(x dpkg-query -W -f='${Version}/${db:Status-Status}' unifi 2> /dev/null) unifi=$(x systemctl is-active unifi 2> /dev/null) guard=$(x systemctl show uos-network-guard.service -p SubState --value 2> /dev/null) dpkg-procs=$(x pgrep -c dpkg 2> /dev/null)"
        [ "$line" != "$last" ] && { echo "t+$((SECONDS - s)) $line"; last=$line; }
        sleep 2
    done
    x journalctl -b --no-pager -o short-monotonic -u ubnt-dpkg-restore -u uos-network-guard | tail -30 | cut -c1-190
    x journalctl -b --no-pager -o short-monotonic -u unifi | grep -iE 'older than|condition|Started|Starting|skipped' | tail -8 | cut -c1-190
    x systemctl show unifi.service -p Result -p ConditionResult -p ActiveState | paste -sd" "
    docker compose down -t 5 > /dev/null 2>&1
else
    variant() { # name, sed edits...
        local name=$1 d s; shift
        d="$dir/$name"; mkdir -p "$d"; cp -r "$repo/fixes" "$d/"
        sed -e '/^    ports:/,/^    healthcheck:/{/healthcheck:/!d}' -e "s/container_name: .*/container_name: $name/" -e "s/^name: .*/name: $name/" "$@" "$repo/compose.yaml" > "$d/compose.yaml"
        printf 'UOS_SYSTEM_IP=%s\nDATA_DIR=%s\n' "$address" "$d/data" > "$d/.env"
        sec "$name"
        grep -nE 'cgroup|security_opt|writable' "$d/compose.yaml"
        (cd "$d" && docker compose up -d 2>&1 | tail -3 | cut -c1-200)
        s=$SECONDS; until [ "$(docker exec "$name" systemctl is-active unifi 2> /dev/null)" = active ] || [ $((SECONDS - s)) -ge 150 ]; do sleep 5; done
        echo "$name: unifi=$(docker exec "$name" systemctl is-active unifi 2>&1 | head -1) system=$(docker exec "$name" systemctl is-system-running 2>&1 | head -1) container=$(docker inspect -f '{{.State.Status}}' "$name" 2>&1) after $((SECONDS - s)) s"
        docker exec "$name" sh -c 'cat /proc/1/cgroup; ls -d /sys/fs/cgroup/system.slice/docker.service 2>&1; echo "entries in /sys/fs/cgroup: $(ls /sys/fs/cgroup | wc -l)"; touch /sys/fs/cgroup/x 2>&1 | head -1; mkdir /sys/fs/cgroup/probe 2>&1 && echo "can create cgroups" && rmdir /sys/fs/cgroup/probe' 2>&1 | head -8
        docker exec "$name" systemctl --failed --no-legend --plain 2>&1 | head -5
        docker logs --tail 6 "$name" 2>&1 | cut -c1-160
        (cd "$d" && docker compose down -t 5 > /dev/null 2>&1)
    }
    variant cg-host
    variant cg-private-bind -e 's/cgroup: host/cgroup: private/'
    variant cg-private-nobind -e 's/cgroup: host/cgroup: private/' -e '/sys\/fs\/cgroup:\/sys\/fs\/cgroup:rw/d'
    variant cg-private-writable -e 's/cgroup: host/cgroup: private\n    security_opt:\n      - writable-cgroups=true/' -e '/sys\/fs\/cgroup:\/sys\/fs\/cgroup:rw/d'
    sec "bind mount of a file that does not exist"
    docker run --rm --mount type=bind,source="$dir/missing.conf",target=/x.conf,readonly --entrypoint true "$(sed -n 's/^ *image: //p' "$repo/compose.yaml")" 2>&1 | tail -2 | cut -c1-200; ls -la "$dir/missing.conf" 2>&1 | head -1
fi
docker run --rm --network none --entrypoint /bin/rm -v "$dir:/t" "$(sed -n 's/^ *image: //p' "$repo/compose.yaml")" -rf /t/data /t/cg-host /t/cg-private-bind /t/cg-private-nobind /t/cg-private-writable > /dev/null 2>&1
rm -rf "$dir"
