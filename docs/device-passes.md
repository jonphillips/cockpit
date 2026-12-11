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
- **Mail keeps up · Dispatch 1:** The Xcode build, iPhone or iPad. Leave the Morning prep automation unchanged for three mornings; before opening Cockpit each morning, check Settings › Morning prep → at least one unattended run reached Feeds; if Mail ran out of time, the next run shows fewer new messages; note Mail detail on the slowest run. ([brief](efforts/archive/mail-keeps-up.md))
- **Morning prep, Dispatch 1:** TestFlight, iPad. Leave the existing 6:50 Shortcuts automation in place for two mornings. Before opening Cockpit, Settings › Morning prep → the 6:50 Automation row reaches Feeds and Feeds is not “0.0 s”. Then open the slowest unattended row → Mail and Feeds write lines and slow statements are visible; send a screenshot to the architect. ([brief](efforts/archive/morning-prep-writes.md))

## Run sheet

The 24 lines above as eight sittings, written 2026-12-09 against `main` at 0f22945. Each step ends with the
lines it serves, and a line clears once every step that names it passes. Report a sitting as "all pass", or give the
step numbers that didn't, with a screenshot. The architect then deletes the cleared lines in a plan PR, with a
DONE-LOG note. Steps are paragraphs, not a list, so `jon-todo` counts only the lines above.

**Already checked on the mini, 2026-12-09, so skip them:** Offer Watch was installed from `main` on Dec 6, four
minutes after #158 merged, and nothing in it has changed since. Its LaunchAgent has run and written its ledger every
day since 2026-11-28. The S-w2 trial began 2026-11-29 with `filterAlerts` still `false`, and the model is judging
rows, so Apple Intelligence is on. iCloud Drive's top level has no *Offer Watch* folder. `watched.txt` sits in
`jon-platform/Offer Watch`, and the local mirror matches it. No "needs attention" report has ever been sent. Both
pairings, iPad and iPhone, are `sandbox`.

**Where things live:** Cockpit goes on the iPad and iPhone from Xcode, because it isn't on TestFlight. Yes Chef comes
from TestFlight: Cockpit opens `yeschef://`, which only the TestFlight build answers (an Xcode Yes Chef is
`yeschef-dev`). Offer Watch runs on the mini.

### 1 · The builds and the mini (about 15 minutes)

**1.1** In Xcode, from clean `main` at 0f22945 or later, run the Cockpit scheme on the iPad, then on the iPhone.
On the iPad, Yes Chef is the current TestFlight build. Settings › Morning prep on the iPad still says the 6:50
automation is set up (Shortcuts lists "Prepare Cockpit" at 6:50 with Ask Before Running off). *(every step below)*

**1.2** On the mini, at a time no alert is likely: `launchctl kickstart -k gui/$(id -u)/com.jonphillips.offerwatch`
→ within five minutes `~/Library/Application Support/OfferWatch/state.json` has a new modified time
(`ls -l` it), and no push arrives on either device that you've had before. The architect can run this for you on
the mini; you only watch the devices. *(offer-watch-record-first, offer-watch)*

### 2 · The iPad: Today and Process (about 35 minutes)

*The look*

**2.1** Today → the selected tab, the toolbar and the unread dots are amber, not blue. Long-press an email row, then
a Tail row ("From the Tail") → each has a context menu with the row's actions, and no row has a circled `…`.
*(Control conventions)*

**2.2** Today → a message from more than a week ago shows its date ("Nov 12"), one from earlier this week its
weekday, one from today its time. Process → the sidebar rows follow the same rule. *(row-dates)*

**2.3** Today, in the smallest landscape iPad window you use → the Feeds door, in the third column beside Food, Wine
and the offer doors, isn't clipped or stretched. *(S-l2/S-l3)*

*Sections and order*

**2.4** Today → a section with more than twenty messages shows twenty and "Show N more", and its count is the total.
The columns beside it aren't padded with empty space. Tap **Show N more** → the rest appear. *(today-process-navigation)*

**2.5** On a day with several Opinion newsletters: Today's Opinion header shows "By Newsletter", and the section
lists newsletters alphabetically by sender, each sender's issues together, newest first. Show N more continues the
same order. No other section's header has the order menu, and they read newest first.
*(opinion-by-newsletter, opinion-order-switch)*

**2.6** Process → the pills show each section with its count. Tap the Opinion pill → the list scrolls to the first
Opinion row without changing what's open. Open that row, then go to the next piece → it follows Today's order. The
open item's pill is highlighted. Archive the last item of a small section → its pill goes.
*(today-process-navigation, opinion-by-newsletter)*

**2.7** Today → Opinion's header → **By Date** → Opinion re-sorts newest first, and Show N more continues that way.
Process → Opinion rows are By Date, and Next follows Today's order. Quit Cockpit and relaunch → still By Date.
(Switch it back afterwards if you prefer; 6.3 checks the iPhone.) *(opinion-order-switch)*

*The quick look*

**2.8** Today → open the first email in a section with four or five rows. **Archive** → the sheet stays up and the
next email replaces it, with no down-and-up. **Trash** that one, then **Undo** in the sheet's toolbar → it's back on
Today, and the sheet stays where it is. Work to the end of the section → the last action closes the sheet on a Today
without that section. Do it once more in Opinion → it follows Opinion's current order. Open a Tail story and
**Dismiss** it → the sheet closes. *(quick-look-advance)*

*Message Info*

**2.9** Open one message from each of For you, Opinion, Offers and Transactional, and press ⌘I (or More › Message
Info) → each sheet names the routing input you'd expect. On one of them, More › **Move to section…** → another
section, then ⌘I → it says it's your rule. Move it back. *(message-info, first line)*

**2.10** Open three or four designed newsletters you know: a Substack, a Mailchimp sender, a retailer → each looks as
it did, with no missing design images. ⌘I → plausible tracker domains are listed. Note any image that went missing.
*(message-info, second line)*

### 3 · The iPad with Yes Chef (about 30 minutes)

Do this before sitting 4, whose Dismiss All would also dismiss a pending recipe Find.

**3.1** Open a real email with several recipes (Food is the likely section) → More › **Send to Yes Chef** → Yes Chef
opens on its review. Pick one recipe and save it, then switch back to Cockpit → Finds shows that Find as "Added to
Yes Chef", with no error and no second hop. *(S-join)*

**3.2** Open an email with no recipe in it → **Send to Yes Chef** → Yes Chef finds none. Switch back → the Find reads
"Declined by Yes Chef". *(S-join)*

**3.3** Send another recipe email, and in Yes Chef cancel the review without saving. Switch back → the Find is
Confirmed again, and **Send to Yes Chef** is offered. *(S-join)*

**3.4** Send one more, and the moment Yes Chef appears, swipe up and flick it away in the app switcher. Back in
Cockpit, if Yes Chef hadn't picked it up → the Finds row says "Yes Chef hasn't picked up this referral yet." with
**Open Yes Chef Again** and **Return to Confirmed**. Try **Open Yes Chef Again** → it completes. If Yes Chef wins
every time (it handles the link at launch), say so: the strand detection has a core test. If a "Waiting for Yes Chef"
warning lingers after it resolves, note whether it reads sensibly. *(S-join)*

**3.5** Trash the email from 3.1 in Cockpit → the Find still reads "Added to Yes Chef" with its source, and the recipe
is still in Yes Chef. *(S-join)*

**3.6** A decision, not a check. With both apps on screen in Split View, Cockpit's **Return to Confirmed** can race
Yes Chef's pickup, so both apps own the referral. Yes Chef's fix is to claim the file by renaming it before staging.
Tell the architect "take the fix" (a Yes Chef dispatch) or "accept the window". *(S-join)*

### 4 · The iPad: offers and Finds (about 25 minutes, a day with 10 or more offers)

**4.1** Note the Finds badge. Today → an offer door → **Review**. On a card that shows a Find, **Open email** and
**Trash** it from the Reader → back in review, the Finds badge has dropped by one. *(finds-tab)*

**4.2** In an offer group with 10 or more offers: **Keep** one card's Find, then **Trash all N** → every row clears
at once and the progress bar with **Undo** shows. Tap **Undo** while it's still running → the trashed ones come back,
and none that hadn't started were touched. *(Background disposition, offer-find-resolution)*

**4.3** Finds → the kept Find is under Saved, and the others from that group are back under Needs a decision after
the Undo. *(offer-find-resolution)*

**4.4** Back in that group, **Trash all** again and leave review straight away → Today shows the batch row with
**Undo**, and it settles to **Dismiss**. *(Background disposition)*

**4.5** Turn on Airplane Mode. Trash one email from a Today row's context menu → an alert shows over Today and the
row comes back. In a small offer group, **Trash all** → an alert shows over offer review and the rows come back. Turn
Airplane Mode off. *(Background disposition)*

**4.6** Finds → Needs a decision has no Finds from offers you've trashed or archived. **Show Dismissed** → they're
there; **Save** one → it moves to Saved. Note how many Finds are left under Needs a decision. Long-press a Finds row →
a context menu with its actions. *(offer-find-resolution, Control conventions)*

**4.7** Finds sits between Feeds and Later, its badge equals Needs a decision, and Settings has no Finds row. Each
row shows source · title and a date. Select one → that newsletter opens in the Reader beside the list.
*(finds-tab)*

**4.8** **Dismiss All** → the list empties, the badge clears; **Undo** → every Find is back. Only if you're happy
to dismiss what's left: **Dismiss All** again, **Save** one from Show Dismissed → Undo is gone. Otherwise skip that
half and say so. *(finds-tab)*

### 5 · The iPad: Feeds (about 15 minutes)

**5.1** Today → the Feeds door shows per-feed counts and the newest headline → tap it → Feeds tab, at All feeds.
*(S-l2/S-l3)*

**5.2** Tap an `nytimes.com` story → tell the architect whether it opened in the NYT app or Safari. Back in Cockpit the
row is dimmed. *(S-l2/S-l3)*

**5.3** Select a feed in the sidebar and scroll its list, switch to Today, then back → the same feed and scroll
position. *(S-l2/S-l3)*

**5.4** In the smallest landscape window, then in a narrow Split View → all seven tabs are reachable. At the narrow
width, the Feeds sidebar collapses to a pushed list, and choosing a feed pushes its stories. *(S-l2/S-l3)*

**5.5** Settings › Following: add a feed with a text field still focused and tap **Follow** → no crash. Rename a feed
and tap **Save** → no crash. Remove the test feed. *(S-l2/S-l3)*

**5.6** Feeds → All feeds → **Dismiss all**, then **Undo** → they're back. Dismiss all again → Today's Feeds door and
"Feeds N" on the index line are gone. *(S-l2/S-l3)*

### 6 · The iPhone and alerts (about 25 minutes)

**6.1** Every tab opens on content, with Finds in the tab bar or under More. Finds → a row pushes its newsletter.
Sign in to Gmail if it asks. Settings › Offer alerts → APNs environment "Sandbox" and a device token.
*(iphone S-i1, finds-tab)*

**6.2** On the mini (or ask the architect, who is on it):
`OFFERWATCH_APNS_KEY_ID=$(/usr/libexec/PlistBuddy -c 'Print :EnvironmentVariables:OFFERWATCH_APNS_KEY_ID' ~/Library/LaunchAgents/com.jonphillips.offerwatch.plist) OFFERWATCH_TEAM_ID=7MQEE539G9 offerwatch test iPhone`,
then the same with `iPad` → Apple answers 200 for each, and a test alert lands on each device. If one answers
`BadDeviceToken`, re-pair it with the token 6.1 shows: `offerwatch pair <name> <token> sandbox`.
*(offer-watch S-w1b, offer-watch)*

**6.3** Opinion on the iPhone is still By Newsletter, whatever the iPad says. *(opinion-order-switch)*

**6.4** iPhone, Files › iCloud Drive › jon-platform › Offer Watch › `watched.txt`: add a `# gate` line, and a line
with an address you can send from that isn't this Gmail account (your iCloud address, say). Save. After two minutes,
ask the architect to check the mini's mirror → it has both lines. *(shared-icloud-folder, offer-watch)*

**6.5** Turn on a Focus on the iPhone. Swipe Cockpit away on both devices. Send a short email from that address to
your Gmail → within about two minutes a Time Sensitive alert with its subject arrives on both devices, through the
Focus. Tap it on the iPhone → Cockpit cold-launches, says "Finding message…", then opens the email. Tap it on the
iPad → the same. Then delete the address line from `watched.txt` (keep or drop the `# gate` line) → no "Offer Watch
needs attention" alert arrives. *(offer-watch, iphone S-i1, shared-icloud-folder)*

### 7 · Ten mornings (starting the morning after sitting 1)

Use Cockpit normally and keep the 6:50 automation as it is. Each morning, before you do anything else in Cockpit,
open Settings › Morning prep and look at the newest rows. Rows from background refresh are labelled
"Backgroundrefresh".

**7.1** Each morning: one unattended run reads **Ready** (it finished before you opened Cockpit and reached Feeds),
and the Automation row finished or reads **Joined**. Shortcuts shows no "unknown error". Count the Ready mornings out
of ten: the bar is 8. For a morning that isn't Ready, open its row and note which stage it stopped in.
*(morning-prep S-p2, refresh-finishes, Mail keeps up)*

**7.2** Each morning, open the slowest unattended row → note its Mail time and Mail detail. If one ran out of time in
Mail, the next run's Mail line shows fewer new messages. If a background run before 7 AM came after the automation,
it reads "Already ready". *(Mail keeps up, refresh-finishes, morning-prep S-p2)*

**7.3** The iPad is locked and idle every night, and Cockpit is usually suspended or system-killed by morning. One
night, also swipe Cockpit away before bed → the 6:50 automation still runs. If it never fires while locked, tell the
architect. *(morning-prep S-p1)*

**7.4** On two of the days: Morning prep shows daytime background runs labelled **Updated**, and Today's line reads
"Updated at" a daytime time once one has run. Note roughly how many ran each day. Open Cockpit a few times a day →
the Open rows finish and show Mail's duration; note the slowest. *(daytime-refresh, refresh-finishes)*

**7.5** Once, with Cockpit open for over an hour: **Trash** a message → it goes with no sign-in prompt or error.
*(Background disposition)*

**7.6** Once, leave Cockpit open on Feeds past midnight → the day headers roll over (Today becomes Yesterday), and
stories older than seven days leave, without a relaunch. *(S-l2/S-l3)*

**7.7** The morning after 1.2, and the next: the Offer Watch heartbeat arrives once on each device, not twice.
*(offer-watch-record-first)*

### 8 · Closing the filter trial (on or after 2026-12-13)

**8.1** On the mini: `offerwatch report --days 14` → open `~/Library/Application Support/OfferWatch/report.md`
and fill in the `wanted?` column. Decide against the bar in [offer-watch.md](efforts/offer-watch.md) § Gate, and tell
the architect the counts (no mail text), who records them in `eval-log.md`. As of 2026-12-09 there were 92
would-alert rows in 11 days, about 59 a week. 78 of the 126 "no" rows are model errors, not judgments: 33 too
large, 26 refused as unsafe, 19 over the context window. Check those for missed offers too.
*(offer-watch S-w2 filter trial)*

### Can't run yet

**Production APNs delivery** (part of the offer-watch line) needs a production-signed Cockpit, and an Xcode install
uses the sandbox. It can run once Cockpit ships through TestFlight. Until then, the rest of the offer-watch line can
clear, and this part stays.
