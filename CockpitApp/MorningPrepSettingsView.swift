import CockpitCore
import SwiftUI

struct MorningPrepSettingsView: View {
  let model: MorningPrep

  var body: some View {
    List {
      Section {
        Text("Set up a personal automation in Shortcuts: choose Time of Day, set 6:50 AM, add Prepare Cockpit, and turn off Ask Before Running.")
          .font(.callout)
        if let failure = model.scheduleFailure {
          Text("Background refresh couldn't be scheduled: \(failure)")
            .foregroundStyle(.secondary)
        }
      } header: {
        Text("Set up the automation")
      }

      Section("Last 14 days") {
        if model.records.isEmpty {
          ContentUnavailableView("No runs yet", systemImage: "sunrise")
        } else {
          ForEach(model.records) { run in
            DisclosureGroup {
              runDetails(run, records: model.records, isLive: model.status(for: run) == .running)
            } label: {
              VStack(alignment: .leading, spacing: 3) {
                HStack {
                  Text(morningPrepStatusLabel(model.status(for: run))).fontWeight(.semibold)
                  Spacer()
                  Text(run.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .foregroundStyle(.secondary)
                }
                Text("\(triggerName(run.trigger)) · \(run.endedAt?.formatted(date: .omitted, time: .shortened) ?? "Didn't finish")")
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
            }
          }
        }
      }
    }
    .navigationTitle("Morning prep")
  }
}

private func runDetails(_ run: MorningPrepRun, records: [MorningPrepRun], isLive: Bool) -> some View {
  Group {
    if run.outcome == .alreadyReady {
      LabeledContent("Result", value: "Already ready")
    } else if run.outcome == .joined {
      LabeledContent("Result", value: "Joined \(joinedRunDescription(run, records: records))")
    } else {
      LabeledContent("Mail", value: stageDescription(mailDescription(run.mail), start: run.mailStartedAt, end: run.mailEndedAt, isLive: isLive))
      if let breakdown = run.mailBreakdown {
        LabeledContent("Mail detail", value: breakdown.mailDetailDescription)
        if let writes = breakdown.writeBreakdown {
          LabeledContent("Mail writes", value: writeDescription(writes))
        }
      }
      if let failed = run.policyResult?.failed, failed > 0 {
        LabeledContent("Policies detail", value: "Couldn't trash \(failed)")
      }
      if let start = run.policiesStartedAt {
        LabeledContent("Policies", value: stageDescription(policiesDescription(run.policyResult), start: start, end: run.policiesEndedAt, isLive: isLive))
      }
      LabeledContent("Feeds", value: stageDescription(feedsDescription(run.feeds), start: run.feedsStartedAt, end: run.feedsEndedAt, isLive: isLive))
      if let writes = run.feedsBreakdown {
        LabeledContent("Feeds writes", value: writeDescription(writes))
      }
      if let statements = run.slowStatements, !statements.isEmpty {
        ForEach(statements.indices, id: \.self) { index in
          let statement = statements[index]
          VStack(alignment: .leading, spacing: 3) {
            Text(String(format: "%.2f s · %@", statement.durationSeconds, statement.ranAt.formatted(date: .omitted, time: .shortened)))
              .font(.caption).foregroundStyle(.secondary)
            Text(statement.sql).font(.caption2).textSelection(.enabled)
          }
        }
      }
      LabeledContent("Offer summaries", value: stageDescription(summariesDescription(run.summaries), start: run.summariesStartedAt, end: run.summariesEndedAt, isLive: isLive))
      if let stopped = stoppedStageDescription(run, isLive: isLive) {
        Text(stopped).font(.callout).foregroundStyle(.secondary)
      }
    }
  }
}

private func writeDescription(_ writes: MorningPrepWriteBreakdown) -> String {
  let slowest = writes.slowestWrite.map { " · slowest wait \(String(format: "%.1f", $0.waitSeconds)) s" } ?? ""
  let rolledBack: String
  if let count = writes.rolledBack, count > 0 {
    rolledBack = " · rolled back \(count) (\(writes.rolledBackMessages ?? 0) messages, \(String(format: "%.1f", writes.rolledBackSeconds ?? 0)) s)"
  } else {
    rolledBack = ""
  }
  return "\(writes.commits) commits · wait \(String(format: "%.1f", writes.writeWaitSeconds)) s · work \(String(format: "%.1f", writes.writeWorkSeconds)) s · return \(String(format: "%.1f", writes.writeReturnSeconds)) s\(slowest)\(rolledBack)"
}

private func morningPrepStatusLabel(_ status: MorningPrepRunStatus) -> String {
  switch status {
  case .alreadyReady: "Already ready"
  case .ready: "Ready"
  case .updated: "Updated"
  case .notReady: "Not ready"
  case .running: "Running"
  case .didntFinish: "Didn't finish"
  case .joined: "Joined"
  }
}

private func joinedRunDescription(_ run: MorningPrepRun, records: [MorningPrepRun]) -> String {
  guard let joinedID = run.joinedRunID, let joined = records.first(where: { $0.id == joinedID }) else {
    return "another run"
  }
  return "\(triggerName(joined.trigger)) at \(joined.startedAt.formatted(date: .omitted, time: .shortened))"
}

private func stageDescription(_ result: String, start: Date?, end: Date?, isLive: Bool) -> String {
  guard let start else { return result }
  guard let end else { return isLive ? "\(result) · running for \(duration(from: start, to: .now))" : result }
  return "\(result) · \(duration(from: start, to: end))"
}

private func stoppedStageDescription(_ run: MorningPrepRun, isLive: Bool) -> String? {
  guard run.state != .finished, !isLive else { return nil }
  let stages: [(String, Date?, Date?)] = [
    ("Mail", run.mailStartedAt, run.mailEndedAt),
    ("Policies", run.policiesStartedAt, run.policiesEndedAt),
    ("Feeds", run.feedsStartedAt, run.feedsEndedAt),
    ("Offer summaries", run.summariesStartedAt, run.summariesEndedAt)
  ]
  guard let (name, start, _) = stages.first(where: { $0.1 != nil && $0.2 == nil }), let start else { return nil }
  // Records save at stage boundaries, so when the process died is unknown: name the stage's start.
  return "Stopped in \(name), which started at \(start.formatted(date: .omitted, time: .shortened))"
}

private func duration(from start: Date, to end: Date) -> String {
  let seconds = max(0, end.timeIntervalSince(start))
  if seconds >= 60 { return "\(Int(seconds) / 60) min \(Int(seconds) % 60) s" }
  return String(format: "%.1f s", seconds)
}

private func triggerName(_ trigger: MorningPrepTrigger) -> String {
  switch trigger {
  case .manualPrepare: "Prepare button"
  default: trigger.rawValue.capitalized
  }
}

private func mailDescription(_ result: MorningPrepMailResult?) -> String {
  switch result {
  case let .synced(count): "Synced · \(count) messages"
  case .skippedFresh: "Skipped · already fresh"
  case .notAuthorized: "Not updated · sign in to Gmail"
  case let .failed(message): "Failed · \(message)"
  case .outOfTime: "Out of time"
  case nil: "Didn't finish"
  }
}

private func policiesDescription(_ result: GmailPolicyResult?) -> String {
  switch result?.stop {
  case nil: "Applied"
  case .authorization, .notConfigured: "Not finished · sign in to Gmail"
  case .cancelled, .unavailable: "Didn't finish"
  }
}

private func feedsDescription(_ result: MorningPrepFeedsResult?) -> String {
  switch result {
  case let .completed(succeeded, attempted): "\(succeeded) of \(attempted) loaded"
  case .skippedFresh: "Skipped · already fresh"
  case .outOfTime: "Out of time"
  case nil: "Didn't finish"
  }
}

private func summariesDescription(_ result: MorningPrepSummariesResult?) -> String {
  switch result {
  case let .completed(done, waiting): "\(done) done · \(waiting) waiting"
  case .skipped: "Skipped"
  case .outOfTime: "Out of time"
  case nil: "Didn't finish"
  }
}
