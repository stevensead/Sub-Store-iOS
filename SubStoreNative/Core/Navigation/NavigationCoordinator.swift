import Foundation
import Observation

enum NavigationCommandKind: Equatable, Sendable {
  case create
  case refresh
}

struct NavigationCommand: Equatable, Sendable {
  let id = UUID()
  let kind: NavigationCommandKind
}

@MainActor
@Observable
final class NavigationCoordinator {
  var selectedSection = AppSection.subscriptions
  /// iPhone「分发」Tab 当前选中的子分页（分享 / 同步），默认展示「分享」。
  var distributionSubTab = DistributionSubTab.shares
  /// iPhone 设置页待自动推入的子路由（如深链跳归档）。
  var pendingSettingsRoute: SettingsRoute?
  /// 当前窗口是否处于 Regular 宽屏模式（iPad SplitView）。
  var isRegularWidth = false

  private(set) var target: DeepLinkTarget?
  private(set) var errorMessage: String?
  private(set) var command: NavigationCommand?
  /// 用户在搜索页再次点击底栏搜索按钮（或从其他页双击搜索按钮）时递增，驱动搜索框聚焦。
  private(set) var searchFocusRequestID = 0

  func requestSearchFocus() {
    searchFocusRequestID &+= 1
  }

  func handle(_ url: URL, isRegular: Bool? = nil) {
    do {
      open(try DeepLinkParser.parse(url), isRegular: isRegular)
    } catch {
      target = nil
      errorMessage = error.localizedDescription
    }
  }

  func open(_ target: DeepLinkTarget, isRegular: Bool? = nil) {
    self.target = target
    errorMessage = nil
    let regular = isRegular ?? isRegularWidth
    applyNavigation(for: target, isRegular: regular)
  }

  func select(_ section: AppSection, isRegular: Bool? = nil) {
    let regular = isRegular ?? isRegularWidth
    applySection(section, isRegular: regular)
    target = .section(section)
  }

  /// 窗口尺寸在 Compact / Regular 之间切换时，自动将当前选区归一化到目标布局支持的分区。
  func updateLayout(isRegular: Bool) {
    isRegularWidth = isRegular
    if isRegular {
      if selectedSection == .distribution {
        selectedSection = distributionSubTab == .shares ? .shares : .sync
      }
    } else {
      switch selectedSection {
      case .sync:
        selectedSection = .distribution
        distributionSubTab = .sync
      case .shares:
        selectedSection = .distribution
        distributionSubTab = .shares
      case .archives:
        selectedSection = .settings
        pendingSettingsRoute = .archives
      default:
        break
      }
    }
  }

  /// 判断某个逻辑业务分区在当前布局下是否处于激活状态（供快捷键与命令分发复用）。
  func isActive(logicalSection: AppSection) -> Bool {
    if isRegularWidth {
      return selectedSection == logicalSection
    }
    switch logicalSection {
    case .sync:
      return selectedSection == .distribution && distributionSubTab == .sync
    case .shares:
      return selectedSection == .distribution && distributionSubTab == .shares
    default:
      return selectedSection == logicalSection
    }
  }

  func send(_ kind: NavigationCommandKind) {
    command = NavigationCommand(kind: kind)
  }

  func consumeTarget(if predicate: (DeepLinkTarget) -> Bool) {
    if let target, predicate(target) {
      self.target = nil
    }
  }

  func consumePendingSettingsRoute(_ route: SettingsRoute? = nil) {
    if let route {
      if pendingSettingsRoute == route {
        pendingSettingsRoute = nil
      }
    } else {
      pendingSettingsRoute = nil
    }
  }

  func consumeCommand(_ id: UUID) {
    if command?.id == id {
      command = nil
    }
  }

  func dismissError() {
    errorMessage = nil
  }

  private func applyNavigation(for target: DeepLinkTarget, isRegular: Bool) {
    switch target {
    case .connect:
      break
    case .section(let section):
      applySection(section, isRegular: isRegular)
    case .subscription, .collection:
      selectedSection = .subscriptions
    case .file:
      selectedSection = .files
    case .artifact:
      applySection(.sync, isRegular: isRegular)
    case .share:
      applySection(.shares, isRegular: isRegular)
    case .importedFile(_, let kind):
      switch kind {
      case .subscriptions:
        selectedSection = .subscriptions
      case .files:
        selectedSection = .files
      case .backup:
        selectedSection = .settings
      }
    }
  }

  private func applySection(_ section: AppSection, isRegular: Bool) {
    if isRegular {
      pendingSettingsRoute = nil
      switch section {
      case .distribution:
        selectedSection = distributionSubTab == .shares ? .shares : .sync
      case .sync:
        distributionSubTab = .sync
        selectedSection = .sync
      case .shares:
        distributionSubTab = .shares
        selectedSection = .shares
      default:
        selectedSection = section
      }
    } else {
      switch section {
      case .sync:
        distributionSubTab = .sync
        selectedSection = .distribution
      case .shares:
        distributionSubTab = .shares
        selectedSection = .distribution
      case .archives:
        selectedSection = .settings
        pendingSettingsRoute = .archives
      case .distribution:
        selectedSection = .distribution
      default:
        selectedSection = section
      }
    }
  }
}

extension DeepLinkTarget {
  var section: AppSection? {
    switch self {
    case .connect:
      nil
    case .section(let section):
      section
    case .subscription, .collection:
      .subscriptions
    case .file:
      .files
    case .artifact:
      .sync
    case .share:
      .shares
    case .importedFile(_, let kind):
      switch kind {
      case .subscriptions: .subscriptions
      case .files: .files
      case .backup: .settings
      }
    }
  }
}
