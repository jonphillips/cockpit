# Effort — Opinion is ordered by newsletter

Status: Dispatched
Summary: Today's Opinion section and Process's Opinion rows sort alphabetically by sender name, newest first within a sender, by one shared rule. Every other role stays newest first. No schema, sync, or sharing change.

Implements: [DECISIONS.md](../../DECISIONS.md) §40. Read it first. §24's roles and §37's twenty-then-More and Process
pills are unchanged. If a change here seems to need either to move, stop and raise a `question-for-architect`.

## What's there now

- `TodayRequest.fetch` sorts every row newest first (`arrivedAt` desc, then `id`). `TodayModel.sections` filters
  that list by role and keeps its order. `TodayModelTests` pins arrival order inside a role.
- `ReadingQueueOrdering.ordered` (`TodayReadingQueueRequest.swift`) sorts Process's queue by `role.sortOrder`, then
  `arrivedAt` desc, then `id`. `TodayReadingQueueModel.sections` groups that order by role.
- Today's row shows `TodayRequest.Row.sender`: `SenderDisplayName.make(from: creator ?? publisher)`.
  `TodayReadingQueueRequest.Row` has no `creator`. Gmail ingestion sets `creator` and `publisher` to the same From
  header, but don't rely on that.
- Other callers of `TodayRequest().fetch(db).rows` (`EmailTreatmentProcessor`, `OfferReviewRequest`,
  `PendingFindListRequest`, `GmailIngestion`) use it as a set or re-sort it themselves.

## Dispatch 1

### 1. The order belongs to the role

On `ContentRole` (`ContentRoleDomain.swift`), add `rowOrder`, an enum with `newestFirst` and `byNewsletter`.
`.opinion` returns `byNewsletter`; every other case returns `newestFirst`. Use an exhaustive switch, as `sortOrder`
does.

### 2. One comparator, used by both surfaces

Add one function in `CockpitCore` that orders two rows **of the same role** by the role's `rowOrder`, given each
row's newsletter name, `arrivedAt`, and `id`:

- `newestFirst`: `arrivedAt` desc, then `id.uuidString` asc (today's rule, unchanged).
- `byNewsletter`: newsletter name ascending, comparing with `.caseInsensitive` and `.diacriticInsensitive` (not
  locale-dependent, so tests are stable), then `arrivedAt` desc, then `id.uuidString` asc.

The newsletter name is `SenderDisplayName.make(from: creator ?? publisher)`, the same value Today shows.

### 3. Today

Apply the comparator per role in `TodayModel.sections`, after filtering a role's rows. **Leave `TodayRequest`'s own
sort alone**: it's one list across every role, and a role-dependent comparator over a mixed list isn't a consistent
ordering. Its other callers keep the order they get now.

Check what else in `TodayModel` (and the Today views) reads a role's rows in order: what's in the first twenty, what
More reveals, a selection that moves to the next row after Clear, columns balancing. Each must read
`sections`, not `content.rows`, so they all see the new order. Fix any that don't.

### 4. Process

Add `creator: String?` to `TodayReadingQueueRequest.Row`, filled from `piece.creator`, and a `newsletterName` computed
the same way as Today's. `ReadingQueueOrdering.ordered` keeps `role.sortOrder` first, then applies the comparator.
The sidebar label (`sourceLabel`, which prefers a followed Stream's name) doesn't change. Only the position does.

### Tests

- `ContentRole.rowOrder`: Opinion is `byNewsletter`, and every other case is `newestFirst`.
- The comparator: three Opinion senders arriving interleaved come out grouped alphabetically, newest first within
  each sender. `"matt"`/`"Matt"` and `"Gonzalez"`/`"González"` compare as the same name, then fall to date. When name and
  date both tie, the order falls to `id`. A sender with no display name (`SenderDisplayName` returns the address)
  sorts by that address.
- `TodayModel.sections`: Opinion is grouped by newsletter. Tech (or any other role) keeps arrival order, so the
  existing test still passes unchanged.
- `ReadingQueueOrdering.ordered`: roles stay in `sortOrder`. Within Opinion the order matches Today's for the same
  pieces, so build one fixture and assert both surfaces produce the same id sequence.

**Verification:** per `docs/verification.md`.

## Device gate (Jon)

On a day with several Opinion newsletters, Today's Opinion section lists them alphabetically by sender, with each
sender's issues together and newest first. Show N more continues the same order. In Process, the Opinion pill
lands on the first of those rows, and moving to the next piece follows the order Today shows. Other sections still read
newest first.

## Done when

The PR is green per `docs/verification.md`, the four changes and their tests are in, and closeout runs (ADR-0005 D16)
and adds the gate above to `device-passes.md`.
