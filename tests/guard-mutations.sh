#!/bin/bash
# Tests the tests. Breaks the guard in one way at a time and runs tests/guard-logic.sh on
# the broken copy. Every break must make a test fail: one that goes unnoticed is a hole in
# the tests. A break that no longer applies means the guard changed; update the list.
# usage: tests/guard-mutations.sh
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d); trap 'rm -rf "${work:?}"' EXIT
n=0

# Without this, a guard that is already broken would make every break look "noticed".
if ! bash "$here/guard-logic.sh" > "$work/baseline" 2>&1; then
    cat "$work/baseline"; echo "FAIL  the tests do not pass on the unbroken guard, fix that first"; exit 1
fi

run() { # number, what breaks, sed -E expression
    local copy="$work/$1.sh" out
    sed -E "$3" "$here/../fixes/network-guard.sh" > "$copy"
    if cmp -s "$copy" "$here/../fixes/network-guard.sh"; then
        echo "FAIL  $2: the break did not apply, update tests/guard-mutations.sh"
    elif out=$(GUARD_SCRIPT="$copy" bash "$here/guard-logic.sh" 2>&1); then
        echo "FAIL  $2: no test noticed"
    else
        echo "pass  $2 (noticed by $(grep -c '^FAIL' <<< "$out") test(s))"
    fi > "$work/$1.result"
}
# All at once: each run takes a few seconds, the ones that make the guard hang up to 30.
try() { n=$((n + 1)); run "$(printf '%02d' "$n")" "$@" & }

try "holds back newer versions instead of older ones"  's/lt "\$want"; then/gt "$want"; then/'
try "holds back the remembered version itself"         's/"\$now" lt "\$want"/"$now" le "$want"/'
try "lets Network start when the package is missing"   's/^    \[ -n "\$want" \] \|\| return 0$/&; [ -n "$(installed)" ] || return 0/'
try "lets the record move down"                        '/compare-versions "\$\(remembered\)" lt "\$now"/d'
try "accepts a download from any host"                 's|\[\[ "\$url" == https://fw-download.ubnt.com/\* \]\]|[ -n "$url" ]|'
try "accepts a download without TLS"                   's|== https://fw-download|== http*://fw-download|'
try "asks the feed for the wrong version"              's/version~~v\$1/version~~$1/'
try "asks the feed for the wrong platform"             's/platform="uos-deb/platform="uos-debian/'
try "never installs by name"                           's/^    timeout "\$INSTALL_LIMIT" uos runnable install unifi --version "\$1" \&\& return$/    :/'
try "never falls back to the feed"                     's/^    url=\$\(package_url "\$1"\) \|\| return$/    return 1/'
try "lets an install hang forever"                     's/timeout "\$INSTALL_LIMIT" //'
try "ignores a half-installed package"                 's/^restored\(\) \{ settled \&\& check/restored() { check/'
try "does not wait for UniFi OS to restore"            's/ \&\& ! busy \&\& break/ \&\& break/'
try "never sees UniFi OS installing"                   's/auto-restart\*\) return 0 ;;/auto-restart*) return 1 ;;/'
try "waits forever for a stuck installer"              '/-ge "\$BUSY_LIMIT" \] \&\& break/d'
try "waits again on every retry"                       's/^    if \[ ! -e "\$WAITED" \]; then$/    if true; then/'
try "never marks the wait as done"                     '/^        : > "\$WAITED"$/d'
try "tries the install only once"                      's/for attempt in 1 2 3; do/for attempt in 1; do/'
try "starts Network although the restore failed"       's/^    if ! check; then$/    if false; then/'
try "never starts Network after a restore"             '/^    systemctl start unifi$/d'
try "restore does nothing"                             's/^    check 2>\/dev\/null \&\& return 0$/    return 0/'
try "status always says Network may start"             's/^    if check 2>\/dev\/null; then$/    if true; then/'
wait

cat "$work"/*.result
! grep -q '^FAIL' "$work"/*.result
