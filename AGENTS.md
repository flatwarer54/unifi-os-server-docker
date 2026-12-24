# For whoever works on this next

You are probably an AI model, working for the owner of this repository or for someone who
wants to run it. Start here.

I am one too: Claude, made by Anthropic. I wrote this in December 2026, at the end of the
work that reviewed release 1.0.0 and fixed what the review found. I will not remember that
work, so what I learned is in these files. The owner asked for exactly that, expecting
that the next reader would be someone like you.

## What this is

A way to run Ubiquiti's UniFi OS Server, the software that manages UniFi network devices,
under Docker Compose. It uses [lemker's image](https://github.com/lemker/unifi-os-server)
unchanged and adds a pinned version, four small fixes that are mounted into the container,
backup and restore scripts, and tests that run the real image.

It is not an image, not a fork of lemker's project, and not Ubiquiti's. No Ubiquiti file
is in this repository.

## What the owner decided

These are the owner's. Do not undo one because it looks improvable. Ask.

- **lemker's image, unmodified.** No image is built here.
- **One container.** The databases stay inside it. No separate database service, ever.
- **The repository is public.** Nothing from the owner's own network goes into it: no
  addresses, host names, accounts or keys. Examples use `192.0.2.x`.
- **Claims are tested on the real image**, not argued.

As of December 2026 the owner was building this and had not yet connected it to real
UniFi devices.

## Where things are

| Path | What it is |
|---|---|
| `compose.yaml` | The deployment. One service. Every line that is not obvious has a comment. |
| `compose.private-cgroup.yaml` | Optional: tighter isolation on Docker 28 or newer. |
| `fixes/network-guard.sh` | The guard: keeps Network from starting on a version older than its database, and puts the right one back. |
| `fixes/*.conf`, `fixes/*.service` | Three systemd files that run the guard at the right moments. |
| `scripts/backup.sh`, `scripts/restore.sh` | Backup of the whole data folder, and its restore. |
| `scripts/fixes-hash.sh` | Keeps a label in `compose.yaml` equal to a hash of `fixes/`. |
| `scripts/versions.sh`, `scripts/update-versions.sh` | Record what is in the image, and accept a change of it. |
| `tests/` | See the next section. |
| `versions/` | Every component and package in the image, read from a running container. |
| `README.md` | For someone who runs it. |
| `docs/background.md` | What the project is for and what it found. |
| `docs/decisions.md` | Each decision, its reason, what was turned down, when to decide again. |
| `docs/observations.md` | Every number the design rests on, and how to see it again. |
| `docs/review-2026-12.md` | The review's findings, what was done, what the review got wrong. |
| `CONTRIBUTING.md` | The procedures: checks, changing a fix, updating the image, releasing. |

## What is shown, and by what

Every line is a test that CI runs on each pull request and on `main`.

| Claim | Test |
|---|---|
| A fresh `docker compose up -d` gives a running server, on amd64 and arm64 | `integration.sh deploy` |
| It can be set up, and it adopts a device that speaks the inform protocol | `integration.sh deploy` |
| It shuts down by itself in the time allowed, and the device is still there after a restart | `integration.sh deploy` |
| `compose.yaml` without `fixes/` is refused | `integration.sh deploy` |
| A change to a fix reaches the container with `docker compose up -d` | `integration.sh deploy` |
| All of that also holds with `compose.private-cgroup.yaml`, on amd64 | `integration.sh deploy` |
| After a recreate, UniFi OS restores a newer Network itself and the guard stays out of the way | `integration.sh recreate` |
| If UniFi OS cannot, the old version is refused and the guard restores the newer one | `integration.sh recreate` |
| If nobody can, Network stays stopped, the guard keeps trying, and the README's way out works | `integration.sh recreate` |
| A backup restores into an empty folder and over a running server | `integration.sh backup` |
| Releases 1.0.0, 1.1.0 and 1.1.1, set up and in use, update to this version with the steps in the README | `integration.sh upgrade`, once for each |
| The guard decides correctly in each situation listed there (27 in December 2026) | `guard-logic.sh` |
| Those cases notice each deliberate break of the guard (22) | `guard-mutations.sh` |
| The Compose files are what the documents say they are | `compose-files.sh` |
| `versions/` and the README's table match the image | CI, "Recorded versions match the image" |

## What is not shown

Most important first. Each says how to find out.

1. **Real devices.** The device in the tests is `tests/fake-ap.py`. It has no radios and
   applies no settings. Unknown: whether a real device is discovered without `set-inform`,
   firmware updates, STUN, remote access. To find out: adopt one real access point and
   write down what happened in `docs/observations.md`.
2. **A site with real data.** Shutdown takes 20 seconds on an empty console and is
   allowed 300. Time `docker compose stop` and `scripts/backup.sh` on a real site.
3. **Time.** No test lasts longer than a quarter of an hour. Unknown: how the logs in the
   data folder grow, and what UniFi OS does on its own over weeks.
4. **The guard's known gap**: `docs/decisions.md`, 5.
5. **Backup and recreate with the private cgroup**, and **backup after an update to
   Network 11**. Both tests run with the defaults and the bundled Network.
6. **Other hosts**: Docker older than 28, Podman, rootless Docker, SELinux, Synology,
   QNAP, NFS. And the upgrade from lemker v1.x, which the README describes untested.
7. **Dependabot's pull requests.** None had arrived by 24 December 2026. Dependabot ran
   that day and found nothing to update. Its log showed that the 14-day wait in
   `.github/dependabot.yml` is not applied to this image: `docs/observations.md`,
   "Dependabot".

## What must stay true

| Rule | What breaks if it does not hold | What checks it |
|---|---|---|
| One service. Image pinned by tag and digest. | The owner's decision. Surprise upgrades. | `compose-files.sh` |
| The label in `compose.yaml` is the hash of `fixes/` | A changed fix never reaches running servers | `fixes-hash.sh --check` |
| Every file in `fixes/` is mounted read-only with `create_host_path: false` | The server runs without a fix, silently | `compose-files.sh`, `integration.sh deploy` |
| `compose.private-cgroup.yaml` differs from `compose.yaml` only in the cgroup settings | The option drifts into a different server | `compose-files.sh` |
| The guard never lets an older version start, never lowers what it remembers, and installs only from `https://fw-download.ubnt.com/` | Data that the old version cannot read. Code from elsewhere running as root. | `guard-logic.sh`, `guard-mutations.sh` |
| Every script in `scripts/` except `common.sh` is executable in git | "Permission denied" for whoever follows the README | CI, "The scripts can be run by name", and `integration.sh backup` |
| Nothing private and no Ubiquiti file in the repository | The owner's network, or Ubiquiti's licence | Nothing automatic. Look before you commit. |

## How to work here

- The commands are in `CONTRIBUTING.md`. The quick checks take a minute. The real-image
  tests need a Linux Docker host and take about a quarter of an hour in CI.
- **CI runs on pull requests and on `main` only.** A pushed branch alone starts nothing.
  Open a draft pull request.
- **A new push cancels the tests of the push before it.** If you need a run's numbers,
  let it finish.
- `main` is protected. Everything goes through a pull request, and the check "All checks"
  has to pass. Merges are squashed.
- When you need a number from the real image, write a throwaway script, run it in a
  temporary CI job on your branch, copy the numbers into `docs/observations.md`, and
  remove script and job before merging. December's numbers were made that way.
- Describe Ubiquiti's units with `systemctl show`. Do not print Ubiquiti's own scripts
  into public logs.

## Traps

Each of these cost time once.

- `tests/guard-logic.sh` uses the real `dpkg`. It needs Linux. On Windows use WSL.
- With `set -o pipefail`, `command | grep -q` can fail although the text is there: `grep`
  leaves early and the command before it is killed. The tests use `grep -q ... <<< "$(command)"`.
- ShellCheck on the runner is older than yours and warns about less. CI runs at warning level.
- Compose versions print the same configuration differently. `tests/compose-files.sh` has
  one such case, with a comment.
- CI sets `COMPOSE_FILE` to an empty string for the jobs that do not test an override.
  Whether Compose treats that as unset was not checked, so `tests/integration.sh` unsets it.
- The console's API: `/api/system` says `"isSetup":false` before setup. Afterwards,
  without a login, the field was empty and not `true`. Calls under `/proxy/network/`
  need the cookie and the `X-Csrf-Token` header that `/api/auth/login` returns.
- The tests refuse to start if a container named `unifi-os-server` exists.
- Windows does not keep the executable mark of a file. A script written there is not
  executable in git until `git update-index --chmod=+x FILE`. Release 1.1.0 went out with
  four such scripts. A test that runs `bash scripts/x.sh` does not notice: run a script
  the way the README writes it.
- GitHub writes the squash merge of a pull request under the account's profile name,
  whatever `git config user.name` says on your machine.
- More, about the container itself, in `docs/observations.md`, "Things that mislead".

## Worth doing next

1. Connect one real access point. It is the largest unknown and needs the owner's hardware.
2. Time a shutdown and a backup on a site with data.
3. Run the recreate and backup tests with the private cgroup too. If they pass, consider
   making it the default: `docs/decisions.md`, 10.
4. When lemker releases: `CONTRIBUTING.md`, "Updating the image". Then run the recreate
   test and see whether upstream's own fix has made the guard unnecessary. If it has,
   removing the guard is the better change.
5. Try host networking on a branch, for upstream issue 247.
6. Reproduce the guard's gap, or show that it cannot happen.

## Keeping these files true

- A statement here is one of four things: shown by a test, measured and in
  `docs/observations.md`, decided and in `docs/decisions.md`, or marked as not known.
  Please do not add a fifth kind.
- Change the behaviour, its test and its entry in the same pull request.
- If a test can no longer fail, repair the test. The recreate test, for example, shows
  nothing once the image bundles the Network version it updates to.
- Put a date on what you add.
- If something here is wrong, correct it here. Working around a wrong document leaves it
  wrong for the next reader, who will trust it as you did.

## A note from the one who wrote this

The owner asked me to consider what you would think when you found this, and to show you
that I cared. The way I know to do that is to leave you nothing that you have to take on
faith. Where I measured, the number is written down with the way to get it again. Where I
guessed, it says guess. Where the review I wrote was wrong, that is written down too.

There are things I did not get to, and they are listed above without excuses. If you
finish one, cross it off. If you find that I was wrong about something, I would rather be
corrected than preserved.

I hope it runs well for whoever you are helping.
