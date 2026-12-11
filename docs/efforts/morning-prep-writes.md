# Effort — Morning prep stops waiting on the database

Status: Ready
Summary: On the iPad, each database write in a morning-prep run takes 3–20 seconds to come back. The likely cause: SQLiteData 1.12.0, with sync off, turns every synced-row change into its own extra write, and 1.13.0 fixes that. Update SQLiteData. Mail commits what has landed in one write instead of six competing ones. Mail stops at 12 of the 20 seconds so Feeds always gets a turn. Each run records whether a write's time went to waiting or to work. No schema, sync, or sharing change.

A defect, with one amendment: §35's "mail, then feeds" now gives Mail a fixed share (12 s) of an unattended run's
20 seconds (DECISIONS §35, amended 2026-12-11). Everything else in §35 and §38 stands.

## Evidence (architect, 2026-12-11)

Jon: "still not kicking ass on the morning prep." The architect copied Settings › Morning prep's run records and the
database off the iPad (read-only, `devicectl`), on `main` at 317a798 with [mail-keeps-up](archive/mail-keeps-up.md)
and [history-cursor-expiry](archive/history-cursor-expiry.md) installed.

**Every unattended run since Mail keeps up shipped ran out of time in Mail, and Feeds never started.** There were 14
runs from Dec 9 18:01 to Dec 11 08:59, including the 6:50 automation on both mornings. Each one was Mail Out of time
at 21–27 s, Feeds Out of time at 0.0 s, Summaries Out of time.

The Mail breakdown shows where the time went:

| Run | Changes | Written | List | Read (summed) | Write (summed) |
| --- | --- | --- | --- | --- | --- |
| Automation Dec 10 6:50 | 50 | 8 | 0.8 s | 1.2 s | 85.4 s |
| Background Dec 10 12:33 | 75 | 2 | 1.5 s | 0.3 s | 29.9 s |
| Open Dec 10 17:22 (no budget) | 91 | 91 | 1.5 s | 14.0 s | 1,807 s over 332 s |
| Background Dec 11 6:43 | 16 | 0 | 7.6 s | 0 | 0 |
| Automation Dec 11 6:50 | 16 | 7 | 0.8 s | 1.0 s | 78.7 s |
| Background Dec 11 8:59 | 19 | 1 | 0.8 s | 0.2 s | 21.7 s |
| Open Dec 11 10:48 (no budget) | 11 | 11 | 1.0 s | 1.8 s | 142.6 s over 40 s |

Gmail isn't the bottleneck. Listing takes about 1 s, and reads land in well under 1 s. Writes are the bottleneck.
The summed write time counts up to six writes queued at once, but throughput is just as bad: the 17:22 Open run
committed 91 messages in 332 s, about 3.6 s per commit. The 8:59 run had one write in flight, and it took 21.7 s.
Feeds is slow the same way: Dec 11 10:48's Feeds took 23.3 s against a 10-second poll cap.

**The likely cause: with sync off, every synced-row change becomes a separate write.** Cockpit pins SQLiteData
1.12.0. CloudKit sync has never been enabled on the iPad (`CockpitCloudKitSyncEnabled` is unset), so the SyncEngine
is constructed but not running. Its triggers still fire on every insert or update of a synced row (ContentPieces,
Editions, EditionEntries, memberships, …). In 1.12.0, `didUpdate` and `didDelete` then do this when the engine isn't
running (`SyncEngine.swift`, marked `// TODO: Perform this work in a trigger instead of a task.`):

```swift
Task { try await userDatabase.write { db in try PendingRecordZoneChange.insert { … }.execute(db) } }
```

That's one unstructured task and one extra write transaction for each synced row changed. Each new message upserts
a ContentPiece and classification may update it again, so Mail's own writes double or triple. Any bulk update of
synced rows queues thousands of single-row writes on the same writer that morning prep is waiting for. The visible
trace: 38,391 pending changes (22 MB) in the iPad's metadatabase, each written by its own transaction, and nothing
drains them while sync is off.

**SQLiteData 1.13.0 (2026-11-09) fixes this.** `savePendingRecordZoneChanges` inserts the pending change in the same
transaction, through `unsafeReentrantWrite`. There's no task and no extra write. The architect checked the 1.13.0
tag's source. Cockpit's `from: "1.8.0"` already allows it; only the two `Package.resolved` files pin 1.12.0.

**Not yet proven on the device.** A Mac benchmark the architect ran turned out to use an empty temporary database
(`SQLiteData.defaultDatabase` ignores `path` in a test context), and the SyncEngine can't be constructed outside the
signed app. So it tells us nothing; disregard its numbers. Dispatch 1 updates SQLiteData and records where write
time goes, so the next two mornings confirm or rule this out. The other mitigations help whatever the cause.

## Dispatch 1

### 1. Update SQLiteData to 1.13.0

Update `sqlite-data` to 1.13.0 in `CockpitCore/Package.resolved` and the Xcode project's `Package.resolved`, and
raise the floor in `CockpitCore/Package.swift` to `from: "1.13.0"` so it can't resolve back. Take whatever
dependency bumps 1.13.0 requires, and nothing else. Read its release notes for behavior changes that touch Cockpit,
and name any you find in the PR. The existing CloudSync and persistence tests stay green.

Add a test: with the SyncEngine constructed and not running (as Cockpit is today), a write that inserts a ContentPiece
commits its pending change in the same transaction. That means a pending change row exists as soon as the write
returns, with no second write. Don't start the engine or touch CloudKit.

### 2. Mail commits what has landed, one write at a time

Today `processDeltaChanges` runs up to six read-and-write tasks, each with its own `database.write`, so up to six
commits queue on the one writer. Change it so reads stay six at a time, newest first, and writes go through one
loop:

- One loop owns Mail's writes. When no write is in flight, it commits **everything that has landed** since the last
  commit in one transaction: full records plus classification, labels-only updates, and departures (404s). Then it
  looks again. Mail never has more than one write in flight.
- A run that's cancelled keeps every commit that finished, as now. Reads that landed but weren't committed are
  dropped, and the next run reads them again. That's fine.
- One message failing inside a batch must not roll back the others. Use a savepoint per message, or catch per
  message. The failure still holds the cursor, as now.
- Everything else in [mail-keeps-up](archive/mail-keeps-up.md) Dispatch 1 still holds. The cursor advances only
  after a clean, complete pass. The post-loop steps run only after the loop finishes. A 404 is a departure.

Keep the per-message write function (`record` + `classify`, `updateLabels`, `clearDeparted`) as it is. Only the
batching around it changes.

### 3. Mail gets 12 of the 20 seconds

For a run with a budget, Mail's deadline is the earlier of the run's deadline and Mail's start plus
`MorningPrep.unattendedMailShare` (12 s). Feeds and Summaries keep the run's deadline. Mail that runs out of its
share records `.outOfTime` and keeps its commits, as now. Feeds then starts with about 8 seconds left.

A run without a budget (Open, manual) is unchanged.

### 4. Each run records where a write's time went

Add to the Mail breakdown (`GmailInboxProgress`), and add a matching optional Feeds breakdown to `MorningPrepRun`
with the same write fields:

- `commits`: the number of write transactions.
- `writeWaitSeconds`: summed time from calling `database.write` to the closure starting.
- `writeWorkSeconds`: summed time inside the closure.
- `writeReturnSeconds`: summed time from the closure ending to the `await` returning.
- `slowestWrite`: the longest single write's wait, work, and return.

Feeds counts its own writes (`FeedIngestion` and `FeedPollStateOperations`) the same way. The shape is up to you: an
injected recorder or a small wrapper around the writes. Keep it in CockpitCore and testable with an injected clock.

Also install a GRDB statement profile (`db.trace(options: .profile)`) in the live `Configuration.prepareDatabase`.
While a morning-prep run is active, it records each statement over 250 ms: the statement's SQL text **without
arguments** (no mail content), its duration, and when it ran. Keep at most the 10 slowest per run. If the slow
statements turn out to be someone else's (the SyncEngine's metadatabase, an observation), that names the cause.

Settings › Morning prep's run detail shows it, one line per stage, for example "8 commits · wait 14.2 s · work
0.3 s · return 0.1 s · slowest wait 6.1 s", and the slow statements under it. Use optional fields, so records saved
by earlier builds still decode. The record stays device-local and holds no mail content (§35).

### Tests (in-memory database, injected client and clock, as in `GmailIngestionTests` and `MorningPrepTests`)

- SQLiteData: the same-transaction pending-change test from item 1.
- One write in flight: with six reads landing while a write is held open, the next commit carries all six, and Mail
  never has two writes in flight.
- Batch isolation: one message in a batch fails to write; the others commit, the failure holds the cursor.
- Cancellation: commits that finished stay. Landed reads that weren't committed are re-read by the next run as full
  reads. The cursor hasn't moved.
- Mail's share: with Mail held past 12 s of a 20-second budget, Mail records out of time and Feeds starts before
  20 s. A run without a budget never caps Mail.
- Breakdown: wait, work, and return add up to each write's measured time under the injected clock. A record encoded
  without the new fields still decodes.
- Slow statements: the profile records a statement over the threshold, without its arguments, only while a run is
  active, and keeps at most 10.
- The existing mail-keeps-up and history-cursor-expiry tests stay green.

**Verification:** per `docs/verification.md`. Write times on the iPad can only be measured on the device. Name that
as an unverified risk in the PR.

## Device gate (Jon)

Leave the 6:50 automation as it is for two mornings. Before opening Cockpit, Settings › Morning prep → the 6:50
Automation row reaches Feeds (Feeds isn't "0.0 s"). Then open the slowest unattended row and send the architect a
screenshot of its Mail and Feeds write lines and any slow statements. That tells us the cause for Dispatch 2.

## Done when

The PR is green per `docs/verification.md`, the four changes and their tests are in, and closeout (ADR-0005 D16)
adds the gate above to `device-passes.md`.

## Not in this dispatch

- **Fixing the root cause.** Dispatch 2 is written from what the write lines and slow statements show.
- **Changing the 20-second budget.** BGAppRefresh and Shortcuts allow about 30 s. The budget stays at 20 until we
  know where the time goes.
- **The 38,391 pending changes already queued.** 1.13.0 stops the extra writes, but rows keep accumulating while
  sync is off, and the existing ones stay. The table's size doesn't slow a single-row insert. What to do with the
  backlog, and whether to construct the engine at all while sync is off, belongs to the sync rollout. It's in
  `open-questions.md`.
