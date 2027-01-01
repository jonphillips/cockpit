import CockpitCore
import LazyState
import SwiftUI
import WebExtractorKit
import WebKit

/// Cockpit's own browser. Its website data store persists, so a subscription stays signed in.
struct BrowserView: View {
  @Bindable var model: BrowserModel
  @LazyState private var page: WebPage
  @Environment(\.dismiss) private var dismiss

  init(model: BrowserModel) {
    self.model = model
    _page = LazyState { WebPage.browser() }
  }

  var body: some View {
    NavigationStack {
      WebBrowserView(page: page, initialURL: model.loadURL) { page in
        BrowserActions(model: model, page: page)
      } home: { _ in
        ContentUnavailableView(
          "Browse", systemImage: "safari",
          description: Text(
            model.startURL == nil
              ? "Tap the address bar to go somewhere."
              : "If the page didn't load, try Open in Safari."))
      }
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close") { dismiss() }
        }
        ToolbarItem(placement: .primaryAction) {
          Button("Open in Safari", systemImage: "safari") {
            if let url = model.safariURL(currentPage: page.url) { UIApplication.shared.open(url) }
          }
          .labelStyle(.titleAndIcon)
          .disabled(model.safariURL(currentPage: page.url) == nil)
        }
      }
      .safeAreaInset(edge: .bottom) { BrowserNotice(model: model) }
      .sheet(item: $model.sheet) { BrowserSheet(model: model, sheet: $0) }
      .sheet(item: $model.sendPlace) { place in
        SendPlaceSheet(model: place) { model.sendPlace = nil }
      }
    }
  }
}

private struct BrowserActions: View {
  let model: BrowserModel
  let page: WebPage

  var body: some View {
    ViewThatFits(in: .horizontal) {
      actions.labelStyle(.titleAndIcon).font(.callout)
      actions.labelStyle(.iconOnly)
    }
    .disabled(page.url == nil || model.isWorking)
  }

  private var actions: some View {
    HStack(spacing: 20) {
      action("Add Note", "note.text.badge.plus") { await model.addNoteTapped($0) }
      action("Keep as Find", "sparkle.magnifyingglass") { await model.keepFindTapped($0) }
      action("Teach Cockpit", "lightbulb") { await model.teachTapped($0) }
      action("Keep Page", "books.vertical") { await model.keepPageTapped($0) }
    }
    .lineLimit(1)
  }

  private func action(
    _ title: String, _ systemImage: String, run: @escaping @MainActor (BrowserPage) async -> Void
  ) -> some View {
    Button(title, systemImage: systemImage) {
      Task { await run(BrowserPage(page)) }
    }
  }
}

/// What the last action did, or why it couldn't.
private struct BrowserNotice: View {
  @Bindable var model: BrowserModel

  var body: some View {
    if let message = model.errorMessage ?? model.confirmation?.message {
      HStack {
        Text(message)
          .foregroundStyle(model.errorMessage == nil ? Color.primary : Color.red)
        Spacer()
        if model.confirmation?.findID != nil, model.confirmation?.findKind?.lowercased() == "recipe" {
          Button("Send to Yes Chef") { Task { await model.sendToYesChef() } }
            .disabled(model.isWorking)
        } else if model.confirmation?.findID != nil {
          if model.confirmation?.sendPlaceOffer.isOffered == true {
            Button("Send Place…") { model.sendPlace = model.confirmation?.makeSendPlace() }
              .disabled(model.isWorking)
          }
          Button("Send to New York List") { Task { await model.sendToNewYorkList() } }
            .disabled(model.isWorking)
        }
        Button("Dismiss") {
          model.errorMessage = nil
          model.confirmation = nil
        }
      }
      .padding()
      .background(.regularMaterial)
    }
  }
}

private struct BrowserSheet: View {
  let model: BrowserModel
  let sheet: BrowserModel.Sheet

  var body: some View {
    switch sheet {
    case let .note(capture):
      NoteEditor(
        title: "Add Note", passage: capture.passage, links: capture.links, errorMessage: { model.errorMessage }
      ) { await model.saveNote(capture, words: $0, linkURL: $1) }
    case let .find(capture):
      KeepFindEditor(
        passage: capture.passage, name: capture.passage ?? "", errorMessage: { model.errorMessage },
        links: capture.links
      ) { await model.saveFind(capture, name: $0, kind: $1, linkURL: $2) }
    case let .teach(reader, passage):
      ReaderTeachingView(model: reader, passage: passage, notice: model.confirmation?.message)
        .onDisappear { reader.cancelTeaching() }
    }
  }
}

private extension BrowserPage {
  init(_ page: WebPage) {
    self.init(
      url: { page.url }, title: { page.title },
      selection: { PageSelectionScript.decode(try? await page.callJavaScript(PageSelectionScript.source)) },
      dom: { await page.currentDOM() })
  }
}

extension EnvironmentValues {
  /// Set by a parent that covers a Reader with something that takes typing, which the Reader can't see.
  @Entry var suppressesReaderShortcuts = false
}
