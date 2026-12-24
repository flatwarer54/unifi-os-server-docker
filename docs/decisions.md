# Decisions

Each entry says what was decided, why, what was turned down, and what would make it worth
deciding again. Numbers that back a decision are in [observations.md](observations.md).
The story of the project is in [background.md](background.md).

If you change one of these, change its entry. A decision whose reason has gone is the most
expensive thing a later reader can inherit.

## 1. Use lemker's image as it is. Do not build one.

**Why.** The owner decided it. The work in running UniFi OS Server under Docker is testing
every Ubiquiti release, not building an image, and lemker already tracks releases within a
day. An own image would add a build to maintain and remove nothing from the testing.

**Turned down.** Building from Ubiquiti's installer. unihosted's image, which has no licence
and uses a separate MongoDB.

**Decide again when** lemker stops releasing, or a release needs a change that cannot be
mounted over the image.

## 2. One container. The databases stay inside it.

**Why.** The owner decided it: no separate database. Ubiquiti ships PostgreSQL and MongoDB
inside the image and chooses their versions. Network 11 stops using MongoDB on its own.

**Turned down.** A MongoDB or PostgreSQL service in the Compose file.

**Decide again when** Ubiquiti itself supports external databases.

## 3. Fixes are files mounted over the image.

**Why.** It follows from decision 1. The four files in `fixes/` are mounted read-only into
the stock image: one script and three systemd files.

**What it costs.**

- Docker mounts each file by its identity on disk. `git pull` writes a new file, and a
  running container keeps the old one. A restart does not help. Only a new container does.
  This is why `compose.yaml` carries a label with a hash of `fixes/`
  (`scripts/fixes-hash.sh`): a changed label makes `docker compose up -d` recreate the
  container. CI fails when the label is stale.
- If a file is missing, Docker's short mount syntax creates an empty folder in its place
  and the server runs without the fix, silently. The long syntax with
  `create_host_path: false` makes Docker refuse instead. `tests/integration.sh deploy`
  checks that.

**Turned down.** Mounting the folders instead of the files: that would hide any file
UniFi OS puts into `unifi.service.d` itself. Telling users to add `--force-recreate`:
a step people forget.

## 4. The image is pinned by tag and digest. Updates wait.

**Why.** `latest` moved users from UniFi OS 5 to 6 without asking, and early users of
lemker v2.0.0 hit upgrade bugs. The digest makes the image impossible to change under the
same tag. Dependabot was meant to propose a new image only after it had been out for 14
days. It does not: for images on ghcr.io it has no publication date and skips the wait
(seen on 24 December 2026: `docs/observations.md`, "Dependabot"). The setting stays, in
case that changes. Until then the waiting is the maintainer's:
CONTRIBUTING.md, "Updating the image".

**What it costs.** A pull request that changes the image always fails the step "Recorded
versions match the image", because the contents changed. That is on purpose: a person has
to read what changed. `scripts/update-versions.sh` is the next step, and the failure
message says so.

**Turned down.** Dependabot's `semver-major-days`: it is not supported for Docker images,
so one waiting time is used for everything.

## 5. The guard remembers a version only after it has started.

**Why.** `ExecStartPost` runs once Network reports that it is up. A version that is
remembered has therefore opened this database successfully at least once.

**Known gap.** If a newer Network starts, begins to change the database and dies before it
reports that it is up, that version is not remembered. A recreate would then let the old
bundled version start against a database that is partly migrated. Nobody has reported
this, and it was not reproduced here.

**Turned down for now.** Remembering before the start (`ExecStartPre`). It closes the gap
and opens another: a version that never worked would be enforced. It is a second code path
and it was not tested.

**Decide again when** someone can reproduce the gap. Then test both orders on the real image.

## 6. After a recreate, the guard waits before it installs anything.

**Why.** UniFi OS has its own repair (`ubnt-dpkg-restore.service`), and it works when its
cache is intact: 14 seconds, measured. Two installs at once would fight over dpkg's lock.
So the guard waits 120 seconds, and longer while one of UniFi OS's installers is running,
up to 15 minutes. It waits once per container start, not on every retry.

**What is a guess.** 120 seconds. The measured repair took 14. The image also has a later
boot hook (`45-ubnt-dpkg-rescue.sh`) whose effect and timing were not looked into. The
cost of waiting too long is two minutes of extra downtime in the rare case that the guard
has to act.

**Turned down.** Ordering the guard after `ubnt-dpkg-daemon.service`: that unit runs after
`multi-user.target`, so it makes an ordering loop. Installing at once: races the repair.

## 7. When the guard cannot restore the version, it keeps trying.

**Why.** The usual cause is no internet at that moment. systemd restarts the guard after
one minute, then less often, up to once an hour (`Restart=on-failure` with
`RestartSteps`). Network stays stopped and the data is not touched. Each install is cut
off after 30 minutes so that one hung download cannot block the retries.

**Turned down.** Giving up after three tries, which release 1.0.0 did: an outage of a few
minutes at the wrong time then needed a person. A loop inside the script: systemd already
does this, and shows it in `systemctl status`.

## 8. The guard installs only from Ubiquiti's download host, over TLS. It does not check a checksum.

**Why no checksum.** The feed gives one. But `uos runnable install --direct-url` downloads
the file itself, so checking would mean downloading it a second time or installing from a
local file, a path that was never tested. The checksum also comes from the same feed, over
the same TLS connection, as the link: it would catch a damaged download and not a
dishonest feed.

**Decide again when** `uos` can take a checksum, or installing a local file has been tested.

## 9. A shutdown gets five minutes.

**Why.** A clean shutdown took 20 to 21 seconds in every measurement. Docker's default
allows 10 and then kills. Five minutes is what the image gives MongoDB to stop, and 14
times what was measured. A shutdown that finishes early does not wait for the rest.

**What was and was not seen.** With 10 seconds the container was killed (exit code 137).
Both databases had already logged a clean stop by then: they stop within 3 seconds, and
the other 17 pass in a UniFi OS unit called `shutdown-hooks-holder.service`. No damage was
seen. The measurement was on an idle, empty console, and what that unit does was not
looked into. The longer allowance removes a risk. It does not repair damage that was
observed.

**Turned down.** 15 minutes or an hour, the limits the image gives Network and PostgreSQL:
if something hangs, `docker compose down` would hang that long.

## 10. The host's cgroup tree by default. A private one as an option.

**Why.** systemd in the container needs a writable cgroup tree. Upstream gives it the
host's. Docker 28.0 added `writable-cgroups`, which gives the container its own, and the
server works with it. It is not the default because it needs Docker 28 and Compose 2.24,
and because only the fresh-deployment test runs with it.

**What it costs.** Compose cannot remove one entry from a list, so
`compose.private-cgroup.yaml` repeats the whole list of mounts. `tests/compose-files.sh`
fails if the two lists differ in anything but the cgroup mount.

**Decide again when** the recreate and backup tests have run with it and Docker 28 is the
oldest version anyone uses. Then make it the default and turn the old way into the option.

## 11. Ports are open on every address by default, as upstream has them.

**Why.** Changing the default to IPv4 only (`0.0.0.0`) would cut off anyone who reaches
the console over IPv6. `UI_BIND_ADDRESS` and `DEVICE_BIND_ADDRESS` narrow it for those who
need to.

**A trap.** An empty address is not valid in Compose's long port syntax, and
`${VAR:-0.0.0.0}` changes the default. The lines use `${VAR:+${VAR:-}:}`, which adds
"address:" only when the variable is set. The inner `:-` looks useless and is not:
without it Compose 2.38 prints "variable is not set" for every port line.

## 12. The Compose project is called `unifi-os-server`.

**Why.** Release 1.0.0 called it `unifi`. Compose treats two folders with the same
project name as one project: they share a network, and each sees the other's containers
as leftovers to clean up. A second project called `unifi` is likely on a host that
already ran a UniFi controller.

**What it costs.** One manual step for anyone coming from 1.0.0. It is in the README and
`tests/integration.sh upgrade` runs it.

## 13. Bridge networking, as upstream has it.

**Why.** It is what upstream documents and what every test here ran with.

**What it costs.** The console announces its internal address
([upstream issue 247](https://github.com/lemker/unifi-os-server/issues/247)).

**Not tried.** Host networking. It may remove that problem and it would publish every port
of the container on the host.

## 14. A backup is the whole data folder, taken with the server stopped.

**Why.** It is the only kind of backup that needs no knowledge of what is inside. Stopped,
because two databases write to that folder. `tar` runs in a short-lived container from the
UniFi image, so the host needs only Docker, and files keep their numeric owners:
PostgreSQL does not start if a restore changes them.

**Turned down.** Copying while the server runs. `sudo tar` on the host: needs root on the
host and a `tar` that the script cannot rely on. Database dumps: they need the internal
credentials and miss everything outside the databases.

**What it costs.** The console is away during a backup: under a minute on a new console.

## 15. First-run setup is left to a person.

**Why.** The owner account's password would otherwise sit in a file. The tests do run the
setup through the console's API, to prove that a fresh deployment can be set up.

## 16. Real-image tests run on GitHub's runners. The device is simulated.

**Why.** Every change gets a clean machine on two CPU types, and no test depends on one
person's hardware. `tests/fake-ap.py` speaks the inform protocol well enough to be adopted
and to prove afterwards, with its own key, that the server still knows it.

**What it does not prove.** Anything about real devices. See README, "What is not tested".

## 17. The tests of the guard are tested.

**Why.** A review found that four deliberate breaks of the guard went unnoticed by its
tests. `tests/guard-mutations.sh` now breaks the guard in 22 ways and fails if any break
goes unnoticed.

## 18. Branch protection asks for one check, "All checks".

**Why.** That job fails unless every other job passed. Jobs can be added or renamed
without touching the repository's settings.

## 19. ShellCheck runs at warning level.

**Why.** The runner's ShellCheck is older than a developer's. At lower levels the two
disagree about style, and the first push of this repository failed on notes only.

## 20. The repository is public.

**Why.** The owner decided it. Nothing private belongs in it: no addresses, host names or
accounts of the owner's network. The history was checked for that in December 2026.

## 21. The update test starts from every release the README gives update steps for.

**Why.** The README tells people on release 1.0.0 how to get to this version, and
everyone else to back up, `git pull` and `docker compose up -d`. Each is a promise, so
each is tested: `tests/integration.sh upgrade` runs once for each release in the `from`
list of the `upgrade` job in `.github/workflows/ci.yml`. Added on 24 December 2026, after
release 1.1.0.

**What it costs.** One more CI job of about three minutes for each release in the list.
They run side by side.

**Decide again when** the list gets long. A release can leave it when the README no
longer says how to update from it.
