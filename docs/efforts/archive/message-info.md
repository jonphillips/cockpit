# Effort — Message Info: why a message is in its section, and what the reader blocked

Status: Ready
Summary: A read-only Message Info sheet in the reader (⌘I) says which routing input placed a Gmail message in its section, shows the headers that routing reads, and reports what the pre-load HTML pass removed, including a new tracker-domain block. Deterministic, nothing stored, no schema, sync, or sharing change.

Implements: [DECISIONS.md](../../DECISIONS.md) §41, which amends §25's mechanism for tracker-domain blocking. Read both.
Everything else in §25 holds: original HTML rendered in a non-persistent, JavaScript-off web view that never
navigates, and user-tapped links open outside. If a change here seems to need any of that to move, stop and raise a
`question-for-architect`.

## What's there now

- **Routing.** `routeDecision(for:candidates:rules:)` (`CurationRoutingDiscovery.swift`) returns `RouteDecision`
  (`.role`, `.muted`, `.unconfigured`). Its inputs, in order: transactional treatment wins; then the first candidate,
  in `routeCandidatePrecedes` order, whose locator matches a rule (`routeCandidates`: followed-Stream locator, then
  List-ID, then sender address, then canonical URL); then the Promotions default to Offers; else unconfigured, which
  `CurationRouting.snapshot` maps to For you. `effectiveRules` overlays Jon's edits on `seededRules`. Sender
  corrections to Transactional live in `EmailSenderTreatmentOverride`.
- **Headers.** `GmailArtifactProvenance` already holds `listID`, `listUnsubscribe`, `senderAddress`,
  `inboxCategory`, `precedence`, and recipient counts.
- **Reader HTML pass.** `TodayOriginalHTML.sanitizedForWebView` lives in the **app target**
  (`CockpitApp/TodayOriginalReaderWebView.swift`), so it's untested. It removes `<script>`, removes images matching
  `EmailImageSignals.isTrackingPixel`, and fits the design width. `removeRemoteContent` (off while
  `loadRemoteContent` is true) already finds remote URLs in `img`, `link[href]`, and `<style>` `url()`.
- **Reader menu.** `ReaderDispositionToolbar` has a "More" `Menu` (Open in Mail, Mark as Unread, Move to Section…).
  Nothing in the app binds ⌘I.

## Dispatch 1 — Why it's here, and the message

### 1. Routing says why

Add a reason to the decision without a second implementation. `routeDecision` returns the deciding input alongside
the result, as an enum along these lines:

- `transactional(bySenderCorrection: Bool)`
- `rule(locator: String, source: Source, isJonsEdit: Bool)`, where `Source` is `followedStream`, `listID`, `sender`,
  or `url`, taken from the matching candidate's priority
- `promotionsDefault`
- `noRule`
- `muted(locator:)` (kept for completeness, since muted pieces don't reach the reader from Today)

`snapshot` keeps building `roleByContentPieceID` from it exactly as now. Add a public
`CurationRouting.explanation(for: ContentPiece.ID, in: Database)` that gathers that one piece's candidates and
calls the same `routeDecision`. `isJonsEdit` is true when the matched locator has a row in the rules table (whether
or not a seed exists for it). `bySenderCorrection` is true when the piece's sender key has a transactional
`EmailSenderTreatmentOverride`.

### 2. The sheet

The reader model in `CockpitCore` (`ContentPieceReaderModel`, or a small model it owns) loads a `MessageInfo` value
for a Gmail-backed piece: the explanation, the resolved section, and from the newest Gmail artifact's provenance the
sender name and address, List-ID, Gmail category, whether `List-Unsubscribe` is present, and the arrival time
(`ReceivedDate.resolve`, as the rows use). It loads when the sheet opens, not with every reader load.

The view adds "Message Info" (`info.circle`, ⌘I) to the More menu, shown only for Gmail-backed pieces, and presents
a sheet with two sections. "Why it's here" has one plain sentence per case, for example "Opinion, because its
List-ID `list.washingtonpost.com/opinions` has a rule you set." or "For you: no rule matches this sender or list."
"The message" is a list of label/value rows. A value that's absent reads "None". Nothing in the sheet edits anything.
Put the sentences in a `CockpitCore` function over the explanation so they can be tested.

### Tests (Dispatch 1)

- `routeDecision` reasons, one per case: transactional by detector vs. by sender correction; a followed-Stream
  locator beating a List-ID rule; a List-ID rule beating a sender rule; a sender rule when List-ID is absent; a URL
  rule; Jon's edit over a seed (`isJonsEdit` true) and a seed alone (false); the Promotions default; no rule.
- A `snapshot` fixture whose roles are unchanged from before the refactor (the existing routing tests pass as is).
- `explanation(for:in:)` agrees with `snapshot.role(for:)` for every piece in a mixed fixture.
- `MessageInfo` loading from provenance, including legacy provenance with no `inboxCategory` (reads Primary) and a
  message with no List-ID.
- The sentence for each case.

## Dispatch 2 — Tracker-domain blocking, and what the reader blocked

### 3. Move the HTML pass into `CockpitCore`

Move `sanitizedForWebView` and its helpers into `CockpitCore` (SwiftSoup is already a dependency there), unchanged
in behavior. The web view calls it from there. Existing behavior gets tests at the same time: scripts removed,
pixels removed, fit-zoom style appended.

### 4. The tracker list

Add a script (under `scripts/`) that downloads EasyPrivacy, keeps only plain domain rules (`||domain^` with no path,
no options other than `$third-party` or `$image`, no exceptions), and writes a sorted, de-duplicated domain list as a
resource in `CockpitCore`, with the source URL and date in a header comment. Commit the list it produces. It is
refreshed by hand by running the script again. Nothing downloads at build or run time.

A URL is a tracker URL when its host equals a listed domain or is a subdomain of one.

### 5. Block and count

In the HTML pass, after the existing removals:

- an `img` whose `src` is a tracker URL is removed, and `srcset` candidates that are tracker URLs are dropped (the
  image is removed if none remain);
- a `link[href]` stylesheet at a tracker URL is removed;
- a `url()` in a `<style>` block or a `style` attribute that points at a tracker URL becomes `none`;
- `background` attributes pointing at a tracker URL are removed.

The pass returns a report alongside the HTML: counts of scripts removed, tracking pixels removed (by the existing
predicate), and tracker-domain loads removed, plus the sorted distinct tracker domains. A tracking pixel that's also
on a tracker domain counts once, as a pixel.

### 6. The sheet's third section

"What the reader blocked" shows the counts, the domains, and one line saying blocking happens before display and is
only as complete as the list. With nothing removed it reads "Nothing blocked in this message." The sheet takes the
report from the reader's current render, so there's no second parse.

### Tests (Dispatch 2)

- The list parser: domain rules kept, path rules, exception rules, and option-bearing rules dropped; output sorted
  and de-duplicated.
- Host matching: exact domain, subdomain, a lookalike (`notlist-manage.com` vs. `list-manage.com`) not matched, an
  IP or missing host not matched.
- Each removal site in step 5, with a fixture email that mixes tracker and design images. The design images survive
  byte for byte, and the report's counts and domains are exact.
- The counting rule for a pixel on a tracker domain.
- A plain letter with no remote content reports nothing removed.

**Verification:** per `docs/verification.md`, for each dispatch.

## Device gates (Jon)

- **Dispatch 1.** Open a message from each of For you, Opinion, Offers, and Transactional and press ⌘I (or use the More
  menu). Each sheet names the input you'd expect, and one you moved with Move to Section says it's your rule.
- **Dispatch 2.** Open three or four designed newsletters you know (a Substack, a Mailchimp sender, a retailer). Each
  looks as before, with no missing design images, and the sheet lists plausible tracker domains. Note any image that went
  missing.

## Done when

Each dispatch's PR is green per `docs/verification.md`, with its steps and tests in. Closeout runs (ADR-0005 D16) and
adds that dispatch's gate to `device-passes.md`. After Dispatch 2, this brief moves to `archive/`.
