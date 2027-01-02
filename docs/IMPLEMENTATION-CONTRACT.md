# Cockpit Implementation Contract

**Status:** Normative implementation contract
**Date:** 2026-09-08

This is the compact document implementation agents read. It states the schema, the state machines, the invariants, and the definitions of load-bearing words.

The essays in `docs/` are Background: design intent as of the 2026-09-08 normalization, consulted by name for context when a specific area is being changed. This document is consulted **every session**.

If this document and an essay disagree about a *shape*, this document wins and the essay is corrected. If they disagree about *product intent*, `docs/DECISIONS.md` wins and this document is corrected.

---

## 1. Definitions of load-bearing words

These four terms appear throughout the corpus and were previously undefined. They are now fixed.

### Subjects

A **Subject** is a short lowercase topical string attached to a ContentPiece by the judgment pass. Free text, not an entity, not a controlled vocabulary, no alias or hierarchy machinery. Stored as a JSON array on `ContentPiece.subjects` and mirrored into the FTS index. Target three to eight per piece.

A Subject never gains an ID, a detail screen, or a merge operation in V1. When retrieval failures prove strings insufficient, that is evidence, and the decision is amended.

### Substantive primary material

The trigger condition for the Essential guarantee. A ContentPiece is **substantive primary material** when it is the Stream's own authored publication rather than an accessory to it.

Substantive: an original post, article, issue, episode, or report.
Not substantive: a link roundup with no original argument, a subscriber-housekeeping notice, a paywall teaser with no body, a comment-thread digest, a promotional or fundraising message from the publisher.

The judgment pass returns this as a boolean with a one-line reason. It is inspectable and correctable from the Reader.

This flag is the **primary-vs-accessory** axis only. It gates *attention* non-loss — the Essential guarantee in §3 — and auto-Library qualification. It does **not** mean "keep this forever": durable retention is the user's explicit **Add to Library** act. Whether a piece is *worth keeping* (durable/reference vs ephemeral) is a separate axis this field does not carry — a topical news recap is substantive primary **and** ephemeral — and auto-Library must not treat primary-ness as durable-worth (`docs/DECISIONS.md` §18). "Has a real body" is likewise a separate axis (`bodyCompleteness`, S5): a body-less teaser is not substantive today, but once completeness exists that fact belongs to it and this flag stays purely primary-vs-accessory.

### Body completeness

`bodyCompleteness` records how much readable body Cockpit actually holds for a ContentPiece. Its
values are `full`, `truncated`, and `teaser`. It is derived from source content at ingest, never
from subscription state: deterministic paywall/cutoff markers win, and the judgment pass may only
classify an otherwise unresolved value as a fallback. The stored field is nullable only for legacy
or otherwise unresolved rows awaiting ingest/fallback classification; classified values are always
one of the three values above. A `teaser` with no body is not substantive;
a `truncated` real body may still be substantive. This is a completeness/custody axis, not a
primary-vs-accessory judgment.

### Qualifying

Used only in the auto-Library policy. A future ContentPiece **qualifies** for automatic Library admission when it is substantive primary material from the Stream carrying the policy. Nothing else. This is deliberately not a rules language.

### Judgment

The single structured LLM pass that turns a set of new ContentPieces into an Edition. Fully specified in `docs/JUDGMENT-CONTRACT.md`.

---

## 2. Schema

SQLiteData tables. Names are indicative; the distinctions are normative.

```
InterestArea(id, name, guidance, sortOrder)

Stream(id, name, publisher, interestAreaID, transport, locator,
       handling, handlingGuidance, isEssential, followState, autoLibrary)

StreamPollState(streamID, health, lastReceivedAt,
                consecutiveFailureCount, lastFailureDescription)

Artifact(id, streamID?, transport, providerID, canonicalURL,
         acquiredAt, payloadRef?, rawSourceText?, providerProvenance?, contentPieceID?)

ContentPiece(id, kind, title, creator, publisher, publishedAt,
             canonicalURL, summary, normalizedText, subjects,
             isSubstantivePrimary, isSubstantivePrimaryCorrected,
             bodyCompleteness, emailTreatment?,
             emailTransactionalKind?, createdAt)

Edition(id, date, composedAt, state, targetSize,
        estimatedCostUSD?, promptVersion?, modelName?)

EditionEntry(id, editionID, contentPieceID, section, rank,
             rationale, matchedPersonalKnowledgeClaimID, entryState,
             firstAdmittedEditionID, timesCarried)

LaterMembership(contentPieceID, addedAt)

LibraryMembership(contentPieceID, addedAt, admittedBy)

LocalAvailability(contentPieceID, mode, expiresAt, verifiedAt, payloadRef)

PersonalKnowledgeClaim(id, kind, claim, scope, provenance, teachingID?,
                       status, supersededByID?, createdAt)
PersonalKnowledgeTeaching(id, contentPieceID, reason, createdAt)

Note(id, contentPieceID?, findID?, passage?, words?, sourceTitle?, sourcePublisher?, sourceURL?, linkURL?,
     excludesPassageFromExport, createdAt, updatedAt)

PendingFind(id, contentPieceID, kind, name, descriptor, rationale,
            sourceURL, hints, state)

TodayAttention(contentPieceID, clearedAt)

DispositionPolicy(id, description, matcher, action, streamID?)

AppliedDisposition(id, providerMessageID, action, policyID,
                   appliedAt, undoableUntil, reverted)

GmailDispositionAttempt(providerID, id, operation, attemptedAt)
```

**Changed by `docs/efforts/archive/before-sync.md`** (DECISIONS §45, §46), all built:

- *Dispatch 1.* `ContentPiece` is device-local. `SharedContentPiece` (`contentPieceID`, then the same columns) is its synced copy, for
  pieces in Later, Library or an Edition, or with a Find or a teaching. Sender corrections, routing rules and `DispositionPolicy` get a
  derived `id`. `ListedPieceMark(id, contentPieceID, mark, markedAt?)` replaces `listedPieceStates`.
- *Dispatch 2.* `EditionEntry.id` is derived from its Edition and piece. `EditionEntry` gains `isFromEssentialStream` and `resolution?`.
- *Dispatch 3.* `ComposingDevice(id, deviceID, deviceName, designatedAt)` syncs and has one row. `DeviceState(deviceID,
  firstDownloadAt?)` is device-local.
- *Dispatch 4.* `Stream.id` and `InterestArea.id` are derived for new rows. `PersonalKnowledgeClaim` gains `correctsID?`, and
  `TodayAttention` gains `reason`.

**A kept web page** (DECISIONS §47) is an `article` ContentPiece under the address's derived identity, an Artifact with transport `web`
that records the capture, and Library membership. A `web` Artifact is not an acquisition: composition and routing ignore it, so keeping a
page never puts a piece into Today, Process or an Edition, and never changes a carried one. A piece captured, or already in Library,
before any Stream delivered it to this device stays out of Editions when one does, even from an Essential Stream. Captures don't sync, so
Library membership carries that rule to the other devices. A shorter or less complete capture never replaces fuller text already held; a
feed description under 100 words doesn't count as fuller. A Stream's later version never shortens a kept page or any Library piece, or
lowers its completeness.

A web capture made to keep a Find also records the article ContentPiece and `web` Artifact, but does not add Library membership. A page
already in Library stays there. A note's nullable `linkURL` preserves the selected line's first chosen HTTP(S) link separately from
`sourceURL`, which remains the page address. `linkURL` is shown in Notes and is not included in the chat export.

**A kept page reads as an article** (DECISIONS §49). `KeptPageArticle` takes the article out of the `web` Artifact's HTML, and the Reader shows it
with Cockpit's own stylesheet and no scripts. The Reader model does this off the main actor, never in a request. The held text shows instead when
this device has no capture, when no part of the page holds 100 words, or when the held text is fuller and came from somewhere else. A capture's
readable text is the article's. Two captures of a page are compared article with article: one with an article replaces one without, and never the
reverse. Completeness still reads the whole page.

Notes sync with loose links to pieces and Finds. A note retains its own source and passage, and must contain passage or words. The export exclusion is fixed at creation for personal, transactional or unclassified mail. A kept page doesn't record whether its browser was opened from such mail, so in the Reader a non-mail piece no Stream delivered here counts as private, for its notes and for a browser opened from it, unless it has notes and none of them is excluded. A Find sent to the New York list enters onErrandList after the reminder is saved. Cockpit stores no reminder identifier.

**Send Place** (DECISIONS §49) offers a pending or confirmed non-recipe Find's place to the system share sheet as an Apple Maps item, picked by Jon from a search prefilled with the Find's name. A completed share confirms a still-pending Find through `PendingFindOperations.confirm`; cancelling writes nothing. Cockpit stores no address, coordinate or Maps identifier, and never records that another app added the place.

**The chat export** (DECISIONS §47) is a versioned file per device in the app's iCloud Drive container, written only
while Share with chat assistants is on for that device and removed when it's turned off. `CockpitMCP` reads it and
writes nothing. It holds notes, `confirmed` and `onErrandList` Finds, and current claims, with no IDs, mail bodies,
senders, addresses or paths. Setup is in [chat-access-setup.md](chat-access-setup.md).

- A note with `excludesPassageFromExport`, or on mail that is now personal, transactional or unclassified, gives only
  its words and date. With no words it's left out.
- A Find gives only its name and kind when it comes from such mail, its piece isn't on this device, or any note on
  it or its page excludes the passage. So does a Find on a non-mail piece that no Stream delivered here, unless the
  Find has a note.
- A publisher from mail is a sender, so it's never exported. A URL with a query, user or email address is left out,
  as is a Find's URL taken from mail.

`ContentPiece.isSubstantivePrimaryCorrected` marks a value Jon set himself. Judgment never writes over it.

`GmailDispositionAttempt` is device-local and never synced: the record that an Archive or Trash was asked for, kept until Gmail's
answer is known (ADR-0002 D6, 2026-12-29).

`ContentPiece.id` is derived, not random: a UUIDv5 using Cockpit's fixed namespace `4577b834-26f2-58c0-bed6-e73143426dff` over the canonical identity string (canonical URL, else provider stable ID, else RSS GUID, else content hash). Two devices that independently ingest the same item must arrive at the same primary key. See `docs/ADR-0001-PERSISTENCE-AND-EXECUTION.md`.

`Stream.handling` is a posture enum: `following` (shown as Screened, the default) or `listed` (DECISIONS §33: never judged, excluded from the Edition planner, read in the Feeds tab for seven days; RSS/Atom only, and never Essential). Per-piece opened/dismissed state for Listed pieces lives in the synced `listedPieceMarks` table, one row per mark. `Stream.handlingGuidance` is the prose beside it: Jon's own words about why he follows this Stream and what should be done with an issue. It is the Stream-level parallel to `InterestArea.guidance` and is a judgment input, not an annotation — `docs/JUDGMENT-CONTRACT.md` §2 and §4 pass it into the prompt. It is never a rules language and is never parsed; judgment reads it as prose. Ratified 2026-09-11 on the evidence of fifty hand-written drafts in `docs/stream-handling-seeds.md`, which had nowhere to live.

`StreamPollState` is the per-device record of what the last poll of a Stream observed: `health` (`unknown`, `healthy`, `failed`), `lastReceivedAt`, `consecutiveFailureCount`, and the `lastFailureDescription` from the most recent failure. It is one row per Stream, written only by the device that polled, and it is **device-local and never synced** — the same category as Artifacts and `LocalAvailability` in `docs/ADR-0001-PERSISTENCE-AND-EXECUTION.md` D6. Each device polls independently, so health is an observation of that device's own acquisition, not shared canonical state; syncing it would let two devices' independent polls overwrite each other under last-writer-wins. It is regenerable — the next successful poll repopulates it. The split is along intent versus observation: `Stream.followState` (whether to poll) stays on the synced Stream record; `StreamPollState` (what polling found) does not. Poll health is placed here from the start; earlier drafts of the schema carried `health` and `lastReceivedAt` inline on `streams`, corrected before the table shipped to any device.

`ArticleMarkUp` and `ArticleMark` hold Mark Up (DECISIONS §50, JUDGMENT-CONTRACT § 9) and are **device-local and never synced**: in neither the sync engine's table list nor `SharedContentPiece`'s graph. Like a `web` Artifact, they record what this device asked a paid model. `articleMarkUps` is one row per ContentPiece (`markedAt`, `promptVersion`, `model`, `cost` in dollars, `partsTotal`, `finishedPartsJSON`, `sourceKey`, `failure`, `itemsDropped`, `wasCut`, `isShown`). `articleMarks` has a derived `id` (UUIDv5 over piece, kind and normalized name, so one thing twice is one mark), `contentPieceID`, `position`, `name`, `kind` (`product`, `place`, `recipe`, `book`, `music`, `other`), `quotesJSON`, `detail`, `why`, `linkURL`, `decision` (`undecided`, `wanted`, `skipped`) and `findID`, the Find Want made. A mark exists only when its quote was found in the article's text and its link number exists. A run that stopped early, by a failure or the app closing, can be finished: only its missing parts are sent, unless the article's text has changed. Mark Up Again replaces undecided marks, once its first part succeeds, and keeps decided ones. Nothing here becomes a Find, a Note or Personal Knowledge without Jon's tap. **Want** keeps a `confirmed` PendingFind through the same match `keepFind` uses (so it joins one kept by hand, and a disposition barrier sees it as it sees that one) with the quote in `hints`, and writes no Note; wanting again dismisses a Find that Want made, unless it has been sent or has a Note. A Find Want only joined stays. **Skip** clears the mark (skipping a wanted mark takes the Want back first); skipping a skipped mark restores it.

`FindChatHandoff` (`findChatHandoffs`) and `FindChatAnswer` (`findChatAnswers`) carry **Hand Off** (DECISIONS §50, jon-platform ADR-0007 D3). Both are **device-local and never synced**, like the marks. A handoff row is `findID`, `reference` (`F-` and the first six hex digits of the Find's id) and `handedOffAt`: only a `confirmed` Find can be handed off, and the chat export withholds a Find's quote, source and link exactly as it withholds them from a chat read, so a withheld Find goes with its name and kind only. The export's Find gains `reference` for a handed-off Find (additive, so `CockpitChatExport.version` stays 1). An answer row is one per Find (`findID`, `reference`, `stagedAt`, `how`, `shop`, `address`, `url`, `price`); a later answer replaces it. **`CK-FINDS v1`** is the line `CK-FINDS v1` and then `{"results":[{"ref","how","shop","address"?,"url"?,"price"?}]}`, with `how` one of `in stock`, `sold there`, `a guess`; the app's own decoder (`FindChatResults`) checks it, each reference appears once, and every reference must be one this device handed off, else nothing is kept. `CockpitMCP`'s `stage_find_results(text)` decodes and checks the references against the export, then stages the text as a `.ckfinds` item in the iCloud Drive inbox; the app takes it (or **Paste**, which runs the same decoder and the same write) into `findChatAnswers`. An answer changes no Find until Jon taps **Accept**, which writes `shop`, `shopAddress`, `shopURL`, `price` and `howSure` into the Find's `hints` (a later composition keeps those keys) and removes the answer; **Dismiss** removes it. The New York list reminder's notes begin with the shop and address. A file whose references this device didn't hand off stays in the inbox for the device that did.

`LibraryMembership.admittedBy` records what admitted the piece. In M1 the only sanctioned value is `explicit`, meaning direct human admission. The deferred auto-Library policy defines its own value in the slice that introduces it, and until then nothing else writes this column. Ratified from M1 S2, which raised it correctly: the column was named here without ever saying what writes it.

`PersonalKnowledgeTeaching` is the narrow, append-only provenance record for an explicit Reader
teaching. It holds the human-supplied reason and the originating ContentPiece; a Reader-taught
claim records its `teachingID`. This is intentionally not a generalized evidence graph: it exists
because one claim must answer both the exact teaching event and the ContentPiece that gave it
context. It is synced with canonical Personal Knowledge.

`Edition` records how it was composed so a closed Edition explains itself from stored state
(§3): `estimatedCostUSD` is the Gate-1 cost estimate from `JudgmentRun.estimatedCost` (a `Double`
because StructuredQueries has no `Decimal` column binding, and this is an estimate, not a billed
figure); `promptVersion` and `modelName` are the prompt version and model the pass used. Added by
M2 S3, which the build order requires to record composition cost.

`EditionEntry.timesCarried` counts the day boundaries a piece has been carried across to reach this
entry — `0` on first admission, incremented on each re-admission. It makes the carryover budget and
the Essential relief valve (§3) provable from a single stored row rather than by walking the carried
chain. Added by M2 S3. One Edition per day and invariant 4 (no ContentPiece twice in one Edition)
are enforced in composition code, not by unique indexes: SQLiteData's SyncEngine rejects uniqueness
constraints on synchronized tables, and `Edition`/`EditionEntry` sync (ADR-0001 D6).

`LocalAvailability.mode` is one of `cache`, `until`, `pinned`.
`ContentPiece.kind` is a display noun: `article`, `newsletter`, `video`, `podcast`, `report`, `pdf`, `post`, `email`.

---

## 3. Edition state machine

Today has two distinct treatments. Curated Gmail input is deterministically organized by its
personal/newsletter/offer/grab-bag/transactional treatment and remains fully visible; it never enters
Edition. Treatment is decided **per message** from deterministic type/content + sender-shape signals;
the per-sender override (`docs/DECISIONS.md` §24) is a tiebreaker for the ambiguous residue, not an
all-or-nothing sender bucket. The grab-bag role lists whole issues without model extraction, while
offers may receive an on-device one-sentence summary and Pending Find proposal. Gmail sync itself
does not invoke frontier judgment. An automated-shaped, non-publication, otherwise-unclassified message
defaults to the **low transactional/reference rung, never Personal** — the `isClearlyHumanOneToOne` guard
still routes genuine human one-to-one mail to Personal first (`docs/DECISIONS.md` §24 M5 S3b amendment).
Transactional is the low, reference-oriented rung and carries sub-kinds — `reference` (generic),
`ephemeral` (stale login/verification codes), `finance` (bills, statements, invoices, payment/deposit
notices), and `shipment` (order/dispatch/delivery). Sub-kinds carry **handling posture** for the S8
disposition policy — `finance` is never bulk/auto-disposed; delivered `shipment` is safe to clear — not
placement: all render in the one transactional rung, and tagging itself never mutates Gmail.
The barely-curated, non-Gmail tail is materialized as the Edition below and renders within Today,
**preserving the Essentials distinction**: `essentials` and `essentialBacklog` remain their own sections
so the anti-forget guarantee stays legible, while the editorial remainder (`forYou`, `interestArea`)
renders as one undifferentiated tail section. `Edition.targetSize`, editorial admission, carryover, and
Essential protection apply only to that tail.

`Edition.state`: `composing → open → closed`.

An Edition is composed at most once per day, when Jon asks for the tail (Compose Tail). Opening Today never composes it. Recompose Tail replaces today's entries in one write once the new judgment is ready; until then, and if it fails, today's Edition stands. Once `open`, its entry set is stable for the day except for intraday admission of Essential or time-critical material, which appends and never reorders.

`EditionEntry.entryState`:

```
admitted ──open──▶ seen ──dismiss──▶ dismissed
    │                │
    │                ├──saveForLater──▶ resolved
    │                └──addToLibrary──▶ (state unchanged)
    │
    └──dayBoundary──▶ carried  (re-admitted to the next Edition
                                as a new EditionEntry with
                                firstAdmittedEditionID preserved)
```

Legal transitions and only these:

- `admitted → seen` — the Reader opened the piece.
- `admitted → dismissed`, `seen → dismissed` — explicit Dismiss.
- `admitted → resolved`, `seen → resolved` — Save for Later.
- `admitted → aged`, `seen → aged` — carryover budget exhausted, non-Essential only.
- any state → `carried` at the day boundary if not terminal.

Terminal: `dismissed`, `resolved`, `aged`.

**Across devices** (`docs/efforts/archive/before-sync.md` Dispatch 2). Jon's Dismiss or Save for Later beats a `carried` written by another
device, even a later one, and ends every later entry for that piece in the same chain. An Edition reaches other devices only once it's
`open`. Every earlier Edition is closed before a new one is composed, including one that arrived late.
Two entries for one piece in one Edition, which only random IDs from before Dispatch 2 can cause, merge into one that keeps either's
Dismiss or Save for Later. A recompose leaves an entry alone when this device has no Artifact to judge its piece by.

Add to Library is orthogonal and never changes `entryState`.

**Carryover budget.** A non-Essential entry may be carried at most 3 times, then `aged`. Tunable.

**Essential guarantee and its relief valve.** An entry whose ContentPiece is substantive primary material from an Essential Stream is never `aged`. To keep the daily Edition finite, an unresolved Essential entry that has been carried more than 14 times moves to `section = "essentialBacklog"`, which renders as a separate reachable group and does not count against `Edition.targetSize`. It remains unresolved and visible until Jon dismisses or defers it. Nothing silently ages away; the daily package stays finite. Both numbers are tunable.

`Edition.targetSize` defaults to 20 and is the objective the judgment pass optimizes against.

---

## 4. Vocabulary correction: Dismiss, not Clear

Edition's resolution action is **Dismiss**. Today's Gmail attention action remains **Clear**. They were previously both called Clear, which forced four documents to warn that the two must be implementation-distinct. The warning is now unnecessary and those paragraphs are removed.

---

## 5. Invariants

Enforced by tests, not by prose.

1. `Artifact.id ≠ ContentPiece.id`. Multiple Artifacts may reference one ContentPiece.
2. ContentPiece identity is derived and stable across devices and across edits to title, summary, or subjects.
3. Removing Later or Library membership never deletes a ContentPiece, its Artifacts, its provenance, or a PendingFind referencing it.
4. `EditionEntry` never duplicates a ContentPiece within one Edition.
5. An Essential substantive primary entry never reaches `aged`.
6. `LocalAvailability.mode = pinned` is never evicted by Cockpit.
7. `mode = until` expiry removes only `payloadRef`; the ContentPiece, memberships, provenance, summary, and normalizedText survive.
8. No Gmail Archive or Trash is applied before every promised ContentPiece, PendingFind, and derived result for that message has committed.
9. A `PersonalKnowledgeClaim` is only written by a deterministic operation carrying explicit user authority. Model output alone never writes one.
10. Superseding a claim sets `status = superseded` and `supersededByID`; it never deletes.
11. `normalizedText` is populated for every ContentPiece with textual substance at ingest. See §6.
12. Library contains ContentPieces only. No table joins a domain thing into Library.

---

## 6. Normalized text is stored for everything textual

At ingest, every ContentPiece with textual substance gets `normalizedText` populated and indexed. Not conditional.

The earlier "retain normalized readable substance when it materially improves durability, search, or offline use" was always true for anything searchable, and licensed inconsistent implementation. A long article is roughly 30KB; the storage argument does not survive arithmetic.

Sync rule: `normalizedText` syncs through CloudKit for Library members only. Non-Library pieces keep it device-locally.

The promise-based custody model is unchanged and still governs **payloads** — media, PDFs, uploaded sole-source files, exact layout fidelity. Text is not a payload.

---

## 7. Persistence discipline

Before adding a table, type, or protocol: name the stable identity, lifecycle, relationship, or query requirement that demands it.

Still explicitly not modeled: universal `Item`/`Thing`, canonical Restaurant/Product/Wine/Recipe/Person, Opportunity, Signal, Observation, universal evidence graph, generic rules engine, universal Subject graph, family-wide Handoff object.

`EditionEntry.rationale` is the sanctioned place for why-surfaced explanation. When a rationale
names an explicit Personal Knowledge claim, `matchedPersonalKnowledgeClaimID` preserves its exact
current-claim reference so the Reader can route correction to that understanding. It is not the
beginning of an evidence graph and gains no query surface beyond its own Edition.
