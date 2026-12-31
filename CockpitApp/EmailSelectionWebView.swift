import UIKit
import WebKit

enum ReaderSelectionAction {
  case note, find, teach
}

/// Uses WebKit's selection without enabling the email's content scripts or changing its markup.
@MainActor
final class EmailSelectionWebView: WKWebView {
  var selectionAction: ((ReaderSelectionAction, String) -> Void)?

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

  var selectionFailure: ((String) -> Void)?
}
