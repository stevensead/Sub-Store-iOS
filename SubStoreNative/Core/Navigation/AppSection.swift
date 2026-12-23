import SwiftUI

/// 分发 Tab 内部子分页：分享管理与同步产物（Artifact）。
enum DistributionSubTab: String, CaseIterable, Hashable, Identifiable, Sendable {
  case shares
  case sync

  var id: Self { self }

  var title: String {
    switch self {
    case .shares: L10n.tr("分享")
    case .sync: L10n.tr("同步")
    }
  }
}

/// 设置 Tab 待自动推入的二级路由（用于 iPhone 深链跳归档/后端管理等）。
enum SettingsRoute: String, Hashable, Identifiable, Sendable {
  case archives
  case backends

  var id: Self { self }
}

/// 主导航分区：iPhone 使用 4 枚精选主 Tab，iPad 使用 6 项平铺侧栏。
enum AppSection: String, CaseIterable, Hashable, Identifiable, Sendable {
  case subscriptions
  case files
  case distribution
  case sync
  case shares
  case archives
  case settings
  case search

  var id: Self { self }

  var title: String {
    switch self {
    case .subscriptions: L10n.tr("订阅")
    case .files: L10n.tr("文件")
    case .distribution: L10n.tr("分发")
    case .sync: L10n.tr("同步")
    case .shares: L10n.tr("分享")
    case .archives: L10n.tr("归档")
    case .settings: L10n.tr("设置")
    case .search: L10n.tr("搜索")
    }
  }

  var systemImage: String {
    switch self {
    case .subscriptions: "rectangle.stack"
    case .files: "doc.text"
    case .distribution: "paperplane"
    case .sync: "arrow.triangle.2.circlepath"
    case .shares: "square.and.arrow.up"
    case .archives: "archivebox"
    case .settings: "gearshape"
    case .search: "magnifyingglass"
    }
  }

  /// iPhone 固定 4 主 Tab：订阅 / 文件 / 分发（同步+分享）/ 设置。
  static let phoneTabs: [AppSection] = [
    .subscriptions,
    .files,
    .distribution,
    .settings,
  ]

  /// iPad 侧边栏保持平铺 6 项，充分利用大屏空间。
  static let padSidebarSections: [AppSection] = [
    .subscriptions,
    .files,
    .sync,
    .shares,
    .archives,
    .settings,
  ]
}
