# Effort — iPhone

Status: Ready
Summary: Cockpit installs on the iPhone with the iPad's screens at compact width, so Offer Watch can pair the phone; only what's broken on a phone gets fixed.

Implements: [DECISIONS.md](../../DECISIONS.md) §36. There's no change to the persisted schema, CloudKit, Edition, or
any provider behavior. If the slice seems to need one, stop and raise a `question-for-architect`. Also follow
jon-platform `docs/ios/ui-and-platforms.md` § A screen inside the app shell brings no navigation container of its own.

One slice.

## S-i1 — Universal build

**The change.** In `project.yml`, set the `Cockpit` target's `TARGETED_DEVICE_FAMILY` to `"1,2"`, then run
`xcodegen generate`. Keep the bundle ID, entitlements, background modes, and APNs environments as they are.

**Compact width.** No iPhone design. Read each tab at compact width in code and fix only what breaks:

- **Split views.** `FeedsView`, `ProcessView`, and `ContentPieceListView` each have their own `NavigationSplitView`. On
  iPhone it collapses to one column. Each must open on a column that shows its content (the list, or the queue) with a
  way to the rest. Set `preferredCompactColumn` where the default lands on an empty detail. Don't redesign the tab.
- **Reachability.** Every toolbar action and sheet a tab offers on iPad must still be reachable on iPhone, including
  under More.
- **Size-class branches.** Keep the existing `horizontalSizeClass` branches (Today landing, Today, Offer review). Add one
  only where a fixed iPad dimension breaks a compact layout.
- **Offer Watch tap.** The tap route (`offerWatchRouting`) has to work from a cold launch on iPhone, as it does on iPad.

Put any compact-only selection logic in a model and test it there (`docs/verification.md`). Don't add a view-only state
flag.

**Tests.** Unit tests cover each compact-column choice that lives in a model. The standing verification builds compile
for both families, so no extra destination is needed.

**Done when.** Tests, lint, and the verification builds pass. The PR names these as owed device checks for Jon: install on iPhone;
each tab opens on content; Gmail sign-in; Offer alerts enable shows a token; a paired alert arrives and its tap opens the
message from a cold launch.

## Out of scope

iPhone-specific screens or navigation, hiding tasks on iPhone, a Mac target, widgets, Live Activities, and any change to
iPad layout.
