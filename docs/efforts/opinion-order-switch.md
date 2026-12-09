# Effort — Opinion can switch between newsletter order and newest first

Status: Dispatched
Summary: A small menu on Today's Opinion section header switches Opinion between By Newsletter (the default, §40's rule) and By Date (newest first). Process follows the same choice. The choice is per device. Opinion only; no schema, sync, or sharing change.

Implements: [DECISIONS.md](../../DECISIONS.md) §43, amending §40. Read both first. §37's twenty-then-More, §42's quick-look
advance, and the Process pills are unchanged. If a change here seems to need any of them to move, stop and raise a
`question-for-architect`.

## What's there now

- `ContentRole.rowOrder` (`ContentRoleDomain.swift`) is fixed: `.opinion` is `byNewsletter`, every other role is
  `newestFirst`. `ContentRoleRowOrdering.precedes(role:…)` reads `role.rowOrder` itself.
- Today: `TodayModel.rows(for:)` (`TodayModel+Sections.swift`) sorts each role with that comparator, and
  `TodayModel.sections` reads `rows(for:)`. `TodayRoleSectionView` (`CockpitApp/TodaySurfaceRows.swift`) draws the
  header with `SectionLabel(title:count:)` (`CockpitApp/Theme/SectionLabel.swift`).
- Process: `TodayReadingQueueRequest.fetch` returns rows already sorted by `ReadingQueueOrdering.ordered`, and
  `TodayReadingQueueModel.rows` only filters them. A fetch request can't see a device preference, so the sort has to
  move into the model for Process to follow a switch made on Today.
- Device-local preferences today use injectable `UserDefaults` stores (`FrontierPreferenceStore`,
  `EmailZoomPreferenceStore`). Those aren't observable, and here two models must react to one value changing, so this
  effort uses Sharing's `@Shared(.appStorage)` instead. `swift-sharing` is already resolved (SQLiteData depends on
  it). Add the `Sharing` product to the `CockpitCore` target in `Package.swift`; the package graph doesn't change.

## Dispatch 1

### 1. The order is a value, and Opinion's comes from the device

- Give `ContentRole.RowOrder` a `String` raw value and `CaseIterable`, with a `displayName`: `newestFirst` is
  "By Date", `byNewsletter` is "By Newsletter".
- Rename `ContentRole.rowOrder` to `defaultRowOrder` (unchanged values) and add `isRowOrderSwitchable: Bool`, true
  for `.opinion` only, as an exhaustive switch.
- Add a `SharedKey` for Opinion's choice: `.appStorage("cockpit.opinionRowOrder")`, default `.byNewsletter`, exposed
  as `SharedReaderKey.opinionRowOrder` (per the `pfw-sharing` skill).
- Add one function that gives a role's effective order from that value:
  `ContentRole.rowOrder(opinionChoice: RowOrder) -> RowOrder` returns the choice when `isRowOrderSwitchable`, else
  `defaultRowOrder`. Both surfaces call it; neither decides on its own.

### 2. The comparator takes the order, not the role

Change `ContentRoleRowOrdering.precedes` to take `order: ContentRole.RowOrder` instead of `role:`. The rules inside are
unchanged: `newestFirst` is `arrivedAt` desc then `id`; `byNewsletter` is the case- and diacritic-insensitive name,
then `arrivedAt` desc, then `id`.

### 3. Today

- `TodayModel` holds `@ObservationIgnored @Shared(.opinionRowOrder) var opinionRowOrder` and passes
  `role.rowOrder(opinionChoice:)` into the comparator in `rows(for:)`.
- Add `TodayModel.setOpinionRowOrder(_:)`, which writes the shared value with `$opinionRowOrder.withLock`. The view
  calls it; it never writes the value itself.
- `TodayRoleSectionView`: when `section.role.isRowOrderSwitchable`, the header shows a compact `Menu` after the title,
  labelled with the current order's `displayName` in the count's style, holding a `Picker` over `RowOrder.allCases`.
  Give `SectionLabel` an optional trailing accessory to hold it; other sections' headers don't change. Keep the
  section's accessibility label readable (the title and count still combine; the menu is its own element).

### 4. Process

- Move the sort out of `TodayReadingQueueRequest.fetch`: it returns rows unsorted.
- `ReadingQueueOrdering.ordered` takes `opinionChoice: ContentRole.RowOrder`. It keeps `role.sortOrder` first, then
  calls the comparator with `role.rowOrder(opinionChoice:)`.
- `TodayReadingQueueModel` holds the same `@Shared(.opinionRowOrder)` and applies `ordered` in `rows`, before the
  hidden-ID filter. Check that everything in the model that reads order (`sections`, `position`, next-after-disposition,
  the initial selection) reads `rows` or `sections`, not `content.rows`. Fix any that don't.
- `selectedContentPieceID` is not touched when the order changes. The selected piece stays selected, and "next" follows
  the new order.

### Tests

- `ContentRole`: only `.opinion` is switchable; `rowOrder(opinionChoice:)` returns the choice for Opinion and
  `newestFirst` for every other role, whichever choice is passed.
- The comparator's existing tests, moved to `order:`, still pass unchanged in substance.
- `TodayModel.sections`: with no stored choice Opinion is grouped by newsletter (the existing §40 tests still pass).
  After `setOpinionRowOrder(.newestFirst)`, Opinion is newest first and Tech's order is unchanged.
- The two surfaces agree in both orders: one fixture, both models sharing one in-memory app storage, assert the same
  Opinion id sequence for each choice. Setting the choice on `TodayModel` re-orders `TodayReadingQueueModel.rows`
  without a reload.
- Process keeps its selection: select an Opinion piece, switch the order, assert `selectedContentPieceID` is unchanged
  and its successor is the new order's next row.
- Isolate app storage per test (Sharing's test default, or `$0.defaultAppStorage` with a unique suite) so tests don't
  leak the choice into each other.

**Verification:** per `docs/verification.md`.

## Device gate (Jon)

Today's Opinion header shows "By Newsletter" and the section reads as it does now. Switch it to By Date: Opinion
re-sorts newest first, Show N more continues in that order, and no other section's header has the control. Open
Process: the Opinion rows follow By Date, and moving to the next piece follows Today's order. Quit and relaunch: the
choice holds. On a second device, Opinion is still By Newsletter.

## Done when

The PR is green per `docs/verification.md`, the four changes and their tests are in, and closeout runs (ADR-0005 D16)
and adds the gate above to `device-passes.md`.
