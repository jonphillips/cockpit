# Next Up — Mail's writes stop re-running every screen · Dispatch 2

**Briefs:** docs/efforts/morning-prep-observations.md
**Done when:** per the brief. Screen queries (`CurationRouting.snapshot` and the Today, Reading queue, Finds, list, Stream handling, and Recent trash requests) and the Offer summaries stage read a narrow `artifacts` projection with no email body, once per fetch, served by one new local covering index. Every request returns the same value as before. Tests prove the values, that no statement during a commit's return reads `rawSourceText`, the covering query plans, and the migration. Green per `docs/verification.md`. Closeout (ADR-0005 D16) adds the device gate and leaves `NEXT_UP.md` empty.
**Owed:** see [device-passes.md](device-passes.md)
**Notes:** Defect from Dispatch 1's device gate, 2026-12-12. One Mail commit: wait 0.0 s, work 0.9 s, return 18.4 s. SQLiteData's `@Fetch` re-fetches every open screen on the writer before a write returns, and those fetches load every email body. One local index on a table that isn't synced; no column, sync, or sharing change.
