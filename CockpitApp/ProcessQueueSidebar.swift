import CockpitCore
import SwiftUI

struct ProcessQueueSidebar: View {
  @Bindable var model: TodayReadingQueueModel
  let didChangeQueue: @MainActor () async -> Void

  var body: some View {
    ScrollViewReader { proxy in
      VStack(alignment: .leading, spacing: 0) {
        ProcessQueueHeader(model: model)
          .padding(.horizontal)
          .padding(.vertical, 8)
        if model.sections.count >= 2 {
          sectionPills(using: proxy)
        }
        List(selection: $model.selectedContentPieceID) {
          ForEach(model.sections) { section in
            Section {
              ForEach(section.rows) { row in
                ProcessQueueListRow(row: row, isSelected: model.selectedContentPieceID == row.id)
                  .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if row.isGmailSource {
                      Button("Trash", systemImage: "trash", role: .destructive) {
                        dispose { await model.trash(row) }
                      }
                      Button("Archive", systemImage: "archivebox") {
                        dispose { await model.archive(row) }
                      }
                    }
                  }
                  .tag(row.id)
                  .id(row.id)
              }
            } header: {
              HStack {
                Text(section.role.displayName.uppercased())
                  .font(Theme.sectionLabel).tracking(Theme.sectionLabelTracking)
                Spacer()
                Text(section.rows.count, format: .number)
                  .font(Theme.sectionLabel).monospacedDigit()
              }
            }
          }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.paperSecondary)
        .overlay {
          if model.rows.isEmpty {
            ContentUnavailableView(
              "Nothing in the Queue", systemImage: "checkmark.circle",
              description: Text("The morning reading queue is clear."))
          }
        }
      }
      .background(Theme.paperSecondary)
    }
    .navigationTitle("Process")
    .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 420)
    .toolbar {
      ToolbarItemGroup(placement: .topBarLeading) {
        Button("Previous", systemImage: "chevron.up") { model.selectPrevious() }
          .disabled(!canSelectPrevious)
        Button("Next", systemImage: "chevron.down") { model.selectNext() }
          .disabled(!canSelectNext)
      }
      if let disposition = model.lastDisposition,
        disposition.batchID == nil
          || model.dispositionQueue.batches.contains(where: {
            $0.id == disposition.batchID && ($0.phase != .settled || !$0.applied.isEmpty)
          }) {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Undo", systemImage: "arrow.uturn.backward") {
            Task {
              await model.undoLastDisposition()
              await didChangeQueue()
            }
          }
          .accessibilityLabel(
            "Undo \(disposition.disposition == .archive ? "archive" : "trash") of \(disposition.title)"
          )
          .disabled(
            model.dispositionQueue.batches.first(where: { $0.id == disposition.batchID })?.phase == .undoing
          )
        }
      }
    }
  }

  private var selectedIndex: Int? {
    guard let selectedContentPieceID = model.selectedContentPieceID else { return nil }
    return model.rows.firstIndex { $0.id == selectedContentPieceID }
  }

  private var canSelectPrevious: Bool {
    guard let selectedIndex else { return !model.rows.isEmpty }
    return selectedIndex > model.rows.startIndex
  }

  private var canSelectNext: Bool {
    guard let selectedIndex else { return !model.rows.isEmpty }
    return model.rows.indices.contains(selectedIndex + 1)
  }

  private func dispose(_ operation: @escaping @MainActor () async -> Void) {
    Task {
      await operation()
      await didChangeQueue()
    }
  }
}

private extension ProcessQueueSidebar {
  func sectionPills(using proxy: ScrollViewProxy) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(model.sections) { section in
          let isSelected = model.selectedRole == section.role
          Button {
            guard let target = model.scrollTarget(for: section.role) else { return }
            withAnimation { proxy.scrollTo(target, anchor: .top) }
          } label: {
            HStack(spacing: 4) {
              Text(section.role.displayName)
                .fontWeight(isSelected ? .semibold : .regular)
              Text(section.rows.count, format: .number)
                .fontWeight(.semibold)
            }
            .font(Theme.meta)
            .foregroundStyle(isSelected ? Theme.accent : Theme.inkSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isSelected ? Theme.accent.opacity(0.2) : Color.clear, in: Capsule())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text("\(section.role.displayName), ^[\(section.rows.count) item](inflect: true)"))
          .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
      }
      .padding(.horizontal)
      .padding(.bottom, 8)
    }
  }
}

private struct ProcessQueueHeader: View {
  let model: TodayReadingQueueModel

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(alignment: .firstTextBaseline) {
        Text("This morning").font(Theme.queueTitle).foregroundStyle(Theme.ink)
        Spacer()
        if let position = model.position {
          Text("\(position.index) of \(position.total)")
            .font(Theme.meta).foregroundStyle(Theme.inkTertiary)
        }
      }
      if model.doneCount > 0 {
        let roles = model.doneRoles.map(\.displayName).joined(separator: ", ")
        Label(
          roles.isEmpty ? "\(model.doneCount) done" : "\(model.doneCount) done · \(roles)",
          systemImage: "checkmark"
        )
        .font(Theme.byline)
        .foregroundStyle(Theme.accent)
      }
    }
  }
}

private struct ProcessQueueListRow: View {
  let row: TodayReadingQueueRequest.Row
  let isSelected: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(alignment: .firstTextBaseline) {
        HeadlineText(title: row.title, isUnread: row.isUnread)
          .font(Theme.queueHeadline).foregroundStyle(Theme.ink).lineLimit(2)
        Spacer(minLength: 4)
        if row.isFollowedStreamPiece {
          Image(systemName: "arrow.triangle.branch")
            .font(.caption2)
            .foregroundStyle(Theme.inkTertiary)
            .accessibilityLabel("Followed Stream")
        }
        Text(TodayArrivalLabel.text(row.arrivedAt))
          .font(Theme.meta).foregroundStyle(Theme.inkTertiary)
      }
      Text(row.sourceLabel).font(Theme.byline).foregroundStyle(Theme.inkSecondary).lineLimit(1)
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 7)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(isSelected ? Theme.paper : Color.clear)
    .overlay(alignment: .leading) {
      if isSelected { Rectangle().fill(Theme.rule).frame(width: 1) }
    }
    .listRowBackground(isSelected ? Theme.paper : Theme.paperSecondary)
    .listRowInsets(EdgeInsets(top: 1, leading: 5, bottom: 1, trailing: 5))
    .listRowSeparator(.hidden)
    .accessibilityElement(children: .combine)
  }
}
