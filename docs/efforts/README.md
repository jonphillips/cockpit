# Efforts

Briefs for off-arc work: defects, spin-offs, and cross-cutting fixes (jon-platform ADR-0005 D4). Milestone
slices don't get one; `NEXT_UP.md` points straight at the milestone.

**The root holds only live briefs; the location is the status** (ADR-0005 D10). Each opens with `Status:`
(**Designed**, **Ready**, **Dispatched**, **Blocked**) and a one-line `Summary:`. Finished and parked briefs
move to `archive/` with `jon-platform/scripts/archive-brief`. The order of the rows below is the queue
(D12).

## Live

- [row-dates.md](row-dates.md) — **Dispatched** · Today and Process rows show a time today, a weekday for the six days
  before, and a date from seven days on.
- [offer-find-resolution.md](offer-find-resolution.md) — **Ready** · An offer's pending Find reads as dismissed once the
  offer has left Today, so an offer is one decision, not two (DECISIONS §30, amended 2026-12-03).
- [offer-watch.md](offer-watch.md) — **Blocked** (the S-w2 filter trial) · A read-only client on Jon's Mac alerts his iPad and iPhone about
  mail from senders he lists, then adds an on-device filter for other offers and polling of restaurants' own sites,
  each proven silently first.
