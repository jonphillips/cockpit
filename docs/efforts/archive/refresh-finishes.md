# Effort — Refresh finishes

Status: Ready
Summary: Mail sync stops rescanning every unlinked email once per message, a Shortcuts or background run never waits past its own 20 seconds on a run already in progress, a background launch starts no Open run, and every run records when each stage started and ended so Settings shows where the time went. No schema, sync, or sharing change.

Defect, not a decision change. [DECISIONS.md](../../DECISIONS.md) §35 and §38 stand as written: one `MorningPrep`
operation, mail then feeds then on-device offer summaries, the 20-second unattended budget, no Gmail write and no
frontier call unattended. If a change here seems to need any of that to move, stop and raise a
`question-for-architect`.

## Evidence (Jon, 2026-12-08)

At 7:00 AM the Prepare Cockpit automation failed on the iPad with Shortcuts' "an unknown error occurred".
`PrepareCockpitIntent.perform()` can't throw, so the intent never answered: Shortcuts gave up on it.

Settings › Morning prep showed no Automation run at all, only **Open** runs at 9:07 PM, 6:37 AM and 7:00 AM, each
"Didn't finish" with Mail, Feeds and Offer summaries all "Didn't finish", so each run stopped inside the mail stage.
The 7:00 run still read "Didn't finish" at 7:24 with Cockpit open. Daytime background runs on Dec 7 finished within
their minute. Jon says that refreshes in general take so long he hesitates to use the app first.

## What's there now

1. **Mail sync rescans every unlinked email for every message.** `GmailInboxIngestor.ingest` writes each message in
   its own transaction, and that transaction calls `GmailStreamResolver.linkUnresolvedArtifacts(in:)`. That function
   fetches **every** Gmail Artifact with no Stream (most senders aren't followed, so the set only grows), decodes its
   provenance JSON, and calls `streamID(for:sender:in:)`, which fetches every Gmail Stream again. One sync therefore
   costs messages × unlinked Artifacts × a Streams query, all inside write transactions that hold the database's
   write lock, so Jon's own writes (Clear, Dismiss) wait behind it. The per-message call is redundant twice over:
   `recordArtifact` already resolves the new message's Stream, and `StreamOperations` already reconciles when a Gmail
   Stream is saved.
2. **A joining request waits without limit.** In `MorningPrep.run`, a request that finds a run in progress awaits
   that run's task. The 20-second budget only bounds a run the request starts itself, and an Open run has no budget,
   so the intent can wait on it until Shortcuts gives up. A joining request records no row of its own, which is why
   the 7:00 automation left no trace.
3. **A background launch can start an Open run.** The root view's launch `.task` (`CockpitApp.swift`) calls
   `morningPrep.run(.init(trigger: .open))` without checking that Cockpit is in the foreground. When Shortcuts or
   background refresh launches the app, its run can join that Open run.
4. **A run that didn't finish reads "Updated".** `status(for:)` labels by start time against the day's first open
   and never checks `endedAt` or `state`.
5. **A stopped run doesn't say where it stopped or how long each stage took.** The record saves after each stage
   ends, not when one starts, and records no times except `startedAt` and `endedAt`.

## Dispatch 1

### 1. Link unlinked mail once per sync, cheaply

- Remove the `linkUnresolvedArtifacts` call from the per-message transaction. Classifying the recorded message
  stays where it is.
- After the message loop, run one reconciliation pass in one write: link, then classify the ContentPieces it linked
  (as `StreamOperations` does). It stays as a safety net for Streams that arrive without passing through
  `StreamOperations` (CloudKit sync from another device).
- `linkUnresolvedArtifacts` fetches the Gmail Streams once per call, not once per Artifact. `streamID(for:sender:in:)`
  gains an overload, or a helper, that takes the already-fetched Streams. Matching rules don't change.

### 2. A joining unattended request keeps its own budget and leaves a row

When an `automation` or `backgroundRefresh` request finds a run in progress:

- it waits at most its own budget (`timeBudget`, or `unattendedBudget`). If the joined run finishes first, it returns
  that run's results as now;
- either way it saves a row of its own: trigger as requested, `outcome = .joined`, the joined run's id, and the stage
  results it saw (a stage the joined run hadn't finished when the budget ran out is `.outOfTime`);
- the follow-up rules (the policy pass, bypassing skipped fresh data) are unchanged.

`PrepareCockpitIntent` then answers "Cockpit couldn't finish" on a timed-out join, the same rule it applies now.
Settings labels a joined row **Joined** and its detail names the joined run's trigger and start time. A joined row
never counts as the ready run and never sets Today's line (it did no work, like `.alreadyReady`).

### 3. An Open run starts only in the foreground

An Open run starts when Cockpit arrives in the foreground (cold launch or return), once per arrival, and never on a
background launch. Put the decision in a small `CockpitCore` function the view calls with its scene phase, so it's
tested. The view mechanics are yours.

### 4. Didn't-finish runs say so

`status(for:)` gains a fifth case, `didntFinish`, for a run whose `state` is `.running` with no active task, or
`.interrupted`. Settings shows "Didn't finish". It comes before `updated` and `notReady`, but a run in progress
in this process shows as running, not as didn't finish.

### 5. Every run records its stage times

- `MorningPrepRun` gains an optional start and end time per stage (mail, policies, feeds, summaries). Optional
  fields, so records saved by an earlier build still decode. Device-local, as now (§35).
- Save the record when each stage **starts** as well as when it ends.
- Settings' row detail shows each stage's duration ("Mail · Synced · 42 messages · 3.1 s"). For a run that didn't
  finish it names the stage it stopped in and how long it had run ("Stopped in Mail after 2 min 10 s"), using the
  last saved stage start.

### Tests (injected clock and calendar, as in `MorningPrepTests`; in-memory database, as in `GmailIngestionTests`)

- Ingest: a sync of several messages runs the reconciliation pass once (count calls through a seam, or show it
  structurally), an unlinked Artifact whose Stream exists is linked and reclassified after the sync, and a new
  message from a followed sender still gets its Stream in its own write. Existing reconciliation tests stay green.
- Joining: an automation request joining a run that outlasts the budget returns at the budget with `.joined` and
  `.outOfTime` for unfinished stages; joining a run that finishes in time returns its results; both save exactly one
  joined row; a joined row is never the ready run and doesn't change `todayStatus`.
- The foreground rule: background launch → no Open run; foreground arrival → one.
- Labels: interrupted → didn't finish; running with no active task → didn't finish; running in progress → not didn't
  finish; the four existing cases unchanged.
- Stage times: each stage's start and end are recorded with the injected clock; a run stopped mid-stage keeps the
  stage's start and no end; a record encoded without the new fields decodes.

**Verification:** per `docs/verification.md`. Whether the automation now answers, and how long mail sync takes on
Jon's real mailbox, are device-only: name them as unverified risks in the PR.

## Device gate (Jon)

Leave the Shortcuts automation as it is for three mornings. Each morning Settings › Morning prep shows an
Automation row (finished, or Joined), and Shortcuts shows no "unknown error". Open Cockpit a few times a day: Open runs
finish, and their detail shows how long Mail took. Note the slowest Mail time you see.

## Done when

The PR is green per `docs/verification.md`, the five changes and their tests are in, and closeout runs (ADR-0005
D16) and adds the gate above to `device-passes.md`.

## Not in this dispatch

Letting Today's line read "Updated" once mail and feeds land while offer summaries finish behind it. Today's lists
already show new mail as it commits. Whether summaries are the part Jon waits on is what the stage times will show;
decide then.
