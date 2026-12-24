#!/bin/bash
# Keeps the fixes label in compose.yaml equal to a hash of the files in fixes/.
#
# Why: the fixes are files mounted into the container. Changing one does not change
# compose.yaml, so "docker compose up -d" would see nothing to do and the running server
# would keep the old fix. The label changes with the files, and a changed label makes
# Compose recreate the container.
#
# usage: scripts/fixes-hash.sh           print the hash
#        scripts/fixes-hash.sh --write   put it into compose.yaml (after changing fixes/)
#        scripts/fixes-hash.sh --check   fail if compose.yaml has a different one (CI)
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C # the same file order everywhere

label=io.github.flatwarer54.uos-fixes.sha256
hash=$(for file in fixes/*; do printf '%s  %s\n' "$(sha256sum < "$file" | cut -c1-64)" "$file"; done | sha256sum | cut -c1-64)
recorded=$(sed -n "s/^ *$label: //p" compose.yaml)

case "${1:-}" in
    "") echo "$hash" ;;
    --write)
        sed -i "s/^\( *$label: \).*/\1$hash/" compose.yaml
        echo "compose.yaml: $label is $hash"
        ;;
    --check)
        if [ "$recorded" != "$hash" ]; then
            echo "fixes/ changed but the label in compose.yaml did not. Run: scripts/fixes-hash.sh --write" >&2
            exit 1
        fi
        ;;
    *) echo "usage: $0 [--write|--check]" >&2; exit 2 ;;
esac
