# ADR-0001 — Persistence, Execution Model, and Ingest Ownership

**Status:** Accepted
**Date:** 2026-09-08
**Phase:** 0 — must be settled before feature work hardens persistence

---

## Context

The V1 plan called for a Phase 0 ADR covering Artifact/ContentPiece identity, provenance, membership invariants, lifecycle constraints, custody, and initial Personal Knowledge shape. Those are now in `docs/IMPLEMENTATION-CONTRACT.md`.

Review of the corpus found three further questions that are expensive to reverse and were unaddressed anywhere: **where processing runs**, **which device ingests**, and **how identity is derived**. A fourth, Gmail authorization viability, is cheap to answer now and expensive to discover in Phase 3.

---

## D1 — Processing runs on device. Foreground-first, background best-effort.

*Amended 2026-11-04 by [ADR-0003](ADR-0003-OFFER-WATCH-CLIENT.md) and DECISIONS §34: Jon's own always-on Mac may run a read-and-notify client. It's a client under the conditions in ADR-0003 D1, and it isn't part of the pipeline below.*

*Amended 2026-11-25 by DECISIONS §35, to match what shipped. No `BGProcessingTask` was ever registered. And since
Gate 4 (M6 S-d0b), opening Today doesn't compose: the tail is composed when Jon asks (Compose Tail), because it's a paid
call that can run for minutes. The text below is updated for both. "No server", on-device processing, and an Edition
that's stable once open all stand. What refreshes ahead of time is **mail and feeds**, by the best-effort prep in §35.*

Cockpit ingests, judges, and enriches entirely on the user's devices. No server, no worker, no hosted ingest.

Composition happens when Jon asks for the tail *(originally: at first app launch after the day boundary)*:

```
Compose Tail → is there an open Edition for today?
  no  → fetch all following Streams
      → normalize Artifacts
      → derive ContentPieces
      → one judgment pass
      → write Edition + EditionEntries, state = open
  yes → present the existing Edition unchanged
```

*(Superseded 2026-11-25, above: no pre-warm composes the Edition.)* Composition runs in the foreground behind a visible "composing today's edition" state. Mail and feeds have their own best-effort prep (DECISIONS §35), which is never relied upon.

Once `Edition.state = open`, the entry set is stable for the day. Intraday admission appends; it never recomposes or reorders.

### Why not a server

A server is the technically obvious answer to "compose the Edition before Jon wakes up," and it is rejected for three reasons, in order of weight:

1. **Gmail compliance.** `gmail.modify` is a Google restricted scope. Personal-use apps are exempt from verification, but the security assessment requirement attaches to apps that can access restricted data *from or through a third-party server*. Putting ingest on a VPS converts a defensible personal-use exemption into a plausible CASA obligation, which is an annual four-figure cost and a recurring audit for a single-user app. Staying on device is worth real money here.
2. It contradicts the local-first architecture the whole jon-platform house is built on, and would make SQLiteData+CloudKit a sync channel for server-authored state rather than device-authored state.
3. It introduces credential custody, deployment, and monitoring for one user.

### Honest consequence

Morning stability is achieved by **materializing** the Edition, not by composing it early. Composing the tail has a visible cost, paid when Jon asks for it. That is the accepted trade.

### What would reverse this

Composition latency at real Stream volume exceeding roughly 60 seconds on a warm device. Measure at Gate 1. Mail and feed prep failing its trial doesn't reverse this: opening the app still catches up (§35).

---

## D2 — One designated ingesting device, plus convergent identity as a safety net.

*Amended 2026-12-29 by DECISIONS §45. The designated device composes the tail, polls Screened feeds and runs the Trash policies.
Every device reads its own Gmail and Listed feeds. Only Jon switches the designation, in Settings, so the automatic takeover in the
last paragraph is dropped. Not built yet.*

A `Settings → Integrations` value names the ingesting device. Non-ingesting devices read the synced result and may compose nothing. The iPad is the default.

This is belt and braces with D3: even if two devices ingest concurrently, convergent identity means they produce the same primary keys rather than duplicates. The designation exists to avoid duplicated LLM cost, not to avoid corruption.

If the designated device has not composed by a threshold, any device may take over and update the designation.

---

## D3 — ContentPiece identity is derived, not random.

`ContentPiece.id = UUIDv5(4577b834-26f2-58c0-bed6-e73143426dff, canonicalIdentityString)`

Canonical identity string, first available wins:

1. canonical URL after normalization (strip `utm_*`, `fbclid`, `ref`, fragment; lowercase host; strip trailing slash)
2. provider stable ID (`youtube:{videoID}`, `gmail:{rfc822MessageID}`)
3. RSS/Atom GUID when the feed marks it permanent
4. SHA-256 of normalized title + publisher + publication date

Two devices, or the same item arriving through two Streams, converge on one row without a merge operation. This is what makes conservative deduplication cheap and CloudKit-safe.

Artifacts keep random IDs and record their own provenance. Multiple Artifacts pointing at one ContentPiece is the normal and expected case for cross-Stream arrival.

---

## D4 — Normalized text is stored for every textual ContentPiece.

See `docs/IMPLEMENTATION-CONTRACT.md` §6. Text is not a payload and is not governed by the promise-based custody model, which continues to govern media, PDFs, and uploaded sole-source files.

---

## D5 — Edition is a materialized entity.

`Edition` and `EditionEntry` are real tables. Edition was previously modeled only as per-ContentPiece state, which cannot deliver morning stability, cannot answer "what did I see Tuesday," and leaves nowhere to record why a piece was surfaced.

`EditionEntry.rationale` is the sanctioned durable record of a surfacing decision. It satisfies the explanation requirement without opening a general evidence graph.

---

## D6 — CloudKit posture.

*Amended 2026-12-29 by DECISIONS §45. A ContentPiece syncs only once it's in Later, Library or an Edition, or has a Find or a
Personal Knowledge teaching, through a separate synced table. Sender corrections and routing rules sync, as DispositionPolicies and
DailyLinks do. Not built yet: `makeSyncEngine` still lists `ContentPiece` and none of the four settings.*

*Amended 2026-12-29 by DECISIONS §46. The separate table is `sharedContentPieces`. Signing out of iCloud, or switching accounts, never
deletes local data. A new device finishes its first download before it writes anything. A synced table's primary key is a UUID, derived
wherever two devices could make the same row, because the key becomes the CloudKit record name, which isn't encrypted. Not built yet:
`docs/efforts/archive/before-sync.md`.*

Cockpit owns its container, schema, and `makeSyncEngine`. Syncable: Streams, InterestAreas,
ContentPieces, Editions, EditionEntries, memberships, PersonalKnowledgeClaims and their explicit
Reader-teaching provenance, PendingFinds, DispositionPolicies, DailyLinks. DailyLinks (M6 S-t4)
are user-authored Today shortcuts. `lastVisitedAt` travels with the row, so a visit on one device
dims the link on the others. So does the optional `thumbnail` BLOB, a Jon-picked square JPEG capped
at 100 KB in `DailyLinkOperations`, which keeps the record well under CloudKit's limit. The table isn't in `makeSyncEngine` yet. Add it there before the
CloudKit sync gate is turned on. Its schema already fits (random UUID key, no uniqueness
constraints).

Not synced: Artifacts and raw source text (device-local evidence; regenerable), `StreamPollState` (per-device acquisition health — `health`, `lastReceivedAt`, and failure evidence — regenerable by the next poll), `normalizedText` for non-Library pieces, `LocalAvailability` (per-device by definition), `TodayAttention` (the device-local resolution marker for an Inbox observation; it does not alter Gmail), payload bytes pending the CloudKit Asset spike.

The Stream *record* syncs (the follow intent — name, publisher, Interest Area, Handling, Essential, follow state); the Stream's *poll health* does not. Removing a column from a synchronized table is a disallowed migration in SQLiteData 1.12, so poll health is placed in `StreamPollState` from the start rather than added to `streams` and later removed. This is settled before CloudKit sync is enabled, because enabling sync is what fixes the synced schema.

CloudKit record size limits are respected by keeping `normalizedText` in a child record rather than inline on ContentPiece.

---

## D7 — Gmail authorization is spiked in Phase 0, not Phase 3.

One day of work, before any Gmail feature exists:

1. Create the OAuth client, request `gmail.modify`.
2. Move the app from testing to production, unverified, under the personal-use exemption.
3. Complete the flow, store the refresh token.
4. **Let the first real Gmail operation answer whether the refresh token still works.**

Steps 1-3 are the expensive part and were completed on 2026-09-11. Step 4 no longer has a waiting period, and the reason is worth recording because the original wording caused one.

The seven-day refresh-token expiry is a property of **Testing** status, not of being unverified. Once a client is published to Production its refresh tokens have indefinite lifetime, subject only to ordinary revocation: the user revoking access, roughly six months of inactivity, a password change, or exceeding the per-client token cap. Reports of production tokens continuing to expire under the personal-use exemption are anecdotal and are not what Google documents.

So there is nothing to schedule and nothing to wait for. Access tokens last about an hour, so any Gmail call made later than that exercises the refresh path. The first slice that reads mail answers this for free, and answers it sooner than a dedicated check would, because it is doing the work anyway.

This does not soften the constraint that actually binds. Restricted Gmail scopes normally require full verification including a security assessment; avoiding that is exactly why D1 keeps all processing on device under the personal-use exemption. That is a different question from token lifetime and is unchanged.

If the token does die, evaluate IMAP with an app password as the transport before building Today. IMAP maps cleanly onto Leave / Archive / Trash through label manipulation and sidesteps restricted scopes entirely. Verify current app-password availability at that point.

Failing this spike changes Phase 3–5 substantially. Failing it in Phase 3 wastes a phase.

---

## Consequences

- Phase 0 now produces a schema and an OAuth answer, not only a set of distinctions.
- Composition cost and latency become measurable at Gate 1, which is when the server question can be reopened with evidence.
- Convergent identity removes a class of CloudKit race conditions before they can be written.

## Amends

`ARCHITECTURE.md` §3, §5. `docs/DECISIONS.md` §2, §5, §6. `docs/V1-SCOPE-AND-SEQUENCING.md` §2, §3.
