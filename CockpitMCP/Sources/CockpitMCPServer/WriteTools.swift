import ChatAccessKit
import CockpitCore
import Foundation
import LLMHandoffKit
import MCPServerKit

/// The one tool that writes: it stages an answer for Jon to review in the app, and changes nothing itself
/// (jon-platform ADR-0007 D3). The app's own decoder checks the text first, so a mistake comes back as an
/// error the chat can fix.
enum WriteTools {
  static func make(store: CockpitExportStore, now: @escaping @Sendable () -> Date) -> [MCPTool] {
    [
      MCPTool(
        name: "stage_find_results",
        description: "Send back what you found for the Finds the owner handed off from Cockpit. text is the block the hand-off described: the line \(FindChatResults.marker), then one JSON object. Cockpit keeps it for the owner to review; nothing is changed until they accept it. Only references from the hand-off are accepted, each once.",
        inputSchema: .object([
          "type": .string("object"),
          "properties": .object(["text": .object(["type": .string("string")])]),
          "required": .array([.string("text")]),
          "additionalProperties": .bool(false),
        ]),
        annotations: .init(readOnly: false, destructive: false, openWorld: false)
      ) { input in
        guard let text = input.objectValue?["text"]?.stringValue else {
          return .error("Provide the block in text, starting with the line \(FindChatResults.marker).")
        }
        do {
          let results = try FindChatResults.decode(text)
          let snapshot = try await store.load()
          try results.validate(known: snapshot.value.finds.compactMap(\.reference))
          let folder = try await store.folder()
          _ = try HandoffInbox(root: folder.inboxURL, fileExtension: "ckfinds")
            .stage(text, slug: "find-results", now: now())
          return .json(Staged(
            staged: results.answers.count,
            next: "Jon reviews it in Cockpit → Finds → From Chat."))
        } catch let failure as FindChatResults.Failure {
          return .error(failure.errorDescription ?? "The answers weren't in Cockpit's format.")
        } catch let failure as ReadToolError {
          return .error(failure.localizedDescription)
        } catch {
          return .error("Cockpit couldn't keep the answers. Try again in a minute.")
        }
      }
    ]
  }

  struct Staged: Encodable, Sendable {
    var staged: Int
    var next: String
  }
}
