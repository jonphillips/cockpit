# Bugs

Open bugs, one line each, until a fix or a brief takes them (jon-platform `docs/agent-collaboration.md` § Conventions, "A found bug has one home").

## Open

- **Flaky test:** `GmailSeriesDispositionTests.queueProgress` failed once on CI (main at #213, 2027-01-01; green at #214 and #215). After the archives,
  `doneRoles`, `position.index` and `position.total` were read before the last observation landed. Undo below it already waits for that; the archives don't.

The 13 left from the [2026-12-29 bug hunt](reviews/2026-12-29-bug-hunt.md) were fixed by [before-sync](efforts/archive/before-sync.md).
