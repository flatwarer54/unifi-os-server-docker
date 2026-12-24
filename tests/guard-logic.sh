#!/bin/bash
# Tests the guard's decisions without UniFi. Version comparison is real dpkg; dpkg-query,
# uos, curl, jq and systemctl are stand-ins that read and write files in a sandbox.
# Runs in seconds. Needs Linux with dpkg (WSL works).
# usage: tests/guard-logic.sh
#
# tests/guard-mutations.sh checks that these tests notice when the guard is broken.
# If you change the guard, change both.
guard="${GUARD_SCRIPT:-$(cd "$(dirname "$0")/.." && pwd)/fixes/network-guard.sh}"

export BOX; BOX=$(mktemp -d); trap 'rm -rf "${BOX:?}"' EXIT
mkdir "$BOX/bin"

# ---------------------------------------------------------------- stand-ins

# The installed version is in $BOX/version. $BOX/unsettled counts how many more times
# dpkg will say the package is only unpacked.
cat > "$BOX/bin/dpkg-query" << 'STUB'
#!/bin/bash
case "$*" in
    *Status-Status*)
        n=$(cat "$BOX/unsettled" 2> /dev/null || echo 0)
        if [ "$n" -gt 0 ]; then echo $((n - 1)) > "$BOX/unsettled"; echo unpacked; else echo installed; fi ;;
    *) cat "$BOX/version" 2> /dev/null ;;
esac
STUB

# uos runnable install unifi --version X | --direct-url URL
cat > "$BOX/bin/uos" << 'STUB'
#!/bin/bash
echo "uos $*" >> "$BOX/calls"
[ -e "$BOX/uos-hangs" ] && exec sleep 30
[ -e "$BOX/uos-fails" ] && exit 1
case "$4" in
    --version) [ -e "$BOX/uos-refuses-name" ] && exit 1; echo "$5" > "$BOX/version" ;;
    --direct-url) cp "$BOX/version-behind-link" "$BOX/version" ;;
esac
STUB

# The feed: curl records what was asked, jq answers with the link in $BOX/link.
printf '#!/bin/bash\necho "curl $*" >> "$BOX/feed"\n' > "$BOX/bin/curl"
printf '#!/bin/bash\ncat "$BOX/link" 2> /dev/null\n' > "$BOX/bin/jq"

# "systemctl show" is the guard asking whether one of UniFi OS's installers is running.
# $BOX/busy counts how many more times the answer is yes. When it runs out and
# $BOX/restores-itself exists, UniFi OS has put that version back by itself.
cat > "$BOX/bin/systemctl" << 'STUB'
#!/bin/bash
if [ "$1" = show ]; then
    echo "systemctl $*" >> "$BOX/looks"
    n=$(cat "$BOX/busy" 2> /dev/null || echo 0)
    if [ "$n" -gt 0 ]; then
        echo $((n - 1)) > "$BOX/busy"
        [ "$n" = 1 ] && [ -e "$BOX/restores-itself" ] && cp "$BOX/restores-itself" "$BOX/version"
        echo start
    else
        echo dead
    fi
else
    echo "systemctl $*" >> "$BOX/calls"
    if [ "$(cat "$BOX/unsettled" 2> /dev/null || echo 0)" -gt 0 ]; then : > "$BOX/started-while-unpacking"; fi
fi
exit 0
STUB
chmod +x "$BOX"/bin/*

export PATH="$BOX/bin:$PATH"
export GUARD_STATE="$BOX/state/network-version" GUARD_WAITED="$BOX/waited"
export GUARD_POLL=0 GUARD_GRACE=0 GUARD_BUSY_LIMIT=5 GUARD_INSTALL_LIMIT=5

# ---------------------------------------------------------------- helpers

OLD=10.6.109-36013-1   # what the image bundles
NEW=11.1.61-38169-1    # what the user updated to
LINK=https://fw-download.ubnt.com/data/unifi/x.deb
failed=0

fresh() { # every test starts here: old version installed, nothing remembered
    local f
    for f in state calls feed looks link busy unsettled waited restores-itself started-while-unpacking uos-hangs uos-fails uos-refuses-name; do
        rm -rf "${BOX:?}/$f"
    done
    echo "$OLD" > "$BOX/version"; echo "$NEW" > "$BOX/version-behind-link"; : > "$BOX/calls"
}
has() { echo "$1" > "$BOX/version"; }                                   # the installed version
knows() { mkdir -p "$BOX/state"; echo "$1" > "$GUARD_STATE"; }          # the remembered version
guard() { timeout 30 bash "$guard" "$@" > "$BOX/out" 2>&1; code=$?; }  # 124 = the guard hung
count() { grep -c -- "$1" "$BOX/${2:-calls}" 2> /dev/null; }
expect() { # what, got, wanted
    if [ "$2" = "$3" ]; then echo "pass  $1"; else echo "FAIL  $1: got [$2] want [$3]"; failed=1; fi
}

# ---------------------------------------------------------------- check: may Network start?

fresh; guard check
expect "nothing remembered: Network may start" "$code" 0

fresh; knows "$OLD"; guard check
expect "same version as remembered: may start" "$code" 0

fresh; knows "$OLD"; has "$NEW"; guard check
expect "newer than remembered: may start" "$code" 0

fresh; knows "$NEW"; guard check
expect "older than remembered: held back" "$code $(count 'older than its database' out)" "1 1"

fresh; knows "$NEW"; has 9.9.9-1-1; guard check
expect "9.x is older than 11.x (version order, not text order)" "$code" 1

fresh; knows "$NEW"; : > "$BOX/version"; guard check
expect "package missing: held back" "$code" 1

# ---------------------------------------------------------------- record: remember what has run

fresh; guard record
expect "first start is remembered" "$code $(cat "$GUARD_STATE")" "0 $OLD"

has "$NEW"; guard record
expect "an update moves the record up" "$(cat "$GUARD_STATE")" "$NEW"

has "$OLD"; guard record
expect "an older version never moves it down" "$(cat "$GUARD_STATE")" "$NEW"

fresh; : > "$BOX/version"; guard record
expect "nothing installed: nothing remembered" "$code $([ -e "$GUARD_STATE" ] && echo written)" "0 "

# ---------------------------------------------------------------- restore: put the version back

fresh; knows "$NEW"; has "$NEW"; guard restore
expect "right version already there: nothing to do" "$code $(cat "$BOX/calls")" "0 "

fresh; knows "$NEW"; guard restore
expect "old version: installs the remembered one, then starts Network" "$code $(cat "$BOX/calls")" \
    "0 $(printf 'uos runnable install unifi --version %s\nsystemctl start unifi' "$NEW")"

fresh; knows "$NEW"; : > "$BOX/uos-refuses-name"; echo "$LINK" > "$BOX/link"; guard restore
expect "not offered by name: installs from the official link" "$code $(count "--direct-url $LINK") $(count 'systemctl start unifi')" "0 1 1"
# shellcheck source=/dev/null
platform="uos-deb$(. /etc/os-release && echo "$VERSION_ID")-$(dpkg --print-architecture)"
expect "the feed is asked for exactly that version and platform" "$(count "platform~~$platform&filter=eq~~version~~v$NEW&" feed)" 1

fresh; knows "$NEW"; : > "$BOX/uos-refuses-name"; echo https://evil.example/x.deb > "$BOX/link"; guard restore
expect "a link to another host is refused" "$code $(count direct-url) $(count 'systemctl start')" "1 0 0"

fresh; knows "$NEW"; : > "$BOX/uos-refuses-name"; echo http://fw-download.ubnt.com/x.deb > "$BOX/link"; guard restore
expect "a link without TLS is refused" "$code $(count direct-url)" "1 0"

fresh; knows "$NEW"; : > "$BOX/uos-refuses-name"; guard restore
expect "version not in the feed: Network stays stopped" "$code $(count 'systemctl start')" "1 0"

fresh; knows "$NEW"; : > "$BOX/uos-fails"; guard restore
expect "install keeps failing: three tries, Network stays stopped" "$code $(count 'uos ') $(count 'systemctl start') $(count 'Could not restore' out)" "1 3 0 1"

fresh; knows "$NEW"; : > "$BOX/uos-hangs"; began=$SECONDS; GUARD_INSTALL_LIMIT=1 guard restore
expect "an install that hangs is cut off" "$code $([ $((SECONDS - began)) -lt 20 ] && echo in-time)" "1 in-time"

# UniFi OS's own installer is at work and puts the version back: the guard must not install over it.
fresh; knows "$NEW"; echo 3 > "$BOX/busy"; echo "$NEW" > "$BOX/restores-itself"; guard restore
expect "UniFi OS restores it itself: the guard waits and installs nothing" "$code $(count 'uos ') $(count 'systemctl start unifi')" "0 0 1"
expect "the wait is marked as done for this container start" "$([ -e "$GUARD_WAITED" ] && echo marked)" marked

# The version is back but dpkg is still unpacking it: Network must not be started yet.
fresh; knows "$NEW"; echo 2 > "$BOX/busy"; echo "$NEW" > "$BOX/restores-itself"; echo 5 > "$BOX/unsettled"; guard restore
expect "half-installed package: Network is not started early" "$code $([ -e "$BOX/started-while-unpacking" ] && echo early)" "0 "

fresh; knows "$NEW"; echo 1000000 > "$BOX/busy"; GUARD_BUSY_LIMIT=1 guard restore
expect "an installer that never finishes: the guard stops waiting and installs" "$code $(count 'uos ')" "0 1"

fresh; knows "$NEW"; echo 3 > "$BOX/busy"; : > "$GUARD_WAITED"; guard restore
expect "a retry in the same container start does not wait again" "$code $(count 'uos ') $(count show looks)" "0 1 "

# ---------------------------------------------------------------- status and usage

fresh; knows "$NEW"; guard status
expect "status says when Network is held back" "$code $(count 'held back' out)" "0 1"

fresh; knows "$OLD"; guard status
expect "status says when Network may start" "$code $(count 'may start' out)" "0 1"

guard nonsense
expect "unknown command is refused" "$code" 2

exit $failed
