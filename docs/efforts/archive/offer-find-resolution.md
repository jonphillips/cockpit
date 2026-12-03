# Effort — An offer's proposed Find is decided with the offer

Status: Ready
Summary: A pending Find on an offer piece reads as dismissed in Settings › Finds once its offer has left Today, so resolving an offer is one decision, not two. Derived in the list's query: no schema, sync, sharing, or stored-state change.

**Implements:** DECISIONS §30, amendment of 2026-12-03 ("one decision per offer"). Read it first.

**Evidence (Jon, dogfooding, 2026-12-03).** Settings › Finds had filled with "Needs a decision" proposals from
offers Jon had already trashed in offer review. §30 originally left those pending, and with the email gone
nothing ever asked about them again.

## The rule

A Find needs a decision when its `state` is `pending` and **either** its ContentPiece isn't an offer piece,
**or** that offer piece is on Today. A `pending` Find whose offer piece is **not** on Today belongs in the
list's **Dismissed** section.

- **Offer piece:** `OfferPieces.isOffer(role:treatment:)`, the rule the offer door already uses.
- **On Today:** membership in `TodayRequest`'s rows, the same projection `OfferReviewRequest` reads. It already
  handles every route off Today: Cockpit's un-reversed Archive or Trash (disposition log), Clear and external
  departures (`TodayAttention`). Undo reverses the log entry, so the row and its Find come back.

`PendingFind.state` is never written by this rule. Nothing new is stored, and nothing in the synced
`pendingFinds` table changes.

## The work

1. **`PendingFindListRequest`.** Section is derived from `state` plus the rule above, not from `state` alone.
   Offer-ness for pieces that are no longer on Today needs the same inputs `TodayRequest` uses (`CurationRouting`,
   `EmailTreatmentDetails`). Factor what the two share, rather than copying it. `showDismissed` reveals these
   rows with the other dismissed ones.
2. **Row actions follow the section.** A pending Find shown as dismissed gets the actions a `.dismissed` row
   has today (Save, and Send to Yes Chef for a recipe), not Dismiss. `PendingFindListView` reads the section
   (or a derived display state on the row) instead of `row.state == .pending`. Its state label reads
   "Dismissed".
3. **Untouched:** `OfferReviewRequest` (on-Today rows only already), the Reader's Proposed Find card (Save
   still confirms a passed proposal), the `offerWithFind` barrier, Keep/un-keep, and every Find from a
   non-offer piece.

## Tests (`CockpitCore`)

Over `PendingFindListRequest` (and the model, where actions are decided):

- an offer's pending Find is in Needs a decision while the offer is on Today;
- it moves to Dismissed after each route off Today: a Trash log entry, an Archive log entry, a `TodayAttention`
  clear, and `clearDeparted` (an external Gmail departure);
- **Leave** (no log entry) keeps it in Needs a decision;
- **Undo** (log entry stamped `reversedAt`) returns it to Needs a decision;
- a confirmed or referred offer Find stays Saved after its offer is trashed;
- a newsletter's pending Find stays in Needs a decision after its piece leaves Today;
- **Save** on a passed offer proposal moves it to Saved;
- hidden unless `showDismissed`.

**Verification:** per `docs/verification.md`. How the real backlog looks is Jon's gate below.

## Device gate (Jon)

1. **Settings › Finds:** "Needs a decision" no longer lists Finds from offers you've already trashed or
   archived. **Show Dismissed** shows them, and Save on one moves it to Saved.
2. **Offer review:** keep one offer in a batch and **Trash all**. The kept Find is under Saved, and the others
   aren't under Needs a decision. **Undo**, and the unkept ones are back under Needs a decision.
3. Note how many Finds are left under Needs a decision. Those are newsletter and article Finds, the evidence
   for the follow-up question in §30's amendment.

## Done when

The PR is green per `docs/verification.md`, the rule lives in the list's query with the tests above, no Find
state is written by it, and closeout runs (ADR-0005 D16) and adds the gate above to `device-passes.md`.
