## What changes and why

## Checks

- [ ] "All checks" is green
- [ ] `fixes/` changed: `scripts/fixes-hash.sh --write` was run, and `tests/guard-logic.sh` and `tests/guard-mutations.sh` cover the change
- [ ] Image changed: tag and digest both changed, and `scripts/update-versions.sh RUN_ID` was run (CONTRIBUTING.md, "Updating the image")
- [ ] Behaviour changed: the test that proves it changed with it, and so did `docs/decisions.md` or `docs/observations.md`
- [ ] CHANGELOG.md updated
