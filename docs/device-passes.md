# Device passes & held gates

Jon's checklist: real-device gates. **Not executor work; the executor never reads this file.**
`NEXT_UP.md`'s **Owed** line points here. Moved from `NEXT_UP.md`'s Owed list on 2026-10-30
(jon-platform ADR-0005 D10). When a gate clears, delete it and note it in `DONE-LOG.md`.

Device work belongs to Jon. Agents do not drive UI, simulator, or device.

## Gates

- **M6 S-join device gate.** Complete the Cockpit ↔ Yes Chef real-email round trip, decline and
  dismiss paths, interrupted-receiver case, custody check, and split-view race review; ratify the
  boundary. See [`M6-gate5-find-handoff-slice-plan.md`](milestones/M6-gate5-find-handoff-slice-plan.md)
  §6. S-c4 follows this gate.
- **M6 S-l2/S-l3 device pass.** Verify universal-link routing, six-tab and split-width layout, tab
  selection and scroll retention, midnight rollover, and Today door height; include compact-width
  Feeds selection collapse behavior. Re-check the Stream editor crash fix: add a feed with a text
  field still focused and tap Follow, then rename a feed and tap Save, with no crash either time.
  Brief: [`archive/M6-listed-feeds.md`](milestones/archive/M6-listed-feeds.md).
- **Background disposition (PR #122).** Trash all on 10+ real offers clears immediately and the
  progress/Undo bar settles correctly; Undo mid-batch restores applied messages and leaves unstarted
  messages untouched, and leaving review carries Undo to Today; forced Gmail failure shows the alert
  over Today and Offer Review and returns failed rows; token reuse works across token expiry. Brief:
  [`archive/M6-background-disposition.md`](milestones/archive/M6-background-disposition.md).
- **Control conventions (cockpit PR 128).** Today's chrome and unread dots are amber on the iPad, and each row action the `…`
  used to hold is in the row's context menu on Today, the tail, and Finds. Brief:
  [`archive/control-conventions-conformance.md`](efforts/archive/control-conventions-conformance.md).
- **morning-prep, S-p1:** Jon tests the Prepare Cockpit Time of Day automation with the iPad locked and idle, Cockpit suspended, and Cockpit system-killed; Settings › Morning prep shows the outcomes. ([brief](efforts/archive/morning-prep.md))
- **morning-prep, S-p2:** Run the 10-morning trial: set the 6:50 Shortcuts automation, use Cockpit normally, and check whether at least 8 of 10 mornings show Ready in Settings › Morning prep. If a background run lands before 7 AM after the automation has prepared Today, confirm Settings records it as “Already ready” (since daytime refresh, that's rare: the next request after 5:30 is for 7:30). At compact width, confirm the weekday and date stay readable and the status line gives way if it crowds them. ([brief](efforts/archive/morning-prep.md))
- **offer-watch:** Jon verifies delivered alerts, Focus behavior, cold-launch tap routing, development and production APNs delivery, live LaunchAgent operation, and iCloud Drive watched.txt access. ([brief](efforts/offer-watch.md))
- **iphone S-i1:** Install on iPhone; confirm each tab opens on content; complete Gmail sign-in; enable Offer alerts and confirm a token appears; receive a paired alert and tap it from a cold launch to open the message. ([brief](efforts/archive/iphone.md))
- **offer-watch S-w1b:** Jon runs offerwatch test against each pairing and confirms delivery. ([brief](efforts/offer-watch.md))
- **offer-watch S-w2 filter trial:** On the Mac, turn on Apple Intelligence and run the S-w2 build with `filterAlerts` left `false` for two weeks. Then run `offerwatch report`, fill in the `wanted?` column, decide against the brief's bar, and record the numbers (no mail text) in `docs/eval-log.md`. S-w3 opens only if it passes. ([brief](efforts/offer-watch.md) § Gate)
- **shared-icloud-folder Dispatch 1:** In Finder on the Mac, iCloud Drive's top level has no *Offer Watch* folder and `jon-platform/Offer Watch` holds `watched.txt` (allow Offer Watch's iCloud Drive prompt if macOS asks); add a `# gate` line to that file from the iPhone's Files and confirm, after the next poll, that the Mac's mirror (`~/Library/Application Support/OfferWatch/watched.txt`) has it; no "Offer Watch needs attention" alert about the watched list arrives. ([brief](efforts/archive/shared-icloud-folder.md) § Device gate)
- **row-dates Dispatch 1:** On Today, verify an older-than-a-week message shows its date, a message from earlier this week shows its weekday, and a message from today shows its time. On Process, verify the sidebar rows follow the same rule. ([brief](efforts/archive/row-dates.md))
- **offer-find-resolution:** Settings › Finds: verify off-Today offer proposals appear under Dismissed and Save moves one to Saved. In offer review, keep one Find, Trash all, then Undo; verify the unkept Finds leave and return to Needs a decision. Note the remaining Needs a decision count. ([brief](efforts/archive/offer-find-resolution.md))
- **finds-tab Dispatch 1:** On device, verify tab position and iPhone More overflow, live badge changes, source/title/date and Reader behavior, and Dismiss All plus Undo. ([brief](efforts/archive/finds-tab.md))
- **today-process-navigation:** Today sections show twenty rows then Show N more, and columns balance to the collapsed size; Process pills show live section counts, scroll without changing selection, highlight the open item’s section, and disappear when a section empties. ([brief](efforts/archive/today-process-navigation.md))
- **daytime-refresh Dispatch 1:** Use Cockpit normally for two days without changing the Shortcuts automation. Settings › Morning prep should show daytime background runs labelled Updated, and Today's line should read Updated at a daytime time once one has run. iPadOS may run less often than every two hours; note roughly how many ran each day. ([brief](efforts/archive/daytime-refresh.md))
- **offer-watch-record-first Dispatch 1:** On the mini, run Tools/offer-watch/install from an up-to-date main, kickstart the LaunchAgent when no alert is likely, confirm no duplicate push arrives, and confirm the next morning heartbeat arrives once. ([brief](efforts/archive/offer-watch-record-first.md))
- **refresh-finishes Dispatch 1:** Leave the Shortcuts automation unchanged for three mornings. Confirm each Settings Morning prep Automation row is Finished or Joined and Shortcuts reports no unknown error. Open Cockpit a few times daily, confirm Open runs finish and show Mail duration, and note the slowest Mail time. ([brief](efforts/archive/refresh-finishes.md))
- **opinion-by-newsletter Dispatch 1:** On a day with several Opinion newsletters, Today’s Opinion section lists them alphabetically by sender, with each sender’s issues together and newest first. Show N more continues the same order. In Process, the Opinion pill lands on the first of those rows, and moving to the next piece follows the order Today shows. Other sections still read newest first. ([brief](efforts/archive/opinion-by-newsletter.md))
- **quick-look-advance Dispatch 1:** From Today, open the first email in a section with four or five rows. Archive it: the sheet stays up and the next email replaces it, with no down-and-up. Trash that one, then Undo from the sheet's toolbar: the trashed email comes back on Today and the sheet stays where it is. Work to the end of the section: the last action closes the sheet on a Today without that section. Repeat once in Opinion to confirm it follows newsletter order. Open a Tail story and Dismiss it: the sheet closes as before. ([brief](efforts/archive/quick-look-advance.md))
- **message-info:** Open one message from For you, Opinion, Offers, and Transactional; choose Message Info → each sheet names the expected routing input, and the moved message says it uses your rule. ([brief](efforts/archive/message-info.md))
- **message-info:** Open designed newsletters from Substack, Mailchimp, and a retailer → design images remain, and Message Info lists plausible blocked tracker domains; note any missing image. ([brief](efforts/archive/message-info.md))
- **opinion-order-switch Dispatch 1:** On device, Today: choose By Date → Opinion is newest first; Show more adds rows in that order; other section headers have no order menu. Open Process → Opinion rows use By Date and Next opens the next row in Today order. Relaunch → By Date remains selected. Second device → By Newsletter is selected by default. ([brief](efforts/archive/opinion-order-switch.md))
- **Mail keeps up · Dispatch 1:** TestFlight, iPhone or iPad. Leave the Morning prep automation unchanged for three mornings; before opening Cockpit each morning, check Settings › Morning prep → at least one unattended run reached Feeds; if Mail ran out of time, the next run shows fewer new messages; note Mail detail on the slowest run. ([brief](efforts/archive/mail-keeps-up.md))
