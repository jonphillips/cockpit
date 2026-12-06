# Next Up — Offer Watch records each push before sending it · Dispatch 1

**Slices:** offer-watch-record-first Dispatch 1
**Briefs:** docs/efforts/offer-watch-record-first.md
**Done when:** per the brief. Every mail alert, heartbeat and status report is saved to `state.json` before it's sent, a `sending` entry left by a run that died loads as `interrupted` and is never sent again, retryable failures still retry, tests pin the order, green per `docs/verification.md`. Closeout (ADR-0005 D16) adds the device gate and leaves `NEXT_UP.md` empty.
**Owed:** see [device-passes.md](device-passes.md)
**Notes:** Jon asked for it, 2026-12-06 (DECISIONS §39). It unblocks jon-platform's `offer-watch-restart`. No schema, sync, or sharing change.
