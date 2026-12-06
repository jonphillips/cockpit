# Next Up — Daytime refresh: background refresh every two hours, 7 AM to 10 PM · Dispatch 1

**Slices:** daytime-refresh Dispatch 1
**Briefs:** docs/efforts/daytime-refresh.md
**Done when:** per the brief. `MorningPrepSchedule.nextRefresh` asks for the earlier of the next 5:30 AM and two hours out within 7 AM–10 PM, "already ready" applies only before 7 AM, Today's line and the Settings run labels report daytime runs as updates, tests pin the edges, green per `docs/verification.md`. Closeout (ADR-0005 D16) adds the device gate and leaves `NEXT_UP.md` empty.
**Owed:** see [device-passes.md](device-passes.md)
**Notes:** Jon asked for it, 2026-12-06 (DECISIONS §38, amending §35). No schema, sync, or sharing change.
