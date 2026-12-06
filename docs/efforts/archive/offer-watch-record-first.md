# Effort — Offer Watch records each push before sending it

Status: Ready
Summary: Offer Watch saves a record of every push to `state.json` before it sends it, so a crash, a reboot or a restart by Mac Health can lose at most one alert but never repeat one, and Mac Health can then restart it.

Implements: [DECISIONS.md](../../DECISIONS.md) §39, inside [ADR-0003](../../ADR-0003-OFFER-WATCH-CLIENT.md)'s boundaries,
unchanged. No change to Cockpit's schema, CloudKit or the iPad app: `state.json` is the watcher's own local file. If
the slice seems to need more, stop and raise a `question-for-architect`.

## Why

jon-platform's Mac Health can now restart a stalled background worker once before it tells Jon, but only for a
worker that a restart can't make repeat anything outward. Offer Watch doesn't qualify today, so jon-platform left
its `offerwatch-poll` line report-only (jon-platform #258). `OfferWatchRunner.poll` saves `state.json` once, at the
end of the poll, after every send. If the process dies partway through a poll, the next run has forgotten every
message it already pushed during that poll and pushes each one again. That happens on a restart by Mac Health
(`launchctl kickstart -k`), a crash, a reboot or a power cut. The heartbeat and the status reports work the same way.

## Dispatch 1 — Write before send

One Cockpit PR, in `CockpitCore/Sources/OfferWatchSupport/` and its tests.

**The rule: no record, no send.** Every push Offer Watch sends to a device is first recorded in the state and saved
to `state.json`. If that save throws, the send doesn't happen. The poll throws as a transient failure, so the
runner's backoff retries it. Give `OfferWatchProcessor` and the filter route a way to save mid-poll, such as a `persist`
closure wired to `dependencies.saveState`. The final save at the end of the poll stays.

**Mail alerts, both routes** (the Watched route in `OfferWatchProcessor.poll`, and the filter route's `deliver` when
`filterAlerts` is on):
- Before the first device send, append the message's ledger entry with a new outcome, `sending`, and save.
- After the sends, replace that entry with the outcome the code records today (`sent`, `passive`, `undeliverable`),
  and save.
- **Credentials refused (403).** Today the message is left unrecorded so the next poll tries it again. Remove the
  `sending` entry and save, so that still holds.
- **A send that throws.** The Watched route rethrows today, so the next poll sends the message again, even to a
  device that already accepted it. If an earlier device accepted it, record it as delivered (`sent` or `passive`)
  and save, then rethrow. If none accepted it, remove the `sending` entry and save, then rethrow, so it's retried.
- **Left over from a run that died.** When the runner loads the state, every `sending` entry becomes a new
  outcome, `interrupted`, and a log line names the message ID. An interrupted message is never sent again: its ID
  is known, like any ledger entry. It counts toward the day's interrupting cap, since it may have reached a device.
  The heartbeat body adds `, N interrupted` when the last 24 hours have any. `offerwatch report` lists interrupted
  messages with their sender and subject.

**Heartbeat** (`sendHeartbeat`). Set `lastHeartbeatAt` and save before sending. If no device accepts it, restore
the previous value and save, so the next poll tries again, as it does today.

**Status reports.** These are the runner's `report(_:)` (except the unreadable-state report, which has no state it
can save), `reportModelUnavailable`, and the dead-token report. Set `lastStatusAt[kind]` and save before sending.
For dead tokens, the runner removes the dead pairings (`removePairings`) before sending the report about them. A
death between the two then can't make the next poll find the same dead token and report it again.

**What stays the same.** The ledger's 90-day retention, the cursor rules (a mid-poll save keeps the old history
cursor. A re-read skips known IDs, as the S-w2 test "re-reading doesn't produce a second row" pins), the daily cap,
APNs payloads, `offerwatch.json`, and the files' locations. `OfferWatchStore.save` already writes atomically.

**One-way step.** An older build can't decode `sending` or `interrupted`, so it would report unreadable state. Say
so in `Tools/offer-watch/SETUP.md`, beside the install steps, in one sentence: don't reinstall an older build over
this one's `state.json`.

**Tests** (`OfferWatchTests`, injected send, save, clock):
- At every mail send, the most recently saved state already holds that message as `sending`. Record the saved
  snapshots and the sends in one ordered log, and assert the order.
- **A run that dies mid-poll.** Make the second of two Watched messages' send end the run, then start a new run
  from the last saved state. Message 1 is `sent`, message 2 is `interrupted`, and neither is sent again.
- A failing save before a send means no send, and the poll throws.
- A 403 leaves no ledger entry, and the next poll sends that message.
- A throw after one device accepted records the message as delivered, and the next poll doesn't send it again. A
  throw before any device accepted leaves no entry, and the next poll sends it.
- The heartbeat is saved before it's sent. A heartbeat no device accepts restores `lastHeartbeatAt`. One that ends
  the run after its save isn't sent again that day.
- A status report is saved before it's sent. Dead pairings are removed before the dead-token report.
- The filter route with `filterAlerts: true` follows the same order, and with `false` it still can't send.
- `interrupted` counts toward the cap and appears in the heartbeat body and in `offerwatch report`.

**Verification:** per `docs/verification.md`. Restarting the live watcher is Jon's gate below.

## Device gate (Jon)

On the mini, run `Tools/offer-watch/install` from an up-to-date `main`. Then, at a moment when no alert is likely,
run `launchctl kickstart -k gui/$(id -u)/com.jonphillips.offerwatch`. Within five minutes, `state.json` is rewritten
and no push arrives that didn't arrive before. The next morning's heartbeat arrives once.

When this gate passes, jon-platform's `offer-watch-restart` brief is unblocked. That brief opts `offerwatch-poll` into
Mac Health's restart.

## Done when

The PR is green per `docs/verification.md`, the changes and tests above are in, and closeout runs (ADR-0005 D16)
and adds the gate above to `device-passes.md`.
