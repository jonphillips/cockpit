import Foundation

extension OfferWatchRunner {
  func report(
    _ kind: OfferWatchStatusKind, state: inout OfferWatchState, persistBeforeSend: Bool = true
  ) async {
    let now = dependencies.now()
    if let previous = state.lastStatusAt[kind.rawValue],
      dependencies.calendar().isDate(previous, inSameDayAs: now) { return }
    let previous = state.lastStatusAt[kind.rawValue]
    state.lastStatusAt[kind.rawValue] = now
    if persistBeforeSend {
      do { try await dependencies.saveState(state) }
      catch {
        restoreStatus(kind.rawValue, previous: previous, in: &state)
        dependencies.log("Offer Watch status state could not be saved: \(error.localizedDescription)")
        return
      }
    }
    let alert = OfferWatchPayload.status(
      title: kind.title, body: kind.message, collapseID: "offer-watch-status-\(kind.rawValue)")
    if let pairings = try? await dependencies.loadPairings() {
      for pairing in pairings {
        do {
          let delivery = try await dependencies.send(alert, pairing, true)
          APNsRefusalLogger.log(kind: "status", pairing: pairing, delivery: delivery, log: dependencies.log)
        } catch {
          APNsRefusalLogger.log(kind: "status", pairing: pairing, delivery: nil, log: dependencies.log)
        }
      }
    }
  }

  func reportDeadTokens(
    _ deadIDs: Set<String>, pairings: [OfferWatchPairing], state: inout OfferWatchState, now: Date
  ) async {
    let key = "deadToken"
    let previous = state.lastStatusAt[key]
    state.lastStatusAt[key] = now
    do { try await dependencies.saveState(state) }
    catch {
      restoreStatus(key, previous: previous, in: &state)
      dependencies.log("Offer Watch dead-token report state could not be saved: \(error.localizedDescription)")
      return
    }
    let alert = OfferWatchPayload.status(
      title: "Offer Watch", body: "A paired device token was rejected. Pair that device again.",
      collapseID: "offer-watch-status")
    let remaining = pairings.filter { !deadIDs.contains($0.id) }
    for pairing in remaining {
      do {
        let delivery = try await dependencies.send(alert, pairing, true)
        APNsRefusalLogger.log(kind: "status", pairing: pairing, delivery: delivery, log: dependencies.log)
      } catch {
        APNsRefusalLogger.log(kind: "status", pairing: pairing, delivery: nil, log: dependencies.log)
      }
    }
    if remaining.isEmpty {
      let deadNames = pairings.filter { deadIDs.contains($0.id) }.map(\.name)
      dependencies.log("Offer Watch removed dead pairing(s): \(deadNames.formatted()).")
    }
  }

  private func restoreStatus(_ key: String, previous: Date?, in state: inout OfferWatchState) {
    if let previous { state.lastStatusAt[key] = previous }
    else { state.lastStatusAt.removeValue(forKey: key) }
  }
}
