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
  rows are saves for the 6,618 ContentPieces, and all 6,618 still exist. For the rollout plan:
  1. **Start from current state.** Seed by restore into a fresh sync peer (jon-platform `persistence-and-sync.md`
     § Moving a populated library to Production, from Yes Chef's cutover). That discards the queue and pushes the
     library as it stands. Don't drain the 1.12-era queue.
  2. **Which ContentPieces sync.** Decided 2026-12-29: only the ones that matter (DECISIONS §45).
- **The before-sync brief (next plan PR).** Jon answered the three sync decisions on 2026-12-29 (DECISIONS §45), so the open bugs in
  [bugs.md](bugs.md) can be briefed. The architect settles in the brief: derived IDs for `EditionEntry`, `Stream` and `InterestArea`,
  and Essential recorded on the Edition entry when it's admitted, so no device needs the Artifact to know it.
- **Does a message that comes back to Gmail's Inbox come back to Today?** (**other-device-undo**; doesn't need sync.) ADR-0002 D9 says
  no, so an Archive undone on the iPad stays gone on the iPhone. *Recommended:* yes, unless Jon cleared it in Cockpit. Jon decides
  with the before-sync brief.
- **S-c4 — Food-role recipe extraction (on-device).** Next once S-join (Jon's device round trip)
  clears; `docs/milestones/M6-gate5-find-handoff-slice-plan.md`.
- **After M6.** Every M6 ledger item except S-join/S-c4 has merged. The architect's next plan PR
  proposes what follows (`docs/V1-SCOPE-AND-SEQUENCING.md`).
- **M6 deferred ledger (parked 2026-10-30).** Wanted-but-deferred items (promote-into-the-package,
  Find auto-routing, a second receiver, auto-Library, Promotions at scale, S1 follow-ups, iPhone
  composition, …), the measurement-triggered type-call model swap, and the permanent "no" boundaries.
  Read it when planning what follows M6:
  [`milestones/archive/M6-decisions-and-sequencing.md`](milestones/archive/M6-decisions-and-sequencing.md).
