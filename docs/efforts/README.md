# Efforts

Briefs for off-arc work: defects, spin-offs, and cross-cutting fixes (jon-platform ADR-0005 D4). Milestone
slices don't get one; `NEXT_UP.md` points straight at the milestone.

**The root holds only live briefs; the location is the status** (ADR-0005 D10). Each opens with `Status:`
(**Designed**, **Ready**, **Dispatched**, **Blocked**) and a one-line `Summary:`. Finished and parked briefs
move to `archive/` with `jon-platform/scripts/archive-brief`. The order of the rows below is the queue
(D12).

## Live

- [opinion-by-newsletter.md](opinion-by-newsletter.md) — **Dispatched** · Today's and Process's Opinion rows sort
  alphabetically by sender, newest first within a sender; every other role stays newest first (DECISIONS §40).
- [quick-look-advance.md](quick-look-advance.md) — **Ready** · After an action takes a mail row out of its section,
  Today's quick look stays up and shows the next email in that section, with Undo in the sheet (DECISIONS §42).
- [message-info.md](message-info.md) — **Ready** · A read-only reader sheet (⌘I) says which routing input placed a
  message in its section and what the reader blocked, with tracker-domain blocking added (DECISIONS §41, amending §25).
- [offer-watch.md](offer-watch.md) — **Blocked** (the S-w2 filter trial) · A read-only client on Jon's Mac alerts his iPad and iPhone about
  mail from senders he lists, then adds an on-device filter for other offers and polling of restaurants' own sites,
  each proven silently first.
