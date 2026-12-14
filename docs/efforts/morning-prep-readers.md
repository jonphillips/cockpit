# Effort — Mail finds its rows by index, and screens refresh from a reader

Status: Ready
Summary: This morning, every unattended run read the night's 40 new emails and then lost them. Each new message scans the whole `artifacts` table to find its row, so one commit of 40 needs about 11 s. Mail's 12 s ran out mid-commit, and the whole batch rolled back. Mail finds its rows through a new index and commits at most 10 messages at a time. Screens re-fetch on a reader after a write instead of on the writer, so a write returns as soon as it commits. One local index on a table that isn't synced; no column, sync, or sharing change.

Dispatch 3 of [morning-prep-writes](archive/morning-prep-writes.md), written from the Ten mornings gate's first
report. [Dispatch 2](archive/morning-prep-observations.md) named this step under "Not in this dispatch" if commits
still took over 1 s to return. DECISIONS §35 and §38 stand unchanged.

## Evidence (architect, 2026-12-14)

Jon's screenshots of Settings › Morning prep, iPad, Xcode build with Dispatch 2 (0912f3f) installed:

| Run | Mail | Mail detail | Mail writes | Feeds | Feeds writes |
| --- | --- | --- | --- | --- | --- |
| Background 6:44 | Out of time · 14.2 s | 48 changes · 1 new · read 0.1 s · write 11.1 s | 1 commit · work 0.5 s · return 10.6 s | Out of time · 9.7 s | 2 commits · work 0.3 s · return 9.1 s |
| Automation 6:50 | Out of time · 14.0 s | 48 changes · 40 new · 8 labels · read 7.1 s · write 1.8 s | 1 commit · work 0.2 s · return 1.6 s | Out of time · 6.2 s | 5 commits · wait 9.1 s · work 0.2 s · return 5.8 s |
| Open 8:27 | Synced · 44 messages · 19.0 s | 53 changes · 44 new · 9 labels · write 14.8 s | 2 commits · **work 11.7 s** · return 3.1 s | Didn't finish (15.6 s) | 9 commits · wait 21.1 s · work 2.8 s · return 12.7 s |

Slow statements: `SELECT <every artifacts column> FROM "artifacts" WHERE "providerID" = ? LIMIT ?` (0.46 s),
`SELECT <every contentPieces column> FROM "contentPieces"` (0.38 s), and `SELECT <every artifacts column> FROM
"artifacts" WHERE "transport" = ? AND "streamID" IS NULL` (0.99 s). No screen read of `rawSourceText` appears, so
Dispatch 2 did what it said. Feeds now gets a turn (6.2 s and 9.7 s, not 0.0 s).

**The night's mail was read three times and never committed.** The same changes, 48 and then 53, came back at 6:44,
6:50, and 8:27. At 6:50 the 8 labels-only reads land first, because they're quick, and make the one recorded commit
(work 0.2 s). The 40 full reads land together and go into a second commit. That commit needs about 11 s, which is the
8:27 run's rate: 11.7 s of work for 44 messages. It starts too late to finish inside Mail's 12-second share. The
share's cancellation interrupts the write, GRDB rolls it back, and the breakdown never shows it, because only
finished writes are recorded. Mail ends at 14.0 s, past its 12, which is the interrupt and rollback. Each later run
starts from the same cursor. Only the 8:27 Open run, which has no budget, committed the mail.

**Why a message costs about 0.27 s: Mail looks up each row by scanning the table.** `recordArtifact`
(`GmailIngestion+Artifact.swift`) runs `Artifact.where { providerID == ? }.fetchOne`. No index starts with
`providerID`. The unique index is on `(streamID, providerID)`, and the screen-reads index starts with `transport`.
`EXPLAIN QUERY PLAN` gives `SCAN artifacts`. Every row carries its email source, so the scan reads a page or more
per email, for every message written. `clearDeparted` (`TodayAttention.swift`) does the same lookup with
`transport` added, which seeks on `transport` and still scans every Gmail row.
`GmailStreamResolver.linkUnresolvedArtifacts`, Mail's post-loop reconcile, reads every column of every unlinked
Gmail artifact, bodies included, to use three of them (the 0.99 s statement).

**Return is still 1.6–10.6 s for one Mail commit, and Feeds waits behind it.** Dispatch 2 made screen fetches cheaper.
They still run on the writer, inside `databaseDidCommit`, before the write returns. SQLiteData's `@Fetch` observes
with `ValueObservation.tracking { … }`, GRDB's non-constant-region mode. For that mode GRDB
(`ValueConcurrentObserver.databaseDidCommit`) fetches on the writer, because a reader could miss a change to a
region it hasn't recorded yet. In constant-region mode, the same method calls `setNeedsFetching`. That fetches on a
reader, asynchronously, and folds further commits into one pending fetch. The write returns as soon as it commits.
Cockpit has 18 `@Fetch` observations, in 12 models, and the iPad keeps them alive in the background. Feeds' 21.1 s
of wait at 8:27 is its writes queuing behind each other's re-fetches. SQLiteData 1.13.0 is current and has no
option for the mode (`FetchKey.subscribe` hardcodes `.tracking`).

## Dispatch 3

### 1. Mail finds its rows by index

Append one migration, `"Index artifacts by provider ID"`: a non-unique index on `artifacts ("providerID")`. Never
edit a shipped migration. `artifacts` isn't one of the SyncEngine's tables, so the persistence-and-sync laws allow
it.

Then narrow the reads in Mail's write path to the columns they use:

- `recordArtifact`: the lookup selects `id` and `streamID`.
- `clearDeparted`: the lookup selects `contentPieceID`.
- `EmailTreatmentOperations.classify`: the artifact lookup selects `streamID` and `providerProvenance`.
- `GmailStreamResolver.linkUnresolvedArtifacts`: select `id`, `contentPieceID`, and `providerProvenance`. The
  screen-reads index covers those columns.

Use Dispatch 2's narrow projection, or a smaller one, as fits. Behavior doesn't change: the same rows are written.

### 2. Mail commits at most 10 messages at a time

The write loop from Dispatch 1 commits everything that has landed. Cap each commit at
`GmailInboxIngestor.maxMessagesPerCommit` (10). Whatever is left over goes in the next commit, newest first as now.
A cancelled run then loses at most one commit's worth. Everything else in Dispatch 1 still holds: one write in
flight, a savepoint per message, and the cursor held until a clean, complete pass.

### 3. A write that rolls back is recorded

When a measured write throws (cancellation included), record it in the breakdown: `rolledBack` (a count),
`rolledBackMessages` (messages in those writes), and the seconds it ran before it failed. Add these to
`MorningPrepWriteBreakdown` as optional fields, so earlier records still decode. Settings shows them on the writes
line only when nonzero, for example "· rolled back 1 (40 messages, 9.8 s)". It applies to both Mail's and Feeds'
writes.

### 4. Screens re-fetch on a reader

Add a Cockpit-local fetch key that does what `@Fetch` does, with one difference: it observes a **declared
constant region**, so GRDB re-fetches on a reader after a commit, not on the writer during it.

- Each request type declares the tables it reads. One way: a protocol refining `FetchKeyRequest` with
  `static var observedTables: [any TableDraft.Type]`, or table names. The shape is up to you.
  The key observes with `ValueObservation.tracking(regions: <those tables>, fetch: request.fetch)`.
- Keep everything else `FetchKey` does: the scheduler and animation handling, dependency escaping, the
  default-database guard in tests, the error path, and `load(_:)` for requests that change, as in
  `ContentPieceReaderModel` and `ListedFeeds`. Read SQLiteData 1.13.0's `FetchKey.swift` and
  `Fetch.swift`, and follow them. The `pfw-sqlite-data` and `pfw-sharing` skills cover the mechanics. A
  `@propertyWrapper` with the same surface as `@Fetch` keeps the models' call sites unchanged. That's preferred over
  `@SharedReader` at every call site.
- All 18 `@Fetch` observations in CockpitCore move to it. That's every model that has one. Nothing in Cockpit uses
  `@Fetch` afterward, so there's one way to observe.
- Values don't change. A screen still shows every committed change. Updates arrive after the write returns, not
  before.

This is the only place Cockpit diverges from SQLiteData's `@Fetch`. jon-platform's rule ("reads are observed, never
hand-pulled") still holds, because these reads are still observed. Put a doc comment on the key that names this
brief and says why it exists. If SQLiteData later adds a constant-region option, Cockpit drops its key.

### Tests (in-memory or file-backed database as noted, injected clients and clock as in `MorningPrepTests`)

- **Indexed.** `EXPLAIN QUERY PLAN` for the `recordArtifact`, `clearDeparted`, and `classify` lookups shows a
  `SEARCH` with the new index (or, for `classify`, the existing `contentPieceID` index), and no `SCAN artifacts`.
  `linkUnresolvedArtifacts`' read shows `USING COVERING INDEX`.
- **Migration.** It runs on a database at the previous schema, with artifacts in it, and the index exists afterward.
- **Ten per commit.** With 25 full reads landing together, Mail makes three commits of 10, 10, and 5. A cancellation
  during the third keeps the first 20 and the cursor stays put.
- **Rolled back is recorded.** A write cancelled mid-closure shows `rolledBack == 1`, with its message count and
  seconds. A record encoded without the new fields still decodes.
- **Declared tables are enough.** For each request on the new key, fetch it on a seeded database while recording
  the selected region (`Database.recordingSelection`). The test fails if the request reads a table it doesn't
  declare. Seed enough that each request takes its fullest path: a Gmail artifact on a stream, an Edition, a Pending
  Find, a Later item, a Library item.
- **Off the writer.** On a file-backed `DatabasePool`, start the Today, Reading queue, Finds, and content list
  observations on the new key. Run one Mail commit through the real write path, with a statement trace installed.
  No statement on the writer connection between the closure ending and the write returning reads `contentPieces`
  or `artifacts`. Each observation then delivers a value that includes the commit.
- **Still live.** For two models, a write the screen should see reaches the model's value, using the existing
  model tests. Every existing model and request test stays green, and so do the morning-prep, mail-keeps-up,
  history-cursor-expiry, and Dispatch 2 tests.

**Verification:** per `docs/verification.md`. How fast writes return on the iPad, and whether Mail now commits its
mail inside 12 s, can only be measured there. Name both as unverified risks in the PR.

## Device gate (Jon)

This replaces the Ten mornings gate's Mail line. Xcode build on the iPad. Leave the 6:50 automation as it is. Before
opening Cockpit, in Settings › Morning prep, the 6:50 Automation row reads Mail **Synced**, its writes line shows no
"rolled back", and every return is under 1 s. If not, send the architect a screenshot of that row with its slow
statements.

## Done when

The PR is green per `docs/verification.md`, the four changes and their tests are in, and closeout (ADR-0005 D16)
folds the gate above into `device-passes.md`'s Ten mornings line, with the build hash moved to this PR's merge.

## Not in this dispatch

- **Pausing screens in the background.** A re-fetch on a reader doesn't hold up a write, so this isn't needed. It
  would also leave the screens stale when Jon comes back.
- **Feeds' commits through one loop, like Mail's.** Feeds' wait is its writes queuing behind each other's
  re-fetches. Item 4 removes those. Revisit only if Feeds' wait stays over 1 s on the device.
- **The full `contentPieces` reads in `TodayReadingQueueRequest` and `CurationRouting`.** At 0.38 s they cost
  little once they run on a reader. Narrow them if the screens feel slow, not before.
- **Asking SQLiteData upstream for a constant-region option.** It's worth doing, and it's outward-facing, so it's
  Jon's call. Cockpit's key stands either way.
- **Changing the 20-second budget or Mail's 12-second share** (§35).
