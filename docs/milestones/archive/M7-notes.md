# M7 — Notes: highlight, keep, send to New York, browse, and let a chat read it

Summary: Mark a passage while reading and save it as a note, keep it as a Find, or teach from it; send a Find to the New York
errand list Bright Lights reads; open mail's links in Cockpit's own browser with the same actions; then let Claude and ChatGPT read
notes, kept Finds and Personal Knowledge, read-only.

**Decision record:** DECISIONS §47. This is an experiment: after a few weeks of real notes, Jon asks a chat to use them, and what
that shows decides what structure notes need. Don't add kinds, tags, or ratings ahead of it.

## Ledger

- [x] S-n1 — Notes: the table, adding from selected text, a piece's notes, and All Notes
- [x] S-n2 — Keep as Find and Teach Cockpit from selected text
- [x] S-n3 — Send a Find to the New York list
- [x] S-n4 — Links and mail open in Cockpit's browser
- [x] S-n5 — Act on a web page, and keep it
- [x] S-n6 — Chat assistants read notes, Finds and Personal Knowledge

**Dispatch 1** (branch `m7/s-n1-notes`): S-n1, S-n2, S-n3.
**Dispatch 2** (branch `m7/s-n4-browser`): S-n4, S-n5.
**Dispatch 3** (branch `m7/s-n6-chat-read`): S-n6.

## Standing rules for every slice

- Verify per `docs/verification.md`. No Simulator or device driving. Name device-only risks in the PR.
- Behavior lives in `CockpitCore` or an `@Observable` model and is tested there.
- Never inject CSS or markup into an email body (§25), and keep content JavaScript off.
- No model call in any slice here.
- The note, Find and teaching actions in `CockpitCore` take a passage and a source (a ContentPiece, or a web page's URL and title),
  never a particular view. The browser (S-n5) calls the same ones.
- The repo is public: fixtures use invented people, publications and products.

---

### S-n1 — Notes

**Table.** `notes`, synced: `id` (UUID), `contentPieceID?`, `findID?`, `passage?`, `words?`, `sourceTitle?`, `sourcePublisher?`,
`sourceURL?`, `excludesPassageFromExport`, `createdAt`, `updatedAt`. Both links are loose UUIDs, not foreign keys. A note has a
passage, words, or both: make an empty one unrepresentable in the Swift type, not only in the form.
`excludesPassageFromExport` is set when the note is made, and is true for a mail piece whose treatment is personal, transactional,
or unknown.

Follow jon-platform `persistence-and-sync.md` § The CloudKit laws and § Adding a synced table or column. Add the table to the
SyncEngine's list, and make a piece with a note count as one that matters for `sharedContentPieces` (§45, §47). Add it to
`IMPLEMENTATION-CONTRACT.md` § 2.

**Reading.**

- In the email reader, the selection menu gains **Add Note**. It opens a sheet with the passage and an optional line. Check early
  that the app can read the selection from the web view with content JavaScript off; if it can't, stop and ask in the PR.
- A reader toolbar button adds a note with no passage, on any piece, and shows the count. It opens the piece's notes: read, edit
  words, delete.
- The quick look uses the same reader and gets the same actions.

**All Notes.** A list, newest first, reached from a Library toolbar button. It is not part of Library's contents. It searches passage
and words, opens a note's piece when this device holds it, and has **New Note** for one that stands alone.

**Done when:** tests cover creating each form of note, rejecting an empty one, the export flag for each mail treatment and for a
non-mail piece, a note surviving its piece's absence, and a noted piece being shared for sync.

### S-n2 — Keep as Find, Teach Cockpit

- **Keep as Find** opens a form with the selection as the name (editable) and a kind. It saves a Find in the kept state
  (`confirmed`) and a note with the passage, linked by `findID`. Use `PendingFind`'s derived identity, so a Find that extraction
  already made is kept, not duplicated. Later composition may refresh the Find's descriptive fields; it never changes the note.
- **Teach Cockpit** saves the passage as a note, then opens the existing teaching sheet with the passage shown for context. The
  reason is still only what Jon types.

**Done when:** tests cover a new Find, keeping an existing one, recomposition after keeping, and teaching from a selection leaving the
passage out of the teaching reason.

### S-n3 — Send a Find to the New York list

- Settings gains **New York list**: pick one Reminders list. The choice is per device and not synced. Ask for Reminders access only
  then.
- A Find row and the reader's Find offer **Send to New York List**. It writes one reminder: the Find's name as the title; its
  descriptor, source title and URL as notes; no due date.
- The Find moves to a new state, `onErrandList`, shown with the resolved Finds as **On your New York list**. Update every switch over
  `PendingFindState`. Extraction never moves it back. Deleting the reminder is done in Reminders; Cockpit stores no reminder ID.
- Write the reminder first. Change the state only when the write succeeds, so a failure leaves the Find where it was.
- With no list chosen, or access refused, the action says so and points to Settings.
- Reminders sits behind an injectable client. bright-lights `BrightLights/RemindersClient.swift` is the reference; don't extract a
  package for two uses (add a `SEAM-LEDGER.md` row in jon-platform if none exists).

**Done when:** tests cover the reminder's fields, success, failure, no list chosen, and no second reminder from a repeated tap.

**Device gate** (append to `device-passes.md`): on the iPad, highlight a product in a newsletter, Keep as Find, Send to New York
List → it appears in Bright Lights under this or the next stay.

### S-n4 — Links and mail open in Cockpit's browser

Use jon-platform `WebExtractorKit`'s `WebBrowserView` with `WebPage.browser()`, whose persistent data store keeps a subscription
login. Leave `autoAcceptConsent` off. The email web view doesn't change: it still follows no link.

- A tapped `http` or `https` link in mail, from the reader or the quick look, opens the browser full screen over it. So does Open
  Original on any other piece. `mailto` and `apple.news` still go to the system.
- The browser has Close and **Open in Safari**.
- **Opening the browser is not leaving the piece.** Trash-after-reading and every other on-leave behavior wait until Jon leaves the
  piece itself.
- **Open on Web.** Retain the `List-Post` and `Archived-At` headers in `GmailArtifactProvenance` (optional, so old rows still
  decode). When either holds an `https` address, the reader shows Open on Web. `mailto` values are ignored. Mail already
  ingested has no button.
- **Browse.** A Library toolbar button opens the browser with nothing loaded. No new tab (§ Shell naming).
- Cockpit preloads nothing.

**Done when:** tests cover link routing by scheme and host, both headers and their `mailto` and missing forms, a legacy provenance
row decoding, and the browser not firing an on-leave policy.

### S-n5 — Act on a web page, and keep it

The browser's accessory bar offers **Add Note**, **Keep as Find**, **Teach Cockpit** and **Keep Page**. Each reads the selection
with `page.currentSelection()` when tapped. With nothing selected, Add Note takes words only and Keep as Find starts with an empty
name.

- **Add Note** saves the passage with the page's title and URL. It doesn't keep the page. If Cockpit already holds a piece with that
  URL's identity, link the note to it.
- **Keep Page** makes an article ContentPiece with ADR-0001 D3's identity from the normalized URL, an Artifact that records the
  capture, readable text from `page.currentDOM()` through the extraction the feed path already uses, and Library membership. The same
  URL twice is one piece. A shorter capture never replaces fuller text already held.
- **Keep as Find** and **Teach Cockpit** keep the page first, and the confirmation says so. A Find made here offers Send to New York
  List.
- A kept page never enters Today, Process or an Edition, and runs no judgment or extraction.
- A browser opened from personal, transactional or unclassified mail sets `excludesPassageFromExport` on every note made in that
  session, however far Jon browses.

**Done when:** tests cover each action with and without a selection, one piece from a repeated keep, convergence with a piece a feed
already made, the fuller text surviving, a kept page staying out of composition, and the export flag from a private session.

**Device gate** (append to `device-passes.md`): on the iPad, tap a link in a subscription newsletter and sign in once → after a
relaunch, still signed in. Highlight on the page → Add Note and Keep as Find both take the selection. With a newsletter set to
Trash after reading, open its link and close the browser → the mail is still there until you leave it.

### S-n6 — Chat assistants read it

Follow jon-platform ADR-0007 (Amendment 1) and ADR-0009 (`ChatAccessKit`), with `docs/ios/mcp-access.md` for ports and setup.
Galavant and Yes Chef are the working references for an iOS app with no Mac presence.

- Settings gains **Share with chat assistants**, off by default and per device. Jon turns it on for the iPad. While it's on, the app
  writes a versioned export to its iCloud Drive container after changes and on foreground. Turning it off removes this device's
  export.
- The export holds notes, Finds in `confirmed` or `onErrandList`, and current Personal Knowledge claims. No mail body, sender,
  address, or internal path. For a note with `excludesPassageFromExport`, only the words and date: a note with no words is left out.
  For a Find from private mail, or whose piece this device doesn't hold, only its name and kind. The same goes for a Find on an
  article no Stream delivered to this device (a page kept in the browser), unless it has a note and none of its notes sets
  `excludesPassageFromExport`: nothing else records that the browser was opened from private mail.
- A `CockpitMCP` helper offers three read-only tools: `find_notes`, `list_finds`, `list_personal_knowledge`. It stages and writes
  nothing.
- Needs the iCloud Documents entitlement and a ubiquity container: name the portal step for Jon in the PR. Take the next free port
  in `mcp-access.md` and add its row in jon-platform.

**Done when:** tests cover the export's filtering for every private case, superseded claims being left out, sharing off writing
nothing, and each tool against a fixture export, including a version mismatch.

**Device gate** (append to `device-passes.md`): turn sharing on, save a note on the iPad, then ask Claude on the Mac what you've
noted about it.
