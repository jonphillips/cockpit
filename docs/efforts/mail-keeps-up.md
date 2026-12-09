# Effort — Mail keeps up

Status: Ready
Summary: Mail sync writes each message as soon as Gmail returns it, so a run cut off at 20 seconds keeps what it got. A message Cockpit already holds gets its labels re-read, not its whole body. A message Gmail no longer has stops holding the history cursor. Each run records where Mail's time went. No schema, sync, or sharing change.

Defect, not a decision change. [DECISIONS.md](../DECISIONS.md) §35 and §38 stand as written: one `MorningPrep`
operation, mail then feeds then on-device offer summaries, the 20-second unattended budget, no Gmail write unattended.
If a change here seems to need any of that to move, stop and raise a `question-for-architect`.

## Evidence (Jon, 2026-12-09)

Settings › Morning prep, after [refresh-finishes.md](archive/refresh-finishes.md) shipped stage times:

| Run | Mail | Feeds | Offer summaries |
| --- | --- | --- | --- |
| Background refresh 6:42 AM | Out of time · 22.6 s | Out of time · 0.0 s | Out of time · 0.0 s |
| Automation 6:50 AM | Out of time · 22.5 s | Out of time · 0.0 s | Out of time · 0.0 s |
| Background refresh 8:42 AM | Out of time · 24.3 s | Out of time · 0.0 s | Out of time · 0.0 s |
| Open 10:22 PM (Dec 8) | Updated | | |

The automation now answers, and every run leaves a row. Mail uses the whole budget, so feeds and summaries never
start. The last run that finished was an Open run, which has no budget. Three tries over two hours made no progress.
Jon: "morning prep is still taking too long."

## What's there now

1. **Nothing is written until everything is read.** `GmailInboxAPI.inboxChanges` lists history, then reads every
   changed message in full (`format=full`, six at a time) and returns them all at once. Only then does
   `GmailInboxIngestor.ingest` write them. A run cut off during the reads writes nothing, the history cursor
   stays where the last finished run left it, and the next run starts over from that cursor with even more mail. Under
   a budget, mail sync never catches up. Only an Open run, which has no budget, can clear the backlog.
2. **Every change is a full re-read.** History is listed with `labelId=INBOX`, so it returns every label change:
   each message Jon read on another device, and each one Cockpit marks read when he opens it (§28). Every changed
   message still in Primary, or in Promotions since the epoch, is fetched in full, re-normalized and rewritten, even
   though Cockpit already holds its body. A Gmail message's body never changes; only its labels do. The live client
   already has a labels-only read (`unreadStates`, `format=minimal`).
3. **A message Gmail no longer has holds the cursor.** A 404 from `messages.get` becomes a
   `GmailInboxMessageFailure`. `advanceCursorIfClean` then keeps the old cursor, so the next run reads the same
   range again, and so on until the history ID expires.
4. **"Out of time · 22.5 s" doesn't say where the time went.** It could be listing, reading, or writing, and the count
   of changes isn't recorded.

## Dispatch 1

### 1. Known messages get a labels-only read

In the delta path, split the changed message IDs that are in Primary or in Promotions since the epoch. A message whose
`stableProviderID` already has a Gmail Artifact gets a `format=minimal` read, and one write updates that Artifact's
`providerIsUnread` and, if it changed, its provenance's `inboxCategory`. It doesn't touch the ContentPiece,
normalized text, or classification. A message Cockpit doesn't hold yet gets the full read and full write it gets now.

### 2. Write as reads land

The ingestor's delta path drives the reads itself and commits each message in its own write as soon as its read
returns. It keeps the bounded window of six and reads newest first, in reverse history order. A run that's cancelled
partway keeps every message it already wrote. On the next run, item 1 turns those into labels-only reads, so each run
gets further than the last.

- Give `GmailInboxClient` the pieces this needs: the change set (history ID, the changed IDs with their category,
  departures) without bodies, a full read for one message, and a labels-only read. The shape is up to you. Offer
  Watch's use of `inboxChanges` (`OfferWatchFilterPolling`) doesn't change. The full-inbox path (`currentInbox`, no
  cursor yet) can stay as it is.
- The cursor still advances only after a clean, complete pass (`advanceCursorIfClean`), and the post-loop steps
  (reconciling unlinked Artifacts, departures, the unread-state backfill) still run only after the message loop
  finishes. A cancelled run skips them and leaves the cursor alone. That's correct, because the next run covers the
  same range.
- Check cancellation between reads and between writes, as now.

### 3. A message Gmail no longer has is a departure

A 404 on either read is not a failure. If Cockpit holds that message, clear it from Today as a departure, the same way
`reconcileDepartures` does. Either way it doesn't hold the cursor. Any other read error is still a failure that holds
the cursor.

### 4. Each run records where Mail's time went

`MorningPrepRun` gains an optional Mail breakdown: changes seen, full reads, labels-only reads, messages written,
failures, and the time spent listing, reading, and writing. Use optional fields, so records saved by an earlier build
still decode. The record stays device-local and holds no mail content (§35). The ingest reports its counts as it goes,
through an injected progress callback or something like it, so a run that runs out of time still records how far it
got. Settings' Mail detail adds one line, for example "120 changes · 18 new · 102 labels · 0 failed · list 1.2 s ·
read 14.8 s · write 2.1 s". Surface the breakdown through `MorningPrepClient.syncMail`. The wiring is yours.

### Tests (in-memory database and injected client, as in `GmailIngestionTests`; injected clock, as in `MorningPrepTests`)

- Labels only: a changed ID that Cockpit already holds gets a labels-only read and no full read. Its read state and
  category update. Its ContentPiece, normalized text, and classification are unchanged.
- New mail: a changed ID that Cockpit doesn't hold gets a full read and the full write it gets today. Existing
  ingestion tests stay green.
- Progress survives cancellation: when cancellation lands after some reads, the messages already read are committed,
  the cursor hasn't moved, and the post-loop steps didn't run. A second run over the same change set does labels-only
  reads for those messages and full reads for the rest.
- Order: full reads go newest first.
- 404: a vanished message Cockpit holds is cleared from Today. A vanished message Cockpit doesn't hold is ignored.
  Neither one holds the cursor. A 500 still does.
- Breakdown: a finished run and an out-of-time run both record their counts. A record encoded without the breakdown
  still decodes.

**Verification:** per `docs/verification.md`. Mail's real duration on Jon's mailbox can only be measured on the
device. Name it as an unverified risk in the PR.

## Device gate (Jon)

Leave the automation as it is for three mornings. Each morning, at least one unattended run before you open Cockpit
reaches Feeds, so Feeds isn't "Out of time · 0.0 s". If a run still runs out of time in Mail, the next run's Mail line
shows fewer new messages than the one before it. Note the Mail breakdown on the slowest run.

## Done when

The PR is green per `docs/verification.md`, the four changes and their tests are in, and closeout (ADR-0005 D16) adds
the gate above to `device-passes.md`.

## Not in this dispatch

- **Mail's share of the budget.** If Mail still takes the whole 20 seconds after this change, the next step is to cap
  Mail's share so feeds get a turn. That would amend §35's order, so it needs a decision. The breakdown will show
  whether it's needed.
- **Stopping exactly at 20 seconds.** A run currently overruns its deadline by 2 to 4 seconds while the cancelled stage
  unwinds. That's still inside what Shortcuts and background refresh allow. Revisit only if the breakdown shows the
  unwind is long.
- **An expired history cursor in the inbox path.** `GmailInboxIngestor` doesn't catch `expiredCursor`. Offer Watch
  does. After about a week without a finished sync, mail sync would fail every time. That's a separate defect, and
  it's in `open-questions.md`.
