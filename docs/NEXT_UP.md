# Next Up — Opinion can switch between newsletter order and newest first · Dispatch 1

**Slices:** opinion-order-switch Dispatch 1
**Briefs:** docs/efforts/opinion-order-switch.md
**Done when:** per the brief. A menu on Today's Opinion header switches Opinion between By Newsletter (default) and By Date. Process follows the same per-device choice, held in `@Shared(.appStorage)`. Every other role stays newest first with no control. Tests pin both surfaces to the same order for each choice. Green per `docs/verification.md`. Closeout (ADR-0005 D16) adds the device gate.
**Owed:** see [device-passes.md](device-passes.md)
**Notes:** Jon asked for it, 2026-12-08 (DECISIONS §43, amending §40). No schema, sync, or sharing change.
