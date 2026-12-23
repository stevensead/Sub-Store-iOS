import SwiftUI
import UIKit
import os

struct PhoneRootView: View {
  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(NavigationCoordinator.self) private var coordinator
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.displayScale) private var displayScale
  @Environment(\.locale) private var locale

  /// 切换「搜索按钮独立单列」时短暂无动画卸载再重建搜索槽位（仅影响第 5 个搜索 Tab，绝不重建前 4 个主 Tab 的 `NavigationStack`），
  /// 规避 iOS 26/27 `UITabBarController` 同帧原地将 `UISearchTab` / `prominent` 替换为普通 `UITab` 时不拆除右侧独立圆钮的系统缓存。
  @State private var isTransitioningSearchTabMode = false
  @State private var searchTabTransitionToken = 0

  /// 原生 `TabView` 选中值：为「独立搜索圆钮」与「并入主胶囊搜索」分配不同身份，
  /// 避免 SwiftUI 复用同一底层 `UITab` / `UISearchTab` 实例导致动态切换「搜索按钮独立单列」无法即时生效，
  /// 同时保持前 4 个主 Tab 身份不变、绝不重建 `TabView` 与二级 `NavigationStack`。
  private enum NativeTabSelection: Hashable {
    case subscriptions
    case files
    case distribution
    case settings
    case searchStandalone
    case searchInline

    init(section: AppSection, showSearch: Bool, separateSearchOrb: Bool) {
      switch section {
      case .subscriptions:
        self = .subscriptions
      case .files:
        self = .files
      case .distribution, .sync, .shares:
        self = .distribution
      case .settings, .archives:
        self = .settings
      case .search:
        if showSearch {
          self = separateSearchOrb ? .searchStandalone : .searchInline
        } else {
          self = .subscriptions
        }
      }
    }

    var section: AppSection {
      switch self {
      case .subscriptions: .subscriptions
      case .files: .files
      case .distribution: .distribution
      case .settings: .settings
      case .searchStandalone, .searchInline: .search
      }
    }
  }

  /// 独立搜索槽位角色：iOS 27+ 使用系统新增的 `.prominent` 独立成右侧悬浮液态玻璃圆钮，
  /// iOS 18–26 维持 `.search` 原生独立圆钮行为。
  static var standaloneSearchTabRole: TabRole {
    if #available(iOS 27.0, *) {
      return .prominent
    }
    return .search
  }

  init() {
    Self.configureTabBarAppearance()
  }

  var body: some View {
    let _ = preferences.themeRevision
    let activeTint = SubStorePalette.tabBarSelectionTint(
      for: colorScheme,
      palette: preferences.themePalette
    )
    let minimal = preferences.useMinimalIconTabBar
    let tabSelection = Binding<NativeTabSelection>(
      get: {
        NativeTabSelection(
          section: coordinator.selectedSection,
          showSearch: preferences.showTabBarSearch,
          separateSearchOrb: preferences.separateTabBarSearchOrb
        )
      },
      set: { next in
        let target = next.section
        if target == .search && coordinator.selectedSection == .search {
          coordinator.requestSearchFocus()
        }
        coordinator.selectedSection = target
      }
    )

    TabView(selection: tabSelection) {
      Tab(value: NativeTabSelection.subscriptions) {
        NavigationStack {
          SubscriptionListView()
        }
        .tint(activeTint)
      } label: {
        tabLabel(for: .subscriptions, minimal: minimal)
      }

      Tab(value: NativeTabSelection.files) {
        NavigationStack {
          FileListView()
        }
        .tint(activeTint)
      } label: {
        tabLabel(for: .files, minimal: minimal)
      }

      Tab(value: NativeTabSelection.distribution) {
        NavigationStack {
          DistributionRootView()
        }
        .tint(activeTint)
      } label: {
        tabLabel(for: .distribution, minimal: minimal)
      }

      Tab(value: NativeTabSelection.settings) {
        NavigationStack {
          SettingsHomeView()
        }
        .tint(activeTint)
      } label: {
        tabLabel(for: .settings, minimal: minimal)
      }
      .badge(appState.hasAvailableUpdate ? Text(verbatim: L10n.tr("新")) : nil)

      if preferences.showTabBarSearch && !isTransitioningSearchTabMode {
        if preferences.separateTabBarSearchOrb {
          if #available(iOS 27.0, *) {
            Tab(value: NativeTabSelection.searchStandalone, role: .prominent) {
              searchTabContent(activeTint: activeTint)
            } label: {
              tabLabel(for: .search, minimal: minimal)
            }
          } else {
            Tab(value: NativeTabSelection.searchStandalone, role: .search) {
              searchTabContent(activeTint: activeTint)
            } label: {
              tabLabel(for: .search, minimal: minimal)
            }
          }
        } else {
          Tab(value: NativeTabSelection.searchInline) {
            searchTabContent(activeTint: activeTint)
          } label: {
            tabLabel(for: .search, minimal: minimal)
          }
        }
      }
    }
    // 显式按当前 colorScheme 与 themePalette 提供纯静态 sRGB 高对比强调色，且外层不施加 foregroundStyle，
    // 完整保留 iOS 26/27 Liquid Glass TabBar 原生模板着色：选中态图标高亮清晰、失焦后自然恢复未选中色。
    .tint(activeTint)
    .subStoreTabBarScrollBehavior(preferences.tabBarScrollBehavior)
    .onChange(of: preferences.separateTabBarSearchOrb) { _, _ in
      handleSearchTabModeTransition()
    }
    .onChange(of: preferences.showTabBarSearch) { _, showSearch in
      if !showSearch {
        searchTabTransitionToken &+= 1
        isTransitioningSearchTabMode = false
        if coordinator.selectedSection == .search {
          coordinator.selectedSection = .subscriptions
        }
      }
    }
    .background {
      NativeTabBarBridge(
        syncConfig: NativeTabBarSyncConfig(
          colorScheme: colorScheme,
          palette: preferences.themePalette,
          useMinimalIconTabBar: minimal,
          showSearch: preferences.showTabBarSearch,
          separateSearchOrb: preferences.separateTabBarSearchOrb,
          isTransitioningSearchMode: isTransitioningSearchTabMode,
          selectedSection: coordinator.selectedSection,
          tabBarScrollBehavior: preferences.tabBarScrollBehavior,
          displayScale: displayScale,
          locale: preferences.effectiveLocale
        ),
        onRetapSearch: {
          coordinator.requestSearchFocus()
        }
      )
      .allowsHitTesting(false)
    }
  }

  /// iOS 26/27 `UITabBar` 在同帧将 `UISearchTab` / `prominent` 替换为普通 `UITab` 时不会拆除右侧独立圆钮；
  /// 先无动画卸载旧搜索 Tab 约 50ms 待 UIKit 提交 4-Tab 状态，再无动画挂载新形态，
  /// 全程保留原 `TabView` 与二级 `NavigationStack` 栈不掉页。
  @MainActor
  private func handleSearchTabModeTransition() {
    guard preferences.showTabBarSearch else {
      return
    }
    searchTabTransitionToken &+= 1
    let token = searchTabTransitionToken
    let wasOnSearch = coordinator.selectedSection == .search

    var hideTx = Transaction()
    hideTx.disablesAnimations = true
    withTransaction(hideTx) {
      isTransitioningSearchTabMode = true
    }

    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(50))
      guard searchTabTransitionToken == token else { return }
      var showTx = Transaction()
      showTx.disablesAnimations = true
      withTransaction(showTx) {
        isTransitioningSearchTabMode = false
        if wasOnSearch && preferences.showTabBarSearch {
          coordinator.selectedSection = .search
        }
      }
      DispatchQueue.main.async {
        NotificationCenter.default.post(name: .subStoreNativeTabBarRevealRequested, object: nil)
      }
    }
  }

  @ViewBuilder
  private func tabLabel(for section: AppSection, minimal: Bool) -> some View {
    let icon = MinimalTabIconRenderer.image(
      for: section,
      useMinimalIconTabBar: minimal,
      scale: displayScale
    )
    if minimal {
      Image(uiImage: icon)
        .renderingMode(.template)
        .accessibilityLabel(section.title)
    } else {
      Label {
        Text(verbatim: section.title)
      } icon: {
        Image(uiImage: icon)
          .renderingMode(.template)
      }
    }
  }

  @ViewBuilder
  private func searchTabContent(activeTint: Color) -> some View {
    NavigationStack {
      GlobalSearchView()
    }
    .tint(activeTint)
  }

  /// 同步刷新活跃 `UITabBarController` 与 `UITabBar`：
  /// - 严格校验 `tabs.count == sections.count`，同步 `title`、`image`、`selectedImage` 与 `accessibilityLabel`；
  /// - iOS 27+ 显式同步 `setProminentTabIdentifier(_:animated:)`，确保「搜索按钮独立单列」独立/合并即时生效；
  /// - 仅在 `forceTabReload || tabPropertiesChanged` 且防重入时，在 `UIView.performWithoutAnimation` 中幂等重提交 `setTabs(_:animated:)` 并保持 `selectedTab` 与 `prominentTabIdentifier`；
  /// - 严格执行 `tabBar.items` 4/5 槽位边界匹配（不越界、不在 iOS 26+ 覆写 `imageInsets` / `titlePositionAdjustment`）。
  @MainActor
  @discardableResult
  static func syncActiveTabBar(
    tabBarController: UITabBarController?,
    tabBar: UITabBar,
    config: NativeTabBarSyncConfig,
    forceTabReload: Bool,
    isReloadingTabs: inout Bool
  ) -> Bool {
    let tint = config.palette.resolvedControlUIColor(dark: config.colorScheme == .dark)
    if tabBar.tintColor != tint {
      tabBar.tintColor = tint
    }

    let sections = NativeTabBarPolicy.sections(
      showSearch: config.showSearch,
      isTransitioningSearchMode: config.isTransitioningSearchMode
    )
    let scale = tabBar.traitCollection.displayScale > 0
      ? tabBar.traitCollection.displayScale
      : config.displayScale

    var didMutate = false
    var searchTabIndexForTitlePreservation: Int?

    if let tabBarController {
      let tabs = tabBarController.tabs
      if tabs.count == sections.count {
        var tabPropertiesChanged = false
        for (index, tab) in tabs.enumerated() {
          let section = sections[index]
          let isSearchTab = tab is UISearchTab
          if isSearchTab {
            searchTabIndexForTitlePreservation = index
          }
          let localizedTitle = Self.localizedTabTitle(for: section, locale: config.locale)
          let icon = MinimalTabIconRenderer.image(
            for: section,
            useMinimalIconTabBar: config.useMinimalIconTabBar,
            scale: scale
          )
          if tab.image !== icon {
            tab.image = icon
            tabPropertiesChanged = true
          }
          if #available(iOS 26.1, *) {
            if tab.selectedImage !== icon {
              tab.selectedImage = icon
              tabPropertiesChanged = true
            }
          }
          if config.useMinimalIconTabBar {
            // iOS 26 `UISearchTab` 悬浮圆钮本身不显示标题文字，但 VoiceOver 依赖其非空 `title`；
            // 其余所有普通 `UITab`（含 iOS 27 `role: .prominent` 独立搜索与合并搜索）均清空 `title` 仅保留 `accessibilityLabel`。
            let desiredTitle = isSearchTab ? localizedTitle : ""
            if tab.title != desiredTitle {
              tab.title = desiredTitle
              tabPropertiesChanged = true
            }
            if tab.accessibilityLabel != localizedTitle {
              tab.accessibilityLabel = localizedTitle
            }
          } else {
            if tab.title != localizedTitle {
              tab.title = localizedTitle
              tabPropertiesChanged = true
            }
            if tab.accessibilityLabel != nil {
              tab.accessibilityLabel = nil
            }
          }
        }

        var desiredProminentID: String?
        if #available(iOS 27.0, *) {
          desiredProminentID = NativeTabBarPolicy.resolvedProminentTabIdentifier(
            tabIdentifiers: tabs.map(\.identifier),
            showSearch: config.showSearch,
            separateSearchOrb: config.separateSearchOrb,
            isTransitioningSearchMode: config.isTransitioningSearchMode
          )
          if tabBarController.prominentTabIdentifier != desiredProminentID {
            tabBarController.setProminentTabIdentifier(desiredProminentID, animated: false)
            tabPropertiesChanged = true
          }
        }

        if (forceTabReload || tabPropertiesChanged) && !isReloadingTabs {
          isReloadingTabs = true
          defer { isReloadingTabs = false }
          let preservedSelected = tabBarController.selectedTab
          UIView.performWithoutAnimation {
            tabBarController.setTabs(tabs, animated: false)
            if let preservedSelected, tabBarController.selectedTab !== preservedSelected {
              tabBarController.selectedTab = preservedSelected
            }
            if #available(iOS 27.0, *) {
              if tabBarController.prominentTabIdentifier != desiredProminentID {
                tabBarController.setProminentTabIdentifier(desiredProminentID, animated: false)
              }
            }
          }
          didMutate = true
        } else if tabPropertiesChanged {
          didMutate = true
        }
      }
    }

    if let items = tabBar.items,
      let itemSections = NativeTabBarPolicy.itemSections(itemCount: items.count, sections: sections)
    {
      for (index, item) in items.enumerated() {
        let section = itemSections[index]
        let localizedTitle = Self.localizedTabTitle(for: section, locale: config.locale)
        let icon = MinimalTabIconRenderer.image(
          for: section,
          useMinimalIconTabBar: config.useMinimalIconTabBar,
          scale: scale
        )
        if item.image !== icon {
          item.image = icon
          didMutate = true
        }
        if item.selectedImage !== icon {
          item.selectedImage = icon
          didMutate = true
        }
        if config.useMinimalIconTabBar {
          let desiredItemTitle: String? =
            (searchTabIndexForTitlePreservation == index) ? localizedTitle : nil
          if item.title != desiredItemTitle {
            item.title = desiredItemTitle
            didMutate = true
          }
          if item.accessibilityLabel != localizedTitle {
            item.accessibilityLabel = localizedTitle
          }
        } else {
          if item.title != localizedTitle {
            item.title = localizedTitle
            didMutate = true
          }
          if item.accessibilityLabel != nil {
            item.accessibilityLabel = nil
          }
        }
        if #unavailable(iOS 26.0) {
          let targetInsets =
            config.useMinimalIconTabBar
            ? UIEdgeInsets(top: 6, left: 0, bottom: -6, right: 0)
            : .zero
          if item.imageInsets != targetInsets {
            item.imageInsets = targetInsets
            didMutate = true
          }
        }
      }
    }

    tabBar.setNeedsLayout()
    if tabBar.window != nil && !tabBar.isHidden {
      tabBar.layoutIfNeeded()
    }
    return didMutate
  }

  nonisolated static func localizedTabTitle(for section: AppSection, locale: Locale) -> String {
    let languageCode = locale.identifier
    switch section {
    case .subscriptions: return L10n.tr("订阅", languageCode: languageCode)
    case .files: return L10n.tr("文件", languageCode: languageCode)
    case .distribution: return L10n.tr("分发", languageCode: languageCode)
    case .sync: return L10n.tr("同步", languageCode: languageCode)
    case .shares: return L10n.tr("分享", languageCode: languageCode)
    case .archives: return L10n.tr("归档", languageCode: languageCode)
    case .settings: return L10n.tr("设置", languageCode: languageCode)
    case .search: return L10n.tr("搜索", languageCode: languageCode)
    }
  }

  /// 仅为 iOS 18–25 配置 `UITabBarAppearance` 降灰样式；
  /// iOS 26+ 彻底交由 Liquid Glass 原生渲染，严禁覆写 `UITabBar.appearance()` / `UITabBarItem.appearance()` 避免深色 trait 冲突。
  private static func configureTabBarAppearance() {
    if #available(iOS 26.0, *) {
      return
    }
    let appearance = UITabBarAppearance()
    appearance.configureWithDefaultBackground()
    let layouts = [
      appearance.stackedLayoutAppearance,
      appearance.inlineLayoutAppearance,
      appearance.compactInlineLayoutAppearance,
    ]
    for layout in layouts {
      layout.normal.iconColor = SubStorePalette.uiIconInk
      layout.normal.titleTextAttributes = [.foregroundColor: SubStorePalette.uiInk3]
      layout.selected.iconColor = SubStorePalette.uiControl
      layout.selected.titleTextAttributes = [.foregroundColor: SubStorePalette.uiControl]
    }
    let tabBar = UITabBar.appearance()
    tabBar.standardAppearance = appearance
    tabBar.scrollEdgeAppearance = appearance
  }
}

/// 原生底栏纯值策略（供单测验证 iOS 27 `TabRole.prominent`、`prominentTabIdentifier`、Tab 序列与 `tabBar.items` 4/5 槽位映射边界）。
nonisolated enum NativeTabBarPolicy {
  enum StandaloneSearchRoleKind: Equatable, Sendable {
    case prominent
    case search
  }

  static func standaloneSearchRoleKind(iosMajorVersion: Int) -> StandaloneSearchRoleKind {
    iosMajorVersion >= 27 ? .prominent : .search
  }

  static func sections(showSearch: Bool, isTransitioningSearchMode: Bool) -> [AppSection] {
    (showSearch && !isTransitioningSearchMode)
      ? AppSection.phoneTabs + [.search]
      : AppSection.phoneTabs
  }

  static func resolvedProminentTabIdentifier(
    tabIdentifiers: [String],
    showSearch: Bool,
    separateSearchOrb: Bool,
    isTransitioningSearchMode: Bool
  ) -> String? {
    let expectedCount = AppSection.phoneTabs.count + 1
    guard showSearch, separateSearchOrb, !isTransitioningSearchMode,
      tabIdentifiers.count == expectedCount
    else {
      return nil
    }
    return tabIdentifiers[AppSection.phoneTabs.count]
  }

  /// 解析 `UITabBar.items` 对应的 `AppSection` 序列：
  /// - 5 槽位完整匹配（`items.count == sections.count`）时映射全部 `sections`；
  /// - 独立搜索圆钮拆离出主胶囊（`sections.count == 5 && items.count == 4`）时仅映射前 4 个主 Tab；
  /// - 过渡期数量未对齐时返回 `nil`，避免越界或错写第 5 槽位属性。
  static func itemSections(itemCount: Int, sections: [AppSection]) -> [AppSection]? {
    if itemCount == sections.count {
      return sections
    }
    if sections.count == AppSection.phoneTabs.count + 1
      && itemCount == AppSection.phoneTabs.count
    {
      return AppSection.phoneTabs
    }
    return nil
  }
}

/// 追踪在底栏隐藏期间（例如 `.toolbarVisibility(.hidden, for: .tabBar)` 二级设置页内）发生的结构配置变更，
/// 确保底栏回到可见态第一帧即刻全量同步与重排，彻底消除「返回首页慢一拍」现象。
nonisolated struct NativeTabBarRefreshTracker: Equatable, Sendable {
  private(set) var isDirty = false
  private(set) var needsTabReload = false
  private(set) var lastObservedVisible = false

  mutating func markConfigurationChanged(
    isTabBarVisible: Bool,
    requiresTabReload: Bool
  ) {
    isDirty = true
    if requiresTabReload {
      needsTabReload = true
    }
    lastObservedVisible = isTabBarVisible
  }

  mutating func handleVisibilityChange(
    isNowVisible: Bool,
    isTransitioningSearchMode: Bool
  ) -> (shouldSync: Bool, shouldReloadTabs: Bool) {
    let becameVisible = isNowVisible && !lastObservedVisible
    lastObservedVisible = isNowVisible
    guard isNowVisible else {
      return (false, false)
    }
    if isDirty || becameVisible {
      let reload = needsTabReload || (isDirty && becameVisible)
      if !isTransitioningSearchMode {
        isDirty = false
        needsTabReload = false
      }
      return (true, reload)
    }
    return (false, false)
  }

  mutating func markSynced(
    isTabBarVisible: Bool,
    isTransitioningSearchMode: Bool,
    tabCountMatched: Bool
  ) {
    lastObservedVisible = isTabBarVisible
    if isTabBarVisible && !isTransitioningSearchMode && tabCountMatched {
      isDirty = false
      needsTabReload = false
    }
  }
}

extension Notification.Name {
  /// 二级页（如「外观与主题」）退出或设置根页重新显现时，协同通知原生底栏桥接器立即执行可见刷新。
  nonisolated static let subStoreNativeTabBarRevealRequested = Notification.Name(
    "SubStoreNative.nativeTabBarRevealRequested"
  )
}

/// 原生 `UITabBar` 滚动居中缩小防抖状态机（纯值类型，便于 100% 单元测试）：
/// - 短页面（可滚动总高度 < 120pt）与顶部区域（`contentOffsetY <= minOffsetY + 16`）强制展开；
/// - 底部回弹区（`contentOffsetY >= maxOffsetY - 8`）继续上滑时忽略，防橡皮筋误触发；
/// - 仅在用户拖动（`isDragging || isTracking`）时累计同向位移，反向即清零；
/// - 连续上滑累计达到 `72pt` 且 `contentOffsetY > minOffsetY + 48` 时进入 `.shrunk`；
/// - 连续下滑累计达到 `40pt` 时还原 `.expanded`。
nonisolated struct TabBarScrollShrinkStateMachine: Equatable, Sendable {
  enum Phase: Equatable, Sendable {
    case expanded
    case shrunk
  }

  static let minimumScrollableHeight: CGFloat = 120
  static let topSnapTolerance: CGFloat = 16
  static let bottomBounceTolerance: CGFloat = 8
  static let shrinkActivationOffsetThreshold: CGFloat = 48
  static let shrinkUpwardDistanceThreshold: CGFloat = 72
  static let expandDownwardDistanceThreshold: CGFloat = 40

  static let shrinkScale: CGFloat = 0.75
  static let dropHeightRatio: CGFloat = 0.38
  static let minimumDropY: CGFloat = 4

  private(set) var phase: Phase = .expanded
  private(set) var accumulatedDelta: CGFloat = 0
  private(set) var lastOffsetY: CGFloat?

  /// 计算目标状态对应的 `UITabBar` 居中底边收拢变换（水平严格居中、等比缩至 75% 并向底边轻微下沉）。
  static func transform(for phase: Phase, tabBarHeight: CGFloat) -> CGAffineTransform {
    switch phase {
    case .expanded:
      return .identity
    case .shrunk:
      let safeHeight = tabBarHeight.isFinite ? max(0, tabBarHeight) : 0
      let dropY = max(minimumDropY, safeHeight * (1.0 - shrinkScale) * dropHeightRatio)
      return CGAffineTransform(translationX: 0, y: dropY)
        .scaledBy(x: shrinkScale, y: shrinkScale)
    }
  }

  /// 将以整个 `UITabBar` 中心为基准的居中缩小变换投影到其直接可见子视图（如 iOS 26 `_UITabBarPlatterView` / `_UITabBarAuxiliaryView`），
  /// 保持 `UITabBar.transform == .identity`，避免 `UITabBarController` 布局周期重设 `tabBar.frame` 时反向膨胀 `bounds` 抵消缩放。
  static func subviewTransform(
    for phase: Phase,
    subviewCenter: CGPoint,
    tabBarBounds: CGRect
  ) -> CGAffineTransform {
    switch phase {
    case .expanded:
      return .identity
    case .shrunk:
      let base = transform(for: .shrunk, tabBarHeight: tabBarBounds.height)
      let scale = shrinkScale
      let dx = (scale - 1.0) * (subviewCenter.x - tabBarBounds.midX)
      let dy = (scale - 1.0) * (subviewCenter.y - tabBarBounds.midY) + base.ty
      return CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)
    }
  }

  mutating func seedOffset(_ offsetY: CGFloat) {
    guard offsetY.isFinite else { return }
    lastOffsetY = offsetY
  }

  mutating func reset(offsetY: CGFloat? = nil) {
    phase = .expanded
    accumulatedDelta = 0
    if let offsetY, offsetY.isFinite {
      lastOffsetY = offsetY
    } else {
      lastOffsetY = nil
    }
  }

  @discardableResult
  mutating func processScroll(
    contentOffsetY: CGFloat,
    minOffsetY: CGFloat,
    maxOffsetY: CGFloat,
    isUserDragging: Bool
  ) -> Phase {
    guard contentOffsetY.isFinite, minOffsetY.isFinite, maxOffsetY.isFinite else {
      return phase
    }

    let resolvedMaxOffsetY = max(minOffsetY, maxOffsetY)
    let scrollableHeight = resolvedMaxOffsetY - minOffsetY

    guard scrollableHeight >= Self.minimumScrollableHeight else {
      phase = .expanded
      accumulatedDelta = 0
      lastOffsetY = contentOffsetY
      return phase
    }

    if contentOffsetY <= minOffsetY + Self.topSnapTolerance {
      phase = .expanded
      accumulatedDelta = 0
      lastOffsetY = contentOffsetY
      return phase
    }

    guard let previousOffsetY = lastOffsetY else {
      lastOffsetY = contentOffsetY
      return phase
    }

    let rawDelta = contentOffsetY - previousOffsetY
    lastOffsetY = contentOffsetY

    guard abs(rawDelta) > 0.0001 else {
      return phase
    }

    if contentOffsetY >= resolvedMaxOffsetY - Self.bottomBounceTolerance && rawDelta > 0 {
      return phase
    }

    guard isUserDragging else {
      accumulatedDelta = 0
      return phase
    }

    let clampedPrevious = min(max(previousOffsetY, minOffsetY), resolvedMaxOffsetY)
    let clampedCurrent = min(max(contentOffsetY, minOffsetY), resolvedMaxOffsetY)
    let delta = clampedCurrent - clampedPrevious

    guard abs(delta) > 0.0001 else {
      return phase
    }

    if (accumulatedDelta > 0 && delta < 0) || (accumulatedDelta < 0 && delta > 0) {
      accumulatedDelta = delta
    } else {
      accumulatedDelta += delta
    }

    if delta > 0 {
      if phase == .expanded,
        accumulatedDelta >= Self.shrinkUpwardDistanceThreshold,
        contentOffsetY > minOffsetY + Self.shrinkActivationOffsetThreshold
      {
        phase = .shrunk
        accumulatedDelta = 0
      }
    } else if delta < 0 {
      if phase == .shrunk,
        -accumulatedDelta >= Self.expandDownwardDistanceThreshold
      {
        phase = .expanded
        accumulatedDelta = 0
      }
    }

    return phase
  }
}

struct NativeTabBarSyncConfig: Equatable {
  let colorScheme: ColorScheme
  let palette: SubStoreThemePalette
  let useMinimalIconTabBar: Bool
  let showSearch: Bool
  let separateSearchOrb: Bool
  let isTransitioningSearchMode: Bool
  let selectedSection: AppSection
  let tabBarScrollBehavior: TabBarScrollBehavior
  let displayScale: CGFloat
  let locale: Locale

  init(
    colorScheme: ColorScheme,
    palette: SubStoreThemePalette,
    useMinimalIconTabBar: Bool,
    showSearch: Bool,
    separateSearchOrb: Bool,
    isTransitioningSearchMode: Bool,
    selectedSection: AppSection,
    tabBarScrollBehavior: TabBarScrollBehavior = .compactShrink,
    displayScale: CGFloat,
    locale: Locale
  ) {
    self.colorScheme = colorScheme
    self.palette = palette
    self.useMinimalIconTabBar = useMinimalIconTabBar
    self.showSearch = showSearch
    self.separateSearchOrb = separateSearchOrb
    self.isTransitioningSearchMode = isTransitioningSearchMode
    self.selectedSection = selectedSection
    self.tabBarScrollBehavior = tabBarScrollBehavior
    self.displayScale = displayScale
    self.locale = locale
  }

  func requiresStructuralSync(comparedTo previous: NativeTabBarSyncConfig) -> Bool {
    useMinimalIconTabBar != previous.useMinimalIconTabBar
      || showSearch != previous.showSearch
      || separateSearchOrb != previous.separateSearchOrb
      || isTransitioningSearchMode != previous.isTransitioningSearchMode
      || locale.identifier != previous.locale.identifier
  }

  func requiresTabBarAppearanceSync(comparedTo previous: NativeTabBarSyncConfig) -> Bool {
    requiresStructuralSync(comparedTo: previous)
      || colorScheme != previous.colorScheme
      || palette != previous.palette
      || selectedSection != previous.selectedSection
      || displayScale != previous.displayScale
  }
}

// MARK: - 定制流畅线性矢量图标体系（24×24 归一化画布 + 原生模板 UIImage 渲染器）

/// 原生底栏定制几何线性矢量图标（基于 `24×24` 归一化画布等比缩放）。
nonisolated struct MinimalTabIconShape: Shape, Sendable {
  enum Kind: String, CaseIterable, Hashable, Sendable {
    case subscriptions
    case files
    case distribution
    case settings
    case search

    init?(section: AppSection) {
      switch section {
      case .subscriptions: self = .subscriptions
      case .files: self = .files
      case .distribution: self = .distribution
      case .settings: self = .settings
      case .search: self = .search
      case .sync, .shares, .archives: return nil
      }
    }
  }

  let kind: Kind

  func path(in rect: CGRect) -> Path {
    let side = min(rect.width, rect.height)
    guard side > 0 else { return Path() }
    let scale = side / 24.0
    let originX = rect.midX - side / 2.0
    let originY = rect.midY - side / 2.0

    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: originX + x * scale, y: originY + y * scale)
    }

    func circleRect(cx: CGFloat, cy: CGFloat, r: CGFloat) -> CGRect {
      CGRect(
        x: originX + (cx - r) * scale,
        y: originY + (cy - r) * scale,
        width: r * 2.0 * scale,
        height: r * 2.0 * scale
      )
    }

    var path = Path()
    switch kind {
    case .subscriptions:
      // 圆润托盘框 roundedRect(3.5, 4.5, 17, 15, r: 4.8)
      path.addRoundedRect(
        in: CGRect(
          x: originX + 3.5 * scale,
          y: originY + 4.5 * scale,
          width: 17.0 * scale,
          height: 15.0 * scale
        ),
        cornerSize: CGSize(width: 4.8 * scale, height: 4.8 * scale)
      )
      // 居中下凹托盘线
      path.move(to: pt(3.5, 11.8))
      path.addLine(to: pt(8.3, 11.8))
      path.addCurve(
        to: pt(12.0, 13.7),
        control1: pt(9.0, 11.8),
        control2: pt(9.5, 13.7)
      )
      path.addCurve(
        to: pt(15.7, 11.8),
        control1: pt(14.5, 13.7),
        control2: pt(15.0, 11.8)
      )
      path.addLine(to: pt(20.5, 11.8))
      // 顶部订阅横条
      path.move(to: pt(9.0, 8.2))
      path.addLine(to: pt(15.0, 8.2))

    case .files:
      // 圆角折角文档轮廓
      path.move(to: pt(7.8, 3.5))
      path.addLine(to: pt(13.4, 3.5))
      path.addCurve(
        to: pt(15.3, 4.3),
        control1: pt(14.1, 3.5),
        control2: pt(14.8, 3.8)
      )
      path.addLine(to: pt(18.7, 7.7))
      path.addCurve(
        to: pt(19.5, 9.6),
        control1: pt(19.2, 8.2),
        control2: pt(19.5, 8.9)
      )
      path.addLine(to: pt(19.5, 16.6))
      path.addCurve(
        to: pt(15.6, 20.5),
        control1: pt(19.5, 18.8),
        control2: pt(17.8, 20.5)
      )
      path.addLine(to: pt(8.4, 20.5))
      path.addCurve(
        to: pt(4.5, 16.6),
        control1: pt(6.2, 20.5),
        control2: pt(4.5, 18.8)
      )
      path.addLine(to: pt(4.5, 7.4))
      path.addCurve(
        to: pt(7.8, 3.5),
        control1: pt(4.5, 5.2),
        control2: pt(5.9, 3.5)
      )
      path.closeSubpath()
      // 折角
      path.move(to: pt(13.8, 3.8))
      path.addLine(to: pt(13.8, 7.4))
      path.addCurve(
        to: pt(15.4, 9.0),
        control1: pt(13.8, 8.3),
        control2: pt(14.5, 9.0)
      )
      path.addLine(to: pt(19.2, 9.0))
      // 双行线
      path.move(to: pt(8.5, 13.0))
      path.addLine(to: pt(15.5, 13.0))
      path.move(to: pt(8.5, 16.4))
      path.addLine(to: pt(12.8, 16.4))

    case .distribution:
      // 流畅圆角纸飞机折痕线
      path.move(to: pt(19.8, 4.4))
      path.addLine(to: pt(10.6, 13.6))
      // 纸飞机外轮廓
      path.move(to: pt(19.8, 4.4))
      path.addLine(to: pt(13.7, 19.8))
      path.addCurve(
        to: pt(12.1, 19.7),
        control1: pt(13.4, 20.5),
        control2: pt(12.4, 20.4)
      )
      path.addLine(to: pt(9.9, 14.1))
      path.addLine(to: pt(4.3, 11.9))
      path.addCurve(
        to: pt(4.2, 10.3),
        control1: pt(3.6, 11.6),
        control2: pt(3.5, 10.6)
      )
      path.closeSubpath()

    case .settings:
      // 极简双轨滑块：上轨 + 圆钮
      path.move(to: pt(4.5, 8.2))
      path.addLine(to: pt(9.2, 8.2))
      path.move(to: pt(15.2, 8.2))
      path.addLine(to: pt(19.5, 8.2))
      path.addEllipse(in: circleRect(cx: 12.2, cy: 8.2, r: 2.7))
      // 下轨 + 圆钮
      path.move(to: pt(4.5, 15.8))
      path.addLine(to: pt(11.5, 15.8))
      path.move(to: pt(17.5, 15.8))
      path.addLine(to: pt(19.5, 15.8))
      path.addEllipse(in: circleRect(cx: 14.5, cy: 15.8, r: 2.7))

    case .search:
      // 光学放大镜
      path.addEllipse(in: circleRect(cx: 10.8, cy: 10.8, r: 6.6))
      path.move(to: pt(15.9, 15.9))
      path.addLine(to: pt(20.1, 20.1))
    }

    return path
  }
}

/// 原生底栏双模式图标规格：无字模式采用饱满大图标，有字模式贴合原生标签文字比例。
nonisolated enum MinimalTabIconStyle: String, CaseIterable, Hashable, Sendable {
  case minimal
  case labeled

  var pointSize: CGFloat {
    switch self {
    case .minimal: 28
    case .labeled: 24
    }
  }

  var lineWidth: CGFloat {
    switch self {
    case .minimal: 2.3
    case .labeled: 2.05
    }
  }
}

/// 将 5 枚 `MinimalTabIconShape` 光栅化为高分辨率 `.alwaysTemplate` `UIImage` 并带内存缓存。
enum MinimalTabIconRenderer {
  private struct CacheKey: Hashable, Sendable {
    let kind: MinimalTabIconShape.Kind
    let style: MinimalTabIconStyle
    let scaleCentis: Int
    let verticalOffsetCentis: Int
  }

  nonisolated private static let cache = OSAllocatedUnfairLock(initialState: [CacheKey: UIImage]())

  nonisolated static func image(
    for kind: MinimalTabIconShape.Kind,
    style: MinimalTabIconStyle,
    scale: CGFloat = 3.0,
    verticalOffset: CGFloat = 0
  ) -> UIImage {
    let resolvedScale = scale > 0 ? scale : 3.0
    let key = CacheKey(
      kind: kind,
      style: style,
      scaleCentis: Int((resolvedScale * 100).rounded()),
      verticalOffsetCentis: Int((verticalOffset * 100).rounded())
    )
    if let cached = cache.withLock({ $0[key] }) {
      return cached
    }

    let side = style.pointSize
    let format = UIGraphicsImageRendererFormat()
    format.scale = resolvedScale
    format.opaque = false
    format.preferredRange = .standard

    let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
    let rendered = renderer.image { context in
      let drawRect = CGRect(x: 0, y: verticalOffset, width: side, height: side)
      let cgPath = MinimalTabIconShape(kind: kind).path(in: drawRect).cgPath
      let cgContext = context.cgContext
      cgContext.addPath(cgPath)
      cgContext.setStrokeColor(UIColor.black.cgColor)
      cgContext.setLineWidth(style.lineWidth)
      cgContext.setLineCap(.round)
      cgContext.setLineJoin(.round)
      cgContext.strokePath()
    }
    .withRenderingMode(.alwaysTemplate)

    cache.withLock { $0[key] = rendered }
    return rendered
  }

  nonisolated static func image(
    for section: AppSection,
    useMinimalIconTabBar: Bool,
    scale: CGFloat = 3.0,
    verticalOffset: CGFloat = 0
  ) -> UIImage {
    let kind = MinimalTabIconShape.Kind(section: section) ?? .subscriptions
    return image(
      for: kind,
      style: useMinimalIconTabBar ? .minimal : .labeled,
      scale: scale,
      verticalOffset: verticalOffset
    )
  }
}

// MARK: - 原生 TabBar 桥接同步与二次点击搜索监听

/// 原生底栏桥接器（1:1 对齐 EmbyStore 稳定实现）：
/// 1. 非拦截并存手势监听已选中搜索 Tab 的再次点击（自动聚焦搜索框）；
/// 2. 挂载后 `attach` 立即幂等返回，彻底杜绝 `viewDidLayoutSubviews` 反复打断切 Tab 着色过渡；
/// 3. 轻量 KVO 监听活跃 `UITabBar` 的 `isHidden` / `alpha` / `window` 变化，并结合设置页显隐通知在可见第一帧触发全量同步；
/// 4. 在下一主循环与 120ms 后幂等复核 `layoutIfNeeded()`，杜绝 iOS 26/27 液态玻璃 platter 延迟刷新。
private struct NativeTabBarBridge: UIViewControllerRepresentable {
  let syncConfig: NativeTabBarSyncConfig
  let onRetapSearch: @MainActor () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(
      syncConfig: syncConfig,
      onRetapSearch: onRetapSearch
    )
  }

  func makeUIViewController(context: Context) -> BridgeController {
    let controller = BridgeController()
    controller.onAttach = { [weak coordinator = context.coordinator] tabBarController, tabBar in
      coordinator?.attach(tabBarController: tabBarController, tabBar: tabBar)
    }
    return controller
  }

  func updateUIViewController(_ uiViewController: BridgeController, context: Context) {
    context.coordinator.onRetapSearch = onRetapSearch
    uiViewController.attachTabBarIfAvailable()
    context.coordinator.updateConfig(syncConfig)
  }

  static func dismantleUIViewController(_ uiViewController: BridgeController, coordinator: Coordinator) {
    uiViewController.onAttach = nil
    coordinator.tearDown()
  }

  @MainActor
  static func isTabBarVisible(_ tabBar: UITabBar, tabBarController: UITabBarController?) -> Bool {
    guard let window = tabBar.window, tabBar.superview != nil else {
      return false
    }
    guard !tabBar.isHidden, tabBar.alpha > 0.01 else {
      return false
    }
    if tabBarController?.isTabBarHidden == true {
      return false
    }
    if !window.bounds.isEmpty && !tabBar.bounds.isEmpty {
      let frameInWindow = tabBar.convert(tabBar.bounds, to: window)
      if !frameInWindow.intersects(window.bounds.insetBy(dx: -4, dy: -4)) {
        return false
      }
    }
    return true
  }

  @MainActor
  static func findTabBarHost(in window: UIWindow) -> (controller: UITabBarController?, tabBar: UITabBar)? {
    if let root = window.rootViewController,
      let controller = findTabBarController(in: root)
    {
      return (controller, controller.tabBar)
    }
    if let tabBar = findTabBar(in: window) {
      return (findTabBarController(from: tabBar), tabBar)
    }
    return nil
  }

  @MainActor
  private static func findTabBarController(in viewController: UIViewController) -> UITabBarController? {
    if let tbc = viewController as? UITabBarController {
      return tbc
    }
    for child in viewController.children {
      if let found = findTabBarController(in: child) {
        return found
      }
    }
    return nil
  }

  @MainActor
  private static func findTabBarController(from responder: UIResponder?) -> UITabBarController? {
    var current = responder
    while let next = current {
      if let tbc = next as? UITabBarController {
        return tbc
      }
      current = next.next
    }
    return nil
  }

  @MainActor
  struct ScrollViewDiscoveryResult {
    let scrollView: UIScrollView?
    let isInSecondaryPage: Bool
  }

  @MainActor
  static func findPrimaryVerticalScrollView(
    in tabBarController: UITabBarController?,
    preferredTouchPointInControllerView: CGPoint? = nil
  ) -> ScrollViewDiscoveryResult {
    guard let tabBarController else {
      return ScrollViewDiscoveryResult(scrollView: nil, isInSecondaryPage: false)
    }
    if let presented = tabBarController.presentedViewController,
      !(presented is UISearchController)
    {
      return ScrollViewDiscoveryResult(scrollView: nil, isInSecondaryPage: true)
    }
    guard let activeVC = activeTabViewController(in: tabBarController) else {
      return ScrollViewDiscoveryResult(scrollView: nil, isInSecondaryPage: false)
    }
    if hasPushedSecondaryPage(in: activeVC) {
      return ScrollViewDiscoveryResult(scrollView: nil, isInSecondaryPage: true)
    }
    guard let rootView = activeVC.viewIfLoaded, rootView.window != nil else {
      return ScrollViewDiscoveryResult(scrollView: nil, isInSecondaryPage: false)
    }

    var candidates: [UIScrollView] = []
    collectEligibleVerticalScrollViews(in: rootView, into: &candidates)
    guard !candidates.isEmpty else {
      return ScrollViewDiscoveryResult(scrollView: nil, isInSecondaryPage: false)
    }

    if let touchPoint = preferredTouchPointInControllerView,
      let hostView = tabBarController.view
    {
      let hitCandidates = candidates.filter { candidate in
        let localPoint = candidate.convert(touchPoint, from: hostView)
        return candidate.bounds.contains(localPoint)
      }
      if let bestHit = bestScrollView(from: hitCandidates) {
        return ScrollViewDiscoveryResult(scrollView: bestHit, isInSecondaryPage: false)
      }
    }

    return ScrollViewDiscoveryResult(
      scrollView: bestScrollView(from: candidates),
      isInSecondaryPage: false
    )
  }

  @MainActor
  static func isScrollViewInRootNavigationContext(_ scrollView: UIScrollView) -> Bool {
    var responder: UIResponder? = scrollView
    while let current = responder {
      if let nav = current as? UINavigationController, nav.viewControllers.count > 1 {
        return false
      }
      if let vc = current as? UIViewController,
        let presented = vc.presentedViewController,
        !(presented is UISearchController)
      {
        return false
      }
      responder = current.next
    }
    return true
  }

  @MainActor
  private static func activeTabViewController(
    in tabBarController: UITabBarController
  ) -> UIViewController? {
    if let selected = tabBarController.selectedViewController {
      return selected
    }
    return tabBarController.selectedTab?.viewController
  }

  @MainActor
  private static func hasPushedSecondaryPage(in viewController: UIViewController) -> Bool {
    if let nav = viewController as? UINavigationController,
      nav.viewControllers.count > 1
    {
      return true
    }
    if let presented = viewController.presentedViewController,
      !(presented is UISearchController)
    {
      return true
    }
    for child in viewController.children {
      if hasPushedSecondaryPage(in: child) {
        return true
      }
    }
    return false
  }

  @MainActor
  private static func collectEligibleVerticalScrollViews(
    in view: UIView,
    into results: inout [UIScrollView]
  ) {
    guard !view.isHidden, view.alpha > 0.01 else { return }
    if let scrollView = view as? UIScrollView,
      isEligiblePrimaryVerticalScrollView(scrollView)
    {
      results.append(scrollView)
    }
    for subview in view.subviews {
      collectEligibleVerticalScrollViews(in: subview, into: &results)
    }
  }

  @MainActor
  private static func isEligiblePrimaryVerticalScrollView(_ scrollView: UIScrollView) -> Bool {
    guard !(scrollView is UITextView) else { return false }
    guard !scrollView.isHidden, scrollView.alpha > 0.01, scrollView.window != nil else {
      return false
    }
    guard scrollView.isScrollEnabled else { return false }
    guard scrollView.bounds.width >= 200, scrollView.bounds.height >= 240 else {
      return false
    }
    if scrollView.alwaysBounceHorizontal && !scrollView.alwaysBounceVertical {
      return false
    }
    let horizontalOverflow = scrollView.contentSize.width - scrollView.bounds.width
    let verticalOverflow =
      scrollView.contentSize.height
      + scrollView.adjustedContentInset.top
      + scrollView.adjustedContentInset.bottom
      - scrollView.bounds.height
    if horizontalOverflow > 20 && verticalOverflow <= 1 && !scrollView.alwaysBounceVertical {
      return false
    }
    return true
  }

  @MainActor
  private static func bestScrollView(from candidates: [UIScrollView]) -> UIScrollView? {
    candidates.max { lhs, rhs in
      let lhsArea = lhs.bounds.width * lhs.bounds.height
      let rhsArea = rhs.bounds.width * rhs.bounds.height
      if abs(lhsArea - rhsArea) > 100 {
        return lhsArea < rhsArea
      }
      if lhs.alwaysBounceVertical != rhs.alwaysBounceVertical {
        return !lhs.alwaysBounceVertical && rhs.alwaysBounceVertical
      }
      return lhs.contentSize.height < rhs.contentSize.height
    }
  }

  @MainActor
  private static func findTabBar(in view: UIView) -> UITabBar? {
    if let tabBar = view as? UITabBar { return tabBar }
    for subview in view.subviews {
      if let found = findTabBar(in: subview) { return found }
    }
    return nil
  }

  final class BridgeController: UIViewController {
    var onAttach: ((UITabBarController?, UITabBar) -> Void)?

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      attachTabBarIfAvailable()
    }

    override func viewDidLayoutSubviews() {
      super.viewDidLayoutSubviews()
      attachTabBarIfAvailable()
    }

    func attachTabBarIfAvailable() {
      if let tbc = tabBarController {
        onAttach?(tbc, tbc.tabBar)
        return
      }
      if let window = view.window, let host = NativeTabBarBridge.findTabBarHost(in: window) {
        onAttach?(host.controller, host.tabBar)
      }
    }
  }

  @MainActor
  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    var syncConfig: NativeTabBarSyncConfig
    var onRetapSearch: @MainActor () -> Void

    private weak var attachedTabBarController: UITabBarController?
    private weak var attachedTabBar: UITabBar?
    private weak var recognizer: UITapGestureRecognizer?
    private weak var scrollPanHostView: UIView?
    private weak var scrollPanRecognizer: UIPanGestureRecognizer?
    private weak var observedScrollView: UIScrollView?
    private var observations: [NSKeyValueObservation] = []
    private var scrollObservations: [NSKeyValueObservation] = []
    private var refreshTracker = NativeTabBarRefreshTracker()
    private var scrollShrinkStateMachine = TabBarScrollShrinkStateMachine()
    private var appliedShrinkPhase: TabBarScrollShrinkStateMachine.Phase = .expanded
    private var shrinkAnimator: UIViewPropertyAnimator?
    private var isReloadingTabs = false
    private var followUpTask: Task<Void, Never>?
    private var scrollRebindTask: Task<Void, Never>?
    private var isObservingRevealNotification = false

    init(
      syncConfig: NativeTabBarSyncConfig,
      onRetapSearch: @MainActor @escaping () -> Void
    ) {
      self.syncConfig = syncConfig
      self.onRetapSearch = onRetapSearch
      super.init()
      startRevealNotificationObserver()
    }

    func tearDown() {
      followUpTask?.cancel()
      followUpTask = nil
      scrollRebindTask?.cancel()
      scrollRebindTask = nil
      stopShrinkAnimator()
      clearScrollViewObservers()
      clearTabBarObservers()
      if let existingPan = scrollPanRecognizer, let hostView = scrollPanHostView {
        hostView.removeGestureRecognizer(existingPan)
      }
      scrollPanRecognizer = nil
      scrollPanHostView = nil
      if let oldBar = attachedTabBar {
        if let existing = recognizer {
          oldBar.removeGestureRecognizer(existing)
        }
        UIView.performWithoutAnimation {
          oldBar.transform = .identity
          for subview in oldBar.subviews {
            subview.transform = .identity
          }
        }
      }
      recognizer = nil
      attachedTabBar = nil
      attachedTabBarController = nil
      scrollShrinkStateMachine.reset()
      appliedShrinkPhase = .expanded
      if isObservingRevealNotification {
        NotificationCenter.default.removeObserver(
          self,
          name: .subStoreNativeTabBarRevealRequested,
          object: nil
        )
        isObservingRevealNotification = false
      }
    }

    func attach(tabBarController: UITabBarController?, tabBar: UITabBar) {
      if let tabBarController {
        let controllerChanged = attachedTabBarController !== tabBarController
        attachedTabBarController = tabBarController
        if controllerChanged {
          installScrollPanObserverIfNeeded(on: tabBarController)
        }
      }
      guard attachedTabBar !== tabBar else { return }

      clearTabBarObservers()
      if let existing = recognizer, let oldBar = attachedTabBar {
        oldBar.removeGestureRecognizer(existing)
      }

      let tap = UITapGestureRecognizer(target: self, action: #selector(handleTabBarTap(_:)))
      tap.cancelsTouchesInView = false
      tap.delaysTouchesBegan = false
      tap.delaysTouchesEnded = false
      tap.delegate = self
      tabBar.addGestureRecognizer(tap)

      attachedTabBar = tabBar
      recognizer = tap
      installVisibilityObservers(on: tabBar)
      if let tabBarController = attachedTabBarController {
        installScrollPanObserverIfNeeded(on: tabBarController)
      }

      let visible = NativeTabBarBridge.isTabBarVisible(
        tabBar,
        tabBarController: attachedTabBarController
      )
      let decision = refreshTracker.handleVisibilityChange(
        isNowVisible: visible,
        isTransitioningSearchMode: syncConfig.isTransitioningSearchMode
      )
      performSyncAndScheduleRechecks(forceTabReload: decision.shouldReloadTabs)
      syncScrollShrinkMode(animatedRestore: false)
    }

    func updateConfig(_ nextConfig: NativeTabBarSyncConfig) {
      let previous = syncConfig
      syncConfig = nextConfig
      guard nextConfig != previous else { return }

      let sectionChanged = nextConfig.selectedSection != previous.selectedSection
      let scrollBehaviorChanged = nextConfig.tabBarScrollBehavior != previous.tabBarScrollBehavior
      let appearanceChanged = nextConfig.requiresTabBarAppearanceSync(comparedTo: previous)

      if scrollBehaviorChanged {
        syncScrollShrinkMode(animatedRestore: true)
      } else if sectionChanged {
        resetScrollShrinkToExpanded(animated: true)
        if nextConfig.tabBarScrollBehavior == .compactShrink {
          scheduleScrollViewRebind()
        }
      }

      guard appearanceChanged else { return }

      let structuralChange = nextConfig.requiresStructuralSync(comparedTo: previous)
      let visible = currentTabBarIsVisible()
      if structuralChange {
        refreshTracker.markConfigurationChanged(
          isTabBarVisible: visible,
          requiresTabReload: true
        )
        resetScrollShrinkToExpanded(animated: false)
      }
      performSyncAndScheduleRechecks(forceTabReload: structuralChange && visible)
    }

    private func startRevealNotificationObserver() {
      guard !isObservingRevealNotification else { return }
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(handleRevealNotification(_:)),
        name: .subStoreNativeTabBarRevealRequested,
        object: nil
      )
      isObservingRevealNotification = true
    }

    @objc
    private func handleRevealNotification(_ notification: Notification) {
      reattachFromActiveWindowsIfNeeded()
      let visible = currentTabBarIsVisible()
      if visible {
        resetScrollShrinkToExpanded(animated: false)
        if syncConfig.tabBarScrollBehavior == .compactShrink {
          scheduleScrollViewRebind()
        }
      }
      let shouldForce = refreshTracker.isDirty || refreshTracker.needsTabReload
      let decision = refreshTracker.handleVisibilityChange(
        isNowVisible: visible,
        isTransitioningSearchMode: syncConfig.isTransitioningSearchMode
      )
      guard shouldForce || decision.shouldSync else { return }
      performSyncAndScheduleRechecks(forceTabReload: shouldForce || decision.shouldReloadTabs)
    }

    private func clearTabBarObservers() {
      for observation in observations {
        observation.invalidate()
      }
      observations.removeAll()
    }

    private func clearScrollViewObservers() {
      for observation in scrollObservations {
        observation.invalidate()
      }
      scrollObservations.removeAll()
      observedScrollView = nil
    }

    private func installScrollPanObserverIfNeeded(on tabBarController: UITabBarController) {
      guard let hostView = tabBarController.view else { return }
      if scrollPanHostView === hostView, let existing = scrollPanRecognizer {
        existing.isEnabled = (syncConfig.tabBarScrollBehavior == .compactShrink)
        return
      }
      if let existing = scrollPanRecognizer, let oldHost = scrollPanHostView {
        oldHost.removeGestureRecognizer(existing)
      }
      let pan = UIPanGestureRecognizer(target: self, action: #selector(handleContentPan(_:)))
      pan.cancelsTouchesInView = false
      pan.delaysTouchesBegan = false
      pan.delaysTouchesEnded = false
      pan.delegate = self
      pan.isEnabled = (syncConfig.tabBarScrollBehavior == .compactShrink)
      hostView.addGestureRecognizer(pan)
      scrollPanHostView = hostView
      scrollPanRecognizer = pan
    }

    private func installVisibilityObservers(on tabBar: UITabBar) {
      let isHiddenObs = tabBar.observe(\.isHidden, options: [.old, .new]) { [weak self] _, change in
        guard change.oldValue != change.newValue else { return }
        Task { @MainActor [weak self] in
          self?.handleObservedTabBarVisibilityChange()
        }
      }
      let alphaObs = tabBar.observe(\.alpha, options: [.old, .new]) { [weak self] _, change in
        let oldVisible = (change.oldValue ?? 0) > 0.01
        let newVisible = (change.newValue ?? 0) > 0.01
        guard oldVisible != newVisible else { return }
        Task { @MainActor [weak self] in
          self?.handleObservedTabBarVisibilityChange()
        }
      }
      let windowObs = tabBar.observe(\.window, options: [.old, .new]) { [weak self] _, change in
        guard (change.oldValue ?? nil) !== (change.newValue ?? nil) else { return }
        Task { @MainActor [weak self] in
          self?.handleObservedTabBarVisibilityChange()
        }
      }
      let boundsObs = tabBar.observe(\.bounds, options: [.old, .new]) { [weak self] _, change in
        guard let oldSize = change.oldValue?.size, let newSize = change.newValue?.size else {
          return
        }
        guard abs(oldSize.width - newSize.width) > 0.5 || abs(oldSize.height - newSize.height) > 0.5
        else {
          return
        }
        Task { @MainActor [weak self] in
          self?.resetScrollShrinkToExpanded(animated: false)
        }
      }
      observations = [isHiddenObs, alphaObs, windowObs, boundsObs]
    }

    private func handleObservedTabBarVisibilityChange() {
      let visible = currentTabBarIsVisible()
      if !visible {
        clearScrollViewObservers()
        resetScrollShrinkToExpanded(animated: false)
      } else {
        resetScrollShrinkToExpanded(animated: false)
        if syncConfig.tabBarScrollBehavior == .compactShrink {
          scheduleScrollViewRebind()
        }
      }
      let decision = refreshTracker.handleVisibilityChange(
        isNowVisible: visible,
        isTransitioningSearchMode: syncConfig.isTransitioningSearchMode
      )
      guard decision.shouldSync else { return }
      performSyncAndScheduleRechecks(forceTabReload: decision.shouldReloadTabs)
    }

    private func syncScrollShrinkMode(animatedRestore: Bool) {
      let isCompactShrink = syncConfig.tabBarScrollBehavior == .compactShrink
      scrollPanRecognizer?.isEnabled = isCompactShrink
      if !isCompactShrink {
        scrollRebindTask?.cancel()
        scrollRebindTask = nil
        clearScrollViewObservers()
        resetScrollShrinkToExpanded(animated: animatedRestore)
        return
      }
      resetScrollShrinkToExpanded(animated: animatedRestore)
      scheduleScrollViewRebind()
    }

    private func scheduleScrollViewRebind() {
      guard syncConfig.tabBarScrollBehavior == .compactShrink else { return }
      rebindPrimaryScrollView(preferredTouchPointInControllerView: nil)

      DispatchQueue.main.async { [weak self] in
        guard let self, self.syncConfig.tabBarScrollBehavior == .compactShrink else { return }
        self.rebindPrimaryScrollView(preferredTouchPointInControllerView: nil)
      }

      scrollRebindTask?.cancel()
      scrollRebindTask = Task { @MainActor [weak self] in
        try? await Task.sleep(for: .milliseconds(180))
        guard !Task.isCancelled, let self,
          self.syncConfig.tabBarScrollBehavior == .compactShrink
        else { return }
        self.rebindPrimaryScrollView(preferredTouchPointInControllerView: nil)
      }
    }

    private func rebindPrimaryScrollView(preferredTouchPointInControllerView: CGPoint?) {
      guard syncConfig.tabBarScrollBehavior == .compactShrink else {
        clearScrollViewObservers()
        return
      }
      guard currentTabBarIsVisible() else {
        clearScrollViewObservers()
        resetScrollShrinkToExpanded(animated: false)
        return
      }

      let discovery = NativeTabBarBridge.findPrimaryVerticalScrollView(
        in: attachedTabBarController,
        preferredTouchPointInControllerView: preferredTouchPointInControllerView
      )
      if discovery.isInSecondaryPage {
        clearScrollViewObservers()
        resetScrollShrinkToExpanded(animated: true)
        return
      }
      guard let target = discovery.scrollView else {
        clearScrollViewObservers()
        return
      }
      if observedScrollView === target, !scrollObservations.isEmpty {
        return
      }

      clearScrollViewObservers()
      observedScrollView = target
      scrollShrinkStateMachine.seedOffset(target.contentOffset.y)

      let offsetObs = target.observe(\.contentOffset, options: [.old, .new]) {
        [weak self, weak target] _, change in
        guard let oldY = change.oldValue?.y, let newY = change.newValue?.y else { return }
        guard abs(newY - oldY) > 0.0001 else { return }
        if Thread.isMainThread {
          MainActor.assumeIsolated {
            guard let self, let target else { return }
            self.handleObservedScrollOffsetChange(in: target, oldOffsetY: oldY, newOffsetY: newY)
          }
        } else {
          Task { @MainActor [weak self, weak target] in
            guard let self, let target else { return }
            self.handleObservedScrollOffsetChange(in: target, oldOffsetY: oldY, newOffsetY: newY)
          }
        }
      }

      let windowObs = target.observe(\.window, options: [.old, .new]) { [weak self, weak target] _, change in
        let becameDetached = (change.newValue ?? nil) == nil
        guard becameDetached else { return }
        Task { @MainActor [weak self, weak target] in
          guard let self, self.observedScrollView === target else { return }
          self.clearScrollViewObservers()
          if self.syncConfig.tabBarScrollBehavior == .compactShrink {
            self.scheduleScrollViewRebind()
          }
        }
      }

      scrollObservations = [offsetObs, windowObs]
    }

    private func handleObservedScrollOffsetChange(
      in scrollView: UIScrollView,
      oldOffsetY: CGFloat,
      newOffsetY: CGFloat
    ) {
      guard syncConfig.tabBarScrollBehavior == .compactShrink else {
        resetScrollShrinkToExpanded(animated: true)
        return
      }
      guard observedScrollView === scrollView, currentTabBarIsVisible() else { return }
      guard NativeTabBarBridge.isScrollViewInRootNavigationContext(scrollView) else {
        resetScrollShrinkToExpanded(animated: true)
        return
      }

      if scrollShrinkStateMachine.lastOffsetY == nil {
        scrollShrinkStateMachine.seedOffset(oldOffsetY)
      }

      let minOffsetY = -scrollView.adjustedContentInset.top
      let maxOffsetY = max(
        minOffsetY,
        scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
      )
      let isUserDragging = scrollView.isDragging || scrollView.isTracking

      let nextPhase = scrollShrinkStateMachine.processScroll(
        contentOffsetY: newOffsetY,
        minOffsetY: minOffsetY,
        maxOffsetY: maxOffsetY,
        isUserDragging: isUserDragging
      )
      if nextPhase != appliedShrinkPhase {
        applyShrinkPhase(nextPhase, animated: true)
      }
    }

    @objc
    private func handleContentPan(_ sender: UIPanGestureRecognizer) {
      guard syncConfig.tabBarScrollBehavior == .compactShrink, sender.state == .began else {
        return
      }
      guard let hostView = scrollPanHostView else { return }
      let touchPoint = sender.location(in: hostView)
      if let tabBar = attachedTabBar {
        let pointInTabBar = tabBar.convert(touchPoint, from: hostView)
        if tabBar.bounds.contains(pointInTabBar) {
          return
        }
      }
      if let current = observedScrollView,
        current.window != nil,
        !current.isHidden,
        current.alpha > 0.01,
        NativeTabBarBridge.isScrollViewInRootNavigationContext(current)
      {
        let localPoint = current.convert(touchPoint, from: hostView)
        if current.bounds.contains(localPoint) {
          return
        }
      }
      rebindPrimaryScrollView(preferredTouchPointInControllerView: touchPoint)
    }

    private func resetScrollShrinkToExpanded(animated: Bool) {
      scrollShrinkStateMachine.reset(offsetY: observedScrollView?.contentOffset.y)
      applyShrinkPhase(.expanded, animated: animated)
    }

    private func stopShrinkAnimator() {
      guard let existing = shrinkAnimator else { return }
      shrinkAnimator = nil
      if existing.state == .active {
        existing.stopAnimation(false)
        existing.finishAnimation(at: .current)
      } else if existing.state == .stopped {
        existing.finishAnimation(at: .current)
      }
    }

    private func applyShrinkPhase(
      _ targetPhase: TabBarScrollShrinkStateMachine.Phase,
      animated: Bool
    ) {
      guard let tabBar = attachedTabBar else {
        appliedShrinkPhase = targetPhase
        return
      }
      let targets = Self.shrinkTargetSubviews(in: tabBar, phase: targetPhase)
      let tabBarBounds = tabBar.bounds
      let desiredPairs: [(view: UIView, transform: CGAffineTransform)] = targets.map { subview in
        (
          view: subview,
          transform: TabBarScrollShrinkStateMachine.subviewTransform(
            for: targetPhase,
            subviewCenter: subview.center,
            tabBarBounds: tabBarBounds
          )
        )
      }

      if appliedShrinkPhase == targetPhase {
        if animated && shrinkAnimator != nil {
          return
        }
        if shrinkAnimator == nil,
          Self.transformsApproximatelyEqual(tabBar.transform, .identity),
          desiredPairs.allSatisfy({
            Self.transformsApproximatelyEqual($0.view.transform, $0.transform)
          })
        {
          return
        }
      }
      appliedShrinkPhase = targetPhase
      stopShrinkAnimator()

      let shouldAnimate = animated && currentTabBarIsVisible()
      guard shouldAnimate else {
        UIView.performWithoutAnimation {
          if !Self.transformsApproximatelyEqual(tabBar.transform, .identity) {
            tabBar.transform = .identity
          }
          for pair in desiredPairs {
            pair.view.transform = pair.transform
          }
        }
        return
      }

      let animator: UIViewPropertyAnimator
      if UIAccessibility.isReduceMotionEnabled {
        animator = UIViewPropertyAnimator(duration: 0.22, curve: .easeInOut)
      } else {
        let timing = UISpringTimingParameters(dampingRatio: 0.84)
        animator = UIViewPropertyAnimator(duration: 0.38, timingParameters: timing)
      }
      animator.addAnimations { [weak tabBar] in
        if let tabBar, !Self.transformsApproximatelyEqual(tabBar.transform, .identity) {
          tabBar.transform = .identity
        }
        for pair in desiredPairs {
          pair.view.transform = pair.transform
        }
      }
      animator.addCompletion { [weak self, weak animator] _ in
        if let self, let animator, self.shrinkAnimator === animator {
          self.shrinkAnimator = nil
        }
      }
      shrinkAnimator = animator
      animator.startAnimation()
    }

    private static func shrinkTargetSubviews(
      in tabBar: UITabBar,
      phase: TabBarScrollShrinkStateMachine.Phase
    ) -> [UIView] {
      switch phase {
      case .expanded:
        return tabBar.subviews
      case .shrunk:
        return tabBar.subviews.filter { subview in
          !subview.isHidden
            && subview.alpha > 0.01
            && subview.bounds.width > 1
            && subview.bounds.height > 1
        }
      }
    }

    private static func transformsApproximatelyEqual(
      _ lhs: CGAffineTransform,
      _ rhs: CGAffineTransform,
      tolerance: CGFloat = 0.001
    ) -> Bool {
      abs(lhs.a - rhs.a) <= tolerance
        && abs(lhs.b - rhs.b) <= tolerance
        && abs(lhs.c - rhs.c) <= tolerance
        && abs(lhs.d - rhs.d) <= tolerance
        && abs(lhs.tx - rhs.tx) <= tolerance
        && abs(lhs.ty - rhs.ty) <= tolerance
    }

    private func currentTabBarIsVisible() -> Bool {
      guard let tabBar = attachedTabBar else { return false }
      return NativeTabBarBridge.isTabBarVisible(
        tabBar,
        tabBarController: attachedTabBarController
      )
    }

    private func reattachFromActiveWindowsIfNeeded() {
      guard attachedTabBar == nil || attachedTabBar?.window == nil else { return }
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      for scene in scenes {
        for window in scene.windows {
          if let host = NativeTabBarBridge.findTabBarHost(in: window) {
            attach(tabBarController: host.controller, tabBar: host.tabBar)
            return
          }
        }
      }
    }

    private func performSyncAndScheduleRechecks(forceTabReload: Bool) {
      reattachFromActiveWindowsIfNeeded()
      applySingleSyncPass(forceTabReload: forceTabReload)

      // 下一主循环复核一次（等待 SwiftUI 异步提交 `TabView` / `UITabBarController.tabs` 变更），
      // 并在 120ms 后再幂等复核一次 `layoutIfNeeded()`，确保返回根视图第一帧与过渡后均零残留。
      let capturedConfig = syncConfig
      DispatchQueue.main.async { [weak self] in
        guard let self, self.syncConfig == capturedConfig else { return }
        let pendingReload = forceTabReload || self.refreshTracker.needsTabReload
        self.applySingleSyncPass(forceTabReload: pendingReload)
      }

      followUpTask?.cancel()
      followUpTask = Task { @MainActor [weak self] in
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled, let self, self.syncConfig == capturedConfig else { return }
        let pendingReload = self.refreshTracker.isDirty || self.refreshTracker.needsTabReload
        self.applySingleSyncPass(forceTabReload: pendingReload)
        if let tabBar = self.attachedTabBar,
          NativeTabBarBridge.isTabBarVisible(
            tabBar,
            tabBarController: self.attachedTabBarController
          )
        {
          tabBar.setNeedsLayout()
          tabBar.layoutIfNeeded()
        }
      }
    }

    private func applySingleSyncPass(forceTabReload: Bool) {
      guard let tabBar = attachedTabBar else { return }
      let config = syncConfig
      let expectedCount = NativeTabBarPolicy.sections(
        showSearch: config.showSearch,
        isTransitioningSearchMode: config.isTransitioningSearchMode
      ).count
      let tabBarController = attachedTabBarController
      let visible = NativeTabBarBridge.isTabBarVisible(tabBar, tabBarController: tabBarController)
      let shouldReload =
        forceTabReload || (visible && (refreshTracker.isDirty || refreshTracker.needsTabReload))

      PhoneRootView.syncActiveTabBar(
        tabBarController: tabBarController,
        tabBar: tabBar,
        config: config,
        forceTabReload: shouldReload,
        isReloadingTabs: &isReloadingTabs
      )

      let tabCountMatched: Bool
      if let tabBarController {
        tabCountMatched = tabBarController.tabs.count == expectedCount
      } else {
        tabCountMatched = (tabBar.items?.count ?? 0) == expectedCount
      }

      refreshTracker.markSynced(
        isTabBarVisible: visible,
        isTransitioningSearchMode: config.isTransitioningSearchMode,
        tabCountMatched: tabCountMatched
      )
    }

    @objc
    private func handleTabBarTap(_ sender: UITapGestureRecognizer) {
      let wasShrunk = scrollShrinkStateMachine.phase == .shrunk || appliedShrinkPhase == .shrunk
      if wasShrunk {
        resetScrollShrinkToExpanded(animated: true)
      }
      guard syncConfig.showSearch, syncConfig.selectedSection == .search,
        let tabBar = attachedTabBar
      else {
        return
      }
      let location = sender.location(in: tabBar)
      guard tabBar.bounds.width > 0 else { return }
      let effectiveX =
        wasShrunk
        ? (tabBar.bounds.midX + (location.x - tabBar.bounds.midX) / TabBarScrollShrinkStateMachine.shrinkScale)
        : location.x
      // 搜索入口固定位于底栏最右侧（iOS 26/27 独立搜索圆钮或第 5 个 Tab 槽位）。
      if effectiveX >= tabBar.bounds.width * 0.78 {
        onRetapSearch()
      }
    }

    nonisolated func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
      true
    }
  }
}
