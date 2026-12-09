# Effort — Mail recovers from an expired history cursor

Status: Ready
Summary: When Gmail has expired the saved history cursor, mail sync resyncs from the current Inbox instead of failing every run. It uses the same per-message reads and writes as the delta: labels only for mail Cockpit already holds, full reads for new mail. It keeps the Promotions epoch, clears messages that left the Inbox during the gap, and records the resync in the run's Mail line. No schema, sync, or sharing change.

Defect, not a decision change. ADR-0002 D2 (delta sync), D9 (departures) and DECISIONS §27 (the Promotions epoch
never moves) stand. This plan PR adds a short note to D2 naming this recovery path. If a change here seems to need
any of that to move, stop and raise a `question-for-architect`.

## Evidence (found 2026-12-09, reviewing mail-keeps-up)

- `GmailInboxAPI.inboxChangeSet` turns a 404 from `history.list` into `GmailInboxHistoryError.expiredCursor`.
  `GmailInboxIngestor.ingestDelta` doesn't catch it, so `ingest` throws. The saved `GmailSyncState` never changes,
  so every later run asks for the same expired cursor and fails the same way. Only deleting the cursor (sign out and
  back in) recovers.
- Gmail keeps history for about a week, and sometimes less. A week away from the iPad, or a week of morning runs
  that never finish Mail (the defect [mail-keeps-up](archive/mail-keeps-up.md) fixed), is enough.
- Offer Watch already handles it (`OfferWatchFilterPolling`): it takes a new baseline and logs the gap. That
  watcher only needs new mail from now on. Cockpit also needs what arrived and left during the gap, so its recovery
  is different.

## Dispatch 1

### 1. An expired cursor starts a resync, not a failure

When the delta listing throws `expiredCursor`, the ingestor resyncs within the same run. Any other listing error
still fails the run as it does now. The full-inbox path (no saved cursor) doesn't change.

The resync:

1. **Reads the profile first.** Its `historyId` is the new cursor, taken before any listing, so whatever changes
   while the resync runs is seen by the next delta. It checks the account the same way `inboxChangeSet` does
   (`accountChanged`).
2. **Lists current membership.** That means the same Primary query and the Promotions query with the **saved**
   `promotionsSince`. It doesn't reset the epoch to now, because §27 says the epoch never moves. Promotions that
   arrived during the gap and are still in the Inbox come in.
3. **Treats every member as a change** and runs them through the delta's existing message loop
   (`processDeltaChanges`). Mail Cockpit already holds gets a labels-only read, new mail gets a full read, newest
   first, and each message is committed as its read lands. A 404 is a departure, as in the delta.
4. **Finds departures by checking, not guessing.** Gmail messages on Today (the current `TodayRequest`
   projection) for this account that aren't in the listed membership get a labels-only read. A message is departed
   if Gmail returns 404 or its labels no longer include `INBOX`. Clear those through the same path
   `reconcileDepartures` uses, so D9's external-only rule (a Cockpit Archive or Trash that can still be undone is
   left alone) holds. A message still in the Inbox but past the listed page is left as it is. Any other read error
   leaves that row alone and doesn't hold the cursor, since the departure check is best-effort, as D9 is.
5. **Saves the new cursor only after a clean pass,** using `advanceCursorIfClean` with the saved `promotionsSince`
   and `readStateRefreshCompletedAt`. A run that's cancelled or has a failure leaves the expired cursor in place,
   so the next run resyncs again. Messages it already committed are held by then, so they get labels-only reads
   and each attempt gets further.

`GmailInboxLabels` needs to report Inbox membership for step 4. The client's shape is up to you. Offer Watch's
handling and its use of `inboxChanges` don't change.

### 2. The run records the resync

`GmailInboxProgress` gains an optional marker that this run resynced after an expired cursor. Records saved by an
earlier build must still decode. The breakdown counts the resync's listing, reads and writes the way it counts a
delta's, plus the departures it cleared. Settings' Mail detail adds "History expired · resynced" to that run's
line. The record stays device-local and holds no mail content (§35). Surface it through
`MorningPrepClient.syncMail`. The wiring is yours.

### Tests (in-memory database and injected client, as in `GmailIngestionTests`; injected clock, as in `MorningPrepTests`)

- **Recovery:** with a saved cursor and a change-set client that throws `expiredCursor`, `ingest` doesn't throw.
  It saves the profile's `historyId` as the new cursor and keeps the saved `promotionsSince` unchanged.
- **Reads:** a listed member Cockpit holds gets a labels-only read and no full read. A listed member it doesn't
  hold gets a full read and is written. Promotions are listed with the saved epoch, not the run's start.
- **Departures:** a Today Gmail message missing from the listing whose labels lack `INBOX` is cleared. One that
  returns 404 is cleared. One whose labels still include `INBOX` stays. One with an un-reversed Cockpit disposition
  isn't stamped (D9). A 500 on the departure check leaves the row and doesn't hold the cursor.
- **Partial run:** cancelled after some reads, the committed messages stay, the expired cursor is unchanged, and no
  departures were cleared. A second run resyncs and does labels-only reads for those messages.
- **Failure holds:** a full-read failure (500) during the resync leaves the expired cursor in place.
- **Other errors still fail:** a non-expiry listing error still throws, as today.
- **Account:** a profile for another account throws `accountChanged` and writes nothing.
- **Record:** a resync run's progress carries the marker and Settings' line shows it. A record encoded without the
  marker still decodes.

**Verification:** per `docs/verification.md`. A real expired cursor can't be produced on demand. Name the live
404-to-resync path on Jon's account as an unverified risk in the PR.

## Device gate (Jon)

None needed now. The tests cover the behavior, and an expired cursor can't be forced on the device. If a Mail line
ever reads "History expired · resynced", check that Today lost only mail that's gone from the Gmail Inbox and that
the next run's Mail line is an ordinary delta.

## Done when

The PR is green per `docs/verification.md`, both changes and their tests are in, and closeout (ADR-0005 D16) runs.

## Not in this dispatch

- **Gap mail that arrived and left again.** A message that came and went entirely inside the gap never shows up.
  History for that span is gone, and the listing only sees what's still there. Accept it.
- **A cursor that expires during a long absence and a huge Inbox.** The resync lists one page of Primary (500), as
  the delta's membership check does. Revisit only if a resync run's breakdown shows it running out of time
  repeatedly.
