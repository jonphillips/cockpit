# Efforts

Briefs for off-arc work: defects, spin-offs, and cross-cutting fixes (jon-platform ADR-0005 D4). Milestone
slices don't get one; `NEXT_UP.md` points straight at the milestone.

**The root holds only live briefs; the location is the status** (ADR-0005 D10). Each opens with `Status:`
(**Designed**, **Ready**, **Dispatched**, **Blocked**) and a one-line `Summary:`. Finished and parked briefs
move to `archive/` with `jon-platform/scripts/archive-brief`. The order of the rows below is the queue
(D12).

## Live

- [offer-watch-record-first.md](offer-watch-record-first.md) — **Ready** · Offer Watch saves each push's record before sending it,
  so a restart can lose at most one alert but never repeat one, and Mac Health can restart it.
- [offer-watch.md](offer-watch.md) — **Blocked** (the S-w2 filter trial) · A read-only client on Jon's Mac alerts his iPad and iPhone about
  mail from senders he lists, then adds an on-device filter for other offers and polling of restaurants' own sites,
  each proven silently first.
