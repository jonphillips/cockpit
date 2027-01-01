# Effort — Capture within reach

Status: Dispatched
Summary: The reader toolbar drops from eight trailing icons to five or six, with one Capture menu and a visible Open on Web button; Notes becomes a tab that also starts a new note or the browser; senders show as names, not raw addresses. No schema, sync, or sharing change.

**Implements:** DECISIONS §48. Read it first.

**Evidence (Jon, 2026-12-31, on the iPad build with M7 in it).** He looked for Capture in the sidebar and for a way to open a
newsletter in the browser, and found neither, though both had shipped. The reader had eight trailing icons. Its Notes button opened a
blank sheet with a search bar.

## The work (one PR)

### 1. Reader toolbar

`ReaderDispositionToolbar`, trailing edge, in this order. Each row is its own group.

| Group | Items |
|---|---|
| Decide | Later, Library, Archive (only when Reply holds the leading slot, as now), Trash (Gmail only) |
| Capture | one menu, below |
| Web | **Open on Web** (`globe`), only when `webVersionURL` exists |
| More | `…`, last |

The leading slot doesn't change. Decide keeps `.visibilityPriority(.high)`.

- **Capture menu.** Label "Capture", icon `highlighter`, badged with the piece's note count. Items: **Add Note**, **Keep as Find**,
  **Teach Cockpit**, and **Notes on This Piece (N)** only when N > 0. They act on the whole piece, with no passage.
  - When the body is HTML mail, the three actions sit in a section titled "Or highlight text first", which is how Jon learns
    the selection menu exists.
  - Add Note opens the note editor directly. Keep as Find opens its form with an empty name. `NotesModel.keepFind` takes an optional
    passage, as `NoteOperations.keepFind` already does.
- **Open on Web** leaves the document body (`ReaderViewContent`). Open Original on a teaser or preview stays in the body.
- **More** gains, at the top, **Process from Here** (quick look only, under the condition it has today) and **Text Size** (whenever the
  toolbar shows it today). `TodayQuickLookSheet` passes its action in through `ReaderQueueContext` and drops its own toolbar item. Done
  and Undo stay where they are. The ⌘ shortcuts and the text-size control in the newsletter strip don't change.
- The selection menu and the browser's accessory bar don't change. All three places use the same names.

### 2. Notes on a piece

The sheet is titled "Notes". **Done** is in the confirmation slot and **New Note** is a separate item on the leading side, so the two are
never one control. It has no search field and no Open Piece button, because Jon is already in the piece. Deleting the last note shows an
empty state.

### 3. The Notes tab

- `ShellModel.Destination` gains `notes`, between `finds` and `later`. The tab is "Notes" with `note.text` and no badge.
- It is a list ∥ detail split view with the compact-column handling Later and Library use. The list is today's All Notes: every note,
  newest first, searchable. Edit and Delete stay in the swipe and context menu.
- Selecting a note shows its piece in the Reader when this device holds it. Otherwise the detail shows the note: passage, words, source
  title, date, and **Open Page** when `sourceURL` is a web address. Open Page opens Cockpit's browser and carries the note's
  `excludesPassageFromExport` into the session.
- Selection is by note ID and lives in an `@Observable` model in `CockpitCore`, as does the browser. It clears when the note is deleted,
  not when a search hides it.
- The list's toolbar has **New Note** and **Browse**, both showing title and icon. Browse opens the browser with nothing loaded, as
  Library's does now. If both titles don't fit the column, Browse moves to a full-width row above the list; neither becomes icon-only.
- Empty state: "No Notes", with "Highlight text in an email, or start a new note."
- Library loses its Browse and All Notes buttons, and the model code behind them moves.
- **Reader shortcuts are off while Jon may be typing.** Plain Delete archives mail in the Reader. Set `suppressesReaderShortcuts` while the
  search field is active, a note editor is open, or the browser is up.

### 4. Senders by name

For mail, `ContentPiece.publisher` holds the raw `From` header. Don't change what is stored: it feeds ContentPiece identity. Show it
through `SenderDisplayName.make(from:)` in:

- `ReaderEmailMasthead`, both headers. In the letter header, compare the sender with the publisher's display name, so the same name isn't
  printed twice;
- `ContentPieceRowView` (Later and Library);
- the tail row in `TodaySupportingRows`.

Put the value on the request rows, so it's tested in `CockpitCore` and not formatted in three views.

## Untouched

The `notes` schema, the chat export, Find extraction, teaching, the browser's own screen, dispositions and their Undo, and Process's layout.

## Tests (`CockpitCore`)

- `ShellModel`: `notes` sits between `finds` and `later`, and selecting it works.
- Keeping a Find with no passage from the reader makes a confirmed Find and no note.
- The Notes tab's model: selecting a note whose piece is held, one whose piece isn't, and a standalone one gives the right detail; deleting
  the selected note clears selection; a search that hides it doesn't; Browse opens an empty browser; Open Page carries the export flag.
- Display names: `Feed Me <a@example.com>` shows "Feed Me", a bare address shows itself, a feed's publisher is unchanged, and ingesting
  the same mail still derives the same ContentPiece ID.

**Verification:** per `docs/verification.md`.

## Device gate (Jon)

- **capture-in-reach:** (feel) Xcode build, iPad then iPhone. Open a newsletter from Today → the right side has five or six icons, with Capture
  and, when the mail has a web address, a globe. Tap Capture → Add Note → you can type at once. Tap the globe → the page opens in Cockpit.
  Tap Notes in the sidebar → your notes, with New Note and Browse readable as words. Select a note → its newsletter opens beside it. With a
  keyboard attached, type in the Notes search field and press Delete → a letter goes, and the mail beside it isn't archived.

## Done when

The PR is green per `docs/verification.md` with the tests above, no schema or sync change, and closeout runs (ADR-0005 D16).
