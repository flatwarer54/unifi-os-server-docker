# UniFi OS Server in one Docker container

[![CI](https://github.com/flatwarer54/unifi-os-server-docker/actions/workflows/ci.yml/badge.svg)](https://github.com/flatwarer54/unifi-os-server-docker/actions/workflows/ci.yml)

Runs Ubiquiti's UniFi OS Server, the software that manages UniFi access points, switches
and gateways, on your own Linux host with one command. It uses
[lemker's image](https://github.com/lemker/unifi-os-server) unmodified, in a single
container that includes the databases.

On top of that image this repository adds:

- **A pinned image**, so an update never arrives by surprise.
- **A version guard** for a known problem: recreating the container can bring back an older
  Network application than your database needs. The guard keeps the old version from
  starting and puts the right one back.
- **A clean shutdown.** Docker's default kills this server after 10 seconds. It needs about 20.
- **Backup and restore scripts**, tested by restoring.
- **Tests on the real image** for every change: install, first-run setup, adopting a
  simulated access point, restart, update, backup and restore.

[Why it is built this way](docs/background.md) ·
[Decisions](docs/decisions.md) ·
[What was measured](docs/observations.md) ·
[Changelog](CHANGELOG.md) ·
[For maintainers and AI agents](AGENTS.md)

## Before you choose this

- **It is a community image.** Ubiquiti has its own installer for UniFi OS Server and does
  not support this one. lemker's image is Ubiquiti's software with a few changes, listed in
  [SECURITY.md](SECURITY.md).
- **This project has not connected a real UniFi device to it.** The tests adopt a simulated
  access point. See [What is not tested](#what-is-not-tested).
- **The console does not know the host's address.** It runs behind Docker's network and
  announces its internal address and port 443 to phone apps and to Ubiquiti's Site Manager,
  instead of the host's address and port 11443
  ([upstream issue 247](https://github.com/lemker/unifi-os-server/issues/247)). Typing
  `https://<host>:11443` works. Finding the console automatically may not.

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

Every installed package is listed in [versions/](versions/).

Tested on:

| Host | CPU | Docker Engine | Compose | What ran |
|---|---|---|---|---|
| Ubuntu 24.04, GitHub runner | amd64 | 28.0.4 | 2.38.2 | All tests, on every change |
| Ubuntu 24.04, GitHub runner | arm64 | 28.0.4 | 2.38.2 | Fresh deployment, setup, adoption, restart |
| Ubuntu 26.04, physical PC | amd64 | 29.1.3 | 2.40.3 | Release 1.0.0 only: fresh deployment and recreate |

Also tested: updating to Network 11.1.61-38169-1 (amd64), which adds
`unifi-matter-controller` 1.0.3 and stops using MongoDB.

A new console uses about 1.2 GiB of memory. The image is a 775 MB download and takes 2.7 GB
of disk.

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
their databases, and applies the fixes. Network is ready within a minute.

**Then finish the setup yourself, straight away:** open `https://<host>:11443` and follow the
wizard to name the console and create the owner account. Until you do, anyone who can reach
that page can claim the console. The browser warns about the certificate because it is
self-signed.

`main` only changes through pull requests that pass every test. To stay on a release
instead, check out its tag. `git tag --list` shows them.

### Settings

| `.env` | Meaning |
|---|---|
| `UOS_SYSTEM_IP` | IP or hostname your UniFi devices use to reach this server. Required. |
| `DATA_DIR` | Where all data lives. Use a local disk, not NFS. |
| `UI_BIND_ADDRESS` | Address of this host on which the web UI listens. Empty: all of them. |
| `DEVICE_BIND_ADDRESS` | Address of this host on which the device ports listen. Empty: all of them. |
| `COMPOSE_FILE` | Set to `compose.yaml:compose.private-cgroup.yaml` for tighter isolation. See below. |

### Ports

| Port | Use |
|---|---|
| 11443/tcp | Web UI |
| 8080/tcp | Devices report in here |
| 3478/udp | STUN, also needed for remote management |
| 10001/udp | Device discovery |

Optional ports (hotspot, speed test, syslog, Identity) are in `compose.yaml`, commented out.

### Who can reach it

Every published port is open on **every network the host is connected to**. Docker opens
them itself, ahead of `ufw` and `firewalld`: a rule in either that blocks port 11443 does
not block it. Docker describes this in
[Packet filtering and firewalls](https://docs.docker.com/engine/network/packet-filtering-firewalls/).

- On a host with one network, behind your router, nothing more is needed. Do not forward
  11443 or 8080 from the internet. Use a VPN to reach the console from outside.
- On a host with several networks, for example one that faces the internet, set
  `UI_BIND_ADDRESS` and `DEVICE_BIND_ADDRESS` in `.env` to the host's address on the network
  where your UniFi devices are.
- To keep the web UI off the network altogether, set `UI_BIND_ADDRESS=127.0.0.1` and reach
  it through SSH: `ssh -L 11443:127.0.0.1:11443 <host>`, then open `https://localhost:11443`.

### Tighter isolation (optional, Docker 28 or newer)

The container runs systemd. By default it gets the host's whole cgroup tree, writable, as
in upstream's example: a root process inside can see the cgroups of everything else on
the host and write to that tree. Docker 28 can give the container its own instead. Add
this line to `.env`, then run `docker compose up -d`:

```sh
COMPOSE_FILE=compose.yaml:compose.private-cgroup.yaml
```

CI runs a fresh deployment, setup, adoption and restart this way on amd64. The recreate and
backup tests run with the default only.

## Connect your devices

Devices report to `http://<UOS_SYSTEM_IP>:8080/inform`. In the web UI, a device that has
found the server shows up as waiting for adoption.

If a device does not show up, SSH into it and run
`set-inform http://<UOS_SYSTEM_IP>:8080/inform`. Upstream's image forwards device discovery
into the container. This project has not tested that part.

## Check it

```sh
docker compose ps
docker exec unifi-os-server systemctl --failed
docker exec unifi-os-server bash /opt/uos-fixes/network-guard.sh status
```

### Network stays stopped

Ask the guard what it sees, and read what it did:

```sh
docker exec unifi-os-server bash /opt/uos-fixes/network-guard.sh status
docker exec unifi-os-server journalctl -u uos-network-guard --no-pager | tail -n 20
```

After a recreate, UniFi OS normally puts your Network version back by itself within half a
minute. If it has not after two minutes, the guard installs that version from Ubiquiti's
official download feed. If that fails, for example without internet, it tries again after a
minute, then less and less often, up to once an hour. Network stays stopped meanwhile and
its data is not touched. To make it try now:

```sh
docker exec unifi-os-server systemctl restart uos-network-guard
```

If its log keeps saying "Could not restore", that version is not public, for example an
Early Access build. Install the newest version offered to you, which must be at least the
remembered one, and start it:

```sh
docker exec unifi-os-server uos runnable install unifi
docker exec unifi-os-server systemctl start unifi
```

Last resort, when you are sure that the remembered version is wrong and the installed one is
right: make the guard forget, and start Network.

```sh
docker exec unifi-os-server rm /persistent/uos-fixes/network-version
docker exec unifi-os-server systemctl start unifi
```

If the installed version really is older than the database, Network will fail to start.
That is the situation the guard exists to prevent.

## Back up and restore

```sh
scripts/backup.sh                 # writes backups/unifi-os-server-<date>.tgz
scripts/backup.sh /mnt/usb        # or into a folder of your choice
```

The script stops the server, archives the whole data folder, and starts the server again.
The console is away for about a minute, longer with more data. Your network keeps working. The archive holds your
settings, keys and password hashes: keep it private, and keep a copy off this host.

To restore, on this host or a new one:

```sh
git clone https://github.com/flatwarer54/unifi-os-server-docker.git   # on a new host
cd unifi-os-server-docker
cp .env.example .env                                                   # as for an install
scripts/restore.sh /path/to/unifi-os-server-<date>.tgz
```

If the folder already has a server or data, `restore.sh` changes nothing and says so. Add
`--replace` to delete what is there and put the backup in its place. That cannot be undone.

CI makes a backup of a console with an owner account and an adopted access point, restores
it into an empty folder and over a running server, and checks each time that the owner can
sign in and that the access point is still adopted.

Backups made in the web UI (Settings, System, Backups) hold the Network settings only. They
are a good second copy and no replacement.

## Update

```sh
scripts/backup.sh
git pull
docker compose up -d
```

If the update changes the image or a fix, Compose recreates the container. The console is
away for a few minutes. Your network keeps working. CI installs an earlier release, sets
it up, adopts an access point and updates it this way.

On release 1.1.0 the first line answers "Permission denied": its scripts were not marked
as executable. Run `bash scripts/backup.sh` there. After the update the line works.

- **Network application:** update it in the web UI, whenever you like. The guard remembers
  the new version.
- **UniFi OS:** comes with a new image. Read the [changelog](CHANGELOG.md) first.

**Roll back** by checking out the release you had and restoring the backup you made before
the update, in that order: `git checkout <release>`, then
`scripts/restore.sh <archive> --replace`. Never run an older image on newer data.
Release 1.0.0 has no restore script and uses the same image as the release after it, so
going back to 1.0.0 needs no restore, only its Compose file. That way back is not tested.

### From release 1.0.0

The Compose project was renamed from `unifi` to `unifi-os-server`, so that it cannot
collide with another project called `unifi`. Remove the old container once, by its old
project name. Your data stays where it is.

```sh
docker stop -t 300 unifi-os-server    # 1.0.0 gave it only 10 seconds to shut down
docker compose -p unifi down
git pull
scripts/backup.sh                     # the server is stopped: a good moment
docker compose up -d
```

CI installs release 1.0.0, sets it up, adopts an access point and updates it exactly this
way. The new settings in `.env.example` are optional.

## Upgrade from lemker v1.x (UniFi OS 5)

Not tested here. The upgrade deletes the old Network files after copying them, so back up
first. `scripts/backup.sh` does not fit yet at that point: copy your data folder by hand,
with the old container stopped.

1. Set `DATA_DIR` to your existing data folder. The subfolder names match lemker's example.
2. Uncomment the two `var-lib-*` mounts in `compose.yaml`, or Network comes up empty.
3. While the old container is still running, tell the guard which version you have:

   ```sh
   set -a; . ./.env; set +a
   v=$(docker exec unifi-os-server dpkg-query -W -f='${Version}' unifi)
   sudo mkdir -p "$DATA_DIR/persistent/uos-fixes"
   echo "$v" | sudo tee "$DATA_DIR/persistent/uos-fixes/network-version"
   ```

4. Stop and remove the old container, then run `docker compose up -d`.

## What is not tested

- **Real UniFi devices.** The simulated access point proves that the server accepts,
  adopts and keeps a device that speaks the inform protocol. It has no radios and applies
  no settings. Firmware updates, device discovery, STUN and remote access are untested.
- **Large or busy sites.** All measurements are from a new console with one device.
- **Running for weeks.** Each test lasts minutes.
- **Upgrades from UniFi OS 5**, Synology, QNAP, NFS, Podman, rootless Docker, hosts that
  enforce SELinux, and Docker older than 28.

Problems reported upstream that this repository does not fix are listed in
[docs/background.md](docs/background.md#known-problems-this-repository-does-not-fix).

## Licence

[AGPL-3.0](LICENSE), because the Compose file is based on lemker's example. UniFi OS Server is
proprietary Ubiquiti software under [its own terms](https://www.ui.com/eula/) and is not part of
this repository. Not affiliated with Ubiquiti or lemker.
