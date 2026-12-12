# Effort — Mail's writes stop re-running every screen

Status: Ready
Summary: After each database write, every screen that's open re-runs its query before the write returns. Several of those queries load every email's full body, so one Mail commit did 0.9 s of work and then waited 18.4 s for the screens, and Feeds never started. Those screens read only the columns they use, from one new local index that covers them, so no screen query touches email bodies. One local index; no column, sync, or sharing change.

Dispatch 2 of [morning-prep-writes](archive/morning-prep-writes.md), written from that dispatch's device gate.
DECISIONS §35 and §38 stand unchanged.

## Evidence (architect, 2026-12-12)

Jon's screenshot of Settings › Morning prep, iPad, on `main` at adbb774 (SQLiteData 1.13.0 and the write
diagnostics installed). The 8:36 background refresh:

| Stage | Result |
| --- | --- |
| Mail | Out of time · 21.2 s |
| Mail detail | 9 changes · 1 new · list 0.9 s · read 0.1 s · write 19.2 s |
| Mail writes | **1 commit · wait 0.0 s · work 0.9 s · return 18.4 s** |
| Feeds | Out of time · 0.0 s |
| Offer summaries | Out of time · 0.0 s |

The 6:50 Automation and 6:36 background runs were also Not ready. The slow statements, all of them reads of
`artifacts`, ran during that one write:

- Nine statements of 1.0–2.2 s each: `SELECT` of every `artifacts` column `FROM "artifacts"`, either the whole
  table or `WHERE transport = ?`. Every column includes `rawSourceText`, which is each email's full source.
- One at 6,368 s: a read that was in flight when iPadOS suspended the 6:50 run and finished when the app woke at
  8:36. Its duration is the suspension, not the query.

**Dispatch 1's cause is ruled out.** Wait is 0.0 s, so nothing queues for the writer. The 0.9 s of work is Mail's
own. The time is all in "return", which is everything between the write's closure ending and the `await` coming
back.

**What happens in "return": every open screen re-runs its query on the writer.** SQLiteData's `@Fetch` observes
with `ValueObservation.tracking { … }` (`SQLiteData/Internal/FetchKey.swift`, unchanged in 1.13.0). That's GRDB's
non-constant-region mode, and for it GRDB re-fetches **on the writer connection, inside `databaseDidCommit`**
(`GRDB/ValueObservation/Observers/ValueConcurrentObserver.swift`, the `.nonConstantRegionRecordedFromSelection`
case). It can't use a reader for this. So `database.write` returns only after every live `@Fetch` whose region the
write touched has finished fetching. A Mail commit touches `artifacts` and `contentPieces`, so every open Today,
Reading queue, Finds, Feeds, and list screen re-fetches before Mail gets its write back. On the iPad those models
stay alive in the background, so this happens in unattended runs too.

**Those queries load every email body, several times.** The observed requests that read `artifacts`:

- `CurationRouting.snapshot(in:)` runs `Artifact.all.fetchAll(db)`. It needs only ids, transport, stream, content
  piece, and `providerProvenance`. `TodayRequest`, `TodayReadingQueueRequest`, `PendingFindListRequest`, and
  `FollowingModel` each call it.
- `TodayReadingQueueFetchInputs` also runs its own `Artifact.all.fetchAll(db)`, so the reading queue reads the whole
  table twice per fetch.
- `TodayRequest` reads `Artifact.where { transport == gmail }` with every column, then calls the snapshot.
- `ContentPieceListRequest`, `StreamHandlingRequest`, and `RecentTrashRequest` join `Artifact.all`.

`rawSourceText` is the full message source. Selecting it means reading each row's overflow pages and building a
Swift `String` for every email, in every query, after every commit. That's the 1–2 s per statement.

**Dropping the column from the SELECT isn't enough on its own.** `rawSourceText` is stored before
`contentPieceID`, `providerProvenance`, and `providerIsUnread`. The last two were added later by `ADD COLUMN`. So
SQLite still walks each row's overflow chain to reach them, even when the body isn't selected. A covering index
lets those queries skip the table rows entirely. `artifacts` is local-only (it's not one of the SyncEngine's tables
in `CockpitCloudSync.makeSyncEngine`), and the index isn't unique, so the persistence-and-sync laws allow it.

## Dispatch 2

### 1. One narrow artifact read for screens

Add a narrow projection of `Artifact` for reads that don't need the body. A StructuredQueries `@Selection` type
fits. Name and shape are up to you. It carries `id`, `streamID`, `transport`, `providerID`, `canonicalURL`,
`acquiredAt`, `providerIsUnread`, `contentPieceID`, and `providerProvenance`. It leaves out `rawSourceText` and
`payloadRef`.

Use it in:

- `CurationRouting.snapshot(in:)` and the routing functions it calls (`routeCandidates` takes the narrow type, or a
  protocol both satisfy).
- `TodayRequest`, `TodayReadingQueueRequest`, `PendingFindListRequest`, `ContentPieceListRequest`,
  `StreamHandlingRequest`, and `RecentTrashRequest`.
- `EmailTreatmentProcessor.processUnextractedPieces` (the Offer summaries stage reads every Gmail artifact in
  full to get content piece ids). Select `contentPieceID` alone.

A fetch reads `artifacts` once. `TodayReadingQueueFetchInputs` passes its narrow rows to the snapshot instead of
the snapshot reading the table again. Add an overload that takes the rows; keep `snapshot(in:)` for other callers.

Leave alone the reads that need the body for one piece: `ContentPieceReaderRequest`, `EmailHeroImage`,
`EmailTreatmentProcessor`'s per-piece extraction, and `ListedFeeds`, which reads one listed feed's descriptions.
Behavior doesn't change anywhere: every request returns the same value as before.

### 2. A covering index for that read

Append one migration, `"Index artifacts for screen reads"`: a non-unique index on `artifacts` whose columns
cover the projection, with `transport` first so the `WHERE transport = ?` reads seek instead of scan. Never edit
a shipped migration (persistence-and-sync § Shipped migrations are frozen). No column, table, or SyncEngine change.

If an index that carries `providerProvenance` turns out unreasonable, say so in the PR and explain what you did.
Don't silently drop the covering requirement.

### 3. Tests (file-backed `DatabasePool` where noted, injected clients and clock as in `MorningPrepTests`)

- **Same values.** For each changed request, a seeded database gives the same `Value` as before. Use the existing
  request tests, plus one fixture with a stream-routed artifact, a List-ID-routed one, and a sender-routed one, for
  the snapshot.
- **No screen reads a body.** On a file-backed `DatabasePool`, start `@Fetch` observations for `TodayRequest`,
  `TodayReadingQueueRequest`, `PendingFindListRequest`, and `ContentPieceListRequest`. Run one Mail commit through
  the real write path, with a statement trace installed. No traced statement that ran between the closure ending
  and the write returning selects `rawSourceText`.
- **Covered.** `EXPLAIN QUERY PLAN` for each narrowed `artifacts` read shows `USING COVERING INDEX` with the new
  index. One test per distinct query shape is enough.
- **Migration.** The migration runs on a database at the previous schema, with artifacts in it, and the index
  exists afterward.
- The existing morning-prep, mail-keeps-up, history-cursor-expiry, curation routing, and Today tests stay green.

Optionally, in the PR (not a test, and not a gate): time one Mail commit with those observations live, before and
after, on a file-backed database seeded with at least 2,000 Gmail artifacts of about 50 KB of source each. Print the
row count and database file size next to the timing. Dispatch 1's Mac benchmark ran on an empty database by
mistake, so a number without a row count won't be read.

**Verification:** per `docs/verification.md`. How long a commit takes to return on the iPad can only be measured
there. Name that as an unverified risk in the PR.

## Device gate (Jon)

The Xcode build on the iPad. Leave the 6:50 automation as it is for two mornings. Before opening Cockpit, check
Settings › Morning prep: the 6:50 Automation row's Mail writes line shows return under 1 s, and Feeds isn't
"0.0 s". If either fails, send the architect a screenshot of that row with its slow statements.

## Done when

The PR is green per `docs/verification.md`, the three changes and their tests are in, and closeout (ADR-0005 D16)
adds the gate above to `device-passes.md`.

## Not in this dispatch

- **Pausing screen observations while the app is in the background.** Even cheap re-fetches run on the writer
  after every commit. If return is still over 1 s on the device after this dispatch, Dispatch 3 stops `@Fetch`
  observations during unattended runs, or asks SQLiteData upstream for a constant-region option so re-fetches can
  use a reader. Not before the device shows it's needed.
- **Moving `rawSourceText` out of `artifacts`** (into its own table or the payload store). The index makes that
  unnecessary for screen reads. It's a bigger migration and would want its own decision.
- **The 6,368 s statement.** It's the suspension, not the query. Once commits return quickly, the writer is far
  less likely to be mid-fetch when iPadOS suspends the app.
- **Changing the 20-second budget or Mail's 12-second share** (§35).
