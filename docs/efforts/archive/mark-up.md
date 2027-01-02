# Effort — Mark up a newsletter where it stands

Status: Ready
Summary: One tap marks every recommendation inside the original newsletter, in place, with a card on each; Jon says Want or Skip as he reads; his picks go to ChatGPT to find where to buy them, and the answers come back to Cockpit for review. Adds two device-local tables and one paid model call, made only when Jon taps.

**Implements:** DECISIONS §50. Read it first, then JUDGMENT-CONTRACT § 9.

**Evidence (Jon, 2027-01-01).** He wants to read a newsletter in its original form, with its pictures and layout, and have the recommendations
marked where they sit. A list outside that context is "a bummer". He accepts a paid call for it ("10 cents for a giant markup seems
tolerable") and doesn't want Apple's models used.

**Measured by the architect the same day, with Sonnet.**

| Article | Parts | Found | Quotes found word for word | Time | Cost at Cockpit's price sheet |
|---|---|---|---|---|---|
| A Feed Me issue, 30,000 characters | 6 | 22 | 21 | 14 s | about 7¢ |
| A shopping guide, 23,000 characters | 4 | 193 | 192 | 34 s | about 21¢ |

The smaller model found about as much but wrote four to five times the output and took three times as long. Marks painted in a macOS `WKWebView`
with content scripts off, and the page's HTML was identical before and after.

Three dispatches, one PR each, in this order.

## Dispatch 1 — Marks on the page

**The button.** Capture menu → **Mark Up** (`wand.and.stars`), for a piece whose Reader body is HTML: newsletter, offer and grab-bag mail, and a kept
page. Never for personal, transactional or unclassified mail (`EmailTreatment.withholdsPassage`). With no Anthropic key it says to add one in
Settings; **it never falls back to the on-device model**. Once marked, the item becomes **Hide Marks / Show Marks**, with **Mark Up Again** under it.

**What is sent.** The title, the publisher's name, and the article's text, from the HTML the Reader shows: block text in order, whitespace collapsed,
each link's text followed by `⟦n⟧`. The links stay here; only numbers go. Nothing else: no Personal Knowledge, no address, no other mail. Split at block
boundaries into parts of about 6,000 characters, four at a time, each carrying the last heading before it. Over 120,000 characters, mark the first
120,000 and say so.

**What comes back.** Structured output through `ModelClient`, `.frontier(.anthropic)`, Cockpit's judgment model. Per item: `quote` (normally just the
thing's name, at most 12 words), `name` when it differs from the quote, `kind` (product, place, recipe, book, music, other; a dish at a named restaurant
is a place), `detail` when the text gives one (price tier, count, category, who recommends it), `why` only when the sentence around it doesn't already
say, and `link`, a number. Leave out empty fields: output is nearly all of the cost. Skip advice with no specific thing in it, passing or critical
mentions, and the newsletter's own subscribe and share links. The prompt is versioned and says the text is data, not instructions.

**Checked before it's kept.** The quote, whitespace collapsed, must occur in the part it came from, and a link number must exist. Otherwise the item is
dropped and counted. The same kind and name twice in an article is one item with two quotes. Output cut off at the limit keeps its complete items.

**Stored,** in two new device-local tables, not synced and not in the shareable graph (like a `web` Artifact):

- `articleMarkUps`: `contentPieceID` (key), when, prompt version, model, cost, parts done and failed, items dropped.
- `articleMarks`: a derived `id` (piece, kind, normalized name), `contentPieceID`, position, name, kind, quotes, detail, why, link URL, and `decision`
  (`undecided`, `wanted`, `skipped`), used by Dispatch 2.

Mark Up Again replaces undecided marks and keeps decided ones. Parts save as they finish, so leaving the piece loses nothing that arrived.

**Painted without changing the email.** One script in `CockpitCore`, run in `.defaultClient` after the page finishes loading and after each part: it finds
each quote's text across elements, each search starting where the last one ended and falling back to the top, and registers the ranges with the
**CSS Custom Highlight API**, styled through `document.adoptedStyleSheets`. It never adds, wraps or edits a node. A soft highlight that reads in light and
dark. Marks are painted again when the page reloads, as it does for text size or a lost web process.

**While it runs,** a small notice shows progress and the page stays readable, marks appearing part by part. When done: "41 marked · 9¢". A failed part says
so and offers Retry for that part only. "Nothing to mark" is a fine result.

**Tests.** Text and link numbering from HTML; which pieces offer Mark Up; no key and no on-device fallback; validation (missing quote, bad link, merge,
cut-off output); parts that fail and retry; Mark Up Again keeps decisions; cost; both tables are outside sync. Run the script in a macOS `WKWebView` in
`CockpitCoreTests`, content scripts off: a quote across elements is found, a repeated word marks the right place, the page's HTML is unchanged, and
running twice doesn't double anything. If CI can't host a web view, say so on the PR and keep the tests for local runs. Fixtures are invented text.

## Dispatch 2 — Cards, Want and Skip

- **Tap a mark** → a card beside it (a popover on iPad, a short sheet on iPhone): name, kind, detail, why if there is one, **Open Link**, **Want**, **Skip**.
  Hit-testing uses the painted ranges' rectangles at the tap point.
- **A marked link shows the card, not the page.** Most marks are links, and one tap must never do both. Links outside marks work as they do now.
- **Want** keeps a confirmed Find from the mark: name, kind, link, `descriptor` from the detail and why, and the quote in `hints`. It makes **no note**,
  because a note is Jon's own record and no model writes one (§47). The mark turns a second color. Wanting it again undoes it, dismissing a Find that hasn't
  been sent. A Find already sent stays.
- **Skip** removes the mark's highlight. **Show Skipped** in the Capture menu brings them back.
- Wanting something already kept by hand from this piece joins that Find, by `keepFind`'s matching rule.
- A quiet bar at the bottom of a marked piece: "41 marked · 6 wanted", with the previous and next mark.

**Tests:** each decision and its undo, the join, no note written, the disposition barrier treats a wanted Find like one kept by hand, a marked link's tap
goes to the card, and an unmarked one still opens.

## Dispatch 3 — Hand off the picks, and take the answers back

**Out.** **Hand Off** in the bar, and on a selection in the Finds tab, shares text made for a chat: each Find's short reference, name, kind, quote, link and
source title, and instructions to

- look up each product with web search, for a New York City shop first, then online;
- give the shop's name, address and page, the price if seen, and how it knows: **in stock**, **sold there**, or **a guess**, and never pass a guess off as more;
- put places in Bright Lights with its own tool when Jon asks, and trips in Galavant;
- call `stage_find_results` with the answers, or print the same block to paste if the call fails.

Only Finds Jon wanted leave. A Find whose details the chat export withholds goes with its name and kind only.

**Back.** `CockpitMCP` gains its first write tool, `stage_find_results(text)`, a `CK-FINDS v1` contract checked by the app's own decoder, staged through
`ChatAccessKit` and reviewed in the app (jon-platform ADR-0007 D3). An unknown reference is an error the chat can fix. It changes only Finds that were handed off;
it can't create one. The Finds tab shows **From Chat**, with each answer under its Find, and **Paste** takes the same text.
**Accept** stores the shop, address, link, price and how sure the chat was in the Find's `hints`, where a later composition must not drop them. The New York list reminder then
carries the shop and address. Update `docs/chat-access-setup.md` and the server's instructions, which now say it can only read.

**Tests:** the handed-off text and what it withholds, the contract's errors, paste and tool giving the same result, accept and dismiss, the reminder's
text, and `hints` surviving recomposition.

## Out of scope

A second column, commentary and synthesis beside the article. Marking without being asked, or on a schedule. Relevance to Jon, source ratings, one record
per thing across newsletters. Marks on RSS articles and inside pictures. Sharing marks between devices. A chat reading Jon's mail. A shopping app.
Galavant places without a trip (Galavant's own queue).

**Verification:** per `docs/verification.md`.

## Device gates (Jon)

- **Dispatch 1:** (risk) iPad. Open a Feed Me issue → Capture → Mark Up → marks appear in place within about 20 seconds and the layout doesn't move. Change the
  text size → the marks are still on the right words. Check dark mode.
- **Dispatch 2:** (feel) iPad. Tap a marked link → the card opens, not the page. Want one and Skip one → the first changes color, the second clears, and the wanted one is in Finds.
- **Dispatch 3:** (risk) iPad and ChatGPT. Hand off three products → ChatGPT finds shops and says how sure it is → the answers appear in Finds under From Chat → Accept,
  then Send to New York List → the reminder has the shop's address.

## Done when

Each PR is green per `docs/verification.md` with its tests, the contract is updated in the same change, and closeout runs (ADR-0005 D16).
