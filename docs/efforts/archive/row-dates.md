# Effort — Today and Process rows show a date once a message is a week old

Status: Dispatched
Summary: One arrival-label rule for Today's message rows and Process's queue rows: a time today, a weekday for the six days before, a date from seven days on. No schema, sync, or sharing change.

**Evidence (Jon, dogfooding, 2026-12-03).** Today's rows show only a weekday for anything before today,
so "Wed" can mean three weeks ago. Process's sidebar rows show only a time, whatever the day. He wants
one rule for both: the date when a message is more than a week old, the day when it isn't today.

## The rule

Calendar days, in the given calendar, comparing `date` against `now`:

| When | Label | Example (en_US) |
| --- | --- | --- |
| same day as `now` | time | `9:41 AM` |
| 1–6 days before `now` | abbreviated weekday | `Wed` |
| 7 or more days before, same year as `now` | abbreviated month and day | `Nov 12` |
| an earlier year | abbreviated month, day, and year | `Nov 12, 2025` |
| any other case (a future day, from clock skew) | month and day, as above | `Dec 5` |

Seven days back is the cutoff because that's where a weekday first repeats.

## The work

1. **Move the rule into `CockpitCore`.** `TodayArrivalLabel` (now in `CockpitApp/TodaySupportingRows.swift`)
   becomes a public `CockpitCore` type with the same `text(_:now:calendar:)` shape, plus a `locale`
   parameter so tests can pin output. It implements the table above. Its two Today call sites in
   `TodaySurfaceRows.swift` keep working.
2. **Process uses it.** `ProcessQueueSidebar.swift`'s row replaces `.dateTime.hour().minute()` on
   `row.arrivedAt` with the shared label.
3. **Tests** in `CockpitCore` cover each table row and both edges: 6 days back (weekday) and 7 days back
   (date), at a time of day that makes a 24-hour count and a calendar-day count disagree, plus a
   New Year's crossing (Dec 31 → Jan 2 is a weekday, last year's Nov is dated with its year). Fixed `now`,
   `en_US_POSIX`-style locale and a fixed time zone, so the results don't depend on the machine.

Out of scope: Feeds rows (`ListedFeedStoryRow`, grouped under day headers already), the Reader masthead,
offer review cards, and Recent Trash, which already show a date.

**Verification:** per `docs/verification.md`. Seeing the rows on device is Jon's gate below.

## Device gate (Jon)

1. **Today:** a message row from more than a week ago shows its date (`Nov 12`), one from earlier this week
   its weekday, one from today its time.
2. **Process:** the sidebar rows follow the same rule.

## Done when

The PR is green per `docs/verification.md`, both surfaces call the one `CockpitCore` rule, and closeout runs
(ADR-0005 D16) and adds the gate above to `device-passes.md`.
