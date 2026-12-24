# What was measured

Facts the design rests on, with where each came from and how to see it again. If a number
here and a number you measure disagree, yours is newer: correct this file.

**Where.** GitHub's hosted runners, Ubuntu 24.04, Docker Engine 28.0.4, Compose 2.38.2,
amd64 unless it says arm64. **When.** 23 and 24 December 2026. **What.** Image
`ghcr.io/lemker/unifi-os-server:v2.0.0` (UniFi OS Server 6.0.24), a new console, at most
one simulated device. Nothing here was measured on a busy site or on real hardware.

GitHub keeps test logs for 90 days, so the numbers are copied here. Most are printed again
by every test run, in lines that start with `info` or `pass`.

## Starting

| What | Measured | See it again |
|---|---|---|
| Fresh deployment: time until Network runs, after `docker compose up -d` returns | 24 to 31 s, arm64 34 s | `tests/integration.sh deploy`, "Network running after" |
| Restart: the same | 18 to 28 s, arm64 27 s | the same line, later in the run |
| Memory of a new console | 1.18 to 1.24 GiB | "memory in use" |
| Image | 775 MB to download, 2.7 GB on disk | `docker image ls` (measured for release 1.0.0) |

## Shutdown

| What | Measured | See it again |
|---|---|---|
| Clean shutdown | 20 or 21 s in every run, both CPU types. Exit code 0. | `tests/integration.sh deploy`, "the shutdown took" |
| Shutdown with Docker's default of 10 s | Killed after 11 s. Exit code 137. | `docker stop -t 10 unifi-os-server; docker inspect -f '{{.State.ExitCode}}' unifi-os-server` |
| The databases when killed at 10 s | Both had finished. PostgreSQL logged "database system is shut down" and MongoDB "shutting down with code:0" within about a second of the stop request. On the next start PostgreSQL reported a clean shutdown. | `/var/log/postgresql/*.log` and `/data/unifi/logs` in the container |
| Where the 20 s go | Network, PostgreSQL, MongoDB and RabbitMQ had all stopped 3 s after the stop request. The other 17 s pass in one UniFi OS unit, `shutdown-hooks-holder.service`. What it waits for was not looked into. | `tests/integration.sh deploy`, "services in the order they finished stopping" |
| Stop limits the image sets itself | Network 15 min, PostgreSQL 1 h, MongoDB 5 min, most others 90 s | `docker exec unifi-os-server systemctl show -p TimeoutStopUSec unifi postgresql@14-main unifi-mongodb unifi-core` |

So release 1.0.0 killed the container on every stop, and no damage from it was seen. The
kill at 10 s fell into `shutdown-hooks-holder.service`, after the databases had stopped.
Whether cutting that unit short loses anything is not known.

## Updates and the guard

| What | Measured | See it again |
|---|---|---|
| Installing Network 11.1.61 from Ubiquiti's link | 46 to 49 s | `tests/integration.sh recreate`, between "updating Network" and "Network updated" |
| Where UniFi OS keeps the update | `/persistent/dpkg/trixie/packages/` held `unifi_11.1.61-38169-1_all.deb` and `unifi-matter-controller_1.0.3_amd64.deb`. `/persistent/dpkg/trixie/actions/` had one entry, `unifi`. | `docker exec unifi-os-server ls -R /persistent/dpkg` |
| Recreate, cache intact | UniFi OS's `ubnt-dpkg-restore.service` started 10 s after the container, had the newer version installed at 24 s, and Network ran at 46 s. The guard installed nothing. | `recreate`, "UniFi OS put the newer version back itself" |
| Recreate, cache lost | The old version was refused at start. The guard waited its 120 s, installed, and Network ran 156 s after the recreate. | `recreate`, "the guard restored the newer version" |
| A version that does not exist | The guard reported failure 183 s after the restart: 120 s of waiting, then three quick attempts. Network stayed stopped and systemd scheduled the next run. | `recreate`, "a version that cannot be restored" |
| The unit that restores | `ubnt-dpkg-restore.service` is a one-shot that runs before `unifi.service`. While it works, `systemctl show -p SubState` says `start`. | `docker exec unifi-os-server systemctl show -p Type,SubState,Before ubnt-dpkg-restore` |
| A refused start | `unifi.service` ends up `inactive`, not `failed`. The guard's message is in `journalctl -u unifi`. | `recreate`, "the old version was refused at start" |
| Tools the guard uses | `timeout`, `curl`, `jq` and `dpkg` are in the image. So are `flock`, `python3`, `perl` and `sha256sum`. | `docker exec unifi-os-server sh -c 'command -v timeout curl jq'` |

## A device

The device is `tests/fake-ap.py`. It is not hardware.

| What | Measured | See it again |
|---|---|---|
| First-run setup through the console's API | Works on a fresh deployment | `deploy`, "first-run setup created the owner account" |
| Adoption | Adopted and connected 9 or 10 s after the adopt command, both CPU types | `deploy`, "adopted and connected" |
| After a restart, a backup, two kinds of restore, an update from 1.0.0 and an update of a fix | Still adopted, still connected, and its own key still works | every line that starts "the access point" |

## Backup

| What | Measured | See it again |
|---|---|---|
| Archive of a new console with one device | 20 MB, 5055 entries | `tests/integration.sh backup`, "Backup written" |
| `scripts/backup.sh` from start to end | 27 s. The console is back about 20 s later. | `backup`, "backup.sh took" |
| `scripts/restore.sh` into an empty folder | 3 s, then the server starts | `backup`, "restore.sh took" |
| Restore into an empty folder, and over a running server | Owner signs in, device still adopted, no failed services | `backup`, the lines after each restore |

## The cgroup tree

Each started once and looked at after 30 s:

| `cgroup` | Host's `/sys/fs/cgroup` mounted | `writable-cgroups` | Result |
|---|---|---|---|
| `host` | yes | no | Runs. This is upstream's way and the default here. The container saw the host's tree, `system.slice/docker.service` included, and could create a cgroup at its top. Changing another cgroup's limits was not tried. |
| `private` | yes | no | The container restarts in a loop. |
| `private` | no | no | The container restarts in a loop. |
| `private` | no | yes | Runs. Process 1 is in `/init.scope` of its own tree and cannot see the host's `system.slice/docker.service`. |

Docker's release notes name `writable-cgroups` first in 28.0.0. The last row is
`compose.private-cgroup.yaml`, and the deploy test runs with it on every change.

## Docker and Compose

| What | Seen | See it again |
|---|---|---|
| A fix file is missing | `docker compose up` stops with "bind source path does not exist". Nothing is created. | `deploy`, "compose.yaml without the fixes folder is refused" |
| A fix file is replaced while the container runs | The container keeps the old file, also after `docker compose up -d`, until the label in `compose.yaml` changes | `deploy`, "an update that changes only a fix" |
| `create_host_path: false` in the rendered configuration | Compose 2.38 leaves it out, Compose 5.6 prints it | `tests/compose-files.sh` copes with both |
| An empty `host_ip` | Rejected: "invalid ip address" | `docs/decisions.md`, 11 |

## Dependabot

Seen on 24 December 2026, in the two runs that GitHub started when the settings in
`.github/dependabot.yml` reached `main`. No pull request from Dependabot has been seen.

| What | Seen | See it again |
|---|---|---|
| The 14-day wait for a new image | Not applied. The log says: "No verified registry publication date source for ghcr.io; skipping cooldown for lemker/unifi-os-server:v2.0.0". | `gh run list --event dynamic`, then `gh run view RUN_ID --log` for the run named "docker_compose in /. - Update" |
| The 7-day wait for a new version of an action | Applied. The log says "Initializing cooldown filter" and counts the days since each release. | The same, for the run named "github_actions in /. - Update" |
| What it proposed | Nothing. The image and both actions were the latest: "No update needed". | Both runs |

## Things that mislead

- **`journalctl -b` in the container is not "since this container started".** The journal
  is in the data folder and outlives the container, and a container has the host's boot
  ID. Entries of earlier containers are included. The tests use `--since @<epoch>`.
- **The container's clock zone changes.** It showed US Eastern time before first-run
  setup and the console's own timezone after it. Compare epoch times, not clock times.
- **`uos runnable install --version` can fail for a version that is public.** Ubiquiti
  decides per console what to offer. The feed's link with `--direct-url` works.
  `--direct-url` and `--version` cannot be combined.
- **dpkg reports the new version before it has finished installing it.** Look at the
  package's status as well.
- **Installing over a running Network** starts Network again by itself.
