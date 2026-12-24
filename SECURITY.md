# Security

Only the latest release is maintained.

## Reporting a problem

- **In this repository's scripts or Compose files:** privately, on GitHub. Open the
  repository's **Security** tab and choose **Report a vulnerability**
  ([direct link](https://github.com/flatwarer54/unifi-os-server-docker/security/advisories/new)).
  Please do not open a public issue for it.
- **In the image:** to [lemker](https://github.com/lemker/unifi-os-server).
- **In UniFi itself:** to [Ubiquiti](https://www.ui.com/security).

## What you are trusting

| Whose | What | How it is held in place |
|---|---|---|
| Ubiquiti | UniFi OS Server, Network and the bundled databases. Proprietary. | Nothing here changes it. |
| lemker | The image: Ubiquiti's layers plus one layer on top. A community build with one maintainer. | Pinned by digest, so it cannot change under the same tag. It has no signed record of how it was built: the digest does not prove what went into it. |
| This repository | Four files in `fixes/` that run as root inside the container, and scripts that run `docker` on the host. | Changes to `main` go through a pull request that has to pass every test. |
| GitHub | The machines the tests run on. | Actions are pinned to full commit IDs. |

What lemker's layer does, read from the v2.0.0 sources:

- It gives the console a generated identifier, altered to look like the kind a UniFi
  console has, and keeps it in the data folder.
- It patches the web UI so that UniFi OS cannot be updated from the Updates page. UniFi OS
  changes only when the image does.
- It forwards device discovery from the published port into the container.

## What the container can do on the host

- It runs systemd as root, with `NET_ADMIN` and `NET_RAW`.
- By default it has the host's whole cgroup tree, writable: a root process inside can see
  the cgroups of everything else on the host and write to that tree. On Docker 28 or
  newer, `compose.private-cgroup.yaml` gives it its own tree instead. See the README.
- It has no access to the Docker socket and is not privileged.

Treat it as trusted software on that host. Do not put it on a host where that is not
acceptable.

## Running it safely

- **Finish the first-run setup straight after installing.** Until then, anyone who can open
  the web UI can claim the console.
- **Docker opens the published ports ahead of `ufw` and `firewalld`.** A rule in either
  does not close them. See the README, "Who can reach it".
- Do not make ports 11443 or 8080 reachable from the internet. Use a VPN.
- `.env`, the data folder and every backup hold your settings, keys and password hashes.
  Git ignores `.env` and `backups/`. `scripts/backup.sh` writes archives that only their
  owner can read.
