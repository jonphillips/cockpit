# Open questions & candidates

The architect's and Jon's scratch pad: ideas, candidates, and pending decisions. **The executor
never reads this file** (jon-platform ADR-0005). Work becomes dispatchable only when a plan PR
moves it into a milestone or effort and sets `docs/NEXT_UP.md`.

## Candidates

- **S-c4 — Food-role recipe extraction (on-device).** Next once S-join (Jon's device round trip)
  clears; `docs/milestones/M6-gate5-find-handoff-slice-plan.md`.
- **After M6.** Every M6 ledger item except S-join/S-c4 has merged. The architect's next plan PR
  proposes what follows (`docs/V1-SCOPE-AND-SEQUENCING.md`).
- **M6 deferred ledger (parked 2026-10-30).** Wanted-but-deferred items (promote-into-the-package,
  Find auto-routing, a second receiver, auto-Library, Promotions at scale, S1 follow-ups, iPhone
  composition, …), the measurement-triggered type-call model swap, and the permanent "no" boundaries.
  Read it when planning what follows M6:
  [`milestones/archive/M6-decisions-and-sequencing.md`](milestones/archive/M6-decisions-and-sequencing.md).
- **Expired Gmail history cursor in the inbox path (found 2026-12-09).** `GmailInboxIngestor` doesn't
  catch `GmailInboxHistoryError.expiredCursor`, though Offer Watch does (it resets to a baseline and
  logs the gap). If Cockpit doesn't finish a mail sync for about a week, every later sync fails until
  the cursor is reset. Candidate fix: fall back to a full read and record the gap. Departures during
  the gap can't be known. Named in `efforts/archive/mail-keeps-up.md` § Not in this dispatch.
