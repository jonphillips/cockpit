import SwiftUI

struct SectionLabel<Accessory: View>: View {
  let title: String
  let count: Int
  let accessory: Accessory

  init(title: String, count: Int, @ViewBuilder accessory: () -> Accessory) {
    self.title = title
    self.count = count
    self.accessory = accessory()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.sectionLabelRuleSpacing) {
      Rectangle()
        .fill(Theme.ink)
        .frame(height: 1)

      HStack(spacing: 8) {
        Text(title.uppercased())
          .font(Theme.sectionLabel)
          .tracking(Theme.sectionLabelTracking)
          .foregroundStyle(Theme.ink)
          .accessibilityLabel("\(title), \(count)")
        accessory
        Spacer(minLength: 8)
        Text(count, format: .number)
          .font(Theme.sectionLabel)
          .tracking(0.4)
          .foregroundStyle(Theme.inkTertiary)
          .accessibilityHidden(true)
      }
    }
    .accessibilityElement(children: .contain)
  }
}

extension SectionLabel where Accessory == EmptyView {
  init(title: String, count: Int) {
    self.init(title: title, count: count) { EmptyView() }
  }
}

#Preview("Section label · light") {
  SectionLabel(title: "Daily news", count: 6)
    .padding()
    .background(Theme.paper)
    .preferredColorScheme(.light)
}

#Preview("Section label · dark") {
  SectionLabel(title: "Daily news", count: 6)
    .padding()
    .background(Theme.paper)
    .preferredColorScheme(.dark)
}
