# Open questions & candidates

The architect's and Jon's scratch pad: ideas, candidates, and pending decisions. **The executor
never reads this file** (jon-platform ADR-0005). Work becomes dispatchable only when a plan PR
moves it into a milestone or effort and sets `docs/NEXT_UP.md`.

## Candidates

- **Finds from a kept page (2026-12-31).** M7's Keep Page runs no model. Extracting Finds from it on demand would be a new model
  call, so `JUDGMENT-CONTRACT.md` changes. Decide after using the browser.
- **A newsletter's back catalog (2026-12-31).** Waits on whether its author will send their post export. If they do, an import pulls
  out Finds for review and only what Jon picks goes to Library. It never enters Today or Process. Without the files, nothing: no
  scraping.
- **Where product Finds should go (2027-01-01).** Jon wondered about a shopping list in Galavant. Look at what has piled up in Finds around
  2027-02-01, then decide whether any app has earned it.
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
  3. **What [before-sync](efforts/archive/before-sync.md) leaves to the rollout.** Its five dispatches are done.
     - The build that turns sync on must have it on from its first launch. A new install that starts with sync off writes its own feeds
       and stories before it downloads anything.
     - The iPad goes first, and claims composing. The iPhone's Cockpit is deleted and installed fresh, never updated into sync.
     - CloudKit schema for the new tables: `sharedContentPieces`, `composingDevices`, `listedPieceMarks`, `notes` (M7) and the four settings
       (jon-platform `persistence-and-sync.md` § Adding a synced table or column).
     - Check on real devices: a new install waits and then matches the iPad; a sign-out and back in keeps Today; Compose on This iPhone
       moves the job; saving a record iCloud already has answers `serverRecordChanged`, which the hunt assumed and never measured.
- **S-c4 — Food-role recipe extraction (on-device).** Next once S-join (Jon's device round trip)
  clears; `docs/milestones/M6-gate5-find-handoff-slice-plan.md`.
- **After M6.** Every M6 ledger item except S-join/S-c4 has merged. The architect's next plan PR
  proposes what follows (`docs/V1-SCOPE-AND-SEQUENCING.md`).
- **M6 deferred ledger (parked 2026-10-30).** Wanted-but-deferred items (promote-into-the-package,
  Find auto-routing, a second receiver, auto-Library, Promotions at scale, S1 follow-ups, iPhone
  composition, …), the measurement-triggered type-call model swap, and the permanent "no" boundaries.
  Read it when planning what follows M6:
  [`milestones/archive/M6-decisions-and-sequencing.md`](milestones/archive/M6-decisions-and-sequencing.md).
