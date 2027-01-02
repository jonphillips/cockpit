import CockpitCore
import SwiftUI

/// Reader actions stay in system toolbar chrome. The leading action is the one primary act for the
/// current piece. Decide, Capture, Open on Web and More follow, each its own group: neighbouring items
/// share one glass background unless a spacer splits them.
struct ReaderDispositionToolbar: ToolbarContent {
  let model: ContentPieceReaderModel
  let editionContext: EditionReaderContext?
  var queueContext: ReaderQueueContext? = nil
  var openReply: () -> Void = {}
  var openMail: () -> Void = {}
  var openMessageInfo: () -> Void = {}
  var requestTransactionalCorrection: () -> Void = {}
  var openTeaching: () -> Void = {}
  var openNotes: () -> Void = {}
  var addNote: () -> Void = {}
  var keepAsFind: () -> Void = {}
  var noteCount = 0
  /// HTML mail can be highlighted, so its Capture menu says so.
  var offersHighlighting = false
  var openWeb: (URL) -> Void = { _ in }
  var sendToYesChef: () async -> Void = {}
  var archiveSource: () async -> Void = {}
  var trashSource: () async -> Void = {}
  let isTextEntrySheetPresented: Bool
  let dismissEdition: () async -> Void
  let saveForLater: () async -> Void
  let addToLibrary: () async -> Void
  let chooseOfflineUntil: () -> Void
  let keepOffline: () -> Void
  let releaseOffline: () -> Void
  let correctClaim: (PersonalKnowledgeRequest.Row) -> Void
  let emailZoomStep: Int
  let emailZoom: Double
  let showsEmailTextSize: Bool
  let canIncreaseEmailZoom: Bool
  let canDecreaseEmailZoom: Bool
  let smallerEmailText: () -> Void
  let largerEmailText: () -> Void
  let resetEmailText: () -> Void

  var body: some ToolbarContent {
    ToolbarItem(placement: .topBarLeading) {
      if editionContext != nil {
        Button("Dismiss", systemImage: "xmark.circle") {
          Task { await dismissEdition() }
        }
        .buttonStyle(.borderedProminent)
      } else if model.isReplyAvailable {
        Button("Reply", systemImage: "arrowshape.turn.up.left", action: openReply)
          .buttonStyle(.borderedProminent)
      } else if model.isGmailSource {
        if isTextEntrySheetPresented {
          Button("Archive", systemImage: "archivebox") {
            Task { await archive() }
          }
          .buttonStyle(.borderedProminent)
        } else {
          Button("Archive", systemImage: "archivebox") {
            Task { await archive() }
          }
          .buttonStyle(.borderedProminent)
          .keyboardShortcut(.delete, modifiers: [])
        }
      }
    }

    ToolbarItemGroup(placement: .topBarTrailing) {
      Button("Later", systemImage: "clock") {
        Task { await saveForLater() }
      }
      Button("Library", systemImage: "books.vertical") {
        Task { await addToLibrary() }
      }

      if model.isGmailSource && model.isReplyAvailable {
        if isTextEntrySheetPresented {
          Button("Archive", systemImage: "archivebox") {
            Task { await archive() }
          }
        } else {
          Button("Archive", systemImage: "archivebox") {
            Task { await archive() }
          }
          .keyboardShortcut(.delete, modifiers: [])
        }
      }

      if model.isGmailSource {
        Button("Trash", systemImage: "trash", role: .destructive) {
          Task { await trash() }
        }
      }
    }
    .visibilityPriority(.high)

    if model.row != nil {
      ToolbarSpacer(.fixed, placement: .topBarTrailing)
      ToolbarItem(placement: .topBarTrailing) {
        captureMenu
      }
    }

    if let url = model.webVersionURL {
      ToolbarSpacer(.fixed, placement: .topBarTrailing)
      ToolbarItem(placement: .topBarTrailing) {
        Button("Open on Web", systemImage: "globe") { openWeb(url) }
      }
    }

    ToolbarSpacer(.fixed, placement: .topBarTrailing)
    ToolbarItem(placement: .topBarTrailing) {
      moreActions
    }
  }
}

private extension ReaderDispositionToolbar {
  /// One menu for acting on the whole piece. The names match the selection menu and the browser.
  var captureMenu: some View {
    Menu {
      if offersHighlighting {
        Section("Or highlight text first") { captureActions }
      } else {
        captureActions
      }
      if noteCount > 0 {
        Divider()
        Button("Notes on This Piece (\(noteCount))", systemImage: "note.text", action: openNotes)
      }
    } label: {
      Label("Capture", systemImage: "highlighter")
    }
    .badge(noteCount)
    .accessibilityLabel("Capture")
  }

  @ViewBuilder
  var captureActions: some View {
    Button("Add Note", systemImage: "note.text.badge.plus", action: addNote)
    Button("Keep as Find", systemImage: "sparkle.magnifyingglass", action: keepAsFind)
    Button("Teach Cockpit", systemImage: "lightbulb", action: openTeaching)
    if model.offersMarkUp {
      Divider()
      if model.hasMarks {
        Button(
          model.showsMarks ? "Hide Marks" : "Show Marks", systemImage: "wand.and.stars"
        ) { Task { await model.setMarksShown(!model.showsMarks) } }
        Button("Mark Up Again", systemImage: "arrow.clockwise") { Task { await model.markUpAgain() } }
          .disabled(model.isMarkingUp)
      } else {
        Button("Mark Up", systemImage: "wand.and.stars") { Task { await model.markUp() } }
      }
    }
  }

  var textSizeMenu: some View {
    EmailTextSizeMenu(
      label: "Text Size · \(Int((emailZoom * 100).rounded()))%",
      canIncrease: canIncreaseEmailZoom,
      canDecrease: canDecreaseEmailZoom,
      canFit: emailZoomStep != 0,
      smaller: smallerEmailText,
      larger: largerEmailText,
      fit: resetEmailText
    )
  }

  @ViewBuilder
  var moreActions: some View {
    Menu {
      if let processFromHere = queueContext?.processFromHere {
        Button("Process from Here", systemImage: "list.bullet.rectangle", action: processFromHere)
      }
      if showsEmailTextSize {
        textSizeMenu
      }
      if queueContext?.processFromHere != nil || showsEmailTextSize {
        Divider()
      }

      if model.mailMessageURL != nil {
        Button("Open in Mail", systemImage: "envelope", action: openMail)
        Divider()
      }

      ForEach(model.newYorkFinds) { find in
        Button("Send \(find.name) to New York List", systemImage: "list.bullet") {
          Task { await model.sendToNewYorkList(find.id) }
        }
      }
      if let title = model.yesChefReaderActionTitle {
        Button(title, systemImage: "arrow.up.forward.app") {
          Task { await sendToYesChef() }
        }
        .disabled(!model.canSendToYesChefFromReader)
        Divider()
      }

      if model.isGmailSource {
        Button("Message Info", systemImage: "info.circle", action: openMessageInfo)
          .keyboardShortcut("i", modifiers: .command)
        Divider()
        if !model.isUnread {
          Button("Mark as Unread", systemImage: "envelope.badge") {
            Task { await model.markUnread() }
          }
          Divider()
        }
        MoveToSectionMenu(
          currentRole: model.currentRoutingRule?.role ?? model.resolvedContentRole ?? .forYou,
          isTransactional: model.currentTreatment == .transactional,
          isTransactionalCorrection: model.isTransactionalCorrection,
          isAvailable: model.resolvedRoutingLocator != nil,
          canCorrectSender: model.currentSenderKey != nil
        ) { role in
          Task { await model.moveToSection(to: role) }
        } requestTransactionalCorrection: {
          requestTransactionalCorrection()
        } removeTransactionalCorrection: {
          Task { await model.removeTransactionalCorrection() }
        }
        Divider()
      }

      Menu("Offline", systemImage: "arrow.down.circle") {
        Button("Offline until", systemImage: "calendar") { chooseOfflineUntil() }
        Button("Keep Offline", systemImage: "pin") { keepOffline() }
        if model.offlinePresentation.isActivePromise {
          Button("Stop Keeping Offline", systemImage: "pin.slash") { releaseOffline() }
        }
      }

      if let readerTaughtClaim = model.readerTaughtClaim {
        Divider()
        Button("Correct this understanding", systemImage: "pencil") {
          correctClaim(readerTaughtClaim)
        }
      }

      if model.isGmailSource {
        Divider()
        Button("Undo disposition", systemImage: "arrow.uturn.backward") {
          Task { await model.undoDisposition() }
        }
      }
    } label: {
      Image(systemName: "ellipsis.circle")
    }
    .accessibilityLabel("More Reader actions")
  }

  private func archive() async {
    if let queueContext { await queueContext.archive() }
    else { await archiveSource() }
  }

  private func trash() async {
    if let queueContext { await queueContext.trash() }
    else { await trashSource() }
  }
}
