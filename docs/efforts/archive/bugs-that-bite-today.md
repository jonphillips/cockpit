# Effort — Bugs that bite today

Status: Dispatched
Summary: Fixes the hunt's bugs that can happen now and need no decision. Recompose Tail keeps today's Edition until the new one is ready, one message Gmail can't trash no longer stops the Trash policy, and mail that left Gmail always leaves Today while old mail that didn't stays (Dispatch 1). An email that keeps crashing its page stops reloading, a quick text-size change can't leave a page half loaded, and the reader swap gets tests (Dispatch 2). No schema, sync, or sharing change.

Defects, not decision changes. Takes **recompose-offline**, **edition-delete-reinsert**, **policy-stops-at-first-failure**,
**departure-lost** and **old-mail-counted-as-gone** from [bugs.md](../../bugs.md), and two bugs and a test gap from the
architect's post-merge review of #187. This plan PR amends ADR-0002 D9 and the contract's §3 to match. If a fix seems to need
a schema change or a new decision, stop and raise a `question-for-architect`.

**The failing tests are written.** They're in [the hunt](../../reviews/2026-12-29-bug-hunt.md) § The failing tests. Copy the ones
named below, and put `HuntDevice` and the helpers they need in their own support file so later briefs can use it. Don't
copy the other tests: they fail until their own bugs are fixed.

## Dispatch 1 — Mail and the Edition stop losing things

### 1. Recompose keeps today's Edition until the new one is ready

`EditionComposer.recompose` deletes today's Edition, then asks the model. Offline, or after a timeout, the tail is gone and
the error says "Nothing was saved".

- **Plan without deleting.** Build the plan as if today hadn't composed. `EditionPlanner.newPieceIDs` skips any piece that has
  an entry, so for a recompose it must not count today's entries.
- **Judge, then replace in one write.** Delete today's entries, insert the new ones, and **update the Edition row in place**:
  cost, prompt version, model, target size, `composedAt`, state. Any failure, timeout or cancellation before that write leaves
  the Edition, its entries and its `open` state untouched.
- **The tail stays usable meanwhile.** A piece Jon dismisses or saves for Later while the model is judging keeps that entry and
  doesn't get a new one. Pieces he resolved before tapping Recompose are judged again, as now.
- **Nothing left to compose** removes today's Edition and returns `nothingToCompose`, as now.
- **A crashed `composing` row** is also re-driven in place by `composeIfNeeded`, never deleted and re-inserted. A first compose
  that fails still removes its empty row, as now.

### 2. One bad message doesn't stop the Trash policy

`GmailDispositionPolicyService.applyEnabledPolicies(in:)` throws out of its loop at the first failure, on every run, and
`MorningPrepWiring` hides it with `try?`.

- **Carry on past a message's own failure.** Stop only for cancellation, `notConfigured`, or a rejected authorization (401).
- **Sort what happened:** trashed; already gone (404: nothing to trash, not a failure); skipped because this device can't verify
  it (no Artifact); failed. The barrier doesn't change, and nothing is logged as trashed unless Gmail did it.
- **Say so.** The run record gains an optional policy result. Settings' Morning prep detail adds "Couldn't trash N" when N isn't
  zero. Records from earlier builds still decode, and the record holds no mail content (§35).

### 3. A departure that couldn't be saved or checked is retried

- `reconcileDepartures` hides a failed write with `try?`, and the history cursor then moves past it. Gmail doesn't repeat it.
- `reconcileResyncDepartures` does the same with its target read, its write, and any label check that gets no answer.

Each of these becomes a `GmailInboxMessageFailure` on the run, so `advanceCursorIfClean` keeps the old cursor and the next run
tries again. Messages already committed stay, and departures that did answer are still cleared. `resyncDepartureChecks`
expects the opposite for its `error` message: change it to expect `cursor-old`, with the other rows cleared as they are now.

### 4. Old mail isn't counted as gone

`primaryInboxMessageIDs` and `promotionsInboxMessageIDs` read one page of 500, and `departedChangedIDs` treats any changed message
that isn't there as departed. Reading an older promotion clears it from Today.

- **A complete listing is proof; a cut-off one isn't.** When neither listing has a `nextPageToken`, nothing changes. When either
  does, the change set returns the changed IDs it didn't find as *unlisted*, not as departed.
- **Check the unlisted ones that are on Today** with a labels-only read, through the same code the resync uses: departed on a 404
  or when `INBOX` is gone, kept otherwise, and a failure under step 3 when there's no answer. A kept message's read state is
  updated from the labels just read. Unlisted messages that aren't on Today cost no read.
- A message moved to another Gmail tab while a listing is cut off stays on Today. Accept it: it's still in the Inbox.
- Offer Watch's use of `inboxChanges` doesn't change.

### Tests (Dispatch 1)

- **From the hunt, now passing:** `recomposingOfflineKeepsTodaysEdition`, `redrivingACrashedCompositionKeepsTheEditionRow`,
  `recomposeSurvivesASendThatStartsBetweenItsWrites`, `theRebuiltEditionReachesTheOtherDevice`,
  `oneMessageGmailNoLongerHasDoesNotStopTheTrashPolicy`, `aSyncedLoginCodeDoesNotStopThisDevicesTrashPolicy`,
  `aDepartureThatCannotBeSavedIsTriedAgain`, `anUnansweredDepartureCheckIsTriedAgain`.
- **Recompose:** a successful one replaces the entries and keeps the Edition's row; a cancelled one changes nothing; a piece
  dismissed while the model is judging stays dismissed and appears once.
- **Policy:** the four outcomes are counted correctly; a 401 stops the run; an old run record decodes.
- **Unlisted mail:** complete listings give the same departures as today. With a cut-off listing, a Today message still in the
  Inbox stays and its read state updates, one without `INBOX` is cleared, one that gets no answer stays and holds the cursor, and
  one not on Today isn't read.

## Dispatch 2 — The reader recovers cleanly

### 5. An email that keeps crashing its page stops reloading

`TodayOriginalWebViewStore`'s `didTerminate` reloads the page on screen every time its web process ends. An email that runs out
of memory each time would reload until Jon closes it.

- Reload once. If the same email's page ends again while the app is active, stop, and show "This email is too large to show
  here." where the page was. The toolbar's Mail action still works. Opening the email again starts fresh.
- iOS ends web processes while the app is in the background. Those still reload and don't count.
- An email that has stopped counts as finished, so the next one can load ahead.
- The rule is a small value in `CockpitCore`, like `EmailPageLoadAllowance`, with its own test.

### 6. A quick text-size change can't leave a page half loaded

`load` stops the page and clears `finishedPageID` before preparing. If the size goes up and straight back, the prepared HTML equals
what's already showing, and `load` returns early: images that were still loading never arrive, and the next email isn't loaded
ahead. Delete that early return so the page loads. The `requested != request` guard already stops true repeats.

### 7. The swap's rules get tests

`TodayQuickLookWebViews` decides when to trade, what's on screen, and whether leaving an email counts (`takeLeave`, which gates the
automatic series Trash). It's in the app target, where nothing tests it. Move those decisions into `CockpitCore`, beside
`TodayQuickLookPreloadLifecycle`, and leave the class to act on the web views. Behavior doesn't change.

### Tests (Dispatch 2)

- **Reloads:** the first end reloads; a second while active stops; ends in the background don't count; another email, or opening
  the same one again, starts fresh.
- **Leaving:** an email counts once, only after its reader appeared, and never when it was only loaded ahead or closed while
  still opening.
- **Opening:** a finished match trades; a different text size or an unfinished page doesn't; a second open during the first wins;
  closing mid-open empties the spare; nothing loads ahead while an email is opening.
- Step 6 needs a live web view, so name it in the PR as checked by reading.

## Not in this effort

These stay in [bugs.md](../../bugs.md):

- **primary-correction-lost** needs a saved mark that Jon made the correction, and whether corrections sync is a pending decision.
- **lost-gmail-answer** needs a record written before the request goes out, so it gets its own design.
- **Everything that needs sync or a second device** waits on the decisions in [open-questions.md](../../open-questions.md).

**Verification:** per `docs/verification.md`. Live Gmail behavior past 500 messages, and a real web-process crash, are unverified
risks to name in the PRs.

## Device gates (Jon)

- **Dispatch 1.** (risk) On the iPad with a tail showing, turn on Airplane Mode and tap Recompose Tail: an error appears and the
  tail is still there.
- **Dispatch 2.** None. A crash can't be forced on the device, and the tests cover the rules.

## Done when

Each dispatch's PR is green per `docs/verification.md` with its steps and tests in, and closeout runs (ADR-0005 D16).
