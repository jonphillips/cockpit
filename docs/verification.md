# Verification

Run `scripts/verify` before marking a PR ready. It always runs the compile-and-lint tier
(`scripts/check-drift.sh`), runs `CockpitCore` tests when that package changed, and runs
`CockpitMCP` tests when it or `CockpitCore` changed. CI runs only the `CockpitCore` tests. Use
`scripts/verify --full` to run both tiers regardless of the diff; the nightly run uses this form.
`~/code/jon-platform/scripts/ran --required` checks the run record; closeout runs it.
While iterating, run the narrowest relevant test through `~/code/jon-platform/scripts/quiet-run`.

`build-for-testing` compiles and links `CockpitTests` (`CockpitAppTests/`) without booting a simulator,
so the app test target can't rot unseen (jon-platform `docs/ios/drift-control.md` § The verification gate).
It isn't a simulator test run.

`scripts/check-drift.sh` runs `xcodegen generate` before building, keeping the generated project
in sync with `project.yml` and the file list. Before any other `xcodebuild` run, generate it yourself
when either changed.

**No UI, simulator, or device testing** (AGENTS.md): name device-only risks in the PR as
unverified and stop. A milestone's standing rules can add slice-specific checks.
