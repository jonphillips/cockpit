import Foundation
import SQLiteData

extension StreamOperations {
  static func update(
    _ id: Stream.ID, draft: StreamDraft, original: StreamDraft?, name: String, publisher: String,
    locator: String, interestAreaName: String, interestAreaID: InterestArea.ID, isEssential: Bool,
    in db: Database
  ) throws {
    guard let current = try Stream.find(id).fetchOne(db) else { throw Failure.missingStream }
    if original?.name != draft.name {
      try Stream.find(id).update { $0.name = #bind(name) }.execute(db)
    }
    if original?.publisher != draft.publisher {
      try Stream.find(id).update { $0.publisher = #bind(publisher) }.execute(db)
    }
    if original?.interestAreaName != draft.interestAreaName {
      let areaID = try resolveInterestArea(interestAreaName, id: interestAreaID, in: db)
      try Stream.find(id).update { $0.interestAreaID = #bind(areaID) }.execute(db)
    }
    if original?.transport != draft.transport {
      try Stream.find(id).update { $0.transport = #bind(draft.transport) }.execute(db)
    }
    if original?.locator != draft.locator {
      try Stream.find(id).update { $0.locator = #bind(locator) }.execute(db)
    }
    if original?.handling != draft.handling {
      try Stream.find(id).update { $0.handling = #bind(draft.handling) }.execute(db)
    }
    if original?.handlingGuidance != draft.handlingGuidance {
      try Stream.find(id).update { $0.handlingGuidance = #bind(draft.handlingGuidance) }.execute(db)
    }
    let savedHandling = original?.handling != draft.handling ? draft.handling : current.handling
    if original?.isEssential != draft.isEssential || (draft.handling == .listed && original?.handling != .listed) {
      let savedEssential = savedHandling == .listed ? false : isEssential
      try Stream.find(id).update { $0.isEssential = #bind(savedEssential) }.execute(db)
    }
    if original?.isGrabBag != draft.isGrabBag {
      try Stream.find(id).update { $0.isGrabBag = #bind(draft.isGrabBag) }.execute(db)
    }
  }
}

