#!/bin/bash
# Checks the guard's decisions with real dpkg version comparison and stand-ins for UniFi.
# usage: tests/guard-logic.sh
F="$(cd "$(dirname "$0")/.." && pwd)/fixes"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir "$T/bin"; cp "$F/network-guard.sh" "$T/g.sh"
cat > "$T/bin/dpkg-query" <<STUB
#!/bin/bash
case "\$*" in *Status-Status*) [ -f "$T/unsettled" ] && { rm "$T/unsettled"; echo unpacked; } || echo installed;; *) cat "$T/ver" 2>/dev/null;; esac
STUB
cat > "$T/bin/uos" <<STUB
#!/bin/bash
echo "uos \$*" >> "$T/calls"
[ -f "$T/uosfail" ] && exit 1
case "\$4" in
 --version) [ -f "$T/byname-refused" ] && exit 1; echo "\$5" > "$T/ver";;
 --direct-url) echo 11.1.61-38169-1 > "$T/ver";;
esac
STUB
printf '#!/bin/bash\necho "curl $*" >> "%s/feed"\n' "$T" > "$T/bin/curl"
printf '#!/bin/bash\ncat "%s/url" 2>/dev/null\n' "$T" > "$T/bin/jq"
printf '#!/bin/bash\necho "systemctl $*" >> "%s/calls"\n' "$T" > "$T/bin/systemctl"
chmod +x "$T"/bin/*; export PATH="$T/bin:$PATH" GUARD_STATE="$T/st/ver" GUARD_POLL=0
fail=0; ok(){ if [ "$2" = "$3" ]; then echo "pass  $1"; else echo "FAIL  $1: got [$2] want [$3]"; fail=1; fi; }
g(){ bash "$T/g.sh" "$@" >"$T/out" 2>&1; echo $?; }
OLD=10.6.109-1-1; NEW=11.1.61-38169-1
echo $OLD > "$T/ver"
ok "no record: check allows start" "$(g check)" 0
ok "record writes version" "$(g record; cat "$GUARD_STATE")" "$(printf '0\n%s' $OLD)"
echo $NEW > "$T/ver"; g record >/dev/null; ok "record moves up" "$(cat "$GUARD_STATE")" $NEW
ok "same version allowed" "$(g check)" 0
echo $OLD > "$T/ver"; ok "older version blocked" "$(g check)" 1
g record >/dev/null; ok "record never moves down" "$(cat "$GUARD_STATE")" $NEW
echo 9.9.9-1-1 > "$T/ver"; ok "9.x sorts below 11.x" "$(g check)" 1
: > "$T/ver"; ok "missing package blocked" "$(g check)" 1
echo $OLD > "$T/ver"; : > "$T/calls"; ok "restore succeeds" "$(g restore)" 0
ok "restore installs exact version then starts" "$(cat "$T/calls")" "$(printf 'uos runnable install unifi --version %s\nsystemctl start unifi' $NEW)"
: > "$T/calls"; ok "restore is a no-op when current" "$(g restore; cat "$T/calls")" 0
echo $OLD > "$T/ver"; touch "$T/uosfail"; : > "$T/calls"; ok "failed restore reports failure" "$(g restore)" 1
ok "failed restore tries 3x, never starts Network" "$(grep -c uos "$T/calls") $(grep -c systemctl "$T/calls")" "3 0"
rm -f "$T/uosfail" "$T/feed"; touch "$T/byname-refused"; L=https://fw-download.ubnt.com/data/unifi/x.deb
echo $OLD > "$T/ver"; echo $L > "$T/url"; : > "$T/calls"; ok "refused by name: official link used" "$(g restore) $(grep -c -- "--direct-url $L" "$T/calls") $(grep -c 'systemctl start' "$T/calls")" "0 1 1"
ok "feed asked for exact version" "$(grep -c "version~~v$NEW&" "$T/feed")" 1
echo $OLD > "$T/ver"; echo https://evil.example/x.deb > "$T/url"; : > "$T/calls"; ok "other download hosts rejected" "$(g restore) $(grep -c direct-url "$T/calls")" "1 0"
: > "$T/url"; echo $OLD > "$T/ver"; : > "$T/calls"; ok "version not in feed: stays stopped" "$(g restore) $(grep -c 'systemctl' "$T/calls")" "1 0"
rm "$T/byname-refused"; echo $NEW > "$T/ver"; echo $OLD > "$T/ver"; touch "$T/unsettled"; ok "waits for a half-installed package" "$(g restore; [ -f "$T/unsettled" ] && echo skipped)" 0
ok "bad argument rejected" "$(g nonsense)" 2
exit $fail
