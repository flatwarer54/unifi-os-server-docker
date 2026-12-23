# Background: why this setup looks the way it does

Decisions and findings from December 2026. Versions are in [versions/](../versions/).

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

lemker's weak point is release testing, which this repository covers by pinning the image
and testing each update before use. unihosted's separate MongoDB was ruled out: one
container was a requirement, and Network 11 no longer uses MongoDB.

Building our own image was considered and rejected. The work is in testing every
Ubiquiti release, not in the build, and mounting fixes over the stock image avoids it.

## The bug the guard fixes

The image bundles one version of Network. Updates made in the web UI are installed inside
the running container and cached under `/persistent`. When the container is recreated,
UniFi OS normally reinstalls the cached version at boot (`ubnt-dpkg-restore.service`).

When that does not happen, the old bundled Network starts against the newer database and
refuses to run. Several users hit this after lemker v2.0.0
([#244](https://github.com/lemker/unifi-os-server/issues/244),
[#242](https://github.com/lemker/unifi-os-server/issues/242)).

`fixes/network-guard.sh` runs at three points:

1. **Network has started** (`ExecStartPost`): remember the version, if it is the newest yet.
2. **Network is about to start** (`ExecCondition`): skip the start if the installed version
   is older than the remembered one.
3. **Boot** (`uos-network-guard.service`): if the version is too old, wait two minutes for
   UniFi OS to restore it, then install it and start Network.

Details that took testing to find:

- `uos runnable install --version` only finds versions Ubiquiti currently offers to that
  console. A new console was not offered 11.1.61 although it is in the public feed.
- `--direct-url` with the link from the feed works, and cannot be combined with `--version`.
  The guard only accepts links to `https://fw-download.ubnt.com/`.
- dpkg reports the new version before it has finished installing it, so the guard also
  waits for the `installed` state.
- The guard service must not be ordered after `ubnt-dpkg-daemon.service`. That unit runs
  after `multi-user.target`, so it would create an ordering loop.

## Security notes

- **Java4Shell (CVE-2026-114938):** no workaround needed. The image has Java 25.0.5.1, which
  [Debian lists as the patched release](https://security-tracker.debian.org/tracker/CVE-2026-114938).
- **Host access:** the container needs the host's cgroup tree, `NET_ADMIN` and `NET_RAW`,
  because it runs systemd. Treat it as trusted software on that host.
- **Databases** listen on the container's loopback address only and are not published.
- **Old database versions:** MongoDB 3.6 (support ended in April 2021) and PostgreSQL 14
  (November 2026) are past their makers' support dates. Ubiquiti chooses them.
  Updating to Network 11 stops MongoDB; do not swap either one yourself.
- The repository contains no Ubiquiti software. The image is downloaded from lemker's
  registry, and Ubiquiti's [EULA](https://www.ui.com/eula/) applies to it.

## Known problems this repository does not fix

Reported upstream, not reproduced here:

| Platform | Problem | Reported workaround |
|---|---|---|
| Synology | RabbitMQ restart loop | [#242](https://github.com/lemker/unifi-os-server/issues/242) |
| QNAP | Network fails with `status=233/RUNTIME_DIRECTORY` | [#244](https://github.com/lemker/unifi-os-server/issues/244) |
| QNAP, old kernels | Package installs fail on `fchmodat2` | [#244](https://github.com/lemker/unifi-os-server/issues/244) |
| NFS for `/data` | App installs fail with `EBADF` | [#243](https://github.com/lemker/unifi-os-server/issues/243) |
| Bridge networking | Console advertises its internal address | [#247](https://github.com/lemker/unifi-os-server/issues/247) |
