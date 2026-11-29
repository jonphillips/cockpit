import CockpitCore
import SwiftUI

extension CompactNavigationColumn {
  init(_ column: NavigationSplitViewColumn) {
    switch column {
    case .sidebar: self = .sidebar
    case .detail: self = .detail
    default: self = .detail
    }
  }

  var navigationSplitViewColumn: NavigationSplitViewColumn {
    switch self {
    case .sidebar: .sidebar
    case .detail: .detail
    }
  }
}
