# Open questions & candidates

The architect's and Jon's scratch pad: ideas, candidates, and pending decisions. **The executor
never reads this file** (jon-platform ADR-0005). Work becomes dispatchable only when a plan PR
moves it into a milestone or effort and sets `docs/NEXT_UP.md`.

## Candidates

- **Sync rollout: what's current, and how much of it (found 2026-12-11).** CloudKit sync has never been enabled on
  the iPad (`CockpitCloudKitSyncEnabled` is unset). The stopped SyncEngine still queues a pending change for every
  synced-row change, and nothing drains them. On 2026-12-11 that was 38,391 rows (22 MB). On SQLiteData 1.12.0 each one
  also cost its own write, the likely cause of morning prep's slow writes (`efforts/archive/morning-prep-writes.md` updates to
  1.13.0). The queue isn't ghosts. It collapses to 8,478 distinct records, 99.9% saves and 39 deletes. 36,144 of the
  rows are saves for the 6,618 ContentPieces, and all 6,618 still exist. Two decisions for the rollout plan:
  1. **Start from current state.** Seed by restore into a fresh sync peer (jon-platform `persistence-and-sync.md`
     § Moving a populated library to Production, from Yes Chef's cutover). That discards the queue and pushes the
     library as it stands. Don't drain the 1.12-era queue.
  2. **Which ContentPieces sync.** Most of the 6,618 are emails Jon cleared from Today long ago. ADR-0001 syncs every
     ContentPiece. Decide whether a piece syncs only once it means something across devices (Later, Library, a Find,
     an Edition entry, Personal Knowledge provenance), before the schema goes to Production, since that's permanent.
- **Three decisions before sync is turned on (2026-12-29 hunt).** The remaining **Before sync** bugs in [bugs.md](bugs.md) wait on
  them, because synced tables and IDs are permanent once the schema is in Production
  ([the hunt](reviews/2026-12-29-bug-hunt.md) § What must be fixed before sync is on?):
  1. **One device reads and composes,** as ADR-0001 D2 says and no code does. How does another device take over?
  2. **Which ContentPieces sync:** decision 2 of the sync rollout above.
  3. **IDs and tables.** Derive the IDs of `EditionEntry`, `Stream` and `InterestArea`, and choose whether sender corrections,
     primary-material corrections, routing rules, Trash policies and Daily Links sync.
- **S-c4 — Food-role recipe extraction (on-device).** Next once S-join (Jon's device round trip)
  clears; `docs/milestones/M6-gate5-find-handoff-slice-plan.md`.
- **After M6.** Every M6 ledger item except S-join/S-c4 has merged. The architect's next plan PR
  proposes what follows (`docs/V1-SCOPE-AND-SEQUENCING.md`).
- **M6 deferred ledger (parked 2026-10-30).** Wanted-but-deferred items (promote-into-the-package,
  Find auto-routing, a second receiver, auto-Library, Promotions at scale, S1 follow-ups, iPhone
  composition, …), the measurement-triggered type-call model swap, and the permanent "no" boundaries.
  Read it when planning what follows M6:
  [`milestones/archive/M6-decisions-and-sequencing.md`](milestones/archive/M6-decisions-and-sequencing.md).
