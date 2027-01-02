import CockpitCore
import SwiftUI

struct PendingFindListContent: View {
  @Bindable var model: PendingFindListModel

  var body: some View {
    List(selection: selectionBinding) {
      FindChatAnswerSection(model: model)
      if !model.needsDecisionRows.isEmpty {
        Section {
          ForEach(model.needsDecisionRows) { row in
            PendingFindListRow(row: row, model: model).tag(row.id)
          }
        } header: {
          HStack {
            Text("Needs a decision").textCase(nil)
            Spacer()
            if model.needsDecisionCount >= 2 {
              Button("Dismiss All", role: .destructive) {
                Task { await model.dismissAll(model.needsDecisionRows.map(\.id)) }
              }
              .textCase(nil)
              .buttonStyle(.borderless)
            }
          }
        } footer: {
          findsFooter
        }
      }

      if !model.savedRows.isEmpty {
        Section {
          ForEach(model.savedRows) { row in
            PendingFindListRow(row: row, model: model).tag(row.id)
          }
        } header: {
          Text("Saved")
        } footer: {
          if model.needsDecisionRows.isEmpty { findsFooter }
        }
      }

      if !model.resolvedRows.isEmpty {
        Section {
          ForEach(model.resolvedRows) { row in
            PendingFindListRow(row: row, model: model).tag(row.id)
          }
        } header: {
          Text("Resolved")
        } footer: {
          if model.needsDecisionRows.isEmpty && model.savedRows.isEmpty { findsFooter }
        }
      }

      if model.showDismissed && !model.dismissedRows.isEmpty {
        Section {
          ForEach(model.dismissedRows) { row in
            PendingFindListRow(row: row, model: model).tag(row.id)
          }
        } header: {
          Text("Dismissed")
        } footer: {
          if model.needsDecisionRows.isEmpty && model.savedRows.isEmpty && model.resolvedRows.isEmpty {
            findsFooter
          }
        }
      }
    }
    .overlay {
      if model.rows.isEmpty {
        ContentUnavailableView(
          "No Finds", systemImage: "sparkle.magnifyingglass",
          description: Text("Useful things extracted from judgment will appear here."))
      }
    }
    .navigationTitle("Finds")
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        if let undoCount = model.undoBatch?.count {
          Button {
            Task { await model.undoDismissAll() }
          } label: {
            Label("Undo", systemImage: "arrow.uturn.backward")
          }
          .accessibilityLabel("Undo dismissing \(undoCount) Finds")
        }
      }
      ToolbarItem(placement: .topBarTrailing) {
        Menu("Chat", systemImage: "bubble.left.and.text.bubble.right") {
          Button("Hand Off Saved Finds", systemImage: "square.and.arrow.up") {
            Task { await model.handOff(model.savedRows.map(\.id)) }
          }
          .disabled(model.savedRows.isEmpty)
          FindChatPasteButton(model: model)
        }
      }
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          model.setShowDismissed(!model.showDismissed)
        } label: {
          Label(
            model.showDismissed ? "Hide Dismissed" : "Show Dismissed",
            systemImage: model.showDismissed ? "eye.slash" : "eye")
        }
      }
    }
  }

  private var selectionBinding: Binding<PendingFind.ID?> {
    Binding(get: { model.selectedFindID }, set: model.select)
  }

  private var findsFooter: some View {
    Text("Finds wait here until an app can take them. Recipes can go to Yes Chef now; the rest stay until an app exists.")
  }

}
