# Effort — Finds is a tab, scanned and cleared fast

Status: Dispatched
Summary: Finds moves out of Settings into its own tab (a list ∥ Reader split view, badged with the Finds that need a decision), each row names its source piece, and Needs a decision gets Dismiss All with Undo. No schema, sync, or sharing change: one new guarded `dismissed → pending` transition on the existing `state` column.

**Implements:** DECISIONS §37 (the Finds bullets). Read it first, and §30's 2026-12-03 amendment, which this
builds on.

**Evidence (Jon, dogfooding after #151, 2026-12-06).** With offer Finds decided with their offer, the list
is newsletter and article Finds. Jon forgets it under Settings, can't see where a Find came from while
scanning, and can only clear proposals one at a time.

## The work

1. **Shell.** `ShellModel.Destination` gains `finds`, between `feeds` and `later`. The tab is "Finds" with
   `sparkle.magnifyingglass` (the empty state's symbol). `SettingsRoute.pendingFinds`, the Settings row, and
   its `navigationDestination` case go away. Update `ShellModelTests` to match. The app-level
   `PendingFindListModel` stays where it is in `CockpitApp` and moves to the new tab. `refreshHandoffState()`
   still runs when the Finds screen appears.
2. **List ∥ Reader.** The tab is a system `NavigationSplitView` like `ContentPieceListView`: the Finds list in
   the sidebar, and the Reader for the selected Find's `contentPieceID` in the detail. It uses the same
   compact-column handling as Later and Library, so a tab never lands on an empty column at compact width (§36).
   Selection is by Find ID, because one piece can have several Finds. It lives in `PendingFindListModel`, and
   it clears when the selected Find leaves the displayed rows. Row actions, swipe, and context menu are
   unchanged.
3. **Badge.** The tab's `.badge` is the Needs a decision count, read from the model (for example
   `needsDecisionCount`, the count of `needsDecisionRows`), with no badge at zero. The model is app-level
   and its `@Fetch` is observed, so the count stays current while another tab is showing. Check that it
   updates when an offer leaves Today (the §30 derived rule), not only when a Find's `state` changes.
4. **Source line.** `PendingFindListRequest.Row` gains the piece's `sourceLabel` and `title`. The source
   label is the rule `TodayReadingQueueRequest.Row.sourceLabel` uses: the Stream's name, else
   `SenderDisplayName.make(from: publisher)`. Factor the rule, and the Stream lookup behind it, so both requests
   read one function rather than a copy. The row shows `source · title` (middle dot, one line, truncated) under
   the Find's name. The trailing edge carries the piece's date by `TodayArrivalLabel` (the row-dates rule) over
   the row's `sortDate`. The kind and state labels stay.
5. **Dismiss All.** The Needs a decision section header carries a **Dismiss All** button (`.textCase(nil)`,
   destructive role) when the section has two or more rows. `PendingFindListModel.dismissAll(_ ids:)` takes
   the IDs of the rows displayed in that section (jon-platform `ui-and-platforms.md`, "Deletes/reorders
   resolve IDs from the *displayed* collection"). It dismisses them in one write transaction and remembers
   the batch.
6. **Undo.** `PendingFindOperations.undismiss(_:in:)` sets `dismissed → pending` and throws (a new `Failure`
   case) from any other state, like `unconfirm`. While a batch is remembered, the Finds toolbar shows
   **Undo** (`arrow.uturn.backward`, with an accessibility label naming the count). It undismisses the
   batch's Finds that are still `dismissed` and skips any Jon has since saved. The batch is forgotten
   after Undo, after any other decision in the list, or when the app relaunches. Undo restores pending
   state, so an offer Find whose offer has left Today goes back to reading as dismissed (§30), and that's
   correct.

**Untouched:** the §30 derived rule, Save/Dismiss/Send to Yes Chef per row, referral strands, the Reader's
Proposed Find card, `OfferReviewRequest`, Find extraction, and the `pendingFinds` schema.

## Tests (`CockpitCore`)

- `ShellModel`: `finds` sits between `feeds` and `later`, and selecting it works. Nothing still routes to
  `SettingsRoute.pendingFinds`.
- `PendingFindOperations.undismiss`: `dismissed → pending`, and it throws from `pending`, `confirmed`,
  `referred`, `handedOff`, `declined`.
- `PendingFindListRequest` source fields: a piece from a Stream carries the Stream's name; a Gmail piece with
  no Stream name carries the sender display name; the title is the piece's. The shared rule gives Process's
  queue row the same label it does today (Process's existing tests stay green).
- `PendingFindListModel`:
  - `needsDecisionCount` counts only Needs a decision rows, and drops when an offer with a pending Find leaves
    Today;
  - `dismissAll` dismisses exactly the IDs passed. A pending Find not in the list it was given, and Saved Finds,
    are untouched;
  - Undo restores the batch to Needs a decision, skips a batch member saved in between, and then clears the
    batch. Another decision clears the batch without restoring anything;
  - selection clears when the selected Find is dismissed or saved out of the displayed rows.

**Verification:** per `docs/verification.md`. Layout, the badge on device, and iPhone overflow are Jon's gate.

## Device gate (Jon)

1. **Tab:** Finds sits between Feeds and Later with a badge equal to the Needs a decision count. Settings has
   no Finds row. On iPhone, Finds is reachable (under More if it overflows).
2. **Scan:** each row shows `source · title` and a date, and selecting a row opens that newsletter in the
   Reader beside the list on iPad, and pushes it on iPhone.
3. **Dismiss All:** the list empties, the badge clears, and Undo brings every Find back. Dismiss All again,
   then Save one Find from Show Dismissed, then confirm Undo is gone (the batch was forgotten).
4. **Badge stays live:** with Finds not showing, trash an offer that has a pending Find in offer review. The
   badge drops by one.

## Done when

The PR is green per `docs/verification.md` with the tests above, no schema or sync change, and closeout runs
(ADR-0005 D16), adding the gate above to `device-passes.md` and advancing `NEXT_UP.md` to
`today-process-navigation.md` Dispatch 1.
