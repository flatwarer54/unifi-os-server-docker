# Background: why this setup looks the way it does

What the project is for and what it found out. Single decisions with their reasons are in
[decisions.md](decisions.md), measurements in [observations.md](observations.md), versions
in [versions/](../versions/).

## What UniFi OS Server is

Ubiquiti ships UniFi OS Server as an installer that contains a complete container image:
Debian with systemd, UniFi OS, the Network application and their databases. Nobody
outside Ubiquiti rebuilds the application. Community projects extract that image and
adapt it to Docker.

## Why lemker's image

| | [lemker/unifi-os-server](https://github.com/lemker/unifi-os-server) | [unihosted/unifi-os-server-docker](https://github.com/unihosted/unifi-os-server-docker) |
|---|---|---|
| New Ubiquiti versions | Detected automatically, last 7 shipped the same day | Added by hand, 1 to 22 days later |
| Vendor image | Original layers, thin layer on top | Flattened and rebuilt, Node and Java patched |
| Database | Bundled | Separate MongoDB by default |
| Major upgrades | `latest` moves straight away | Opt-in |
| Licence | AGPL-3.0 | None |

Compared in December 2026. lemker's weak point is release testing, which this repository
covers by pinning the image and testing each update before use. unihosted's separate
MongoDB was ruled out: one container was a requirement, and Network 11 no longer uses
MongoDB.

Building our own image was considered and rejected. The work is in testing every
Ubiquiti release, not in the build, and mounting fixes over the stock image avoids it.

## What lemker's image changes

Read from the v2.0.0 Dockerfile and scripts. The image is Ubiquiti's, with one layer on top:

- An entry script that gives the console an identity, sets the address devices are told
  to use (`UOS_SYSTEM_IP`), moves Network's data when coming from UniFi OS 5, and patches
  a few things on Synology.
- A patch to the web UI that makes the UniFi OS row on the Updates page read-only, so that
  UniFi OS is only updated by changing the image.
- A forwarder for device discovery: UDP port 10002 in the container, published as 10001.
- Login consoles are switched off.

## The bug the guard fixes

The image bundles one version of Network. Updates made in the web UI are installed inside
the running container and cached under `/persistent`. When the container is recreated,
UniFi OS normally reinstalls the cached version at boot (`ubnt-dpkg-restore.service`).

When that does not happen, the old bundled Network starts against the newer database and
refuses to run. Several users hit this after lemker v2.0.0
([#244](https://github.com/lemker/unifi-os-server/issues/244),
[#242](https://github.com/lemker/unifi-os-server/issues/242)). One report in #244 is a
plain recreate with `/persistent` mounted, not an upgrade from UniFi OS 5.

`fixes/network-guard.sh` runs at three points:

1. **Network has started** (`ExecStartPost`): remember the version, if it is the newest yet.
2. **Network is about to start** (`ExecCondition`): skip the start if the installed version
   is older than the remembered one.
3. **Boot** (`uos-network-guard.service`): if the version is too old, give UniFi OS time to
   restore it, then install it and start Network. If that fails, systemd runs the guard
   again later, for as long as the container runs.

Details that took testing to find:

- With its cache intact, UniFi OS restores the version itself in about 14 seconds and the
  guard has nothing to do. `tests/integration.sh recreate` checks both cases: cache
  intact, and cache lost.
- `uos runnable install --version` only finds versions Ubiquiti currently offers to that
  console. A new console was not offered 11.1.61 although it is in the public feed.
- `--direct-url` with the link from the feed works, and cannot be combined with `--version`.
  The guard only accepts links to `https://fw-download.ubnt.com/`.
- dpkg reports the new version before it has finished installing it, so the guard also
  waits for the `installed` state.
- The guard service must not be ordered after `ubnt-dpkg-daemon.service`. That unit runs
  after `multi-user.target`, so it would create an ordering loop.

The image has its own service for a related case, `uos-reinstall-apps.service`: after an
upgrade from UniFi OS 5 it reinstalls the apps that were installed before. Upstream's
branch `fix-app-reinstall-version` (two commits, 15 December 2026, not released) extends
it to apps that are outdated in the image. The guard treats that service as one of UniFi
OS's installers and waits while it runs. When a release contains the change, run the
recreate test against that image before deciding whether the guard is still needed.

## Shutdown

The image stops on the signal systemd expects and then shuts its services down in order.
That took 20 to 21 seconds whenever it was measured. Docker allows 10 seconds by default
and then kills the container, which is what release 1.0.0 did on every stop, restart and
recreate. `compose.yaml` now allows five minutes.

What was seen when the container was killed: exit code 137, and both databases had
already finished stopping. They stop within 3 seconds. The other 17 pass in a UniFi OS
unit, `shutdown-hooks-holder.service`, and the kill fell into that. No damaged data was
seen. The measurement was on an empty console, so it says little about a busy one.

## What the console announces

The console runs behind Docker's network and does not know the host's address. To local
discovery and to Ubiquiti's Site Manager it announces its internal address and port 443
([#247](https://github.com/lemker/unifi-os-server/issues/247), with an open pull request
upstream). The reporter's phone app needed a second try. Connecting by hand to
`https://<host>:11443` works. Devices should not be affected in the same way: Network is
given `UOS_SYSTEM_IP` as the address to tell them (`system_ip`, which the deployment test
checks).

## Security notes

- **Java4Shell (CVE-2026-114938):** no workaround needed. The image has Java 25.0.5.1, which
  [Debian lists as the patched release](https://security-tracker.debian.org/tracker/CVE-2026-114938).
- **Host access:** the container runs systemd and needs `NET_ADMIN`, `NET_RAW` and a
  writable cgroup tree. By default that is the host's tree. `compose.private-cgroup.yaml`
  gives it its own on Docker 28 or newer. Either way, treat the container as trusted
  software on that host.
- **Published ports** are opened by Docker ahead of `ufw` and `firewalld`. See README,
  "Who can reach it".
- **Databases** listen on the container's loopback address only and are not published.
- **Old database versions:** MongoDB 3.6 (support ended in April 2021) and PostgreSQL 14
  (November 2026) are past their makers' support dates. Ubiquiti chooses them.
  Updating to Network 11 stops MongoDB; do not swap either one yourself.
- **Where the image comes from:** lemker's registry, pinned by digest. It has no signed
  record of how it was built, so the digest proves that the image has not changed since
  it was pinned, and nothing about how it was made.
- The repository contains no Ubiquiti software. Ubiquiti's
  [EULA](https://www.ui.com/eula/) applies to the image.

## Known problems this repository does not fix

Reported upstream, not reproduced here:

| Platform | Problem | Reported workaround |
|---|---|---|
| Synology | RabbitMQ restart loop | [#242](https://github.com/lemker/unifi-os-server/issues/242) |
| QNAP | Network fails with `status=233/RUNTIME_DIRECTORY` | [#244](https://github.com/lemker/unifi-os-server/issues/244) |
| QNAP, old kernels | Package installs fail on `fchmodat2` | [#244](https://github.com/lemker/unifi-os-server/issues/244) |
| NFS for `/data` | App installs fail with `EBADF` | [#243](https://github.com/lemker/unifi-os-server/issues/243) |
| Bridge networking | Console announces its internal address | [#247](https://github.com/lemker/unifi-os-server/issues/247) |
