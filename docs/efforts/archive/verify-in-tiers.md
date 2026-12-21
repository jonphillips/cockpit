# Effort — Verify in tiers: `check-drift.sh` and `scripts/verify`

**Status:** Ready · **Summary:** Cockpit's verification is a list of four commands in a doc. A new
`scripts/check-drift.sh` runs the compile-and-lint tier as one recorded command, and a new `scripts/verify` adds the
`CockpitCore` tests when the diff touched them, so the architect's review can read the run record.
`scripts/verify --full` runs both, for jon-platform's nightly run on the mini. No app code changes.

**Implements:** jon-platform [`docs/efforts/archive/verify-in-tiers.md`](https://github.com/jonphillips/jon-platform/blob/main/docs/efforts/archive/verify-in-tiers.md)
D1, and jon-platform `docs/ios/drift-control.md` § The verification gate and § An app's `scripts/verify`. Branch
`effort/verify-in-tiers`. One PR.
**Model:** Bright Lights' `scripts/check-drift.sh`, `scripts/verify` and `scripts/tests/verify.sh`. Copy their shape;
the commands below are Cockpit's.

## Why

The architect's review now reads `ran --required` instead of rerunning (jon-platform #369), and the night on the mini
runs every opted-in app's `scripts/verify --full` on `main`. Both need a `scripts/verify`, and Cockpit has only a
command block in verification.md.

## Decisions pinned in this plan

1. **`scripts/check-drift.sh` is the compile-and-lint tier.** It runs `xcodegen generate`, then through `quiet-run`
   verification.md's SwiftLint, generic iOS build and `build-for-testing` commands as written, then `check-handoff`
   (warn-only).
2. **`CockpitTests` stays compile-only.** AGENTS.md rules out simulator testing for Cockpit, and this brief doesn't
   change that. Whether the night runs it is a separate decision.
3. **`scripts/verify` follows the drift-control contract.** `--list [<base>]` prints one command per line, exactly
   as `quiet-run` records it; the default base is the merge base with `origin/main`, counting tracked and untracked
   changes. Without `--list`, it runs the list through `quiet-run` in order and stops at the first failure. The list:
   - always `scripts/check-drift.sh`;
   - `swift test --package-path CockpitCore` when anything under `CockpitCore/` changed.

   `scripts/verify --full [--list]` ignores the diff and prints or runs both.
4. **`docs/verification.md` describes the tiers.** The command block becomes: run `scripts/verify` before ready;
   `ran --required` checks the record (closeout runs it); while iterating, run the narrowest test. Name
   `scripts/verify --full`, which the nightly run uses. Keep the paragraphs on `build-for-testing`, `xcodegen` and
   device-only risks.

## Tests

`scripts/tests/verify.sh`, bash 3.2-safe. In a fixture git repo with an `origin/main`, `scripts/verify --list` prints
only `scripts/check-drift.sh` for a docs-only change and for a `CockpitApp/` change; both lines for a
`CockpitCore/` change, with the file untracked; and both lines for `--full --list`, whatever the diff.

## Done when

`scripts/tests/verify.sh` passes under both bashes. `scripts/verify --full` passes on the branch, and `ran --required`
lists each command as passed. No device gate.

**After merge (architect):** add `cockpit` to jon-platform's `machine/nightly-verify.conf`.
