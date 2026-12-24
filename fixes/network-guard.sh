#!/bin/bash
# Stops UniFi Network from starting on a version older than its database.
#
# The image bundles one Network version. If you have updated Network since, a
# recreated container can come back with the older bundled one, which cannot
# open the newer database. Why and how: docs/background.md, docs/decisions.md.
#
#   record   remember the newest version that has started (after each Network start)
#   check    fail if the installed version is older than the remembered one (before each start)
#   restore  put the remembered version back, then start Network (each boot, then on a timer)
#   status   say what is installed, what is remembered, and what that means
#
# The GUARD_* variables exist for tests/guard-logic.sh. Nothing sets them in the container.
set -uo pipefail

STATE="${GUARD_STATE:-/persistent/uos-fixes/network-version}"
POLL="${GUARD_POLL:-10}"                     # seconds between looks
GRACE="${GUARD_GRACE:-120}"                  # seconds UniFi OS gets to restore the version itself
BUSY_LIMIT="${GUARD_BUSY_LIMIT:-900}"        # longest wait for UniFi OS's own installers
INSTALL_LIMIT="${GUARD_INSTALL_LIMIT:-1800}" # longest one install may take
# On /run, which is empty after every container start.
WAITED="${GUARD_WAITED:-/run/uos-fixes-waited}"
# UniFi OS's own installers. While one runs it holds the dpkg lock and the version can still change.
INSTALLERS="ubnt-dpkg-restore.service uos-reinstall-apps.service"

installed() { dpkg-query -W -f='${Version}' unifi 2>/dev/null; }
remembered() { cat "$STATE" 2>/dev/null; }
# dpkg reports the new version before it has finished installing it.
settled() { [ "$(dpkg-query -W -f='${db:Status-Status}' unifi 2>/dev/null)" = installed ]; }
restored() { settled && check 2>/dev/null; }

busy() {
    local unit
    for unit in $INSTALLERS; do
        case "$(systemctl show -p SubState --value "$unit" 2>/dev/null)" in
            start* | running | auto-restart*) return 0 ;;
        esac
    done
    return 1
}

record() {
    local now
    now=$(installed)
    [ -n "$now" ] || return 0
    dpkg --compare-versions "$(remembered)" lt "$now" || return 0
    # Rename into place so a crash cannot leave a half-written version.
    mkdir -p "$(dirname "$STATE")" &&
        printf '%s\n' "$now" > "$STATE.tmp" &&
        mv "$STATE.tmp" "$STATE" &&
        echo "Remembered UniFi Network $now"
}

check() {
    local want now
    want=$(remembered)
    [ -n "$want" ] || return 0
    now=$(installed)
    if dpkg --compare-versions "$now" lt "$want"; then
        echo "UniFi Network ${now:-(missing)} is older than its database ($want), not starting it" >&2
        return 1
    fi
}

# Ubiquiti decides per console which versions to offer, so installing one by name
# can fail even though it is public. Fall back to its link in the official feed.
package_url() {
    local platform url
    # shellcheck source=/dev/null
    platform="uos-deb$(. /etc/os-release && echo "$VERSION_ID")-$(dpkg --print-architecture)"
    url=$(curl -fsS --max-time 30 "https://fw-update.ubnt.com/api/firmware?filter=eq~~product~~unifi&filter=eq~~platform~~$platform&filter=eq~~version~~v$1&limit=1" |
        jq -r '._embedded.firmware[0]._links.data.href // empty')
    # Only Ubiquiti's download host, and only over TLS: the package runs as root.
    [[ "$url" == https://fw-download.ubnt.com/* ]] && echo "$url"
}

install_version() {
    local url
    timeout "$INSTALL_LIMIT" uos runnable install unifi --version "$1" && return
    url=$(package_url "$1") || return
    echo "Not offered by name, installing from $url"
    timeout "$INSTALL_LIMIT" uos runnable install unifi --direct-url "$url"
}

restore() {
    local want attempt start
    check 2>/dev/null && return 0
    want=$(remembered)
    echo "Installed UniFi Network is $(installed), the database needs $want"

    # UniFi OS normally reinstalls cached app updates itself after a recreate. Give it
    # $GRACE seconds, and longer while one of its installers is still working: a second
    # install would fight it for the dpkg lock. Once per container start, not per retry.
    if [ ! -e "$WAITED" ]; then
        start=$SECONDS
        until restored; do
            [ $((SECONDS - start)) -ge "$BUSY_LIMIT" ] && break
            [ $((SECONDS - start)) -ge "$GRACE" ] && ! busy && break
            sleep "$POLL"
        done
        : > "$WAITED"
    fi

    for attempt in 1 2 3; do
        restored && break
        echo "Installing UniFi Network $want (attempt $attempt of 3)"
        install_version "$want" || sleep "$POLL"
    done

    if ! check; then
        # systemd runs this again later (uos-network-guard.service, Restart=on-failure).
        echo "Could not restore UniFi Network $want. It stays stopped and its data is untouched. Trying again later." >&2
        return 1
    fi
    echo "UniFi Network is at $(installed), starting it"
    systemctl start unifi
}

status() {
    local now want
    now=$(installed)
    want=$(remembered)
    echo "Installed UniFi Network: ${now:-none}"
    echo "Newest version that has run on this data: ${want:-none recorded yet}"
    if check 2>/dev/null; then
        echo "Network may start."
    else
        echo "Network is held back until version $want or newer is installed."
    fi
}

case "${1:-}" in
    record | check | restore | status) "$1" ;;
    *) echo "usage: $0 record|check|restore|status" >&2; exit 2 ;;
esac
