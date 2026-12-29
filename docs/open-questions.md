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
- **Four decisions before sync is turned on (2026-12-29 hunt; recommendations added the same day).** The remaining **Before sync**
  bugs in [bugs.md](bugs.md) wait on the first three, because synced tables and IDs are permanent once the schema is in Production
  ([the hunt](reviews/2026-12-29-bug-hunt.md) § What must be fixed before sync is on?). Once Jon answers, the next plan PR records
  them in DECISIONS and briefs those bugs.
  1. **Which device composes?** ADR-0001 D2 names one device, and no code does it. *Recommended:* the iPad composes the tail, polls
     Screened feeds and runs the Trash policies. Another device takes over only when Jon taps a button in its Settings. D2's
     automatic takeover after a threshold would let two devices both believe they're the one. Every device still reads its own Gmail
     (§36), and still polls Listed feeds, because the Feeds tab is built from Artifacts, which don't sync.
  2. **Which ContentPieces sync?** (Decision 2 of the sync rollout above.) *Recommended:* only a piece that's in Later, Library or an
     Edition, or has a Find or a Personal Knowledge teaching. Mail Jon never kept stays off iCloud, and the first upload is far
     smaller than 6,618 pieces. The cost: SQLiteData syncs whole tables, so this needs a second, synced table for shared pieces, as
     Library text already has.
  3. **Which settings sync?** *Recommended:* all four: sender corrections, routing rules, Trash policies and Daily Links. Under
     decision 1 only the composing device acts on a Trash policy. Primary-material corrections sync with their piece
     ([lost-answers-and-edits](efforts/lost-answers-and-edits.md)).
  4. **Does a message that comes back to Gmail's Inbox come back to Today?** (**other-device-undo**; doesn't need sync.) ADR-0002 D9
     says no, so an Archive undone on the iPad stays gone on the iPhone. *Recommended:* yes, unless Jon cleared it in Cockpit.

  The architect settles the rest in the brief: derived IDs for `EditionEntry`, `Stream` and `InterestArea`, and Essential recorded
  on the Edition entry when it's admitted, so no device needs the Artifact to know it.
- **S-c4 — Food-role recipe extraction (on-device).** Next once S-join (Jon's device round trip)
  clears; `docs/milestones/M6-gate5-find-handoff-slice-plan.md`.
- **After M6.** Every M6 ledger item except S-join/S-c4 has merged. The architect's next plan PR
  proposes what follows (`docs/V1-SCOPE-AND-SEQUENCING.md`).
- **M6 deferred ledger (parked 2026-10-30).** Wanted-but-deferred items (promote-into-the-package,
  Find auto-routing, a second receiver, auto-Library, Promotions at scale, S1 follow-ups, iPhone
  composition, …), the measurement-triggered type-call model swap, and the permanent "no" boundaries.
  Read it when planning what follows M6:
  [`milestones/archive/M6-decisions-and-sequencing.md`](milestones/archive/M6-decisions-and-sequencing.md).
