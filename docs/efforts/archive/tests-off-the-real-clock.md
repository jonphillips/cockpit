# Effort — Tests stop racing the real clock

Status: Dispatched
Summary: Morning prep's tests, and the one Edition timeout test, stop spending real seconds, so a slow CI runner can't fail or hang them. Morning prep's time budget reads and waits on one injected clock, which tests hold still or fire themselves. The app's budgets and timeouts don't change. No schema, sync, or sharing change.

Takes the *MorningPrep tests on the real clock* line in [bugs.md](../../bugs.md) (found in #206). If a step seems to need a budget, a
timeout or a stage's behaviour to change, stop and raise a `question-for-architect`.

## Evidence (architect, 2026-12-31, at f654de5)

On CI the whole suite shares the main actor, so a test can wait 5 to 20 s for its turn. On 936c90d the MorningPrep suite took 21 s and one
test read `outOfTime`. On green runs it takes 8 to 15 s, and Mail's share is 12 s.

**#206's fix covers half the budget.** `MorningPrep` reads time through `monotonicNow`, but `withTimeBudget`
(`MorningPrep+Execution.swift`) and `joinedResult` (`MorningPrep+Joining.swift`) wait with the real `Task.sleep`. Holding
`monotonicNow` still doesn't stop that sleep. Three temporary edits, each reverted, show what depends on real time:

| Probe | Result in `MorningPrepTests` |
| --- | --- |
| The default `monotonicNow` jumps an hour per read | `unattendedAuthorizationBoundary` and `readyRule` fail. `singleFlightAndCancelledWaiter` **hangs**: Mail is out of time, so its gate is never entered |
| Each stage's work starts after its budget sleep has fired | `failedMailIsRetried` (the one #206 fixed), `mailShareLeavesTimeForFeeds`, `budgetStopsRemainingSteps`, `unattendedAuthorizationBoundary` and `readyRule` fail |
| `EditionTests`' 1 s composition timeout becomes 1 µs | `compositionTimeoutIsVisibleAndDoesNotMaterialize` **hangs**: it times out before the model is called, so its gate is never entered |

By reading, not by probe: `unattendedJoinCompletesInBudget` gives a join 1 real second.

## Dispatch 1

### 1. One clock for morning prep's budget

Replace `MorningPrep.init`'s `monotonicNow` with one value that carries both halves, the current instant and the sleep, so a test can't
hold one and leave the other running. The live value is the default: `ContinuousClock().now` and `Task.sleep(for:)`.
`withTimeBudget` and `joinedResult` both sleep through it. No other `Task.sleep` or `ContinuousClock().now` stays in the
`MorningPrep*.swift` sources.

`joinedResult` cancels its sleep when the run finishes first. Today that sleep runs on to the end of the budget for nothing.

The 20 s budget, Mail's 12 s share, and every stage result stay as they are.

### 2. Morning prep's tests use it

- **A test whose run should finish** uses a clock that stands still: the instant is fixed and the sleep ends only when it's
  cancelled. That's `unattendedAuthorizationBoundary`, `readyRule`, `singleFlightAndCancelledWaiter`, `failedMailIsRetried` and
  `unattendedJoinCompletesInBudget`.
- **A test that moves time itself** (`mailShareLeavesTimeForFeeds`, `outOfTimeMailKeepsBreakdown`, `budgetStopsRemainingSteps`,
  `unbudgetedMailCanRunPastShare`) keeps its jump, and its sleep never fires.
- **`unattendedJoinTimesOutAndRecordsRow`** fires the sleep itself and moves the injected `now` by the budget. Its check on the row's
  length then compares exact times instead of `>= 0.015`.
- **`unattendedJoinCompletesInBudget`** releases the gate only once the join is asleep on the clock. That is the proof the join is in
  place, and nothing proves it today.

Put the still clock in one test helper. Don't change what any test expects, apart from the row-length check above.

### 3. The Edition timeout test

`EditionModel`'s timeout (`runWithinTimeout`) also sleeps through something a test can hold. The live timeout stays eight minutes. In
`compositionTimeoutIsVisibleAndDoesNotMaterialize`, the timeout fires only after the model has been called and the
`.screeningCandidates` check has run. How it's injected is yours, but a `TestClock` advanced before the timeout has started its sleep would
hang, so the test has to know the sleep has begun.

### 4. Bounds that only catch a hang

Four waits are safety limits, not the thing under test, and are short enough to be spent on a slow runner. Raise each to 30 s, with a
comment saying it's only for a hang. Each still returns as soon as its condition holds:

- `ArtifactScreenReadTests.swift:94` (2 s)
- `GmailSeriesDispositionTests.swift:575` (2 s)
- `FollowingTests.swift:132` and `:141` (10 s feed timeouts)

### Done when

- `scripts/verify` passes.
- **The first two probes pass.** Temporarily make the live clock's instant jump an hour per read and its sleep return at once, and run
  `MorningPrepTests`: every test passes and none hangs. Revert it, and say in the PR that you ran it. (A test
  that passes this way can keep the default clock.)
- `grep -n 'Task.sleep\|ContinuousClock()' CockpitCore/Sources/CockpitCore/MorningPrep*.swift` finds only the live clock.
- No new test waits on real time.

**Not in this dispatch:** why the suite holds the main actor so long, and `HuntDevice`'s deliberate short sleeps, which set up a race
rather than bound one. No device pass: nothing Jon sees changes.
