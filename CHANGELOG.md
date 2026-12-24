# Changelog

This project follows [Semantic Versioning](https://semver.org/). A new UniFi OS major version
is a new major version here.

A release carries the maintainer's local date. Other days in the documents are as GitHub
records them, in UTC, so something found an hour after a release can carry the next day.

## Unreleased

### Changed

- The update test also starts from release 1.1.1. It runs that release's backup script by
  name, as the README writes it, and with `bash` in front only for release 1.1.0.

## 1.1.1 - 2026-12-23

Corrections to 1.1.0. The image, the Compose files and the fixes are unchanged, so an
update does not recreate the container.

**Coming from 1.1.0:** before `git pull`, type `bash scripts/backup.sh` where the README
says `scripts/backup.sh`. Afterwards the scripts work as written.

### Changed

- The update test also starts from release 1.1.0, with the README's usual steps: backup,
  `git pull`, `docker compose up -d`.

### Fixed

- The scripts in `scripts/` can be run by name. In 1.1.0 they were not marked as
  executable, so `scripts/backup.sh` and `scripts/restore.sh`, as the README writes them,
  answered "Permission denied". With `bash` in front they work, which is how the tests
  ran them. The tests now run them as the README does, and CI checks the mark.
- `docs/review-2026-12.md` said that the Dependabot finding below came the day after
  release 1.1.0. It came with the release, in the run that the merge started.

### Corrected

- The entry for 1.1.0 said that Dependabot waits 14 days before proposing a new image. For
  images on ghcr.io it does not wait: `docs/observations.md`, "Dependabot". The entry
  below is corrected. The tag `v1.1.0` keeps the old text.

## 1.1.0 - 2026-12-23

Fixes for the findings of a review in December 2026. Each finding and what was done about
it is in [docs/review-2026-12.md](docs/review-2026-12.md). The image is unchanged.

**Coming from 1.0.0, one manual step is needed:** see the README, "From release 1.0.0".

### Changed

- The container gets five minutes to shut down. With Docker's default of 10 seconds it was
  killed on every stop, restart and recreate: a clean shutdown takes about 20.
- The Compose project is now called `unifi-os-server`, not `unifi`.
- The guard waits while UniFi OS's own installers are running, cuts off an install that
  hangs, and no longer gives up for good: systemd runs it again after a minute, then less
  often, up to once an hour.
- A missing file in `fixes/` now stops `docker compose up` with an error. Before, Docker
  created an empty folder in its place and the server ran without the fix.
- An update that changes only a fix now takes effect with `docker compose up -d`.
- CI runs on pull requests, including those from forks and Dependabot, and on `main`.
- Dependabot's settings for the image no longer name an option that does not exist for
  Docker images.

### Added

- `scripts/backup.sh` and `scripts/restore.sh`.
- `UI_BIND_ADDRESS` and `DEVICE_BIND_ADDRESS`, to listen on one address of the host.
- `compose.private-cgroup.yaml`: on Docker 28 or newer, keeps the container out of the
  host's cgroup tree.
- `network-guard.sh status`.
- Tests on the real image for first-run setup, adoption of a simulated access point, a
  clean shutdown, backup and restore, the update from 1.0.0, a recreate with UniFi OS's
  update cache intact, and a version that cannot be restored.
- A test of the guard's tests: 22 deliberate breaks, each of which must be noticed.
- `AGENTS.md`, `docs/decisions.md`, `docs/observations.md` and `docs/review-2026-12.md`.
- Two optional ports from upstream's example, commented out: 5671 and 11084.

### Documentation

- Docker opens published ports ahead of `ufw` and `firewalld`. The README now says so.
- The console announces its internal address (upstream issue 247). That is now near the
  top of the README.
- How to report a security problem privately.

## 1.0.0 - 2026-12-22

First release, with UniFi OS Server 6.0.24 and Network 10.6.109.

### Added

- Compose file for lemker's v2.0.0 image, pinned by digest, in one container with the
  bundled databases.
- Version guard: keeps Network from starting on a version older than its database, and
  restores the right one after the container is recreated.
- Tests that deploy the real image on amd64 and arm64, and reproduce and repair the upstream
  downgrade bug.
- Recorded versions of every component and package, checked against the image by CI.
