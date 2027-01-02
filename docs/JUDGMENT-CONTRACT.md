# Cockpit Judgment Contract

**Status:** Normative
**Date:** 2026-09-08

Judgment is two deliberately separated structured LLM passes that turn the **uncurated tail** of new
ContentPieces into an Edition: a PK-free type/classification pass, then a PK-aware editorial pass.
Curated Gmail input is organized in Today by deterministic treatment and never enters either pass. It is the
highest-variance component in Cockpit and the one that makes it different from a feed reader with a
read-later list. It therefore gets a contract and an evaluation harness rather than a line in a
pipeline diagram.

---

## 1. Invocation

Once per Edition composition, batched. Not per-piece.

```
compose(date):
  candidates = uncurated ContentPieces created since last composition
             + carried entries from the previous Edition
  classifications = classify(candidates) // no Personal Knowledge or Current Context
  projection      = personalKnowledgeProjection()
  context         = currentContextProjections()
  result          = edit(candidates, classifications, projection, context, targetSize)
  write Edition + EditionEntries in one transaction
```

Batching is load-bearing for the **editorial** pass: the model is choosing the uncurated tail's *finite package*
against `Edition.targetSize`, which requires seeing the candidates together. Per-piece scoring
followed by a sort produces a ranked feed, which is the product Cockpit is explicitly not. The type
pass is also batched for efficient structured extraction, but it does not select a package.

If the candidate set exceeds roughly 120 pieces, split into batches by Interest Area, then run one short second pass over the survivors to enforce the size target and section balance.

---

## 2. Inputs

**Type/classification pass, per candidate:** id, kind, title, creator, publisher, publishedAt,
first ~1500 characters of `normalizedText`, `bodyCompleteness` when ingest resolved it, Stream name
and context, and Interest Area context. It receives **no Personal Knowledge projection and no
Current Context**. It returns `isSubstantivePrimary`, `subjects`, `summary`, and the fallback
`bodyCompleteness` only when ingest left it unresolved. Primary-vs-accessory is a type property,
not a reader-value judgment.

**Editorial pass, per candidate:** the same candidate projection plus the completed type metadata.
It may use that metadata — Essential admission depends on it — but may not revise it. It receives the
Personal Knowledge and Current Context projections below and returns admission, rank, section,
rationale, matched claim, and Finds.

**Personal Knowledge projection:** the full set of current claims rendered as labelled prose, grouped Fact / Taste / Interest, with a stable claim ID beside each model-facing line. Full set until the claim count exceeds 150; past that, retrieve a relevant subset by subject overlap and record which claims were included. This threshold is a guess and is measured at Gate 2.

**Current Context:** small projections from specialist apps, when a concrete slice needs them.

**Target:** `Edition.targetSize`, default 20.

Judgment never receives clickstream, dwell time, or open history. Per Product Law 12 those are not durable knowledge, and admitting them here would launder them into ranking through the back door.

---

## 3. Structured output

Each pass returns one object per candidate. Decoded strictly; a decode failure fails the piece to
`admit: false` with a recorded error, never a silent drop. A valid type result remains safe to
persist even if the later editorial selection fails closed. A response truncated at the model's
output cap is not a whole-batch loss: the decoder salvages the complete leading objects and lets the
cut-off tail fall through to the same per-piece "no judgment" path, which composition re-requests.
Only a response with nothing recoverable fails the entire pass.

```json
{
  "contentPieceID": "…",
  "isSubstantivePrimary": true,
  "subjects": ["housing policy", "zoning", "us politics"],
  "summary": "…",
  "bodyCompleteness": "full"
}
```

The editorial object is:

```json
{
  "contentPieceID": "…",
  "admit": true,
  "section": "essentials | forYou | interestArea | essentialBacklog",
  "rank": 3,
  "rationale": "From Matthew Yglesias, marked Essential; original argument rather than a roundup.",
  "matchedPersonalKnowledgeClaimID": null,
  "finds": [
    {
      "kind": "restaurant",
      "name": "…",
      "descriptor": "…",
      "rationale": "…",
      "sourceURL": "…",
      "hints": { "city": "…" }
    }
  ]
}
```

`rationale` is written for Jon, not for a debugger. It surfaces in the Reader and in "why am I seeing this," and it is what he corrects against. It states product logic — Stream posture, Interest Area, which explicit knowledge matched — and never model scoring internals. When explicit Personal Knowledge drove admission or rank, `matchedPersonalKnowledgeClaimID` names exactly one claim supplied in the projection and the rationale names it in Jon's terms; otherwise the field is `null`. The ID is a correction route, not a score, an explanation of model internals, or a new evidence graph.

`finds` is populated from Phase 1. Extraction shares this call, so the marginal cost is near zero, and the orphan-Find population starts accumulating on day one rather than in month five. Handoff to a specialist app remains Phase 6; V1 Phase 1 only persists PendingFinds and lists them.

A Find is a thing a specialist app could admit, never an idea (DECISIONS §3, clarified 2026-09-25). Software and hardware tools count as products. Techniques, capabilities, patterns, practices, arguments, insights, trends, and tips do not; `finds` is empty for a piece whose value is its ideas. Every prompt that proposes Finds, including the email offer treatment, states this definition in the same words. Deterministic code backs it up: at persist, it declines a proposal whose normalized `kind` is on a short list of idea kinds. That is a guard against drift, not a classifier, and it never touches Finds already persisted.

`bodyCompleteness` is normally derived deterministically at ingest and is included in the type pass
so the rationale can acknowledge an incomplete source. If ingest could not resolve it, the type pass
may provide one of `full`, `truncated`, or `teaser` as a fallback; deterministic ingest evidence is
never overwritten by that proposal.

Non-admitted candidates still receive the type result. That data is written to the ContentPiece
regardless, so quiet material is still searchable in Library and still eligible for carryover
reconsideration.

---

## 4. Prompt skeleton

Held in Cockpit, not in `LLMClientKit`. Both prompts are versioned; `Edition` records the editorial
prompt version used.

```
Type prompt: classify primary authored material versus accessory and extract summary / subjects using
only candidate and Stream context. It never receives Personal Knowledge or Current Context.

Editorial prompt:

You are composing today's edition of a personal newspaper for one reader.

Editorial posture:
  finite over comprehensive; the reader should finish it
  explicit stated intent constrains inferred relevance
  target ~{targetSize} admitted pieces

What you know about the reader (explicitly taught, never inferred):
  {personal knowledge projection}

Current situation:
  {current context projections}

Streams and why he follows them:
  {stream name, handling, stream handlingGuidance, essential,
   interest area name, interest area guidance}

Candidates:
  {candidates}

Rules:
  Essential Streams: admit all substantive primary material regardless of
    target size. Judge substantive vs accessory honestly.
  Stream handling overrides generic interest matching.
  Prefer omitting a weak piece to padding toward the target.
  Rationale is addressed to the reader. When explicit Personal Knowledge drove
  admission or rank, name that claim and return its supplied claim ID so the
  Reader can correct it; otherwise return null.
```

---

## 5. Persistence

`EditionEntry.rationale` and its optional `matchedPersonalKnowledgeClaimID` hold the explanation and its correction route. `ContentPiece.subjects`, `.summary`, `.isSubstantivePrimary` are written from the type pass. Judgment output is never re-derived for display; a past Edition explains itself from what was stored.

Re-judgment happens only on explicit user action ("reconsider this"), on a prompt version change, or on the next composition for carried entries. Personal Knowledge changing does not retroactively recompose a past Edition.

---

## 6. Evaluation harness

This exists from Phase 1. It is the highest-leverage artifact in the project and the mechanism by which improving models are actually cashed in.

**Fixture set.** 200 real ContentPieces drawn from Jon's actual Streams across at least two weeks, frozen in `Tests/Fixtures/judgment/`. Real material, not synthetic.

"Across at least two weeks" constrains the **span of the corpus, not when it is collected**. Harvesting two weeks of history is not a weaker substitute for waiting two weeks; it is the better source, because history already carries evidence of what Jon did with each item. Nothing about this fixture set is gated on the calendar. This paragraph exists because the original sentence was once read as a schedule and produced a fourteen-day gate that should never have existed.

**Labels.** Jon labels each `surface` / `quiet` / `never`, plus `isSubstantivePrimary`. Single-user ground truth is a genuine structural advantage here: no product company can get this.

**Harness.** `swift test --filter JudgmentEval` runs the fixture set against both current prompts and
the model and reports agreement rate, false-quiet rate on Essential material, false-surface rate,
substantive-primary accuracy, mean pieces admitted vs target, plus separate type/editorial and total
cost/latency per composition. A paired bare-vs-taught run must show the classification result is
unchanged by PK input; the type pass receives none by construction.

**False-quiet on Essential material is the metric that matters.** It is the one failure that breaks a promise rather than producing a mediocre edition.

**Use.** Run on every prompt change and every model change. A new model is adopted when it improves agreement without regressing false-quiet. Record each run in `docs/eval-log.md` with date, model, prompt version, and numbers.

The fixture set is refreshed when labels drift, which is itself evidence that taste has changed and Personal Knowledge is stale.

---

## 7. Cost and latency budget

Do the arithmetic before Phase 1, not after.

Working estimate: ~40 Streams, ~60 new items/day, ~1500 characters per candidate, plus the PK projection on the editorial pass. Both passes currently receive each candidate's full excerpt, so the split is approximately **2× input** before output and retry costs; the type response is smaller, but its input is not. Record the two pass costs separately in every M4 eval.

Budget: **under $1.00 per composition and under 60 seconds on a warm device.** Composition cost is recorded on `Edition` and shown in Settings.

If the real number materially exceeds the budget, the levers in order are: a cheap deterministic pre-filter (drop items whose Stream handling plainly excludes them before the model sees them), shorter candidate excerpts, a smaller model for the substantive-primary and subject extraction pass with a stronger model reserved for selection, and only then reducing Stream count.

Per house convention, judgment runs on Sonnet by default. The eval harness is what makes changing that decision cheap.

**Known M4 limitation.** `Edition.promptVersion` records the editorial prompt only. A type-prompt-only
change therefore does not itself trigger re-judgment; the type prompt version is recorded by
`JudgmentEval` while the product learns whether a separate persisted version is required.

---

## 8. What this contract does not license

Judgment does not write Personal Knowledge, apply Gmail dispositions, admit anything to Library, or hand off a Find. It proposes; deterministic operations act under established authority. `ARCHITECTURE.md` §9 is unchanged.

---

## 9. Mark Up (DECISIONS §50)

A separate call from judgment: one article, only when Jon taps. It sends the title, the publisher's name and the article's text with its links numbered, and
receives no Personal Knowledge or Current Context. It proposes items, each with words quoted from the article. The page highlights the quoted words, and every other place a proper name among them is said, by code.

Deterministic code then decides what survives: a quote that isn't in the text, or a link number that doesn't exist, drops the item. Nothing it returns becomes a
Find until Jon taps Want. It never judges whether something suits him.

It runs on the judgment model and never falls back to the on-device one. Cost is recorded per article and shown. Working figures from 2027-01-01: about 7¢ for a long
newsletter and about 21¢ for a 190-item buying guide. Output is nearly all of it, so a prompt change that lengthens items is a cost change. Before changing
the prompt or model, run it on a newsletter and a buying guide, and record items found, quotes that match, time and cost in `eval-log.md`.
