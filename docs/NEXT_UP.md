# Next Up — Morning prep stops waiting on the database · Dispatch 1

**Briefs:** docs/efforts/morning-prep-writes.md
**Done when:** per the brief. SQLiteData is 1.13.0, so with sync off a synced-row change no longer spawns its own write. Mail commits what has landed in one write at a time, with reads still six at a time. Mail stops at 12 of an unattended run's 20 seconds, so Feeds gets a turn. Each run records commits, wait, work, and return time for Mail's and Feeds' writes, and the slowest statements, all shown in Settings. Tests cover all four. Green per `docs/verification.md`. Closeout (ADR-0005 D16) adds the device gate and leaves `NEXT_UP.md` empty.
**Owed:** see [device-passes.md](device-passes.md)
**Notes:** Defect from the iPad's run records, 2026-12-11. All 14 unattended runs since Mail keeps up ran out of time in Mail, and Feeds never started. Writes take 3–20 s on the device. Likely cause: SQLiteData 1.12.0 queues one extra write per synced-row change while sync is off, which 1.13.0 fixes. §35 is amended for Mail's 12-second share only. No schema, sync, or sharing change.
