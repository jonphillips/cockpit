import UIKit
import WebKit

enum ReaderSelectionAction {
  case note, find, teach
}

/// Uses WebKit's selection without enabling the email's content scripts or changing its markup.
@MainActor
final class EmailSelectionWebView: WKWebView {
  private var selectionOwner: UUID?
  private var selectionAction: ((ReaderSelectionAction, String) -> Void)?
  private var selectionFailure: ((String) -> Void)?

  func setSelectionActions(
    owner: UUID, action: @escaping (ReaderSelectionAction, String) -> Void, failure: @escaping (String) -> Void
  ) {
    selectionOwner = owner
    selectionAction = action
    selectionFailure = failure
  }

  /// Readers can share this view, and SwiftUI runs the next Reader's `onAppear` before the last one's
  /// `onDisappear`, so only the current owner clears. Both closures hold the Reader, which holds this view.
  func clearSelectionActions(owner: UUID) {
    guard selectionOwner == owner else { return }
    selectionOwner = nil
    selectionAction = nil
    selectionFailure = nil
  }

  override func buildMenu(with builder: any UIMenuBuilder) {
    super.buildMenu(with: builder)
    guard builder.menu(for: .standardEdit) != nil else { return }
    let actions = [
      action("Add Note", .note), action("Keep as Find", .find), action("Teach Cockpit", .teach),
    ]
    builder.insertChild(UIMenu(options: .displayInline, children: actions), atStartOfMenu: .standardEdit)
  }

  private func action(_ title: String, _ action: ReaderSelectionAction) -> UIAction {
    UIAction(title: title) { [weak self] _ in
      guard let self else { return }
      Task { @MainActor in
        do {
          let result = try await self.callAsyncJavaScript(
            "return window.getSelection().toString()", arguments: [:], in: nil, contentWorld: .defaultClient)
          guard let text = result as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
          self.selectionAction?(action, text)
        } catch {
          self.selectionFailure?(error.localizedDescription)
        }
      }
    }
  }
}
