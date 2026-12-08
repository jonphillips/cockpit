# Effort — Today's quick look moves on to the next email in its section

Status: Ready
Summary: After an action that takes a mail row out of its section, Today's quick-look sheet stays up and swaps to the row that was below it (else above), closing only when the section is empty; Undo and the series-trash leave rule work inside the sheet. No schema, sync, or sharing change.

Implements: [DECISIONS.md](../../DECISIONS.md) §42, which amends §31. Read both, and ADR-0002 D10 (a declared series
trashes its piece only after a human reader leave). **Sequenced after `opinion-by-newsletter`**: "next" follows the
section's order, and that dispatch makes Today and Process share it. If a change here seems to need anything outside
§42, stop and raise a `question-for-architect`.

## What's there now

- `TodayView` presents `TodayQuickLookSheet` with `.sheet(item: $quickLookRow, onDismiss: quickLookDismissed)`.
  `openQuickLook` looks the row up in `queueModel.rows`. Because the item drives the sheet, changing
  `quickLookRow` to a different row dismisses the sheet and presents it again, which is exactly what §42 rules out.
- `TodayQuickLookSheet`'s `ReaderQueueContext` closures call `model.archive(row)` / `model.trash(row)` and then
  `dismiss()`. The Edition context's `clearSelection` also dismisses. `showsNextCard` is false.
- `quickLookDismissed` runs `queueModel.applySeriesTrashOnQuickLookLeave(id)` for the row that was open, then
  `didChangeQueue()`.
- Process advances with `ReadingQueueSelection.neighbour(of:in:)` (next, else previous) over the whole queue.
  Today's toolbar shows Undo from `queueModel.lastDisposition`.
- Today's sections come from `TodayModel.sections`, after the disposition queue's hidden rows are filtered out.

## Dispatch 1

### 1. The rule, in `CockpitCore`

Add a small, testable type (for example `TodayQuickLookNavigation`) that, given the section's row ids **as Today
showed them before the action** and the current id, returns the next id: the row below it, else the row above it,
else nil. Use `TodayModel.sections` for the role the row was opened from, so the order is Today's, including §40.

After an action completes and the queue has reloaded, the sheet decides:

- the current email is still in its section (read state, text size, a failed action): stay;
- it isn't, and the rule gives an id that is still present: show that row;
- otherwise: close.

Base this on the outcome, so every way an email can leave its section is covered (Archive, Trash, Reply that
archives, Move to Section, Later or Library where they remove it), with no list of buttons.

### 2. The sheet stays up

Give the sheet an identity that doesn't change when its email does. For example, present a quick-look *session*
(its own stable id, the role it was opened from, and the current row) and keep the current row as state inside it.
The `ReaderView` inside switches to the new `contentPieceID`. The web view loads the new HTML through the existing
`TodayOriginalWebViewStore`, scrolled to the top. There's no zoom transition on the swap. The opening zoom from the tapped
row is unchanged.

The archive/trash closures stop calling `dismiss()` and hand back to the session. A failed action leaves the email
where it was and shows the existing error.

### 3. Undo in the sheet

Show the same Undo toolbar item Today shows (`queueModel.lastDisposition`, same label, same disabled rule while
undoing). Factor it out so Today and the sheet share one view. Undo returns the email to Today. The sheet stays on the
email it moved to.

### 4. The leave rule

When the sheet moves away from an email, call `applySeriesTrashOnQuickLookLeave` for that email, as closing does now.
Closing still calls it for the email that was open last. Each email gets one leave, never two.

### 5. Scope

Only mail rows in role sections advance. A row opened from the Tail's sections (it has an `editionEntryID`) keeps
today's behavior: Dismiss closes the sheet. "Process from here" and Done behave as now.

### Tests

- The rule: middle row → next below. Last row → the one above. Only row → nil. Id not found → nil. Using a §40 Opinion
  fixture, "next" follows the newsletter order, not arrival.
- The session's decision after an action, with the model under test (`TodayModel`, `TodayReadingQueueModel` on an
  in-memory database): archive moves to the next row in the section; trashing the last row moves up; archiving the only
  row closes; a failed disposition stays; Mark as Unread stays; Move to Section to another role moves to the next row in
  the *original* section.
- The leave rule: moving from a declared-series email applies series trash once to that email and not to the new one.
  Closing after two moves applies it to the last email only.
- Undo after a move restores the first email to Today's section, and the session's current row is unchanged.
- A Tail row (with `editionEntryID`) closes on Dismiss and never advances.

**Verification:** per `docs/verification.md`. The sheet not dropping and re-presenting is a device check (gate below);
the model tests cover what it shows.

## Device gate (Jon)

From Today, open the first email in a section with four or five rows. Archive it: the sheet stays up and the next
email replaces it, with no down-and-up. Trash that one, then Undo from the sheet's toolbar: the trashed email comes
back on Today, and the sheet stays where it is. Work to the end of the section: the last action closes the sheet on a Today
without that section. Repeat once in Opinion to confirm it follows newsletter order. Open a Tail story and Dismiss it:
the sheet closes as before.

## Done when

The PR is green per `docs/verification.md`, with the five steps and their tests in. Closeout runs (ADR-0005 D16) and
adds the gate above to `device-passes.md`.
