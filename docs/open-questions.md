# Open questions & candidates

The architect's and Jon's scratch pad: ideas, candidates, and pending decisions. **The executor
never reads this file** (jon-platform ADR-0005). Work becomes dispatchable only when a plan PR
moves it into a milestone or effort and sets `docs/NEXT_UP.md`.

## Candidates

- **Pending CloudKit changes pile up while sync is off (found 2026-12-11).** CloudKit sync has never been enabled
  on the iPad (`CockpitCloudKitSyncEnabled` is unset), yet the SyncEngine's triggers queue a pending change for
  every synced-row change, and nothing drains them: 38,391 rows, 22 MB in the metadatabase. On SQLiteData 1.12.0 each
  one also cost its own write transaction, the likely cause of morning prep's slow writes
  (`efforts/morning-prep-writes.md` updates to 1.13.0). The backlog itself still grows. Turning sync on would start
  with a ~38k-change upload. Decide at sync rollout whether to clear it, or to not construct the engine while sync is
  off.
- **S-c4 — Food-role recipe extraction (on-device).** Next once S-join (Jon's device round trip)
  clears; `docs/milestones/M6-gate5-find-handoff-slice-plan.md`.
- **After M6.** Every M6 ledger item except S-join/S-c4 has merged. The architect's next plan PR
  proposes what follows (`docs/V1-SCOPE-AND-SEQUENCING.md`).
- **M6 deferred ledger (parked 2026-10-30).** Wanted-but-deferred items (promote-into-the-package,
  Find auto-routing, a second receiver, auto-Library, Promotions at scale, S1 follow-ups, iPhone
  composition, …), the measurement-triggered type-call model swap, and the permanent "no" boundaries.
  Read it when planning what follows M6:
  [`milestones/archive/M6-decisions-and-sequencing.md`](milestones/archive/M6-decisions-and-sequencing.md).
