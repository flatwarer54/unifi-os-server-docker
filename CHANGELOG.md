# Changelog

This project follows [Semantic Versioning](https://semver.org/). A new UniFi OS major version
is a new major version here.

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
