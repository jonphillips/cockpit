import CockpitCore
import SwiftUI

/// The card beside a mark: what it is, where to read more, and Jon's say (DECISIONS §50). A popover on iPad, a
/// short sheet on iPhone.
struct MarkCardView: View {
  let model: ContentPieceReaderModel
  let markID: ArticleMark.ID
  let openLink: (URL) -> Void

  var body: some View {
    if let mark = model.marks.first(where: { $0.id == markID }) {
      VStack(alignment: .leading, spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          Label(mark.kind.rawValue.capitalized, systemImage: "wand.and.stars")
            .font(.caption)
            .foregroundStyle(.secondary)
          Text(mark.name).font(.headline)
          if let detail = mark.detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
          if let why = mark.why { Text(why).font(.callout) }
        }
        // The link Jon tapped comes first: the model may have named none, or another.
        if let link = model.markCard?.link ?? mark.linkURL.flatMap({ URL(string: $0) }) {
          Button("Open Link", systemImage: "arrow.up.right.square") {
            model.closeMarkCard()
            openLink(link)
          }
        }
        if let search = FindSearch.url(name: mark.name, kind: mark.kind.rawValue) {
          Button("Search Google", systemImage: "magnifyingglass") {
            model.closeMarkCard()
            openLink(search)
          }
        }
        HStack {
          Button(mark.decision == .wanted ? "Wanted" : "Want", systemImage: mark.decision == .wanted ? "checkmark" : "plus") {
            Task { await model.decideMark(.want, id: mark.id) }
          }
          .buttonStyle(.borderedProminent)
          Button(mark.decision == .skipped ? "Restore" : "Skip", systemImage: "xmark") {
            Task { await model.decideMark(.skip, id: mark.id) }
          }
          .buttonStyle(.bordered)
        }
      }
      .padding()
      .frame(minWidth: 260, maxWidth: 360, alignment: .leading)
    }
  }
}

/// "41 marked · 6 wanted", with the previous and next mark.
struct MarkBar: View {
  let model: ContentPieceReaderModel

  var body: some View {
    if let text = model.markBarText {
      HStack {
        Label(text, systemImage: "wand.and.stars")
          .font(.caption)
          .foregroundStyle(.secondary)
        Spacer()
        if model.hasWantedMarks {
          Button("Hand Off", systemImage: "square.and.arrow.up") { Task { await model.handOffWanted() } }
            .labelStyle(.titleAndIcon)
            .font(.caption)
        }
        Button("Previous Mark", systemImage: "chevron.up") { model.stepMark(-1) }
          .labelStyle(.iconOnly)
        Button("Next Mark", systemImage: "chevron.down") { model.stepMark(1) }
          .labelStyle(.iconOnly)
      }
      .padding(.horizontal)
      .padding(.vertical, 8)
      .background(.bar)
    }
  }
}

/// The bottom bar, and scrolling to the mark it steps to.
private struct MarkBarModifier: ViewModifier {
  let model: ContentPieceReaderModel
  let store: TodayOriginalWebViewStore

  func body(content: Content) -> some View {
    content
      .task(id: model.markUpRevision) { await model.loadMarkUp() }
      .safeAreaInset(edge: .bottom) { MarkBar(model: model) }
      .sheet(item: Binding(get: { model.chatShare }, set: { model.chatShare = $0 })) { FindChatShareSheet(share: $0) }
      .onChange(of: model.markFocus) { _, focus in
        guard let focus else { return }
        Task { await store.scrollToMark(focus.index) }
      }
  }
}

extension View {
  func markBar(model: ContentPieceReaderModel, store: TodayOriginalWebViewStore) -> some View {
    modifier(MarkBarModifier(model: model, store: store))
  }
}

/// Capture menu entries for Mark Up.
struct MarkUpActions: View {
  let model: ContentPieceReaderModel

  var body: some View {
    if model.offersMarkUp {
      Divider()
      if model.hasMarks {
        Button(
          model.showsMarks ? "Hide Marks" : "Show Marks", systemImage: "wand.and.stars"
        ) { Task { await model.setMarksShown(!model.showsMarks) } }
        if model.hasSkippedMarks {
          Button(
            model.showsSkippedMarks ? "Hide Skipped" : "Show Skipped", systemImage: "eye.slash"
          ) { model.showsSkippedMarks.toggle() }
        }
        Button("Mark Up Again", systemImage: "arrow.clockwise") { Task { await model.markUp() } }
          .disabled(model.isMarkingUp)
      } else {
        Button("Mark Up", systemImage: "wand.and.stars") { Task { await model.markUp() } }
      }
    }
  }
}

private struct MarkCardPopover: ViewModifier {
  let model: ContentPieceReaderModel?
  let openLink: (URL) -> Void

  func body(content: Content) -> some View {
    let binding = Binding<MarkCard?>(
      get: { model?.markCard },
      set: { if $0 == nil { model?.closeMarkCard() } })
    content.popover(
      item: binding, attachmentAnchor: .rect(.rect(model?.markCard?.rect ?? .zero)), arrowEdge: .top
    ) { card in
      if let model {
        MarkCardView(model: model, markID: card.markID, openLink: openLink)
          .presentationCompactAdaptation(.sheet)
          .presentationDetents([.height(360), .large])
      }
    }
  }
}

extension View {
  func markCard(model: ContentPieceReaderModel?, openLink: @escaping (URL) -> Void) -> some View {
    modifier(MarkCardPopover(model: model, openLink: openLink))
  }
}
