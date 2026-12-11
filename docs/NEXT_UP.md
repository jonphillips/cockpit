# Next Up — Morning prep stops waiting on the database · Dispatch 1

**Briefs:** docs/efforts/morning-prep-writes.md
**Done when:** per the brief. Mail commits what has landed in one write at a time, with reads still six at a time. Mail stops at 12 of an unattended run's 20 seconds, so Feeds gets a turn. Each run records commits, wait, work, and return time for Mail's and Feeds' writes, and the slowest statements, all shown in Settings. Tests cover all three. Green per `docs/verification.md`. Closeout (ADR-0005 D16) adds the device gate and leaves `NEXT_UP.md` empty.
**Owed:** see [device-passes.md](device-passes.md)
**Notes:** Defect from the iPad's run records, 2026-12-11. All 14 unattended runs since Mail keeps up ran out of time in Mail, and Feeds never started. Writes take 3–20 s on the device and 10 ms on the Mac against the same data. §35 is amended for Mail's 12-second share only. No schema, sync, or sharing change.
