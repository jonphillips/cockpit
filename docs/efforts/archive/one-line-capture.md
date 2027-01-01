# Effort — Keep one line, and send it somewhere

Status: Ready
Summary: Keeping a Find from a web page saves that line and its link, not the whole article in Library; a page Jon does keep reads as an article with its formatting; and a place can go to Bright Lights or Galavant through the share sheet. Adds one nullable column to `notes`.

**Implements:** DECISIONS §49. Read it first.

**Evidence (Jon, 2027-01-01, on the iPad).** In Cockpit's browser he highlighted "148 Noble Street", a link in a Feed Me issue, and tapped
Keep as Find. The link was lost. The kind was prefilled "product". The whole issue went into Library, and selecting the Find showed that
issue, not the line. The issue had lost all its formatting and opened with site furniture ("Give gift", "25", "3", "4", "Share").

Three dispatches, one PR each, in this order.

## Dispatch 1 — One line, with its link

**Selection carries links.** Reading a selection returns its text and the web links in it: each `a[href]` the range touches, including one
that encloses it, in document order, as absolute `http`/`https` addresses without repeats. One script, in one place, serves both the browser
(`BrowserPage.selection`) and mail (`EmailSelectionWebView`). Call it from Cockpit; `WebExtractorKit` doesn't change.

**The link is kept.**

- The Find and note editors show a **Link** row when the selection has one. It can be removed, and when there are several it's a picker,
  first one selected. With no link there is no row.
- A Find's `sourceURL` is the chosen link, else the page's address as now. `NoteOperations.keepFind` finds an existing Find before it
  derives an ID, and that order stays. When it finds one whose `sourceURL` is nil or the page's own address, it fills in the chosen link.
- `notes` gains a nullable `linkURL` (new appended migration, never an edit to a shipped one). `sourceURL` stays the page. A Find's own note
  carries the link too. Note rows and note detail show it, and it opens in Cockpit's browser with the note's `excludesPassageFromExport`.
- The chat export doesn't gain `linkURL`. Its rules for a Find's URL (IMPLEMENTATION-CONTRACT § The chat export) already cover the new value.

**A Find doesn't put the page in Library.** `saveFind` still makes the ContentPiece and its `web` capture, because a Find needs a piece, but
adds no Library membership. A page already in Library stays there. Keep Page and Teach Cockpit don't change. Drop the editor's "kept in your
Library too" footer and the same words in the confirmation. Nothing already in Library is removed: Cockpit can't tell which pages Jon kept
on purpose.

**Kind is a choice.** Free text becomes **Product · Place · Recipe · Other**, stored lowercase, with nothing preselected and Keep disabled
until one is picked. Extracted Finds keep whatever kind they have.

**Offer the send at once.** After Keep in the Reader, show the notice the browser already shows, made shared. Product, Place and Other offer
Send to New York List. Recipe offers Send to Yes Chef where the Reader can send one now, else nothing. Sends use the operations that exist.

**The Finds tab shows the Find.** When this device's only Artifacts for the piece are `web` captures, or it has none, the detail is the Find:
name, kind, the passage, the link, the page's title and site, the date, the same send actions as its row, and **Open Page**, which opens the
page in Cockpit's browser with the piece's privacy carried over (`mayBePrivatePage`). Every other Find keeps the Reader, as §37 decided. Put
the choice in `PendingFindListModel`, not the view. The passage comes from the Find's note, else its descriptor; don't print it when it only
repeats the name. The row drops a descriptor that repeats the name too.

**Tests (`CockpitCore`)**

- Keeping a Find from a page: a confirmed Find with the chosen link, a capture, a note with passage and `linkURL`, and no Library membership.
  The piece is in none of Today, Process, Library or a composed Edition. A page already in Library is still there afterwards.
- No link gives the page address. Keeping the same Find again with a link fills it in and makes no second Find. A link already there isn't replaced.
- Migration: an existing note survives with a nil `linkURL`.
- Finds detail: web capture only → the Find; mail or a Stream's piece → the Reader. Open Page carries the privacy flag.
- The export of a Find and note from a private page still gives no link.
- The selection decoder drops `mailto:`, `javascript:` and repeats, and keeps order. The script itself is device-only.

## Dispatch 2 — A kept page reads as an article

Applies to pages already kept, because the captured HTML is still on the device that kept them.

- **Extract the article** in `CockpitCore` with SwiftSoup, from a `web` Artifact's `rawSourceText`. Root: the `article` with the most paragraph
  text, else `main` or `[role=main]`, else the element whose own paragraphs hold the most text. Inside it, drop scripts, styles, forms, buttons,
  `nav`, `aside`, hidden elements, share and subscribe blocks, and link-dense lists. Keep headings, paragraphs, emphasis, links, lists, quotes,
  images with captions, tables and code. Drop the site's classes, inline styles and event handlers. Make links and image addresses absolute
  against the page's address, and use the real address of a lazy-loaded image.
- **Drop the first heading** when it repeats the piece's title, which the Reader's header already shows.
- **Show it** through the Reader's existing HTML path with Cockpit's own small stylesheet: the reading measure, system text, light and dark, text
  size. It goes through the same sanitizer as mail, so there's still no content JavaScript and trackers stay blocked. Extraction runs off the main
  actor. The highlight actions then work on a kept page too, and take the page's `noteSource`.
- **Fall back** to today's text when this device has no capture (captures don't sync) or no root holds at least 100 words. Never show a blank page.
- **Readable text comes from the article too,** for new captures. Completeness detection still reads the whole page. The "fuller" rule
  (`storeIfFuller`) compares article with article: when a capture is held, derive its length from its HTML with the same extractor, so text that
  was longer only because of site furniture can't block a better copy. A page kept as a preview and kept again after signing in must update.

**Not the shared filter.** jon-platform's ledger row "HTML link-density boilerplate filter" names a third web-capture app as its trigger. Yes
Chef's `RecipePageDocumentCleaner` and Galavant's `PageParser` strip a page to plain text for a parser or a model, and both remove every `header`
and `aside`. This needs the article's markup kept for reading. Build it here. The architect adds Cockpit to that row at merge.

**Tests:** small invented fixtures, never a real newsletter's text: a Substack-shaped page (title, byline, counts, Share, body with links, a
list and an image), a page with no `article`, one with a lazy image and relative links, one with too little text, and the preview-then-full case.
Assert what is kept, what is dropped, and which presentation the Reader gets.

## Dispatch 3 — Send a place

- **Send Place…** is offered for a Find that is `pending` or `confirmed`: in the notice after Keep, on the Finds row's menu, and on the Find
  detail. It leads for a place kind (an explicit list: place, restaurant, bar, cafe, bakery, hotel, shop, store, museum, gallery) and sits in the
  menu for any other kind except recipe, because an extracted Find's kind can be wrong.
- **Pick the place.** A sheet searches Apple Maps, prefilled with the Find's name and editable, with the passage above it. Use `MapPlacesKit`'s
  `MapPlaceSearchModel`, worldwide. Nothing is chosen for Jon, even with one result.
- **Share it.** The chosen place goes to the system share sheet as an `MKMapItem`, resolved from its Apple Maps identifier, or built from the
  result when it has none. Bright Lights and Galavant both already accept `com.apple.mapkit.map-item` and confirm in their own sheet. Neither
  app changes.
- **What Cockpit records.** A completed share confirms a pending Find, through `PendingFindOperations.confirm`. Cancelling changes nothing. No
  new state: Cockpit can't know what the other app did, so it never says a place was added. It stores no address, coordinate or Maps identifier.
- Only the place crosses over. The passage and link stay on the Find, and the sheet says so in one line.

**Tests:** which Finds offer Send Place and where it leads; the query is prefilled; no selection is made automatically; completing confirms a
pending Find and leaves a confirmed one; cancelling writes nothing; a failed search shows an error and can be retried.

## Out of scope

A share extension for Safari. Changes to Bright Lights or Galavant. A shopping list in any app: product Finds stay here as evidence
(APP-FAMILY-INTERACTION §5). Editing a saved Find. Formatting for RSS articles. Rich text in a passage.

**Verification:** per `docs/verification.md`.

## Device gates (Jon)

- **Dispatch 1:** (risk) iPad. In Cockpit's browser, highlight a linked name and tap Keep as Find → the link shows; pick Place and Keep. In Finds,
  select it → you see that line and its link, not the article, and the article isn't in Library. Do the same by highlighting a link in an email.
- **Dispatch 2:** (feel) iPad. Open "68 habits to pick up (or drop) in 2027" in Library → headings, links and pictures, with no "Give gift" or
  counts at the top. Check it in dark mode.
- **Dispatch 3:** (risk) iPad. On a restaurant Find, tap Send Place, pick the match, and choose Bright Lights → its Add sheet opens with that place.
  Repeat with Galavant.

## Done when

Each PR is green per `docs/verification.md` with its tests, its live docs (the contract's Note and kept-page paragraphs) are updated in the same
change, and closeout runs (ADR-0005 D16).
