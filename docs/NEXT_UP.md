# Next Up — Mail keeps up · Dispatch 1

**Briefs:** docs/efforts/mail-keeps-up.md
**Done when:** per the brief. Changed messages Cockpit already holds get a labels-only read. The delta path writes each message as its read lands, newest first, so a cancelled run keeps its progress. A 404 is a departure, not a cursor-holding failure. Each run records a Mail breakdown that Settings shows. Tests cover all four. Green per `docs/verification.md`. Closeout (ADR-0005 D16) adds the device gate and leaves `NEXT_UP.md` empty.
**Owed:** see [device-passes.md](device-passes.md)
**Notes:** Defect from Jon's Settings › Morning prep screenshot, 2026-12-09: three unattended runs each spent 22–24 s in Mail and ran out of time before Feeds. No decision change (§35, §38 stand). No schema, sync, or sharing change.
