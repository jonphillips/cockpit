# Next Up — Mail recovers from an expired history cursor · Dispatch 1

**Slices:** effort `history-cursor-expiry` · Dispatch 1
**Briefs:** docs/efforts/history-cursor-expiry.md
**Done when:** per the brief. An expired history cursor starts a resync from current Inbox membership through the delta's per-message loop: labels only for held mail, the saved Promotions epoch kept, Today's missing mail checked and cleared as departures, and the new cursor saved only after a clean pass. The run's Mail line records the resync. Tests cover each. Green per `docs/verification.md`. Closeout (ADR-0005 D16) leaves `NEXT_UP.md` empty.
**Owed:** see [device-passes.md](device-passes.md)
**Notes:** Defect found 2026-12-09 while reviewing mail-keeps-up: `ingestDelta` doesn't catch `expiredCursor`, so after about a week without a finished sync every mail run fails until Jon signs out. No decision change (ADR-0002 D2, D9 and DECISIONS §27 stand; this PR adds a note to D2). No schema, sync, or sharing change.
