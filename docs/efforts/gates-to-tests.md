# Effort — Owed device passes become tests where no device is needed

Status: Ready
Summary: Three of the eight owed lines include steps that pass or fail on one device with local data: how Cockpit handles Yes Chef's declined and cancelled returns, what a Find keeps when its email is trashed, the batch-trash engine's Undo and failure paths, and the offer-find resolution. Each such step gets a test that asserts it, or cites one that already does. Once all of a line's listed steps are covered, the line shrinks to what only real Gmail, the second app or a decision proves. offer-find-resolution goes entirely. No app code changes.

Implements: jon-platform `docs/agent-collaboration.md` § Device gates, "A step a test can prove leaves the gate"
(jon-platform #381). Model: yes-chef's `gates-to-tests` brief (23 lines to 18). Branch per `start-dispatch`.
Origin: Jon, 2026-12-21: "I don't want us to artificially prune device passes that need doing … let's see how many
passes we can eliminate with tests." Cockpit was missed in the first round (status sweep, 2026-12-22).

## Decisions pinned in this plan

1. **The test layer that fits.** Logic goes in `CockpitCore/Tests/CockpitCoreTests/`; a model with its bindings in
   `CockpitAppTests/`. Gmail stays behind its existing client; a test drives the client's test value (a scripted
   failure, a slow batch), never the network. The find-handoff fixtures in `Fixtures/find-handoff/` are the shape
   for Yes Chef's returns.
2. **Cite or write, claim by claim.** For each lettered claim below, cite an existing test whose assertion is that
   claim (`file:line`), or write one. A test that covers the area but doesn't assert the claim doesn't count. Every
   fixture is invented: no real senders, subjects or message IDs.
3. **A failing test is a bug, not a fix.** If a new test fails against `main`, leave app code alone, leave that test
   out, keep the line whole, and record it with `closeout --bug` (until jon-platform's `bugs-have-a-home` lands,
   write it in `docs/bugs.md` under `## Open` by hand, in that brief's D1 shape).
4. **A line changes only when all its claims are covered,** to its **Remaining** text exactly; a line with no
   Remaining text is deleted. The run sheet's matching steps follow: a step whose every check is covered goes, a
   step with some left keeps only those, and the other steps keep their numbers (the run sheet's header note on
   step numbers stays true). One `DONE-LOG.md` entry lists each changed line and the tests that cover it.

## The lines

- **M6 S-join** (run sheet 2.2, 2.3, 2.5). (a) A declined return from Yes Chef marks the Find "Declined by Yes Chef".
  (b) A cancelled return puts the Find back to Confirmed with Send to Yes Chef offered. (c) Trashing the source email
  of an "Added to Yes Chef" Find leaves its state and source. The real round trip (2.1), the app-switcher strand
  (2.4, whose detection already has a core test) and the split-view decision (2.6) stay.
  **Remaining** (the line's two wrapped lines become):
  `- **M6 S-join device gate.** Complete the Cockpit ↔ Yes Chef real-email round trip and the interrupted-receiver`
  `  case, and decide the split-view race (run sheet 2.1, 2.4, 2.6); ratify the boundary. See [`M6-gate5-find-handoff-slice-plan.md`](milestones/M6-gate5-find-handoff-slice-plan.md)`
  `  §6. S-c4 follows this gate. Yes Chef's held *Cockpit Find handoff* is this same gate.`
- **Background disposition** (run sheet 3.1, 3.3, 3.4). (a) Undo mid-batch restores the messages already applied and
  never touches the ones not started. (b) Leaving review mid-batch carries the batch row with Undo to Today, and it
  settles to Dismiss. (c) A Gmail failure on a single trash from Today returns the row and raises Today's alert. (d) A
  failure during Trash all returns the group's rows and raises offer review's alert. Real Gmail on 10+ offers and the
  token expiry (3.5) stay.
  **Remaining:**
  `- **Background disposition (PR #122).** On a day with 10+ real offers, Trash all clears every row at once and the`
  `  progress and Undo bar settles to Dismiss; with Cockpit open for over an hour, Trash a message → no sign-in prompt`
  `  or error. Brief: [`archive/M6-background-disposition.md`](milestones/archive/M6-background-disposition.md).`
- **offer-find-resolution** (run sheet 3.1's Keep, 3.2). (a) Keeping one card's Find, then Trash all, then Undo
  leaves the kept Find under Saved and puts the group's other Finds back under Needs a decision.
  **Remaining:** none; the line goes.

**Stream editor crash** stays unless the crash reproduces in a model test without a UI-test target. If the M6 S-l2/S-l3
cause was in the stream editor's model (saving with an edit still pending), write that test and delete the line and
run sheet 3.6; if it needs a UI test, leave both and say so in the PR. **iphone S-i1**, **Ten mornings**,
**offer-watch** and the **filter trial** stay as they are: APNs, background timing, alerts through a Focus, and Jon's
judgment.

## Done when

- The PR body has one row per lettered claim: the line, the claim, the test (`file:line`), **existing** or **new**.
  Uncovered claims and bugs follow it.
- `docs/device-passes.md` and its run sheet reflect D4 exactly; `DONE-LOG.md` has the entry.
- `scripts/verify` passed, and `ran --required` passes (closeout runs it).
- No file under `CockpitApp/` or `CockpitCore/Sources/` changed.

## Out of scope

- Fixing anything a failing test exposes. It goes in `docs/bugs.md` and gets its own brief.
- Adding a UI-test target.

## Dispatch ledger

- [ ] Dispatch 1 — every line above
