# Bugs

Open bugs, one line each, until a fix or a brief takes them (jon-platform `docs/agent-collaboration.md` § Conventions, "A found bug has one home").

## Open

- **Flaky test:** `GmailSeriesDispositionTests.queueProgress` failed once on CI (main at #213, 2027-01-01; green at #214 and #215). After the archives,
  `doneRoles`, `position.index` and `position.total` were read before the last observation landed. Undo below it already waits for that; the archives don't.

- **Flaky test:** the `CockpitMCP` test process exited partway once (the architect's verify of #218, 2027-01-01), with four tests unfinished, none named as failing and no crash
  report. It then passed 27 runs in a row, and 25 on main. If it happens again, keep the log.

- **Flaky test:** `GmailIngestionTests.readStateServiceMutatesMirrorQuietly` failed once on CI (main at #218, 2027-01-01; green on rerun). No unread call
  was recorded after `markUnread()`, likely because the model's row still read unread; not confirmed.

- **hand-off-cancel:** Hand Off records the handoff when the preview opens, so a cancelled preview still lets stage_find_results accept that reference (CockpitCore FindChat.swift handOff). (found in #221, 2027-01-02)
- **helper-newest-export:** stage_find_results checks references against the newest export only, so after another device exports, a reference handed off elsewhere is rejected though Paste accepts it (CockpitMCP WriteTools.swift). (found in #221, 2027-01-02)
- **hand-off-subset:** Finds has single selection, so Hand Off sends one Find or all saved Finds, never a chosen subset (PendingFindListView.swift). (found in #221, 2027-01-02)

The 13 left from the [2026-12-29 bug hunt](reviews/2026-12-29-bug-hunt.md) were fixed by [before-sync](efforts/archive/before-sync.md).
