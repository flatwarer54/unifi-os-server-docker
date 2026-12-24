# UniFi OS Server in one Docker container

[![CI](https://github.com/flatwarer54/unifi-os-server-docker/actions/workflows/ci.yml/badge.svg)](https://github.com/flatwarer54/unifi-os-server-docker/actions/workflows/ci.yml)

Deploys Ubiquiti's UniFi OS Server with one command, using
[lemker's image](https://github.com/lemker/unifi-os-server) unmodified. Everything runs in
a single container, including the databases.

This repository adds:

- **A pinned image**, so an update never arrives by surprise.
- **A version guard** that repairs a known problem: recreating the container can bring back
  an older Network application than your database needs, and Network then refuses to start.
- **Tests on the real image** for every change and every new lemker release.

[Why it is built this way](docs/background.md) · [Changelog](CHANGELOG.md) · [All versions](versions/)

## Versions

What you get, read from the running container and checked by CI on every change:

<!-- versions:start -->
| Component | Version |
| --- | --- |
| Image | `ghcr.io/lemker/unifi-os-server:v2.0.0` |
| Image digest | `sha256:1c0c348bc71238a338c19c096723fdf8f1368fa28eb4aebadca6077551ff229d` |
| UniFi OS Server | 6.0.24 |
| UniFi Network (bundled) | 10.6.109-36013-1 |
| UniFi Core | 6.0.132 |
| UniFi Directory | 2.7.7+482 |
| UniFi Identity Update | 1.1.16+58 |
| UniFi Credential Server agent | 1.8.8+2046 |
| ULP-GO | 1.14.10+28 |
| uos command line | 6.0.7 |
| uos agent | 6.0.5 |
| uos discovery client | 6.0.9 |
| Debian | 13.8 |
| systemd | 257.13-1~deb13u1 |
| Java (Eclipse Temurin JRE) | 25.0.5.1.0+2-0 |
| Node.js | 24.22.1 |
| nginx | 1.30.7-1~trixie |
| PostgreSQL (in use) | 14.25-1.pgdg13+1 |
| PostgreSQL (installed, not running) | 16.16-1.pgdg13+1 |
| MongoDB (until Network 11) | 1:3.6.23-ubnt+deb13u1-18+g0b97a9e12d1e |
| RabbitMQ | 4.3.6+ui1-62526+g7a34a0caf4fa |
| Erlang | 27.3.4.17+ui1-58553+g79157f447019 |
| Fluent Bit | 5.0.9 |
| Net-SNMP | 5.9.4+dfsg-2+deb13u1 |
| OpenSSL | 3.5.9-1~deb13u1 |
<!-- versions:end -->

The complete package lists (311 on Intel/AMD, 310 on ARM) are in
[versions/packages-amd64.txt](versions/packages-amd64.txt) and
[versions/packages-arm64.txt](versions/packages-arm64.txt).

Tested on:

| Host | CPU | Docker Engine | Compose | Kernel |
|---|---|---|---|---|
| Ubuntu 26.04, physical PC | amd64 | 29.1.3 | 2.40.3 | 7.0.0-48 |
| Ubuntu 24.04, GitHub runner | amd64 | 28.0.4 | 2.38.2 | 7.0.0-1020 |
| Ubuntu 24.04, GitHub runner | arm64 | 28.0.4 | 2.38.2 | 7.0.0-1020 |

Also tested: updating to Network 11.1.61-38169-1 (amd64), which adds `unifi-matter-controller` 1.0.3
and stops using MongoDB.

A new, unconfigured console uses about 1.2 GiB of memory. The image is a 775 MB download and takes
2.7 GB of disk.

CI uses `actions/checkout` 7.0.1, `actions/upload-artifact` 7.0.2 and ShellCheck 0.9.0.

## Install

You need a Linux host with Docker Engine and the Compose plugin, a 64-bit Intel/AMD or ARM
CPU, and a fixed IP address.

```sh
git clone https://github.com/flatwarer54/unifi-os-server-docker.git
cd unifi-os-server-docker
cp .env.example .env      # set UOS_SYSTEM_IP and DATA_DIR
docker compose up -d
```

Compose downloads the image, creates the data folders, starts UniFi OS and Network with
their databases, and applies the fixes. Network is ready after about a minute.

**Then finish the setup yourself, straight away:** open `https://<host>:11443` and follow the
wizard to name the console and create the owner account. Until you do, anyone who can reach
that page can claim it. The browser warns about the certificate because it is self-signed.

### Settings

| `.env` | Meaning |
|---|---|
| `UOS_SYSTEM_IP` | IP or hostname your UniFi devices use to reach this server. Required. |
| `DATA_DIR` | Where all data lives. Use a local disk, not NFS. |

### Ports

| Port | Use |
|---|---|
| 11443/tcp | Web UI |
| 8080/tcp | Devices report in here |
| 3478/udp | STUN, also needed for remote management |
| 10001/udp | Device discovery |

Optional ports (hotspot, speed test, syslog, Identity) are in `compose.yaml`, commented out.

If a device does not show up, SSH into it and run
`set-inform http://<UOS_SYSTEM_IP>:8080/inform`.

## Check it

```sh
docker compose ps
docker exec unifi-os-server systemctl --failed
docker exec unifi-os-server journalctl -b -u uos-network-guard -u unifi --no-pager
docker exec unifi-os-server cat /persistent/uos-fixes/network-version
```

### Network stays stopped

After a recreate, the guard waits two minutes for UniFi OS to restore your Network version,
then installs it from Ubiquiti's official download feed. If its log says "Could not restore",
that version is not public (an Early Access build, for example). Install the newest version
offered to you, which must be at least the remembered one, and start it:

```sh
docker exec unifi-os-server uos runnable install unifi
docker exec unifi-os-server systemctl start unifi
```

## Back up

Download a backup from the web UI, and copy the data folder with the container stopped so
the databases are consistent:

```sh
set -a; . ./.env; set +a
docker compose stop
sudo tar -C "$DATA_DIR" -czf "unifi-$(date +%F).tgz" .
docker compose start
```

## Update

- **Network application:** update it in the web UI. The guard remembers the new version.
- **UniFi OS:** Dependabot opens a pull request for each new lemker release, and CI deploys it
  on a clean machine. Read the
  [release notes](https://github.com/lemker/unifi-os-server/releases), back up, merge, then
  run `git pull && docker compose up -d`.

**Roll back** by restoring the backup and the old image together. Never run an older image on
newer data.

## Upgrade from lemker v1.x (UniFi OS 5)

Not tested here. The upgrade deletes the old Network files after copying them, so back up first.

1. Set `DATA_DIR` to your existing data folder. The subfolder names match lemker's example.
2. Uncomment the two `var-lib-*` mounts in `compose.yaml`, or Network comes up empty.
3. While the old container is still running, tell the guard which version you have:

   ```sh
   set -a; . ./.env; set +a
   v=$(docker exec unifi-os-server dpkg-query -W -f='${Version}' unifi)
   sudo mkdir -p "$DATA_DIR/persistent/uos-fixes"
   echo "$v" | sudo tee "$DATA_DIR/persistent/uos-fixes/network-version"
   ```

4. Run `docker compose up -d`.

## What is not tested

Consoles with adopted devices, upgrades from UniFi OS 5, Synology and QNAP. See
[known problems](docs/background.md#known-problems-this-repository-does-not-fix).

## Licence

[AGPL-3.0](LICENSE), because the Compose file is based on lemker's example. UniFi OS Server is
proprietary Ubiquiti software under [its own terms](https://www.ui.com/eula/) and is not part of
this repository. Not affiliated with Ubiquiti or lemker.
