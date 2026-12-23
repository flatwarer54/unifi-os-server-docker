#!/bin/bash
# Records the version of everything in the running container.
# usage: scripts/versions.sh OUTPUT_DIR [CONTAINER]
# Writes components.md (what matters, same on every CPU type) and
# packages-ARCH.txt (every installed package). CI compares both with versions/.
set -euo pipefail

out=${1:?usage: scripts/versions.sh OUTPUT_DIR [CONTAINER]}
c=${2:-unifi-os-server}
compose="$(dirname "$0")/../compose.yaml"

x() { docker exec "$c" "$@"; }
row() { printf '| %s | %s |\n' "$1" "$2"; }
pkg() { row "$1" "$(x dpkg-query -W -f='${Version}' "$2")"; }

mkdir -p "$out"
x dpkg-query -W -f='${Package} ${Version}\n' | LC_ALL=C sort > "$out/packages-$(x dpkg --print-architecture).txt"

{
    row Component Version
    row --- ---
    image=$(sed -n 's/^ *image: //p' "$compose")
    row "Image" "\`${image%@*}\`"
    row "Image digest" "\`${image#*@}\`"
    row "UniFi OS Server" "$(x cut -d. -f3-5 /usr/lib/version | tr -d v)"
    pkg "UniFi Network (bundled)" unifi
    pkg "UniFi Core" unifi-core
    pkg "UniFi Directory" unifi-directory
    pkg "UniFi Identity Update" unifi-identity-update
    pkg "UniFi Credential Server agent" ucs-agent
    pkg "ULP-GO" ulp-go
    pkg "uos command line" uos
    pkg "uos agent" uos-agent
    pkg "uos discovery client" uos-discovery-client
    row "Debian" "$(x cat /etc/debian_version)"
    pkg "systemd" systemd
    pkg "Java (Eclipse Temurin JRE)" temurin-25-jre
    pkg "Node.js" node24
    pkg "nginx" nginx
    pkg "PostgreSQL (in use)" postgresql-14
    pkg "PostgreSQL (installed, not running)" postgresql-16
    pkg "MongoDB (until Network 11)" mongodb-server
    pkg "RabbitMQ" ui-rabbitmq-server
    pkg "Erlang" ui-erlang
    pkg "Fluent Bit" fluent-bit
    pkg "Net-SNMP" snmpd
    pkg "OpenSSL" openssl
} > "$out/components.md"
