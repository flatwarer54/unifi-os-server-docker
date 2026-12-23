# Making changes

```sh
shellcheck --severity=warning fixes/*.sh scripts/*.sh tests/*.sh
bash tests/guard-logic.sh            # seconds, needs Linux with dpkg
bash tests/integration.sh deploy     # real image, needs a Linux Docker host
bash tests/integration.sh recreate   # real image, about 5 minutes
```

CI runs all of these on every push. The integration tests refuse to run if a container named
`unifi-os-server` exists, and remove what they create.

## Updating the image

1. Change the tag **and** the digest in `compose.yaml` (Dependabot does this for you).
   `docker buildx imagetools inspect ghcr.io/lemker/unifi-os-server:vX.Y.Z` prints the digest.
2. CI fails on "Recorded versions match" because the contents changed. Download the
   `versions-amd64` and `versions-arm64` artifacts from that run into `versions/`.
3. Update the version table in `README.md` and add a `CHANGELOG.md` entry.
4. If the image now bundles Network 11.1.61 or newer, raise `TEST_NETWORK` in
   `tests/integration.sh`, or the recreate test cannot show anything.

Scripts must keep LF line endings. `.gitattributes` takes care of that on Windows.
