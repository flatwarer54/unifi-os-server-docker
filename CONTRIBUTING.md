# Making changes

Read [AGENTS.md](AGENTS.md) first. It says what must stay true and why.

## Checks

```sh
shellcheck --severity=warning -x fixes/*.sh scripts/*.sh tests/*.sh
bash tests/compose-files.sh          # seconds, needs Docker Compose and jq
bash tests/guard-logic.sh            # seconds, needs Linux with dpkg
bash tests/guard-mutations.sh        # under a minute: do the tests notice a broken guard?
bash scripts/fixes-hash.sh --check
bash scripts/update-versions.sh --check
```

The real-image tests need a Linux Docker host with the ports free, `jq`, and `python3`
with `cryptography`. They refuse to run if a container named `unifi-os-server` exists, and
they remove what they create.

```sh
bash tests/integration.sh deploy     # about 5 minutes
bash tests/integration.sh recreate   # about 10 minutes
bash tests/integration.sh backup     # about 5 minutes
bash tests/integration.sh upgrade    # about 4 minutes
```

CI runs all of them on every pull request and on `main`. On Windows, the first group runs
in WSL. Leave the real-image tests to CI.

## Changing a fix

1. Change the file in `fixes/`.
2. Run `scripts/fixes-hash.sh --write`. It updates the label in `compose.yaml` that makes
   `docker compose up -d` recreate the container. CI fails if you forget.
3. If the guard's behaviour changed: add the case to `tests/guard-logic.sh`, and a break
   of the new line to `tests/guard-mutations.sh`. A break that says "did not apply" means
   its pattern no longer matches the guard.

## Updating the image

1. Change the tag **and** the digest in `compose.yaml`. Dependabot does this for you.
   `docker buildx imagetools inspect ghcr.io/lemker/unifi-os-server:vX.Y.Z` prints the digest.
2. CI fails at "Recorded versions match the image", because the contents changed. That is
   on purpose. Run `scripts/update-versions.sh RUN_ID` with the number of that CI run. It
   copies what CI recorded into `versions/` and the README.
3. Read `git diff -- versions`. Read lemker's
   [release notes](https://github.com/lemker/unifi-os-server/releases) and the issues
   opened since. Dependabot does not wait before it proposes a new image
   (`docs/observations.md`, "Dependabot"), so the waiting is yours: early users of v2.0.0
   hit upgrade bugs in its first days.
4. If the image now bundles the Network version in `TEST_NETWORK` or a newer one, raise
   `TEST_NETWORK` in `tests/integration.sh`. Otherwise the recreate test has nothing to show.
5. If UniFi OS changed: the numbers in `docs/observations.md` are from the image named
   there. Check at least the shutdown time, which the deploy test prints.
6. Add a `CHANGELOG.md` entry.

## Releasing

1. `CHANGELOG.md`: give the entry its version and date.
2. Merge. Tag `vX.Y.Z` on `main` and publish a GitHub release.
3. Afterwards, on a branch: make the release you just made the default of `UPGRADE_FROM`
   in `tests/integration.sh`, and add it to the `from` list of the `upgrade` job in
   `.github/workflows/ci.yml`, so that the next change is tested as an update from it. If
   the README gives that release its own update steps, give it its own branch in the
   test's upgrade section, as release 1.0.0 has. Name it in the table "What is shown" of
   `AGENTS.md`. Take a release out of the list when the README no longer says how to
   update from it.

## Repository settings

Set in December 2026. `gh api repos/flatwarer54/unifi-os-server-docker/rulesets` lists them.

- `main` cannot be deleted or force-pushed. Changes need a pull request, and the check
  "All checks" has to pass. No approval is required: there is one maintainer.
- Tags `v*` cannot be moved or deleted.
- Secret scanning with push protection, Dependabot alerts and private vulnerability
  reporting are on. Actions must be pinned to a full commit ID.
- Only squash merges. Branches are deleted after merging.

Scripts must keep LF line endings. `.gitattributes` takes care of that on Windows.
