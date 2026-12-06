# Effort — Today sections show twenty, then More; Process gets its section pills back

Status: Ready
Summary: Each Today role section shows its first twenty rows and ends with "Show N more", and Process's queue list gets a row of section pills that scroll to each section. View-model state only: no schema, sync, or sharing change.

**Implements:** DECISIONS §37 (the Today and Process bullets), which amends §31's architect resolution that
dropped the rail. Read both.

**Evidence (Jon, 2026-12-06).** A long role section on Today pushes everything below it out of reach. In
Process, Jon misses the section rail that the old reading view had. It was removed in M6 S-v2 (`3f1fc8f`),
and you can see it in `git show 3f1fc8f^:CockpitApp/TodayReadingView.swift` (`sectionRail`). Use it for
reference, not as code to restore: it was a vertical side rail with icons, and this is a horizontal pill row.

## Dispatch 1

### Today: twenty, then More

1. **`TodayModel`.** A named constant `roleSectionRowLimit = 20`, a set of expanded roles (in-memory, not
   persisted), and per section the rows to display: all rows if expanded or at most twenty, otherwise the first
   twenty, plus the hidden count. `expand(_ role:)` adds to the set. Keep this logic in the model, not
   the view.
2. **`TodayRoleSectionView`.** Renders the displayed rows (the For you lead row counts as one of the twenty)
   and, when rows are hidden, ends with a plain **Show N more** button in the section's style, with no
   chevron because it opens no menu. `SectionLabel` keeps the total count.
3. **Column layout.** `TodayLandingView`'s column balancing reads `rowCount`. It must use the displayed count,
   plus one for the More button, so a collapsed long section doesn't reserve the height of all its rows.
4. **Untouched:** offer doors, the Feeds door, the Tail sections, the section index's totals, quick look, row
   dispositions, and the Process queue's contents and order. A row disposed of from a collapsed section lets
   the next hidden row move up into the twenty.

### Process: section pills

5. **`TodayReadingQueueModel`.** Exposes the section of the selected item (`selectedRole`, nil when nothing is
   selected) and, per section, the ID to scroll to (its first row).
6. **`ProcessQueueSidebar`.** Under `ProcessQueueHeader`, a horizontally scrolling row of pills, one per
   `model.sections` entry in order, each `Name count` (count semibold, label regular; jon-platform
   `ui-and-platforms.md` § Selection, menus, labels). The selected item's section shows as selected: accent
   fill at about 20% opacity, accent foreground, semibold. Wrap the `List` in a `ScrollViewReader`. A tap
   scrolls to the section's first row (rows already carry `.id(row.id)`) with `anchor: .top`, and leaves
   `selectedContentPieceID` alone. Each pill's accessibility label is "Newsletters, 12 items".
7. Pills appear only when there are two or more sections. Counts follow dispositions live, and a section that
   empties loses its pill.

## Tests (`CockpitCore`)

- `TodayModel`: a section of 19, 20 and 21 rows displays 19/20/20 with 0/0/1 hidden; `expand` shows all;
  expansion of one role leaves the others collapsed; disposing of a displayed row in a collapsed 21-row
  section displays 20 with 0 hidden; the For you lead counts toward the twenty.
- `TodayReadingQueueModel`: `selectedRole` follows selection across sections and is nil with no selection;
  each section's scroll target is its first row and updates when that row is disposed of.

**Verification:** per `docs/verification.md`. Scrolling and layout are Jon's gate.

## Device gate (Jon)

1. **Today:** a section with more than twenty messages shows twenty and "Show N more". The section count shows
   the total, and tapping it reveals the rest. The columns beside a collapsed section aren't padded with
   empty space.
2. **Process:** the pills show each section with its count. Tapping one scrolls the list to that section
   without changing what's open. The pill for the open item's section is highlighted, and archiving the last
   item of a section removes its pill.

## Done when

The PR is green per `docs/verification.md` with the tests above, and closeout runs (ADR-0005 D16), adding the
gate above to `device-passes.md` and leaving `NEXT_UP.md` empty.
