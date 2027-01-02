# Device passes & held gates

Jon's checklist: real-device gates. **Not executor work; the executor never reads this file.**
When a gate clears, the architect or Jon deletes its line.

Device work belongs to Jon. Agents do not drive UI, simulator, or device. Pruned on 2026-12-12 by the
jon-platform device-pass triage (`docs/reviews/2026-12-12-device-pass-triage.md` there): only risk
gates stay, feel gates lapse into daily use, and files are the architect's (jon-platform
`agent-collaboration.md` § Device gates).

## Gates

- **M6 S-join device gate.** (risk) iPad, with Yes Chef from TestFlight. Send a real multi-recipe email to Yes Chef and save one recipe → its Find reads "Added to Yes Chef". Send another and kill Yes Chef before it picks it up → the Finds row offers Open Yes Chef Again and Return to Confirmed. Then decide the split-view race and ratify the boundary (run sheet 2.1, 2.4, 2.6). S-c4 follows this gate. Yes Chef's held *Cockpit Find handoff* is this same gate. ([slice plan](milestones/M6-gate5-find-handoff-slice-plan.md))
- **Background disposition (PR #122).** (risk) Xcode build, iPad. On a day with 10+ real offers, Trash all → every row clears at once and the progress and Undo bar settles to Dismiss. With Cockpit open for over an hour, Trash a message → no sign-in prompt or error (run sheet 3.1, 3.5). ([brief](milestones/archive/M6-background-disposition.md))
- **iphone S-i1:** Xcode build, iPhone. Sign in to Gmail → Settings › Offer alerts shows a device token. Swipe Cockpit away, then receive a paired alert and tap it → Cockpit cold-launches and opens the message. ([brief](efforts/archive/iphone.md))
- **Ten mornings:** Xcode build with #180 or later, iPad. Leave the 6:50 automation as it is for ten mornings, and each morning, before doing anything else in Cockpit, open Settings › Morning prep → an unattended run reads Ready (the bar is 8 of 10), the 6:50 Automation row reads Mail Synced with no "rolled back" on its writes lines, every write return is under 1 s, Feeds shows a nonzero time, and the Automation row finished or reads Joined with no Shortcuts "unknown error". One night, swipe Cockpit away before bed → the automation still runs. On two days → daytime runs labelled Updated appear. If any check fails, send the architect a screenshot of that row with its slow statements. (Folds morning-prep S-p1/S-p2, daytime-refresh, refresh-finishes, Mail keeps up D1, Mail's writes D2, and Mail's rows D3; [brief](efforts/archive/morning-prep-readers.md).)
- **offer-watch:** Xcode build on the iPad and iPhone; the architect is on the mini. The architect runs `offerwatch test` for each pairing → a test alert lands on each device. From the iPhone's Files, add an address you can send from to `jon-platform/Offer Watch/watched.txt`. Turn on a Focus, swipe Cockpit away on both devices, and email your Gmail from that address → within about two minutes a Time Sensitive alert arrives on both, through the Focus. Tap it on each → Cockpit cold-launches and opens the email. Remove the address line → no "Offer Watch needs attention" alert. (Folds S-w1b and shared-icloud-folder's iPhone edit; production APNs is under Held. [brief](efforts/offer-watch.md))
- **Stream editor crash (from M6 S-l2/S-l3):** Xcode build, iPad. Settings › Following: add a feed with a text field still focused and tap Follow → no crash. Rename a feed and tap Save → no crash. Remove the test feed. ([brief](milestones/archive/M6-listed-feeds.md))
- **offer-watch S-w2 filter trial (on or after 2026-12-13):** The architect runs `offerwatch report --days 14` on the mini and hands you `report.md` → fill in the `wanted?` column. The architect decides against the bar in the brief and records the counts (no mail text) in `docs/eval-log.md`. S-w3 opens only if it passes. ([brief](efforts/offer-watch.md) § Gate)
- **quick-look-speed Dispatch 1:** (risk) iPad in Xcode, run Cockpit Daily → Cockpit opens with data intact; tap five Today emails → no circle or zoom and no previous email first; Settings › Offer alerts → Sandbox. ([brief](efforts/archive/quick-look-speed.md))
- **quick-look-speed Dispatch 2:** (risk) On iPad, open the first Today email, wait a few seconds, and Archive it. Verify the next email appears complete with images; in Gmail, verify an unopened preloaded email remains unread. ([brief](efforts/archive/quick-look-speed.md))
- **bugs-that-bite-today Dispatch 1:** (risk) iPad: with a tail showing, enable Airplane Mode and tap Recompose Tail → an error appears and the tail remains. ([brief](efforts/archive/bugs-that-bite-today.md))
- **lost-answers-and-edits Dispatch 1:** (risk) iPad with 10 or more offers: tap Trash all and immediately go Home. Reopen after a minute → offers are gone from Today and Recent Trash lists all with Undo. Undo one → it returns to Gmail Inbox. ([brief](efforts/archive/lost-answers-and-edits.md))
- **before-sync Dispatch 1:** (risk) iPad: before updating, note a Later item, Library item, sender correction, sub-feed route and dismissed Feeds story. Install and open → all five remain, along with Daily Links and Trash policy switches. ([brief](efforts/archive/before-sync.md))
- **before-sync Dispatch 2:** (risk) Install the Dispatch 2 build on iPad. Part-read yesterday’s tail and dismiss one story → the remaining unread stories are visible. Tap Recompose Tail → unread pieces carry over, dismissed ones do not, and nothing appears twice. ([brief](efforts/archive/before-sync.md))
- **before-sync Dispatch 4:** (risk) On iPad and iPhone signed into Gmail, Archive a message on iPad and refresh iPhone → gone from Today. Undo on iPad and refresh iPhone → back on Today. ([brief](efforts/archive/before-sync.md))
- **M7 S-n1, S-n2, S-n3 (one PR):** (risk) iPad. Highlight a product in a newsletter, Keep as Find, then Send to New York List → confirm it appears in Bright Lights for this or the next stay. Check that the email selection menu offers the three actions, and that they still work on the second email you open in Process. ([M7](milestones/archive/M7-notes.md))
- **M7 S-n4:** (risk) iPad. Tap a link in a subscription newsletter and sign in once → after a relaunch, you are still signed in. With a newsletter set to Trash after reading, open its link and close the browser → the mail is still there until you leave it. ([M7](milestones/archive/M7-notes.md))
- **M7 S-n5:** (risk) iPad. On a page opened in the Cockpit browser, highlight something and tap Add Note, then highlight again and tap Keep as Find → both take the selection. ([M7](milestones/archive/M7-notes.md))
- **M7 S-n6:** (risk) iPad and Mac. First, at developer.apple.com → Identifiers → com.jonphillips.cockpit → iCloud, make sure iCloud Documents is on and iCloud.com.jonphillips.cockpit is ticked, then install the build. On the Mac, in the cockpit repo run install-mcp-helper, then claude mcp add --scope user cockpit ~/.local/bin/cockpit-mcp. On the iPad, Settings → turn on Share with chat assistants → Last export appears. Save a note on the iPad, then ask Claude on the Mac what you've noted about it → it quotes the note. Turn the switch off → Claude soon says there is no export. ([M7](milestones/archive/M7-notes.md))
- **capture-in-reach (one PR):** (feel) Xcode build, iPad then iPhone. Open a newsletter from Today → the right side has five or six icons, with Capture and, when the mail has a web address, a globe. Tap Capture → Add Note → you can type at once. Tap the globe → the page opens in Cockpit. Tap Notes in the sidebar → your notes, with New Note and Browse readable as words. Select a note → its newsletter opens beside it. With a keyboard attached, type in the Notes search field and press Delete → a letter goes, and the mail beside it is not archived. ([brief](efforts/archive/capture-in-reach.md))
- **one-line-capture Dispatch 1 (one PR):** (risk) iPad. In Cockpit's browser, highlight a linked name and tap Keep as Find → the link shows; pick Place and Keep. In Finds, select it → you see that line and its link, not the article, and the article isn't in Library. Do the same by highlighting a link in an email. ([brief](efforts/archive/one-line-capture.md))
- **one-line-capture Dispatch 2 (one PR):** (feel) iPad. Open "68 habits to pick up (or drop) in 2027" in Library → headings, links and pictures, with no "Give gift" or counts at the top. Check it in dark mode. ([brief](efforts/archive/one-line-capture.md))
- **one-line-capture Dispatch 3 (one PR):** (risk) iPad. On a restaurant Find, tap Send Place, pick the match, and choose Bright Lights → its Add sheet opens with that place. Repeat with Galavant. ([brief](efforts/archive/one-line-capture.md))
- **mark-up S1 (one PR):** (risk) iPad. Open a Feed Me issue → Capture → Mark Up → marks appear in place within about 20 seconds and the layout doesn't move. Change the text size → the marks are still on the right words. Check dark mode. ([brief](efforts/archive/mark-up.md))
- **mark-up S2 (one PR):** (feel) iPad. Tap a marked link → the card opens, not the page. Want one and Skip one → the first changes color, the second clears, and the wanted one is in Finds. ([brief](efforts/archive/mark-up.md))
- **mark-up S3 (one PR):** (risk) iPad and ChatGPT. Hand off three products → ChatGPT finds shops and says how sure it is → the answers appear in Finds under From Chat → Accept, then Send to New York List → the reminder has the shop address. ([brief](efforts/archive/mark-up.md))

## Held and setup

- **offer-watch-record-first, heartbeat half (the architect, on the mini).** Heartbeats aren't logged, so this
  needs a restart: after the morning heartbeat, `launchctl kickstart -k gui/$(id -u)/com.jonphillips.offerwatch`
  → `lastHeartbeatAt` in `state.json` is unchanged and no ledger message appears twice. The alert half passed
  from the ledger on 2026-12-12.
- **Production APNs delivery** (part of the offer-watch gate) needs a production-signed Cockpit, and an Xcode
  install uses the sandbox. It runs once Cockpit ships through TestFlight.

## Run sheet

The gates above as six sittings, rewritten 2026-12-12 against `main` at 0912f3f. Each step ends with the gates
it serves, and a gate clears once every step that names it passes. Report a sitting as "all pass", or give the
step numbers that didn't, with a screenshot. The architect then deletes the cleared lines in a plan PR.
Steps are paragraphs, not a list, so the scripts that count gates see only the gates above.

**Where things live:** Cockpit goes on the iPad and iPhone from Xcode, because it isn't on TestFlight. Yes Chef comes
from TestFlight: Cockpit opens `yeschef://`, which only the TestFlight build answers (an Xcode Yes Chef is
`yeschef-dev`). Offer Watch runs on the mini.

### 1 · The builds (about 10 minutes)

**1.1** In Xcode, from clean `main` at 0912f3f or later, run the Cockpit scheme on the iPad, then on the iPhone.
On the iPad, Yes Chef is the current TestFlight build. Settings › Morning prep on the iPad still says the 6:50
automation is set up (Shortcuts lists "Prepare Cockpit" at 6:50 with Ask Before Running off). *(every step below)*

### 2 · The iPad with Yes Chef (about 30 minutes)

**2.1** Open a real email with several recipes (Food is the likely section) → More › **Send to Yes Chef** → Yes Chef
opens on its review. Pick one recipe and save it, then switch back to Cockpit → Finds shows that Find as "Added to
Yes Chef", with no error and no second hop. *(S-join)*

**2.4** Send one more, and the moment Yes Chef appears, swipe up and flick it away in the app switcher. Back in
Cockpit, if Yes Chef hadn't picked it up → the Finds row says "Yes Chef hasn't picked up this referral yet." with
**Open Yes Chef Again** and **Return to Confirmed**. Try **Open Yes Chef Again** → it completes. If Yes Chef wins
every time (it handles the link at launch), say so: the strand detection has a core test. If a "Waiting for Yes Chef"
warning lingers after it resolves, note whether it reads sensibly. *(S-join)*

**2.6** A decision, not a check. With both apps on screen in Split View, Cockpit's **Return to Confirmed** can race
Yes Chef's pickup, so both apps own the referral. Yes Chef's fix is to claim the file by renaming it before staging.
Tell the architect "take the fix" (a Yes Chef dispatch) or "accept the window". *(S-join)*

### 3 · The iPad: offers (about 15 minutes, a day with 10 or more offers; after sitting 2)

**3.1** In an offer group with 10 or more offers: **Trash all N** → every row clears at once, and the progress bar
with **Undo** shows and settles to **Dismiss**. *(Background disposition)*

**3.5** Once, with Cockpit open for over an hour: **Trash** a message → it goes with no sign-in prompt or error.
*(Background disposition)*

**3.6** Settings › Following: add a feed with a text field still focused and tap **Follow** → no crash. Rename a feed
and tap **Save** → no crash. Remove the test feed. *(Stream editor crash)*

### 4 · The iPhone and alerts (about 20 minutes; the architect is on the mini)

**4.1** iPhone: sign in to Gmail if it asks. Settings › Offer alerts → APNs environment "Sandbox" and a device token.
*(iphone S-i1)*

**4.2** The architect runs `offerwatch test iPhone`, then `offerwatch test iPad` → a test alert lands on each device.
If one answers `BadDeviceToken`, the architect re-pairs it with the token 4.1 shows. *(offer-watch)*

**4.3** iPhone, Files › iCloud Drive › jon-platform › Offer Watch › `watched.txt`: add a line with an address you can
send from that isn't this Gmail account (your iCloud address, say). Save. After two minutes the architect confirms
the mini's mirror has it. *(offer-watch)*

**4.4** Turn on a Focus on the iPhone. Swipe Cockpit away on both devices. Send a short email from that address to
your Gmail → within about two minutes a Time Sensitive alert with its subject arrives on both devices, through the
Focus. Tap it on the iPhone → Cockpit cold-launches, says "Finding message…", then opens the email. Tap it on the
iPad → the same. Then delete the address line from `watched.txt` → no "Offer Watch needs attention" alert arrives.
*(offer-watch, iphone S-i1)*

### 5 · Ten mornings (starting the morning after sitting 1)

Use Cockpit normally and keep the 6:50 automation as it is. Each morning, before you do anything else in Cockpit,
open Settings › Morning prep and look at the newest rows. Rows from background refresh are labelled
"Backgroundrefresh".

**5.1** Each morning: one unattended run reads **Ready** (it finished before you opened Cockpit and reached Feeds),
and the Automation row finished or reads **Joined**. Shortcuts shows no "unknown error". Count the Ready mornings out
of ten: the bar is 8. For a morning that isn't Ready, open its row and note which stage it stopped in.
*(Ten mornings)*

**5.2** Each morning, open the 6:50 Automation row → Mail writes return in under 1 s, and Feeds shows a nonzero time.
If either fails, screenshot that row with its slow statements for the architect. *(Ten mornings)*

**5.3** One night, swipe Cockpit away before bed → the 6:50 automation still runs. If it never fires while locked,
tell the architect. *(Ten mornings)*

**5.4** On two of the days: Morning prep shows daytime background runs labelled **Updated**, and Today's line reads
"Updated at" a daytime time once one has run. Note roughly how many ran each day. *(Ten mornings)*

### 6 · Closing the filter trial (on or after 2026-12-13)

**6.1** The architect runs `offerwatch report --days 14` on the mini. Open
`~/Library/Application Support/OfferWatch/report.md` and fill in the `wanted?` column, then tell the architect.
As of 2026-12-09 there were 92 would-alert rows in 11 days, about 59 a week. 78 of the 126 "no" rows were model
errors, not judgments: 33 too large, 26 refused as unsafe, 19 over the context window. Check those for missed
offers too. *(offer-watch S-w2 filter trial)*
