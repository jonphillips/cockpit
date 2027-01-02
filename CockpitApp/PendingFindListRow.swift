import CockpitCore
import SwiftUI

struct PendingFindListRow: View {
  let row: PendingFindListRequest.Row
  let model: PendingFindListModel

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Button {
        model.select(row.id)
      } label: {
        PendingFindRowLabel(row: row, strand: model.strandedReferrals[row.id])
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      PendingFindRowActions(row: row, model: model)
    }
    .swipeActions(edge: .leading) {
      Button("Search Google", systemImage: "magnifyingglass") { model.searchTapped(row) }
        .tint(.indigo)
    }
    .swipeActions(edge: .trailing) {
      if row.section == .needsDecision {
        Button("Dismiss", systemImage: "xmark", role: .destructive) {
          Task { await model.dismiss(row.id) }
        }
        Button("Save", systemImage: "bookmark.fill") {
          Task { await model.confirm(row.id) }
        }
        .tint(.accentColor)
      } else if row.section == .dismissed {
        Button("Save", systemImage: "bookmark.fill") {
          Task { await model.confirm(row.id) }
        }
        .tint(.accentColor)
      }
    }
    .contextMenu {
      Button("Search Google", systemImage: "magnifyingglass") { model.searchTapped(row) }
      if row.section == .needsDecision || row.section == .dismissed {
        Button("Save", systemImage: "bookmark.fill") {
          Task { await model.confirm(row.id) }
        }
      }
      if row.section == .needsDecision {
        Button("Dismiss", systemImage: "xmark", role: .destructive) {
          Task { await model.dismiss(row.id) }
        }
      }
      if row.state == .confirmed {
        Button("Hand Off", systemImage: "square.and.arrow.up") { Task { await model.handOff([row.id]) } }
      }
      if row.state == .confirmed || row.state == .pending {
        if model.sendPlaceOffer(for: row).isOffered {
          Button("Send Place…", systemImage: "mappin.and.ellipse") { model.sendPlaceTapped(row) }
        }
        Button("Send to New York List", systemImage: "list.bullet") {
          Task { await model.sendToNewYorkList(row.id) }
        }
        .disabled(model.sendingFindIDs.contains(row.id))
      }
      if canSendToYesChef {
        Button("Send to Yes Chef", systemImage: "arrow.up.forward.app") {
          Task { await model.sendToYesChef(row.id) }
        }
        .disabled(model.sendingFindIDs.contains(row.id))
      }
      if let strand = model.strandedReferrals[row.id] {
        if case .unconsumed = strand {
          Button("Open Yes Chef Again", systemImage: "arrow.clockwise") {
            Task { await model.retryStrandedReferral(for: row.id) }
          }
        }
        Button("Return to Confirmed", systemImage: "arrow.uturn.backward") {
          Task { await model.returnStrandedReferralToConfirmed(for: row.id) }
        }
      }
    }
  }

  private var canSendToYesChef: Bool {
    RecipeCandidateKind.matches(row.kind) && (row.state == .pending || row.state == .confirmed)
  }
}

private struct PendingFindRowLabel: View {
  let row: PendingFindListRequest.Row
  let strand: FindReferralStrand?

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(row.name).font(.headline)
        Spacer()
        VStack(alignment: .trailing, spacing: 2) {
          Text(row.kind.capitalized).font(.caption).foregroundStyle(.secondary)
          Text(stateLabel).font(.caption2).foregroundStyle(.secondary)
        }
      }
      if !row.descriptor.isEmpty, row.descriptor.localizedCaseInsensitiveCompare(row.name) != .orderedSame {
        Text(row.descriptor).font(.subheadline)
      }
      HStack(spacing: 6) {
        Text("\(row.sourceLabel) · \(row.title)")
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.tail)
        Spacer(minLength: 4)
        Text(TodayArrivalLabel.text(row.sortDate))
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .fixedSize()
      }
      if !row.rationale.isEmpty {
        Text(row.rationale).font(.caption).foregroundStyle(.secondary).lineLimit(2)
      }
      if let strand {
        Text(strandMessage(strand))
          .font(.caption)
          .foregroundStyle(.orange)
      }
    }
  }

  private var stateLabel: String {
    if row.section == .dismissed { return "Dismissed" }
    return switch row.state {
    case .pending: "Needs a decision"
    case .confirmed: "Saved"
    case .referred: "Sent to Yes Chef"
    case .handedOff: "Added to Yes Chef"
    case .onErrandList: "On your New York list"
    case .declined: "Declined by Yes Chef"
    case .dismissed: "Dismissed"
    }
  }

  private func strandMessage(_ strand: FindReferralStrand) -> String {
    switch strand {
    case .unconsumed: "Yes Chef hasn't picked up this referral yet."
    case .unreadableReply: "Yes Chef's reply couldn't be read."
    }
  }
}

private struct PendingFindRowActions: View {
  let row: PendingFindListRequest.Row
  let model: PendingFindListModel

  var body: some View {
    if hasDecisionActions {
      HStack(spacing: 12) {
        if row.section == .needsDecision || row.section == .dismissed {
          Button("Save", systemImage: "bookmark.fill") {
            Task { await model.confirm(row.id) }
          }
          .tint(.accentColor)
        }
        if row.section == .needsDecision {
          Button("Dismiss", systemImage: "xmark", role: .destructive) {
            Task { await model.dismiss(row.id) }
          }
        }
        if model.sendPlaceOffer(for: row) == .leading {
          Button("Send Place…", systemImage: "mappin.and.ellipse") { model.sendPlaceTapped(row) }
        }
        if canSendToYesChef {
          Button("Send to Yes Chef", systemImage: "arrow.up.forward.app") {
            Task { await model.sendToYesChef(row.id) }
          }
          .disabled(model.sendingFindIDs.contains(row.id))
        }
      }
      .font(.subheadline)
      .buttonStyle(.borderless)
    }

    if let strand = model.strandedReferrals[row.id] {
      HStack {
        if case .unconsumed = strand {
          Button("Open Yes Chef Again", systemImage: "arrow.clockwise") {
            Task { await model.retryStrandedReferral(for: row.id) }
          }
        }
        Button("Return to Confirmed", systemImage: "arrow.uturn.backward") {
          Task { await model.returnStrandedReferralToConfirmed(for: row.id) }
        }
        .tint(.secondary)
      }
      .font(.caption)
      .buttonStyle(.borderless)
      .accessibilityIdentifier("stranded-referral-\(strand.referralID.uuidString.lowercased())")
    }
  }

  private var canSendToYesChef: Bool {
    RecipeCandidateKind.matches(row.kind) && (row.state == .pending || row.state == .confirmed)
  }

  private var hasDecisionActions: Bool {
    row.section == .needsDecision || row.section == .dismissed || canSendToYesChef
      || model.sendPlaceOffer(for: row) == .leading
  }
}
