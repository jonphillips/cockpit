# Done log

History, newest first. The PR that completes a dispatch adds an entry naming its branch
(jon-platform ADR-0005 D5). No dispatch reads this file.

History before 2026-09-29 lives in the milestone ledgers (`docs/milestones/`), the
`docs/handoff-*-report.md` files, and merged PRs.

## 2026-12-31 — Capture within reach (`effort/capture-within-reach`)

- **Result:** The reader toolbar now has one Capture menu and a visible Open on Web button, Notes is a tab that starts notes and the browser, and senders show as names.
- **Verification:** Ran against 178ccd6 (pushed to origin/effort/capture-within-reach). Passed: scripts/verify; swift test --package-path CockpitMCP; swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none.
- **Waits:** polls not counted for Sonnet; 48 requests, 4.4M input
- **Owed:** capture-in-reach (one PR)'s device gate, in [device-passes.md](device-passes.md).

## 2026-12-31 — Tests stop racing the real clock (`effort/tests-off-the-real-clock`)

- **Result:** Injected one clock for MorningPrep deadline reads and sleeps, made the Edition timeout controllable in its regression test, and removed real-time waits from the dispatch tests.
- **Verification:** Ran against aa35d2a (pushed to origin/effort/tests-off-the-real-clock). Passed: swift test --package-path CockpitMCP; swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. scripts/verify passed: lint/build, 728 CockpitCore tests, 10 CockpitMCP tests; fast-clock probe passed all 32 MorningPrep tests.
- **Waits:** 10 polls (0 short), 0.8M of 6.0M input

## 2026-12-31 — M7 S-n6 — Chat assistants read notes, Finds and Personal Knowledge (`m7/s-n6-chat-read`)

- **Result:** Settings gains Share with chat assistants; while it's on the app writes an export to iCloud Drive, and the new CockpitMCP helper offers find_notes, list_finds and list_personal_knowledge, read-only.
- **Verification:** Ran against f28e102 (pushed to origin/m7/s-n6-chat-read). Passed: scripts/verify; swift test --package-path CockpitMCP; swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore --skip-build; swift test --package-path CockpitCore --skip-build --filter ChatShareModelTests|MorningPrepTests; swift test --package-path CockpitCore --filter ChatShareModelTests. Failed: none. 724 CockpitCore tests and 10 CockpitMCP tests. App and test targets compiled, lint passed. No simulator or device driving; iCloud Drive, the helper's access to the container and the background write are unverified.
- **Waits:** no Codex transcript for this branch
- **Owed:** M7 S-n6's device gate, in [device-passes.md](device-passes.md).

## 2026-12-31 — M7 S-n4, S-n5 — Cockpit’s browser and capture (`m7/s-n4-browser`)

- **Result:** Web links in mail, Open Original and Open on Web open in Cockpit’s own browser, and Library has Browse. On a page, Add Note, Keep as Find, Teach Cockpit and Keep Page use the Reader’s operations; a kept page goes to Library and stays out of Today, Process and Editions.
- **Verification:** Ran against c7afe80 (pushed to origin/m7/s-n4-browser). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. 694 CockpitCore tests. No simulator or device driving.
- **Waits:** no Codex transcript for this branch
- **Owed:** M7 S-n4, S-n5 (one PR)'s device gate, in [device-passes.md](device-passes.md).

## 2026-12-31 — Notes from a highlight, and a New York list (`effort/notes-from-a-highlight-and-a-new`)

- **Result:** Added synced notes and Reader passage actions, with a device-selected Reminders list for Finds.
- **Verification:** Ran against d7aa2ab (pushed to origin/effort/notes-from-a-highlight-and-a-new). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. App and test targets compiled, lint passed, 656 core tests passed. Native WebKit selection and CloudKit and EventKit behavior await the device pass.
- **Waits:** 6 polls (0 short), 0.7M of 7.5M input
- **Owed:** M7 S-n1, S-n2, S-n3 (one PR)'s device gate, in [device-passes.md](device-passes.md).

## 2026-12-30 — Safe to sync: putting a piece back during a send (`effort/before-sync`)

- **Result:** Added the Later restoration regression and control tests for the SQLiteData patch merged in jon-platform #422. The regression uses the existing timing helper, so a delayed send can miss the race.
- **Verification:** Ran against 9eaa2de (pushed to origin/effort/before-sync). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore --filter HuntDispatchTests/puttingAPieceBackInLaterDuringASendKeepsItInICloud. Failed: none. 647 tests passed; build and lint passed. Real iCloud behavior remains unverified.
- **Waits:** 15 polls (0 short), 1.0M of 6.9M input

## 2026-12-30 — Safe to sync: no doubles, and mail that comes back · Dispatch 4 (`effort/before-sync`)

- **Result:** Derived Stream and offer Find identities, reconciled concurrent corrections, and restored returned Gmail messages without overriding Clear or triggering Trash.
- **Verification:** Ran against bd9e40e (pushed to origin/effort/before-sync). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. 645 Swift tests passed; app builds and strict lint passed. Real iCloud and Gmail behavior remain unverified.
- **Waits:** 4 polls (0 short), 0.5M of 6.3M input
- **Owed:** before-sync Dispatch 4's device gate, in [device-passes.md](device-passes.md).

## 2026-12-30 — Safe to sync: one device composes, and a new device waits · Dispatch 3 (`effort/before-sync`)

- **Result:** Designated one composing device, gated startup on the first download, and preserved local data when the iCloud account changes. Policy sweeps respect ownership and receipt time; explicit Find confirmations retain their authority.
- **Verification:** Ran against c8aa4e9 (pushed to origin/effort/before-sync). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. 619 CockpitCore tests passed; strict lint, app build and test build passed. Real iCloud account changes and first download remain unverified. No device pass is owed while sync is off.
- **Waits:** 62 polls (7 short), 7.2M of 17.3M input

## 2026-12-29 — Safe to sync: the Edition survives a second device · Dispatch 2 (`effort/before-sync`)

- **Result:** Edition planning now carries eligible stories across devices, reconciles entry identities in place, and propagates explicit resolutions.
- **Verification:** Ran against 8efc6d9 (pushed to origin/effort/before-sync). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. 603 CockpitCore tests passed. Real iCloud and migration against Jon’s rows remain unverified.
- **Waits:** 5 polls (0 short), 0.5M of 5.3M input
- **Owed:** before-sync Dispatch 2's device gate, in [device-passes.md](device-passes.md).

## 2026-12-29 — Safe to sync: what syncs (`effort/before-sync`)

- **Result:** Retained pieces now sync through a separate projection. Explicit settings use derived IDs, sender corrections reclassify local mail, and Listed marks preserve dismissals.
- **Verification:** Ran against 63d8192 (pushed to origin/effort/before-sync). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. 586 package tests passed; lint, app build and test build passed. Real iCloud and migrations against Jon’s rows remain unverified.
- **Waits:** 3 polls (0 short), 0.4M of 9.4M input
- **Owed:** before-sync Dispatch 1's device gate, in [device-passes.md](device-passes.md).

## 2026-12-29 — Jon's edits stay, and polling stops rewriting (`effort/lost-answers-and-edits`)

- **Result:** Preserve explicit primary corrections, merge stream edits by field, and skip unchanged feed writes.
- **Verification:** Ran against 1a571e4 (pushed to origin/effort/lost-answers-and-edits). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none.
- **Waits:** 6 polls (0 short), 0.5M of 4.4M input

## 2026-12-29 — Recover Gmail answers that never arrive (`effort/lost-answers-and-edits`)

- **Result:** Gmail dispositions retain attempts until reconciliation and replies check Sent before offering an explicit resend. Background time protects batches, Undo, series trash and replies.
- **Verification:** Ran against 9e96569 (pushed to origin/effort/lost-answers-and-edits). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. 560 core tests passed; app and test builds and lint passed. Real iOS suspension and Gmail SENT labeling remain unverified.
- **Waits:** 8 polls (0 short), 0.7M of 6.4M input
- **Owed:** lost-answers-and-edits Dispatch 1's device gate, in [device-passes.md](device-passes.md).

## 2026-12-29 — The reader recovers cleanly · Dispatch 2 (`effort/bugs-that-bite-today`)

- **Result:** Email pages stop after repeated active-process termination, and a fresh opening resets recovery. Text-size changes reload unfinished pages, and quick-look opening and leave decisions now have core tests.
- **Verification:** Ran against d8861bf (pushed to origin/effort/bugs-that-bite-today). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. 548 core tests passed. Step 6 was checked by reading the live web-view code. A real web-process crash remains unverified.
- **Waits:** 15 polls (0 short), 1.1M of 4.9M input

## 2026-12-29 — Mail and the Edition stop losing things (`effort/bugs-that-bite-today`)

- **Result:** Preserved Editions during recomposition, continued Trash policies past individual failures, and retried uncertain Gmail departures.
- **Verification:** Ran against 6eddb9f (pushed to origin/effort/bugs-that-bite-today). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. 541 CockpitCore tests passed; live Gmail beyond 500 messages remains unverified.
- **Waits:** 6 polls (0 short), 0.7M of 7.5M input
- **Owed:** bugs-that-bite-today Dispatch 1's device gate, in [device-passes.md](device-passes.md).

## 2026-12-29 — The next email is already there (`effort/quick-look-speed`)

- **Result:** Today loads one email in a spare web view and trades completed matching pages. Loading ahead leaves read state and provider state untouched.
- **Verification:** Ran against 8a131ec (pushed to origin/effort/quick-look-speed). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. 521 core tests; app and test builds and lint passed.
- **Waits:** 5 polls (0 short), 0.5M of 6.9M input
- **Owed:** quick-look-speed Dispatch 2's device gate, in [device-passes.md](device-passes.md).

## 2026-12-29 — Emails open at once from Today (`effort/quick-look-speed`)

- **Result:** Today opens quick look without a zoom transition, starts held HTML preparation on tap off the main actor, and caches ordering until inputs change. Cockpit Daily uses optimized builds with sandbox push.
- **Verification:** Ran against 62a636e (NOT pushed: origin/effort/quick-look-speed is at 88d729a). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. 515 core tests passed; Daily generic iOS build passed with CockpitCore and SwiftSoup at -O and sandbox in the built plist. Device presentation remains unverified.
- **Waits:** 6 polls (0 short), 0.5M of 4.9M input
- **Owed:** quick-look-speed Dispatch 1's device gate, in [device-passes.md](device-passes.md).

## 2026-12-22 — Owed device passes become tests where no device is needed (`effort/gates-to-tests`)

- **Result:** Claims that need no device are now core tests, and the gates shrink to match; no app code changed. M6 S-join (run sheet 2.2, 2.3, 2.5) is covered by FindReferralResolutionTests.swift lines 225, 239 and 255; step 2.5 goes whole, because Cockpit's trash path never touches Yes Chef's recipe. Background disposition (3.1, 3.3, 3.4) is covered by GmailDispositionQueueTests.swift:69, OfferReviewTests.swift lines 207 and 238, and GmailDispositionTests.swift:251. offer-find-resolution (3.1 Keep, 3.2) is covered by OfferReviewTests.swift:265 and its line is gone. The Stream editor crash line stays: its cause was a view binding, which needs a UI test.
- **Verification:** Ran against e8946f4 (NOT pushed: no upstream branch). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. 512 CockpitCore tests passed. CockpitTests were compiled, not run. View bindings for row labels, batch buttons and alerts are not asserted.

## 2026-12-21 — Verify in tiers (`effort/verify-in-tiers`)

- **Result:** Added compile-and-lint and diff-selected verification scripts, with full nightly coverage and fixture tests.
- **Verification:** Ran against 9fc9f41 (pushed to origin/effort/verify-in-tiers). Passed: swift test --package-path CockpitCore; scripts/check-drift.sh; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. Both Bash fixture runs passed; full verification passed with 504 CockpitCore tests. CockpitTests were compiled, not run, per AGENTS.md. No device gate.

## 2026-12-14 — Mail finds its rows by index, and screens refresh from a reader (`effort/mail-finds-its-rows-by-index-and`)

- **Result:** Added indexed, projected Mail artifact lookups; ten-message commits; recorded rollback diagnostics; and constant-region reader observations for all CockpitCore fetch requests.
- **Verification:** Ran against 4faf269 (pushed to origin/effort/mail-finds-its-rows-by-index-and). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; swift test --package-path CockpitCore; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore --filter declaredTablesCoverSelectedRegions. Failed: none. 502 CockpitCore tests, strict lint, iOS build, and test-target build passed; device timing remains for Jon.
- **Owed:** This slice's device gate, in [device-passes.md](device-passes.md).

## 2026-12-12 — Plan: Device passes pruned by the triage (`plan/device-pass-triage`)

- **Result:** `device-passes.md` goes from 25 owed gates to 8, plus 2 held, applying the Cockpit section of
  jon-platform's `docs/reviews/2026-12-12-device-pass-triage.md`. The run sheet is rewritten as six sittings at 0912f3f.
- **Lapsed (feel; daily use covers them, and Jon reports what looks wrong):** M6 S-l2/S-l3 (its Stream editor
  crash re-check stays as its own gate), Control conventions, row-dates, today-process-navigation,
  opinion-by-newsletter, quick-look-advance, both message-info lines, opinion-order-switch, finds-tab.
- **Folded:** morning-prep S-p1 and S-p2, daytime-refresh, refresh-finishes, Mail keeps up D1, and Mail's writes D2
  into one Ten mornings gate, which keeps D2's bar (Mail writes return under 1 s, Feeds nonzero) and needs a
  build at 0912f3f or later. offer-watch S-w1b and shared-icloud-folder's iPhone edit fold into offer-watch.
  offer-find-resolution keeps only its Undo of kept Finds, and iphone S-i1 keeps only sign-in and the cold-launch alert.
- **Files, checked by the architect on the mini:** shared-icloud-folder's layout and mirror passed on 2026-12-09
  (run sheet note). The alert half of offer-watch-record-first passed: the ledger has 1,686 rows and no message twice,
  including a watched-sender alert sent once on 2026-12-10, after the Dec 6 reinstall. Heartbeats aren't logged, so
  the heartbeat half moves under Held as a restart check for the architect.

## 2026-12-12 — Mail’s writes stop re-running every screen · Dispatch 2 (`effort/mail-s-writes-stop-re-running-ev`)

- **Result:** Screen and routing fetches use a narrow artifacts projection; one local covering index and regression coverage keep message bodies out of screen reads.
- **Verification:** Ran against 90d4e39 (NOT pushed: no upstream branch). Passed: swift test --package-path CockpitCore --filter GmailIngestionTests; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore; swift test --package-path CockpitCore --filter MorningPrepTests. Failed: none. 498 CockpitCore tests passed; strict SwiftLint passed; iOS build passed; iOS Simulator build-for-testing passed.
- **Owed:** This slice's device gate, in [device-passes.md](device-passes.md).

## 2026-12-12 — Plan: Mail's writes stop re-running every screen (`plan/morning-prep-observations`)

- **Result:** Morning prep Dispatch 1's device gate answered its question and failed its bar. The 8:36 background
  run's one Mail commit waited 0.0 s, worked 0.9 s, and took 18.4 s to return, and Feeds got 0.0 s. Its slow
  statements were all screen queries reading every `artifacts` column, email bodies included, which SQLiteData's
  `@Fetch` re-runs on the writer before a write returns. That line leaves `device-passes.md`; Dispatch 2
  ([brief](efforts/archive/morning-prep-observations.md)) brings its own gate.

## 2026-12-11 — Morning prep stops waiting on the database (`effort/morning-prep-stops-waiting-on-th`)

- **Result:** SQLiteData now commits sync-off pending changes with the originating write. Mail reads six messages at a time and batches landed writes with per-message savepoints, stops after 12 seconds of an unattended budget, and records Mail/Feeds write timing and slow SQL in Settings.
- **Verification:** Ran against 5070065 (pushed to origin/effort/morning-prep-stops-waiting-on-th). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; swift test --package-path CockpitCore. Failed: none. 492 CockpitCore tests passed; strict SwiftLint and both required iOS build checks passed. SQLiteData 1.13.0 adds metadatabase migrations; a Debug build opened on 1.13.0 cannot be downgraded to 1.12.0 without an assertion.
- **Owed:** This slice's device gate, in [device-passes.md](device-passes.md).

## 2026-12-09 — Device passes as a run sheet (`plan/device-pass-run-sheet`)

- **Result:** `device-passes.md` gains a run sheet: the 24 lines as eight sittings (the builds and the mini, Today
  and Process, Yes Chef, offers and Finds, Feeds, the iPhone and alerts, ten mornings, closing the filter trial), each
  step naming the lines it serves. No line left the gates, because none has passed in full. The Mail keeps up line
  said TestFlight, but Cockpit installs from Xcode, so it now says the Xcode build. Production APNs delivery can't
  run until Cockpit ships through TestFlight, so the run sheet marks it as not yet runnable.
- **Verification:** read on the mini, 2026-12-09: Offer Watch's binary dates from #158's merge, its LaunchAgent is
  loaded, and its ledger has rows every day since 2026-11-29 (so the S-w2 trial is running and the model judges). No
  top-level *Offer Watch* folder exists, the `watched.txt` mirror matches iCloud, no status report has been sent, and
  both pairings are `sandbox`. Each step's labels were checked against `CockpitApp` at 0f22945.

## 2026-12-09 — Mail recovers from an expired history cursor · Dispatch 1 (`effort/history-cursor-expiry`)

- **Result:** Expired Gmail history cursors now trigger a bounded current-membership resync through the existing per-message loop. Promotions epoch is preserved, confirmed Today departures are cleared externally, and progress records the recovery.
- **Verification:** Ran against 0e1f3bf (pushed to origin/effort/history-cursor-expiry). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swift test --package-path CockpitCore; swiftlint lint --strict --no-cache. Failed: none. 486 CockpitCore tests, strict SwiftLint, iOS build, simulator build-for-testing, check-handoff.

## 2026-12-09 — Mail keeps up (`effort/mail-keeps-up-dispatch-1`)

- **Result:** Delta sync now reads known Gmail messages by labels, writes new messages as their reads complete, treats 404s as departures, and records live Mail timing and counts in Settings.
- **Verification:** Ran against fd8d5b5 (pushed to origin/effort/mail-keeps-up-dispatch-1). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swift test --package-path CockpitCore; swiftlint lint --strict --no-cache. Failed: none. 476 tests, strict lint, iOS build, and test-target build passed; real mailbox duration awaits the device pass.
- **Owed:** This slice's device gate, in [device-passes.md](device-passes.md).

## 2026-12-09 — Opinion can switch between newsletter order and newest first (`effort/opinion-can-switch-between-newsl`)

- **Result:** Added a per-device Opinion order switch on Today and made Process follow it while keeping the selected piece in place. Other roles remain newest first.
- **Verification:** Ran against 758d912 (pushed to origin/effort/opinion-can-switch-between-newsl). Passed: swift test --package-path CockpitCore; xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache. Failed: none. 470 core tests passed; strict lint and both required Xcode builds passed.
- **Owed:** opinion-order-switch Dispatch 1's device gate, in [device-passes.md](device-passes.md).

## 2026-12-08 — Message Info and tracker blocking (`effort/message-info`)

- **Result:** Added the read-only Message Info sheet with routing explanations and Gmail headers, and moved the email HTML pass into CockpitCore with EasyPrivacy tracker blocking and per-render reports.
- **Verification:** Ran against d20dfd0 (NOT pushed: no upstream branch). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore. Failed: none. 465 CockpitCore tests passed; strict SwiftLint is clean. The iOS build and simulator build-for-testing succeeded.
- **Owed:** message-info's device gate, in [device-passes.md](device-passes.md).

## 2026-12-08 — Today's quick look moves on to the next email in its section (`effort/quick-look-advance`)

- **Result:** After an Archive, Trash, or Move to Section takes the open email out of its Today section, the quick-look sheet stays up and moves to the email below it (else above), in the section's full order, closing only when the section is empty. It moves on the optimistic hide, at Process's pace; a Gmail failure that arrives later returns the email to Today, shows the error in the sheet, and leaves the sheet where it is. Undo, the series-trash leave rule, and Tail Dismiss work as before.
- **Verification:** Ran against 4aa536d (pushed to origin/effort/quick-look-advance). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore; swift test --package-path CockpitCore --filter TodayQuickLook. Failed: none. 457 CockpitCore tests passed; strict SwiftLint and both required iOS build checks passed. No simulator or device interaction was run.
- **Owed:** quick-look-advance's device gate, in [device-passes.md](device-passes.md).

## 2026-12-08 — Opinion is ordered by newsletter (`effort/opinion-is-ordered-by-newsletter`)

- **Result:** Opinion rows in Today and Process now share one role-based sender-name comparator, with newest-first ordering retained for every other role. Process rows carry the same creator-based display name as Today.
- **Verification:** Ran against f469d96 (pushed to origin/effort/opinion-is-ordered-by-newsletter). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore. Failed: none. 447 CockpitCore tests passed; strict SwiftLint passed; iOS device build and simulator test-target build passed. UI and device gate remain for Jon.
- **Owed:** opinion-by-newsletter Dispatch 1's device gate, in [device-passes.md](device-passes.md).

## 2026-12-08 — Refresh finishes (`effort/refresh-finishes-mail-sync-stops`)

- **Result:** Gmail reconciliation now runs once per sync with one Stream fetch. Unattended joins are bounded and recorded, Open runs start on foreground arrival, interrupted work is labelled, and Settings shows stage timing.
- **Verification:** Ran against b6dc666 (pushed to origin/effort/refresh-finishes-mail-sync-stops). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore. Failed: none. 444 CockpitCore tests passed; strict SwiftLint passed; the iOS app build and simulator test build passed.
- **Owed:** refresh-finishes Dispatch 1's device gate, in [device-passes.md](device-passes.md).

## 2026-12-06 — Offer Watch records each push before sending it · Dispatch 1 (`effort/offer-watch-records-each-push-be`)

- **Result:** Offer Watch now persists every mail alert, heartbeat, and status marker before sending. Leftover mail sends become interrupted and remain suppressed; delivery outcomes preserve retries when no device accepted.
- **Verification:** Ran against b1f383b (pushed to origin/effort/offer-watch-records-each-push-be). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swift test --package-path CockpitCore; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore --filter OfferWatchTests. Failed: none. 439 CockpitCore tests passed; strict SwiftLint and both iOS builds passed.
- **Owed:** offer-watch-record-first Dispatch 1's device gate, in [device-passes.md](device-passes.md).

## 2026-12-06 — Daytime background refresh (`effort/daytime-refresh-background-refre`)

- **Result:** Adds two-hour background refreshes from 7 AM through 10 PM, keeps ready-state short-circuiting before 7 AM only, and reports the latest daytime run in Today and Settings.
- **Verification:** Ran against ce346a5 (pushed to origin/effort/daytime-refresh-background-refre). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swift test --package-path CockpitCore; swiftlint lint --strict --no-cache. Failed: none. 427 CockpitCore tests across 63 suites passed; strict SwiftLint, unsigned iOS build, and app test-target build passed. Focused MorningPrepTests: 19 passed.
- **Owed:** daytime-refresh Dispatch 1's device gate, in [device-passes.md](device-passes.md).

## 2026-12-06 — Today section limits and Process pills (`effort/today-process-navigation`)

- **Result:** Today role sections show twenty rows with a per-role More control, and Process pills scroll to live queue sections without changing selection.
- **Verification:** Ran against 7fbfab2 (pushed to origin/effort/today-process-navigation). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore. Failed: none. 424 CockpitCore tests passed; strict SwiftLint and both Xcode builds succeeded. Scrolling and layout remain Jon’s device gate.
- **Owed:** today-process-navigation's device gate, in [device-passes.md](device-passes.md).

## 2026-12-06 — Finds is a tab, scanned and cleared fast · Dispatch 1 (`effort/finds-is-a-tab-scanned-and-clear`)

- **Result:** Moved Finds into the shell, added source context and a live decision badge, and implemented transactional Dismiss All with guarded Undo.
- **Verification:** Ran against 9aa84ab (pushed to origin/effort/finds-is-a-tab-scanned-and-clear). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swift test --package-path CockpitCore; swiftlint lint --strict --no-cache. Failed: none. 422 CockpitCore tests; strict lint and both Xcode build gates passed.
- **Owed:** finds-tab Dispatch 1's device gate, in [device-passes.md](device-passes.md).

## 2026-12-03 — Offer Find resolution (`effort/offer-find-resolution`)

- **Result:** Pending offer Finds now derive their section from the offer's Today membership. The Find state remains unchanged, and dismissed-looking proposals keep Save and recipe referral actions.
- **Verification:** Ran against db6737a (pushed to origin/effort/offer-find-resolution). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swift test --package-path CockpitCore; swiftlint lint --strict --no-cache. Failed: none. 415 CockpitCore tests passed; strict lint, iOS build, simulator build-for-testing passed.
- **Owed:** offer-find-resolution's device gate, in [device-passes.md](device-passes.md).

## 2026-12-03 — Today and Process arrival labels (`effort/today-and-process-rows-show-a-da`)

- **Result:** Moved TodayArrivalLabel into CockpitCore and used it for Today and Process message rows, applying the calendar-day cutoff consistently.
- **Verification:** Ran against e550a98 (pushed with closeout 9d4a6bc). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore. Failed: none.
- **Owed:** row-dates Dispatch 1's device gate, in [device-passes.md](device-passes.md).

## 2026-12-02 — Offer Watch watched.txt moves under iCloud Drive's jon-platform folder (`effort/offer-watch-s-watched-txt-moves`)

- **Result:** OfferWatchStore now reads watched.txt from the shared jon-platform container through one CockpitCore root constant; a regression test pins the default folder and the setup guide names the new path.
- **Verification:** Ran against 0ecbe83 (NOT pushed: no upstream branch). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore. Failed: none. 410 Swift package tests passed; strict SwiftLint and both iOS build targets passed.
- **Owed:** shared-icloud-folder Dispatch 1's device gate, in [device-passes.md](device-passes.md).

## 2026-11-29 — Gate cleared: offer-watch-signing S-s1

- **Result:** Jon ran `Tools/offer-watch/install`, chose Always Allow for both keychain prompts, ran it again, and got no second prompt. The LaunchAgent was running afterwards (pid started 20:28 EST) and kept writing `state.json` and `watched.txt`. Today's 13:01Z heartbeat went through with no APNs refusal logged; the last `InvalidProviderToken` 403s date from 2026-11-28, before the re-signed install.

## 2026-11-29 — Offer Watch stable signing (`effort/offer-watch-signing-s-s1`)

- **Result:** Added a Release installer that stages, signs, verifies, and atomically installs Offer Watch with the stable Apple Development identity, then restarts or prints the LaunchAgent load step.
- **Verification:** Ran against 7865d41 (pushed to origin/effort/offer-watch-signing-s-s1). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore. Failed: none. bash -n Tools/offer-watch/install; dry-run printed all five phases without running commands.
- **Owed:** offer-watch-signing S-s1's device gate, in [device-passes.md](device-passes.md).

## 2026-11-28 — S-w2: model filter (`effort/offer-watch-s-w2`)

- **Result:** Added silent Gmail history filtering for bulk offer mail with on-device structured judgments, evidence checks, local trial reporting, and an off-by-default alert switch.
- **Verification:** Ran against fa942ea (pushed to origin/effort/offer-watch-s-w2). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swift test --package-path CockpitCore; swiftlint lint --strict --no-cache. Failed: none. 405 package tests; strict lint; iOS build; Simulator build-for-testing.

## 2026-11-28 — Offer Watch, S-w1b — APNs refusals are visible (`effort/offer-watch-s-w1b`)

- **Result:** APNs refusals now include status, reason, apns-id, delivery kind, pairing, and environment without logging tokens. HTTP 403 leaves messages retryable, and offerwatch test verifies a pairing without changing state.
- **Verification:** Ran against 0f97fcc (pushed to origin/effort/offer-watch-s-w1b). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swift test --package-path CockpitCore; swiftlint lint --strict --no-cache. Failed: none. 396 Swift tests passed; strict SwiftLint, the unsigned iOS build, and the simulator test-target build passed. Jon’s live pairing test remains owed.
- **Owed:** offer-watch S-w1b's device gate, in [device-passes.md](device-passes.md).

## 2026-11-28 — iPhone, S-i1 — Universal build (`effort/iphone-s-i1`)

- **Result:** Cockpit now targets iPhone and iPad. Compact split views open on their useful content, with Process opening on the queue on iPhone.
- **Verification:** Ran against aca1af8 (pushed to origin/effort/iphone-s-i1). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore. Failed: none.
- **Owed:** iphone S-i1's device gate, in [device-passes.md](device-passes.md).

## 2026-11-28 — Offer watch S-w1: watched senders and alerts (`effort/offer-watch`)

- **Result:** Added the `OfferWatch` Mac client: it searches Watched senders every two minutes, checks the exact From and an aligned Google authentication result, and alerts paired devices through APNs, with the five-a-day cap, a morning heartbeat, typed self-reports, and refresh-only OAuth. Cockpit gained the Offer alerts Settings row and tap routing to the Reader, with Retry and Open in Gmail when a message isn't synced.
- **Verification:** Ran against e1fa582 (pushed to origin/effort/offer-watch). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS Simulator -skipMacroValidation build-for-testing; xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore. Failed: none. 390 Swift tests passed; SwiftLint passed; unsigned iOS build and iOS Simulator build-for-testing passed. Jon verifies live-device, Focus, APNs, and LaunchAgent behavior on his devices.
- **Owed:** offer-watch's device gate, in [device-passes.md](device-passes.md).

## 2026-11-27 — Morning prep S-p2: backup trigger and Today status (`effort/morning-prep-s-p2`)

- **Result:** Added the 5:30 local app-refresh backup, explicit “Already ready” records, actionable scheduler refusal messages, and the status line on Today. Ready follows the brief’s attempted-feed rule, including when feed requests fail.
- **Verification:** Ran against 2b5e3e5 (pushed to origin/effort/morning-prep-s-p2). Passed: xcodebuild -scheme Cockpit -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build; swiftlint lint --strict --no-cache; swift test --package-path CockpitCore; swift test --package-path CockpitCore --filter MorningPrepTests. Failed: none.
- **Owed:** morning-prep, S-p2's device gate, in [device-passes.md](device-passes.md).

## 2026-11-27 — Morning prep: shared refresh and Shortcuts intent (`effort/morning-prep-s-p1`)

- **Result:** Added a shared, budgeted mail and feed refresh operation, the Prepare Cockpit Shortcuts intent, and device-local run history in Settings. Moved offer summaries after the Gmail cursor commit and made feed cancellation leave poll health unchanged.
- **Verification:** 357 CockpitCore tests, strict SwiftLint, and the unsigned iOS build passed.
- **Owed:** morning-prep, S-p1's device gate, in [device-passes.md](device-passes.md).

## 2026-11-12 — Control conventions conformance (`feature/control-conventions-conformance`)

Recorded 2026-11-25 by the morning-prep plan PR, because cockpit PR 128 merged without closeout.

- **Result:** The amber tint is applied at the root tab view. Today email rows, tail rows, and Pending Find rows use
  context menus in place of the `…` glyph.
- **Verification:** Per the PR body: `swift test` (350 tests), strict SwiftLint, unsigned iOS build, `check-handoff`.
- **Owed:** Jon's device pass for amber chrome and the context menus.

## 2026-10-12 — M6 S-d1/S-d2 Background disposition (`effort/background-disposition`)

Added the shared in-memory Gmail disposition queue. Explicit Trash/Archive now hides rows at submit,
runs at most four provider calls across the app, and offers Undo while work is running. Offer-review
batches are origin-scoped; settled batches and expired reload handlers are pruned. Failed rows return
with an alert; offer review, Today, Process, and Reader use the queue. Core tests (350), strict
SwiftLint, unsigned iOS build, and handoff shape check pass. Trash-all responsiveness, mid-batch Undo,
failure alerts, and token reuse remain unverified on device for Jon. The S-join round trip and
S-l2/S-l3 device pass remain owed to Jon.

## 2026-10-03 — M6 S-l2/S-l3 Feeds tab and Today door (`m6/s-l2-feeds-tab-and-door`)

Added the Feeds split view and Listed choice in Following, plus Today's shared Feeds door with new
counts and newest headline. Core tests, strict SwiftLint, unsigned iOS build, and handoff shape check
pass. Device-only checks remain with Jon: universal-link routing, six-tab width, tab selection and
scroll retention, midnight rollover while open, and the Today door's smallest-landscape layout.

## 2026-10-03 — M6 S-l1 Listed posture and read model (`m6/s-l1-listed-posture`)

Added the Listed Stream posture, Edition exclusion, synced per-piece open/dismiss state, and the seven-day core feed model with dismiss/undo. Core tests, strict SwiftLint, unsigned iOS build, and handoff shape check pass. The older-build CloudKit decode behavior for a Listed Stream remains an unverified device-only risk for Jon's round trip.

## 2026-09-29 — Adopt the ADR-0005 document shape (`chore/token-discipline`)

Added `NEXT_UP.md`, `verification.md`, `open-questions.md`, and this log; ticked S-v3 (#106) and
S-v4 (#109), which had merged without their ledger boxes being ticked.
