# Effort — Daytime refresh

Status: Dispatched
Summary: Background refresh asks for the next run every two hours from 7 AM to 10 PM as well as at 5:30 AM, refreshes even when the morning was ready, and Today and Settings report daytime runs honestly. No schema, sync, or sharing change.

Implements: [DECISIONS.md](../../DECISIONS.md) §38, which amends §35. Everything else in §35 and the archived
[morning-prep brief](morning-prep.md) stands: one `MorningPrep` operation, the 20-second unattended budget,
no Gmail write and no frontier call unattended, and the freshness rules. If a change here seems to need any of that
to move, stop and raise a `question-for-architect`.

## What's there now

- `MorningPrepSchedule.nextRefresh(after:calendar:)` (`MorningPrepDomain.swift`) always returns the next 5:30 AM.
  `scheduleNextRefresh()` uses it when the app goes to the background and at the start of each background run.
- `MorningPrep.run` stops a `backgroundRefresh` run as `.alreadyReady` whenever an unattended run already made today
  ready, at any hour.
- `todayStatus(at:)` returns `.ready` for the whole day once a ready run exists, even after later runs.
- `MorningPrepSettingsView.status(for:)` labels every run that isn't the day's ready run "Not ready". The rule lives in
  the view, untested.

## Dispatch 1

### 1. The schedule rule

`MorningPrepSchedule.nextRefresh(after:calendar:)` returns the **earlier** of:

- the next local 5:30 AM (unchanged, including its daylight-saving handling), and
- `after + 2 hours`, raised to 7:00 AM on that day if it's earlier, and used only if the result is at or before
  10:00 PM on that day.

Keep the times as named constants in `CockpitCore`, not settings. Examples (local): 3:00 AM → 5:30 AM. 5:30 AM →
7:30 AM. 5:00 AM → 5:30 AM. 6:00 AM → 8:00 AM. 1:15 PM → 3:15 PM. 8:00 PM → 10:00 PM. 8:30 PM → 5:30 AM tomorrow.
11:00 PM → 5:30 AM tomorrow.

No call site changes: both existing callers already request through this rule.

### 2. "Already ready" only before 7 AM

In `MorningPrep.run`, the `.alreadyReady` short-circuit applies only when `now()` is before 7:00 AM local. From 7 AM
on, a background run starts as usual, and the freshness rules skip what's fresh.

### 3. Today's line shows the newest run

In `todayStatus(at:)`: `.ready(ready.endedAt)` only while no run that did work (`outcome == nil`) has started after the
ready run ended, other than the run Jon's first open of the day started (opening the app always starts one).
Once one has, the latest run decides the line as it already does without a ready run: interrupted or
a problem, else `.updated(endedAt)`. A running run still shows `.running`.

### 4. Settings labels daytime runs as updates

Move the per-run label out of `MorningPrepSettingsView.status(for:)` into a `CockpitCore` function on the model,
returning an enum the view maps to text:

- `alreadyReady` for an `.alreadyReady` marker;
- `ready` for the day's ready run (`readyRun(on:)`, unchanged);
- `updated` for a run that started at or after that day's first open. The view shows "Updated";
- `notReady` otherwise.

The screen keeps its title, its 14 days, and its setup line. The trial's ready rule doesn't change.

### Tests (injected clock and calendar, as in `MorningPrepTests`)

- The schedule rule: every example above, the 7:00 and 10:00 PM edges exactly (8:00 PM → 10:00 PM; 8:00:01 PM → next
  5:30 AM), and a daylight-saving day where adding two hours crosses the shift. Update the existing
  `nextRefreshDate` expectations that assumed 5:30 only.
- A background run at 6:30 AM with a ready run records `.alreadyReady`; the same at 9:00 AM starts a run, and with
  data fresh it records skipped mail and feeds rather than `.alreadyReady`.
- `todayStatus`: ready, then a later finished run reads `.updated`; a later run with a problem reads the problem; a
  later `.alreadyReady` marker keeps `.ready`.
- The Settings label for each of the four cases, including a run before first open that wasn't ready.

**Verification:** per `docs/verification.md`. Whether iPadOS actually runs it through the day is Jon's gate below.

## Device gate (Jon)

Use Cockpit normally for two days without the Shortcuts automation changed. Settings › Morning prep shows background
runs during the day, labelled Updated, and Today's line reads "Updated at" a daytime time once one has run. iPadOS
may run them less often than every two hours; note roughly how many ran each day.

## Done when

The PR is green per `docs/verification.md`, the four changes and their tests are in, and closeout runs (ADR-0005 D16)
and adds the gate above to `device-passes.md`.
