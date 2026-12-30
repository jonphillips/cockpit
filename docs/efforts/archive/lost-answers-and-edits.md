# Effort — Gmail answers and Jon's edits aren't lost

Status: Dispatched
Summary: Fixes the four open bugs that need no sync decision. A Trash, Archive or reply whose answer from Gmail never arrives is no longer treated as a failure: Undo still works, and a reply isn't sent twice (Dispatch 1). Jon's primary-material correction outlasts the next Edition, saving a feed changes only what he edited, and polling an unchanged feed writes nothing to the stories (Dispatch 2). One local table and one new column; sync stays off.

Takes **lost-gmail-answer**, **primary-correction-lost**, **stream-editor-stale** and **poll-requeues-everything** from
[bugs.md](../../bugs.md). This plan PR amends ADR-0002 D5 and D6, DECISIONS §26 and the contract's §2 to match. If a fix seems to
need another decision, stop and raise a `question-for-architect`.

**The failing tests are written.** They're in [the hunt](../../reviews/2026-12-29-bug-hunt.md) § The failing tests. `HuntDevice` and its
helpers are already in `CockpitCoreTests/HuntDevice.swift`. Copy only the tests named below: the others fail until their own bugs
are fixed.

## Dispatch 1 — A Gmail answer that never arrives

If Gmail trashes a message but the app is suspended before the answer arrives, Cockpit says it failed. The next sync then clears
the row for good, with no Undo. A reply in the same spot can be sent twice.

### 1. Tell "no" from "no answer"

Add one rule in `CockpitCore`, with its own test, that says whether a failed request **may have reached Gmail**:

- **It may have:** `URLError` `networkConnectionLost`, `timedOut`, `cancelled`, `badServerResponse` or `cannotParseResponse`; a
  missing HTTP response; any 5xx.
- **It didn't:** everything else, including a 4xx, no connection, a failed DNS lookup or TLS handshake, `CancellationError`, and
  `notConfigured`.

`GmailDispositionWiring` and `GmailReplyWiring` fetch a token before each request. Wrap a token failure in its own error so that a
`URLError` from Google sign-in never counts as "may have reached Gmail".

### 2. Archive and Trash write down the attempt first

- **New device-local table** `gmailDispositionAttempts`: `providerID` (primary key), `id`, `operation`, `attemptedAt`. It isn't in
  `makeSyncEngine`. It isn't a log entry, so it never hides a row and never offers Undo by itself.
- **`GmailDispositionService.apply`** saves the attempt in the same transaction that verifies the target, replacing any earlier one
  for that message. Then it calls Gmail:
  - **Success:** record the log entry, using the attempt's `id`, and delete the attempt in one write. If a sync already turned the
    attempt into a log entry, return that entry.
  - **It didn't reach Gmail:** delete the attempt and rethrow.
  - **It may have:** keep the attempt and rethrow.
- **`TodayAttentionOperations.clearDeparted`** looks for an attempt first. A departed message that has one gets a log entry
  (the attempt's `id`, `operation` and `attemptedAt`) instead of the terminal Today marker, and the attempt is deleted, all in the
  same write. It counts as cleared. Everything else there stays as it is, and both the delta and resync paths get this for free.
- **An attempt that didn't land is dropped.** When a delta sync advances the cursor, the same write deletes that account's attempts
  made more than 10 minutes before the sync started.
- **`GmailDispositionAPI.send` tries once more,** after a second, when the answer is lost. All of its calls are safe to repeat (D5).
  This alone fixes the usual case, where the app comes back and the old connection is dead.
- **The alert is honest.** When every failure in a batch may have reached Gmail, the message is "Gmail didn't answer, so this may
  have gone through. Refresh to check." Other failures read as they do now.

Undo needs no attempt: a lost answer leaves its log entry un-reversed, so Jon can tap Undo again.

### 3. Leaving the app doesn't drop the rest

Cockpit asks iOS for no background time, so closing it partway through **Trash all** stops there.

- Add a small injected client, such as `backgroundTime.run(name) { … }`. The app's version wraps the work in
  `beginBackgroundTask` and ends it when the work finishes or time runs out. The default just runs the work.
- Use it for a queue batch, a batch's Undo, a series Trash on leaving the reader, and sending a reply.
- When time runs out, only end the background task. Don't cancel: iOS suspends the app, and the work carries on when Jon returns.

### 4. A reply Gmail didn't confirm isn't sent again by accident

- **Replace `isSending` and `didSend` with one phase:** editing, sending, sent, or unconfirmed. `canSend` is false unless it's
  editing.
- **Check the thread.** `GmailReplyClient` gains a read of the message IDs in a thread that carry the `SENT` label
  (`threads.get`, `format=minimal`). Its default reports that it couldn't check, so existing callers and tests still build. `load()`
  reads them once as a baseline; if that read fails, there's no baseline and the composer still opens.
- **After a send that may have reached Gmail,** read again. A new ID means it was sent: carry on exactly as a success, including
  Send & Archive. No new ID, no baseline or no answer means unconfirmed.
- **Unconfirmed shows:** "Gmail didn't confirm this reply. It may have been sent, so check Sent in Gmail before sending it again."
  with **Check Again**, which repeats the read, and **Send Again**, which sends as a first try does. The text stays. Nothing is
  archived until the reply is known to be sent.
- A failure that didn't reach Gmail behaves as now. The send itself is still never retried automatically (§26).
- **Accepted:** if iOS ends the app mid-send, the composer is gone and nothing hints. Cockpit keeps no drafts (§26), and step 3
  makes it rare.

### Tests (Dispatch 1)

- **From the hunt, now passing:** `aTrashWhoseAnswerIsLostCanStillBeUndone`, `aReplyWhoseAnswerIsLostIsNotSentTwice`.
- **Attempts:** a success leaves a log entry and no attempt; a 4xx leaves neither; a lost Archive that landed can be undone after
  the next sync; a sync that sees the departure while the request is still waiting leaves one log entry; one that didn't land is
  dropped after 10 minutes and the message stays on Today; an attempt alone doesn't hide a row; a departure with no attempt still
  gets the Today marker.
- **Reply:** a new `SENT` ID ends as sent and archives when asked; no new ID is unconfirmed and archives nothing; Check Again can
  confirm; Send Again sends once more; no connection still allows an ordinary retry.
- **Background time:** a batch, its Undo and a reply each run inside the client, and running out of time cancels nothing.

## Dispatch 2 — Jon's edits stay, and polling stops rewriting

### 5. A primary-material correction outlasts the next Edition

`EditionOperations.applyClassification` writes the model's answer over Jon's, so an Essential piece can lose its protection.

- **New column on `contentPieces`:** `isSubstantivePrimaryCorrected`, `INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0`. It belongs
  on the row because it describes that row's value, so the two will sync together. Sync has never been on, so nothing is deployed.
- **One operation makes the correction** and sets the mark. `EditionOperations.correctIsSubstantivePrimary` and
  `ContentPieceReaderModel.correctIsSubstantivePrimary` both call it; the second writes the row directly today.
- **`applyClassification` leaves the value alone when the mark is set.** Subjects, summary and completeness still update.
- **`GmailInboxIngestor.record` rebuilds the whole row,** so it must carry the mark over. Step 7 covers feeds.
- Corrections made before this can't be told apart from the model's answers, so they aren't recovered.

### 6. Saving a feed changes only what Jon edited

- `FollowingModel.editButtonTapped` keeps the draft it opened with. Saving passes it along, and `StreamOperations.save` writes only
  the fields that differ from it. Validation runs on the draft as now, and turning a feed to Listed still clears Essential.
- The Interest Area is looked up or created only when its name changed.
- `FollowingRequest.Row` and the draft carry `isGrabBag`, which `editButtonTapped` drops today.
- Following a new feed doesn't change.

### 7. Polling an unchanged feed writes nothing to its stories

`FeedIngestor.record` upserts every story's whole row on every poll. Each one queues a change for sync, even with sync off, and adds
to morning prep's writes.

- **A new story is inserted. A known one gets an update of only the feed's own columns that changed:** kind, title, creator,
  publisher, published date, URL and completeness. If none changed, no statement runs. Summary, subjects, the primary-material value
  and its mark, and `createdAt` are never written for a known story.
- **Skip the text write too when the text is the same,** but do it in `record`, not in `NormalizedTextOperations.store`:
  `supplyLibraryTextIfMissing` counts on `store` always writing (`ingestSuppliesMissingBody` guards it).
- **Accepted:** a story carried by two feeds that name different publishers is still rewritten on each poll.

### Tests (Dispatch 2)

- **From the hunt, now passing:** `jonsPrimaryMaterialCorrectionOutlivesTheNextEdition`,
  `savingAnOpenStreamEditorKeepsAnotherDevicesEdit`, `pollingAnUnchangedFeedQueuesNothing`.
- **Correction:** both entry points set the mark; an uncorrected piece still takes the model's answer; an Essential piece corrected
  to primary is still protected after a recompose; the mark survives a feed poll and a Gmail re-read.
- **Editor:** changing one field writes only that one; changing the Interest Area works; a save with no edits writes nothing.
- **Poll:** a changed title updates only the title; a changed body updates the text; a new story is stored as now.

## Not in this effort

- **other-device-undo** contradicts ADR-0002 D9 ("a later un-archive in Gmail does **not** auto-resurface the row on Today"), and its
  policy half depends on which device runs policies. It waits with the sync decisions in [open-questions.md](../../open-questions.md).
- **put-back-during-a-send** is a fix to jon-platform's copy of SQLiteData.
- **The seven Before sync bugs, dismissed-piece-returns, same-feed-twice, two-corrections and two-finds-per-offer** need sync to
  bite, and wait on the same decisions.

**Verification:** per `docs/verification.md`. Name in the PRs as unverified: real iOS suspension during a Gmail request, and
Gmail's `SENT` label on a reply whose answer was lost.

## Device gates (Jon)

- **Dispatch 1.** (risk) iPad, on a day with 10 or more offers: tap Trash all and go to the Home Screen at once. Wait a minute and
  open Cockpit → the offers are gone from Today, and Recent Trash lists every one with Undo. Undo one → it's back in Gmail's Inbox.
- **Dispatch 2.** None. The tests cover it.

## Done when

Each dispatch's PR is green per `docs/verification.md` with its steps and tests in, and closeout runs (ADR-0005 D16).
