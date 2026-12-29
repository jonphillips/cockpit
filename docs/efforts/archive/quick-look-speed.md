# Effort — Emails open at once from Today

Status: Dispatched
Summary: Tapping an email in Today opens it with no animation, its HTML is cleaned up off the main thread and starts loading on the tap, and an optimized "Cockpit Daily" scheme becomes the build Jon runs (Dispatch 1). The next email, images included, is then loaded ahead in a hidden web view (Dispatch 2). No schema, sync, or sharing change.

Implements: [DECISIONS.md](../../DECISIONS.md) §44, which amends §25 and §42. Read all three. The rest of §25 holds: held HTML,
JavaScript off, no navigation, a non-persistent data store, trackers stripped before load. If a change here seems to
need any of that to move, stop and raise a `question-for-architect`.

## What's there now (architect, 2026-12-29, at db148f9)

- **The opening.** `TodayView` presents `TodayQuickLookSheet` with `.navigationTransition(.zoom(…))`. The rows carry
  `.matchedTransitionSource` (`TodaySurfaceRows` twice, `TodaySupportingRows` once), fed by `readerNamespace`.
- **The load starts late.** §25 calls for loading on tap. `openQuickLook` only makes the session. `ReaderBodyView`
  loads after it appears *and* `readerAppeared` has awaited `loadEmailZoomPreference()`.
- **Cleanup is on the main actor.** `TodayOriginalWebViewStore.load` calls `sanitizedForWebView` (a SwiftSoup parse and
  several passes) synchronously. Measured on an M6 Mac with synthetic newsletters of 31, 73, and 143 KB: 13, 34, and
  65 ms in Debug; 6, 11, and 19 ms in Release. The first call in a process also reads `TrackerDomainList.domains`
  (74 ms Debug, 49 ms Release). The iPad hasn't been measured.
- **The queue is re-sorted on every read.** `TodayReadingQueueModel.rows` is a computed property that orders, then
  filters. `TodayView`'s body, `TodayLandingView`, and the sheet each read it, some more than once. One read of 150 rows
  takes 5 ms in Debug, and 400 rows takes 20 ms. The comparator recomputes `newsletterName` per comparison.
- **The scheme runs Debug.** `Release` can't simply replace it: it sets `OFFER_WATCH_APNS_ENVIRONMENT: production`, while
  an Xcode install gets sandbox tokens, so Offer Watch would pair against the wrong service.

## Dispatch 1 — Open at once

### 1. An optimized scheme for daily use

In `project.yml`, declare the configs `Debug: debug`, `Daily: release`, `Release: release`. Give the Cockpit target's
`Daily` config `OFFER_WATCH_APNS_ENVIRONMENT: sandbox`. Add a scheme `Cockpit Daily` that builds Cockpit and runs `Daily`.
The bundle identifier is the same, so it installs over the current copy and keeps its data. The `Cockpit` scheme,
`check-drift.sh`, and `Release` (TestFlight's) don't change.

The architect tried exactly this on 2026-12-29: it built, CockpitCore and SwiftSoup compiled with `-O`, and the built
Info.plist said `sandbox`. Confirm those three again on the PR.

### 2. No opening animation

Remove the zoom transition, the three `matchedTransitionSource`s, and the `readerNamespace` plumbing. Set
`quickLookSession` in a transaction with animations disabled, so the sheet is simply there. Closing keeps the system's
motion, including the drag. If iOS still slides the sheet up, that's a finding for the PR, not a reason to build a custom
presentation.

### 3. Prepare off the main actor

- Move the `sanitizedForWebView` call off the main actor. The store applies the finished `SanitizedHTML` on the main
  actor and calls `loadHTMLString`. Read `TrackerDomainList.domains` once, off the main actor, soon after launch.
- A result that arrives after the store has moved on to another email or text size is dropped.
- Asking for the same email at the same step while it's being prepared, or after it has loaded, does no second pass.

### 4. Start on the tap

`openQuickLook` starts the load for the tapped row: read its raw HTML and its text-size step off the main actor, prepare,
load. The reader joins that load. It doesn't start its own. Every other user of `ReaderView` (Process, Offers, Later,
Library) keeps working through the same path. A row with no HTML body starts nothing.

With no animation to hide behind, the shared web view must never show the previous email. Keep it hidden from the moment
a different email is requested until the new page commits. A text-size change on the same email doesn't hide it.

### 5. Sort once per change

`TodayReadingQueueModel.rows` and `TodayModel.sections` keep their results until an input changes: the fetched rows, the
Opinion order, the disposition queue's hidden ids, and for sections the expanded roles. Observation must still fire for each of
those inputs. Compute `newsletterName` once per row per sort, not per comparison. The order itself doesn't change.

### 6. Signposts

Add an `OSSignposter` (subsystem `com.jonphillips.cockpit`, category `QuickLook`) with intervals for tap to sheet appeared,
prepare, and tap to page finished. No content, title, or address in a signpost.

### Tests (Dispatch 1)

- Preparation, with the sanitizer injected: a stale result is dropped; the same request twice prepares once; a new step
  prepares again; the sanitizer isn't called on the main thread.
- `rows` and `sections`: repeated reads sort once; each input's change gives a fresh, correct result and fires observation;
  the order matches the existing §40 and §43 tests unchanged.
- The tap path: raw HTML and step are read for the tapped row; a row without HTML starts no load.

## Dispatch 2 — The next email is already there

### 7. What to load ahead

A small, testable type in `CockpitCore` picks at most one email:

- **Quick look open on a mail row:** the row the sheet would advance to if this one left now. Use `TodayQuickLookNavigation`,
  so this can't disagree with §42. Pick again when the section or the order changes.
- **Today showing, quick look closed:** the first mail row Today shows.
- **Otherwise nothing:** another tab, the app not active, a Tail row, an Offers review, or a row with no HTML body.

### 8. A second web view

Hold two `TodayOriginalWebViewStore`s: the one on screen and one spare. The spare prepares and loads the chosen email,
starting only after the page on screen has finished. When an email is opened or advanced to and the spare holds it at the
current text size, the two trade places. Otherwise the on-screen store loads it as in Dispatch 1.

**Trade the views. Don't rely on a warm cache:** each store has its own non-persistent data store, so an image fetched by one
isn't cached for the other.

- Give the spare the width the reader will use for that email (a letter keeps the reading measure) and the email's own
  measured height, so its layout and fit zoom match what will show. Not a page-sized height: a web view never reports a
  content height below its own, so a short email would keep blank space under it (amended in review, #187).
- Remove `loading="lazy"` from images in the HTML pass (for every email). A web view that isn't on screen may never load them, and
  the reader shows the page at full height, so lazy loading gains nothing.
- On a memory warning, or when the app goes to the background, drop the spare's page.
- Handle `webViewWebContentProcessDidTerminate` in both stores: forget what was loaded, and reload if it's on screen. Today
  the store would believe a dead page is still loaded.

### 9. Loading ahead isn't opening

It writes nothing. It doesn't mark the email read in Cockpit or Gmail, doesn't record Seen, and doesn't count as a reader leave
(ADR-0002 D10). The email's Message Info blocking report belongs to its own store, so it's right after a trade.

### Tests (Dispatch 2)

- The choice: middle row, last row, only row, a Tail row, a row with no HTML, quick look closed, Today not visible, and an
  Opinion section in each §43 order.
- The trade: a match trades with no second load; a different email or step doesn't; the spare is refilled afterwards; it
  waits for the on-screen page to finish; a memory warning empties it.
- Loading ahead makes no database write and no Gmail call.
- `loading` attributes are removed and nothing else about an image changes.

## Out of scope

Loading ahead in Process, Feeds, Later, or Library. More than one email ahead. Saving images to disk. The reader model's
synchronous first reads (small, indexed; the signposts will show whether they matter). Animating anything else.

**Verification:** per `docs/verification.md`, plus one `Cockpit Daily` device-destination build with signing off (Dispatch 1).

## Device gates (Jon)

- **Dispatch 1.** (risk) In Xcode, pick the **Cockpit Daily** scheme and run it on the iPad. Cockpit opens with its data intact.
  Tap five emails in Today: each opens with no circle or zoom, and never shows the previous email first. Settings › Offer
  alerts still says Sandbox.
- **Dispatch 2.** (risk) From Today, open the first email, wait a few seconds, and Archive it: the next one appears complete,
  images included. Back in Gmail, an email Cockpit loaded ahead but you never opened is still unread.

## Done when

Each dispatch's PR is green per `docs/verification.md` with its steps and tests in. Closeout runs (ADR-0005 D16) and adds
that dispatch's gate to `device-passes.md`.
