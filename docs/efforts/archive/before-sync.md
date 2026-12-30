# Effort — Safe to sync

Status: Dispatched
Summary: Fixes all 13 open bugs from the 2026-12-29 hunt, so Cockpit is ready for sync to be turned on. Only pieces that matter sync, and four settings travel (Dispatch 1). The Edition survives a second device (Dispatch 2). One device composes, a new device waits for its first download, and signing out of iCloud loses nothing (Dispatch 3). The same feed, correction or offer is no longer doubled, and mail that returns to the Inbox returns to Today (Dispatch 4). A gap in the shared SQLiteData copy is closed (Dispatch 5). Sync stays off throughout.

Takes every line in [bugs.md](../../bugs.md) as of 2026-12-29. The decisions are DECISIONS §45 and §46; this plan PR also amends the
contract's §2 and §3, ADR-0001 D6 and ADR-0002 D9. If a step seems to need another decision, stop and raise a `question-for-architect`.

**The failing tests are written.** They're in [the hunt](../../reviews/2026-12-29-bug-hunt.md) § The failing tests, and all 19 still fail
at b28238c. `HuntDevice` and its helpers are already in `CockpitCoreTests/HuntDevice.swift`; copy `pair` and `settle` from
`HuntDispatchTests`. Copy only the tests a dispatch names. Some assert something this plan changed, and the dispatch says how to
rewrite each one. Once step 1 is in, a piece that doesn't matter no longer reaches the second device, so a test that calls
`seedArtifact` there has to insert the piece first. Change that setup, never the expectation.

**With sync off, nothing Jon sees changes** except where a step says so. Each device goes on composing, polling and running policies
by itself.

## Dispatch 1 — What syncs

### 1. Only pieces that matter sync

`ContentPiece` leaves `makeSyncEngine`. A new synced table, `sharedContentPieces`, takes its place.

- **Columns:** `contentPieceID` (primary key), then every `contentPieces` column. A test compares the two tables' columns, so a later
  column can't be added to only one.
- **Triggers do the copying,** as `NormalizedTextTriggers` does for Library text:
  - **A piece starts to matter:** a local insert into `laterMemberships`, `libraryMemberships`, `editionEntries`, `pendingFinds` or
    `personalKnowledgeTeachings` copies the piece in, if it isn't there.
  - **A shared piece changes here:** a local update to `contentPieces` updates its shared row, if it has one and a value differs.
  - **A shared row arrives:** it's written to `contentPieces`. Three exceptions:
    - An arriving blank never replaces a `summary`, `subjects`, `isSubstantivePrimary` or `bodyCompleteness` this device has.
    - `emailTreatment` and `emailTransactionalKind` are ignored when this device has a Gmail Artifact for the piece, because it
      classifies its own mail.
    - A received row is never copied back out.
- **A shared row is never deleted.** A piece that stops mattering stays shared.
- **The migration** creates the table and fills it from the pieces that matter now.

### 2. Four settings sync

Add `EmailSenderTreatmentOverride`, `ContentRoleRoutingRule`, `GmailDispositionPolicy` and `DailyLink` to `makeSyncEngine`.
`DailyLink` fits as it is.

The other three use a sender, a locator or a policy name as the primary key. SQLiteData puts the key in the CloudKit record name,
which isn't encrypted, and refuses a write whose name isn't plain ASCII of 255 bytes or less.

- **Rebuild each with an `id` primary key,** keeping its table name and its old key as an ordinary column. The ID is
  `ContentIdentity.uuidV5` of the table name and the normalized key, so two devices make the same row.
- **Look rows up by that ID.** Today's `.find(key)` callers are in `EmailTreatment`, `CurationRoutingResolution`,
  `ContentPieceReaderModel+Routing` and `GmailDispositionPolicy`.
- **A trap:** `SenderTreatmentRoutingMigration` reads and writes two of these tables through their Swift types, so on a fresh install
  it would run before the new column exists. Rewrite that migration's body in raw SQL with the same result, and test it from an empty
  store and from a store with rows.
- `gmailSeriesDispositions` stays on its device. It isn't one of the four (§45).

### 3. A sender correction reaches mail already here

When a correction arrives by sync, nothing reclassifies the mail this device holds. Keep a fingerprint of the corrections last applied,
in a new column on `emailTreatmentClassifierState`. At launch and at the start of each mail sync, run `reclassifyAll` if it differs, in
the same write that saves the new one.

### 4. Opening a Listed story can't undo its dismissal

`listedPieceStates` keeps both facts in one row, so a device that opens a story it hasn't heard was dismissed sends a blank
`dismissedAt`, and the blank wins. Replace it with `listedPieceMarks`: `id` (derived from the mark and the piece), `contentPieceID`,
`mark` (`opened` or `dismissed`) and `markedAt`, which is null after an Undo. The migration carries every row over, then drops the old
table.

### 5. One flaky test

`GmailSeriesDispositionTests.queueProgress` failed once on CI (#194, line 559: `position` was nil right after an Undo) and passes
locally. The likely cause is an older observation landing just after `reload()`. Make the test wait for the row to return before it
reads `position`. If the wrong value stays, it's a real bug: file it with `closeout --bug`.

### Tests (Dispatch 1)

- **From the hunt, now passing:** `aSenderCorrectionSurvivesTheOtherDevicesIngest`, `openingAStoryBeforeTheFirstFetchKeepsItsDismissal`,
  `pollingAFeedOnAFreshDeviceKeepsTheJudgment`. The second reads `listedPieceMarks` instead of the old table.
- **Pieces:** mail Jon never kept makes no record in iCloud; each of the five reasons shares a piece; a judged piece in Later keeps its
  summary, Essential flag and `createdAt` after a new device polls its feed and then fetches; a correction on one device reaches the
  other; polling an unchanged feed still queues nothing.
- **Settings:** each of the four arrives on the second device; the same correction made on both leaves one row; a non-ASCII locator
  saves; a correction that arrives reclassifies mail already there, once.
- **Migration:** a store with rows in every changed table opens with all of them.

## Dispatch 2 — The Edition survives a second device

### 6. Only Screened feed stories are candidates

`EditionPlanner` leaves out mail and Listed stories by finding their Artifacts, so on a device without the Artifacts they get in.

- **A new candidate needs a feed Artifact on this device** from a Stream that isn't Listed. The current exclusions still apply.
- **A carryover** is dropped if it's an email or excluded today. If this device has no Artifact for it, carry it as it is and don't
  send it to the model: there's no text to judge, and a blank judgment could cost it its Essential protection. An Edition made up only
  of these composes without a model call.

### 7. Entry IDs are derived, and entries update in place

`EditionEntry.id` becomes `uuidV5` of the Edition and the piece. `EditionComposer.save` deletes entries and inserts them again, which
with derived IDs breaks the house rule. So update a piece that stays, insert a new one, and delete only one that's gone. Existing
entries keep their IDs until a recompose replaces them.

### 8. An Edition is saved only when it's ready

The `composing` row syncs, so the other device shows an empty tail, or takes it for a crash. Insert today's Edition in the final write,
already `open`. `discardUnfinished` goes. A `composing` row left by an older build is updated in place.

### 9. Every earlier Edition gets closed

- Before composing, close every unclosed Edition dated before today, not only the latest.
- **A piece carries over when its latest entry before today is `carried`,** whichever Edition that's in.
- A non-Essential piece comes back only from an Edition of the last 7 days, so old strays don't return together. An Essential one always
  comes back.

### 10. An entry remembers it's Essential

Add `isFromEssentialStream` to `editionEntries`, written on every admission and carry. At the day boundary, a device with an Artifact for
the piece asks the Stream, as now. One without uses the column. `isSubstantivePrimary` must still be true.

### 11. A dismissal beats a carry

If Jon dismisses a piece on an offline device and the other composes first, both write `entryState`, and the later `carried` wins.

- Add a nullable `resolution` to `editionEntries`: `dismissed` or `resolved`. `EditionOperations.transition` sets it with the state, and
  only a recompose clears it. The migration fills it from existing states.
- **A trigger applies it, including while syncing.** When an entry has a `resolution`, that becomes its `entryState`, and also the
  state of every later entry in its chain that has no `resolution` of its own. The chain is the same piece and
  `firstAdmittedEditionID` with a higher `timesCarried`. It has to work whichever row arrives first.

### Tests (Dispatch 2)

- **From the hunt, now passing:** `twoDevicesComposingTheSameDayShowEachPieceOnce`, `syncedMailStaysOutOfTheEditionAndTheModel`,
  `listedStoriesStayOutOfTheEditionOnTheOtherDevice`, `anEditionThatArrivesLateStillCarriesItsEssentialPiece`.
- **Rewritten:** `essentialEntriesNeverAgeOnADeviceWithoutTheArtifact` sets the new column in its seed.
  `aDismissalOutlivesAnotherDevicesDayBoundary` expects day 2's entry to be `dismissed`, not missing.
- **Stronger than the hunt:** mail and a Listed story saved to Later on one device stay out of the other's Edition and its prompts.
- **Entries:** a recompose never deletes and inserts one ID; a dismissal that arrives after two carries ends all three entries; Save for
  Later works the same way; a recompose can still bring back a piece dismissed today.
- **Carrying:** an Edition of only unjudged carryovers opens with no model call; a non-Essential stray from 8 days ago stays gone.

## Dispatch 3 — One device composes, and a new device waits

### 12. The composing device

- **`composingDevices`** (synced) has one row with a fixed ID: `deviceID`, `deviceName` and `designatedAt`.
- **`deviceStates`** (device-local) has one row: this install's random `deviceID`, and `firstDownloadAt` for step 14.
- **One function answers "does this device compose?"** With sync off, yes. With sync on, only if the row names this device. Whether sync
  is on is an injected dependency that defaults to off, so tests can set it per device.
- **An iPad claims the job by itself** when its first download is done and there's no row. An iPhone never does. Nothing else is
  automatic (§45).

A device that doesn't compose:

- can't compose or recompose. The composer returns a new result for it, and Today shows "Your iPad composes the tail." in place of the
  buttons;
- polls only Listed feeds;
- never runs a Trash policy, including the one that follows confirming a Find. The composing device does that once the Find syncs.

**Trash policies act only on mail that arrived after `designatedAt`.** The Undo log doesn't sync, so without this a new composing
device could trash a login code Jon had restored. The run after Jon confirms a Find on the composing device isn't limited.

### 13. Settings › Composing

One row, shown only when sync is on: which device composes, and **Compose on This iPad** (or iPhone) when it's another one. A tap
rewrites the row.

### 14. A new device downloads before it writes

- When sync is on and `firstDownloadAt` is empty, the app starts the engine, awaits `fetchChanges()`, then saves the date.
- **Until then nothing else writes.** `MorningPrep.run` does nothing and records why, which covers the automation, background refresh
  and the app opening. `syncMailOnce` waits too. The window shows "Getting your things from iCloud" instead of the tabs.
- **If it fails,** the screen says so and offers **Try Again** and **Use Without iCloud**, which turns sync off on this device.
- Starter feeds are then added only where they're missing, as now.

### 15. Signing out of iCloud loses nothing

Give the engine a `SyncEngineDelegate`:

- **Signed out:** keep all local data. Don't call `deleteLocalData`.
- **Switched to another account:** keep it, and turn sync off, so nothing goes to that account until Jon turns it on.

### Tests (Dispatch 3)

- **From the hunt, rewritten:**
  - `composingOnASecondDeviceLeavesTheFirstDevicesRunAlone`: the iPhone gets the new "doesn't compose" result.
  - `aFreshDeviceDoesNotUndoEditsToTheStarterFeeds` and `aFreshDeviceDoesNotReopenADecidedFind`: the new device goes through
    `MorningPrep`. Before the download it writes nothing, and after it Jon's changes stand on both.
  - `signingOutOfICloudAndBackInKeepsMailInToday`: send the engine a sign-out event instead of calling `deleteLocalData`.
  - `theOtherDevicesPolicyRespectsAnUndo`: sync is on and the iPad composes.
- **Dropped:** `signingOutOfICloudClearsPolledStreams`. Signing out now keeps them (§46).
- **Composing:** sync off, both devices compose; no row, an iPad claims it and an iPhone doesn't; after a switch, the old device stops
  and the new one leaves older login codes alone; a device that doesn't compose still polls Listed feeds.
- **First download:** a failure leaves the device waiting; Use Without iCloud lets it work; an account switch turns sync off.

## Dispatch 4 — No doubles, and mail that comes back

### 16. One feed, one Stream

- `StreamOperations.save` derives a new Stream's ID from its transport and normalized locator, and a new Interest Area's from its
  normalized name. The callers stop passing IDs. Existing rows keep theirs.
- **Following a feed Cockpit already has** makes that Stream active again and changes nothing else.
- If the derived ID belongs to a Stream whose address has since changed, derive again with a suffix.

### 17. One correction wins

Add `correctsID` to `personalKnowledgeClaims`, set by `correct`. A trigger, active while syncing too, supersedes any current claim whose
`correctsID` names a claim that was superseded by a different one. The later correction wins on both devices, and the other stays in
history (invariant 10). Two things aren't covered: two devices consolidating the same claims, and a correction made on top of the
losing one.

### 18. One Find per offer

`EmailTreatmentProcessor` asks for exactly one Find, so derive its ID from the email alone, not from the model's wording. If the email
already has a Find, add none and change nothing. Finds from the Edition and the Reader keep their IDs.

### 19. Mail that returns to the Inbox returns to Today

This one shows with sync off. ADR-0002 D9 (amended by this plan PR):

- Add `reason` to `todayAttentions`: `cleared` (Jon tapped Clear), `departed` (it left Gmail's Inbox) or `returned`. Existing rows become
  `cleared`, since nothing says which they were.
- When a sync reads a message that's in the Inbox and marked `departed`, mark it `returned`. This covers the delta, full and resync paths.
- `returned` rows show on Today, and Trash policies skip them. Leaving again makes it `departed`, and Jon's Clear makes it `cleared`.

### Tests (Dispatch 4)

- **From the hunt, now passing:** `followingOneFeedOnTwoDevicesLeavesOneStream` (without the ID arguments),
  `correctingAClaimOnTwoDevicesLeavesOneCurrentClaim`, `undoingAnArchiveBringsTheMessageBackOnTheOtherDevice`.
- **Feeds:** following a stopped feed again resumes it with Jon's settings; an address change and then a new follow makes two Streams.
- **Offers:** two devices whose models name an offer differently end with one Find; a dismissed Find survives a second extraction.
- **Mail:** something Jon cleared stays cleared when its labels change; a returned login code isn't trashed.

## Dispatch 5 — Putting a piece back during a send (jon-platform)

Start with `start-dispatch --platform`: package PR first, then the Cockpit PR (jon-platform `agent-collaboration.md` § Dispatches whose
code lands in jon-platform).

### 20. Keep the metadata of a row that came back

In `Vendor/sqlite-data`, `SyncEngine.pendingRecordZoneChanges` reads the queued deletes, then deletes their metadata in a later write.
A row put back in between has `_isDeleted = false` by then, loses its metadata anyway, and its save is dropped.

- In that write, delete metadata only where `_isDeleted` is still true.
- Leave any row that came back out of this batch's deletes, so its queued save goes instead.
- Add a numbered entry to `PATCH.md` and a test beside the patch's others.
- The engine is shared, so the package PR also lists passing sync tests for Yes Chef and Galavant.

**Tests (Dispatch 5):** in the Cockpit PR, `puttingAPieceBackInLaterDuringASendKeepsItInICloud` and `controlPuttingAPieceBackInLater`.

## Accepted

- **With sync off, two devices can still both run a Trash policy.** An Undo on one is respected by the other only if it saw the message
  leave and come back.
- A decision on a Find can be lost if the other device reads the same offer before the decision reaches it.
- A new composing device may judge stories the old one already passed over.

## Not in this effort

**Turning sync on.** What the rollout inherits from this is in [open-questions.md](../../open-questions.md).

**Verification:** per `docs/verification.md`. Name in the PRs as unverified: anything that needs real iCloud, including a real sign-out,
and Dispatch 1's and 2's migrations against Jon's real rows.

## Device gates (Jon)

- **Dispatch 1.** (risk) iPad, before updating, note a Later item, a Library item, a sender correction, a sub-feed route and a dismissed
  Feeds story. Install and open → all five are as they were, and Daily Links and the Trash policy switches are unchanged.
- **Dispatch 2.** (risk) iPad: with yesterday's tail part-read, tap Compose Tail → unread pieces carry over, dismissed ones don't, and
  nothing appears twice.
- **Dispatch 3.** None while sync is off. The rollout checks it.
- **Dispatch 4.** (risk) iPad and iPhone, both signed in to Gmail: Archive a message on the iPad and refresh the iPhone → it's gone from
  Today there. Undo on the iPad and refresh the iPhone → it's back.
- **Dispatch 5.** None.

## Done when

Each dispatch's PR is green per `docs/verification.md` with its steps and tests in, and closeout runs (ADR-0005 D16).
