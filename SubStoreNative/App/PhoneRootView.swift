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

  /// 切换「搜索按钮独立单列」时短暂卸载再重建第 5 个搜索 Tab（仅影响搜索槽位，绝不重建前 4 个主 Tab 的 `NavigationStack`），
  /// 规避 iOS 26 `UITabBarController` 同帧原地将 `UISearchTab` 替换为普通 `UITab` 时不收起独立搜索圆钮的系统缓存。
  @State private var isReconfiguringSearchTab = false
  @State private var searchReconfigureTask: Task<Void, Never>?

  /// 内部 Tab 选择标识：将独立搜索圆钮（iOS 27+ `role: .prominent` / iOS 18–26 `role: .search`）与合并搜索 Tab 拆分为不同选择值，
  /// 这样切换「搜索按钮独立单列」时 SwiftUI 会精准替换第 5 个搜索槽位，
  /// 而 4 个主 Tab（含设置二级页的 `NavigationStack`）身份保持不变，彻底不掉栈、不闪退。
  private enum PhoneTabValue: Hashable {
    case section(AppSection)
    case standaloneSearch
    case inlineSearch
  }

  /// 独立搜索槽位角色：iOS 27+ 使用系统新增的 `.prominent` 以独立成右侧悬浮液态玻璃圆钮，
  /// iOS 18–26 维持 `.search` 以保持原生独立圆钮行为。
  private static var standaloneSearchTabRole: TabRole {
    if #available(iOS 27.0, *) {
      return .prominent
    }
    return .search
  }

  init() {
    Self.configureTabBarAppearance()
  }

  private var visibleSections: [AppSection] {
    (preferences.showTabBarSearch && !isReconfiguringSearchTab)
      ? AppSection.phoneTabs + [.search]
      : AppSection.phoneTabs
  }

  private var currentTabBarConfig: NativeTabBarSyncConfiguration {
    NativeTabBarSyncConfiguration(
      visibleSections: visibleSections,
      useMinimalIconTabBar: preferences.useMinimalIconTabBar,
      separateSearchOrb: preferences.separateTabBarSearchOrb,
      isReconfiguringSearchTab: isReconfiguringSearchTab,
      displayScale: displayScale,
      locale: locale,
      tintColor: preferences.themePalette.resolvedControlUIColor(dark: colorScheme == .dark)
    )
  }

  var body: some View {
    let _ = preferences.themeRevision
    let activeTint = SubStorePalette.tabBarSelectionTint(
      for: colorScheme,
      palette: preferences.themePalette
    )
    let tabSelection = Binding<PhoneTabValue>(
      get: {
        if coordinator.selectedSection == .search {
          if preferences.showTabBarSearch {
            return preferences.separateTabBarSearchOrb ? .standaloneSearch : .inlineSearch
          }
          return .section(.subscriptions)
        }
        return .section(coordinator.selectedSection)
      },
      set: { next in
        switch next {
        case .section(let section):
          coordinator.selectedSection = section
        case .standaloneSearch, .inlineSearch:
          if coordinator.selectedSection == .search {
            coordinator.requestSearchFocus()
          }
          coordinator.selectedSection = .search
        }
      }
    )

    let tabBarConfig = currentTabBarConfig

    TabView(selection: tabSelection) {
      ForEach(AppSection.phoneTabs) { section in
        Tab(value: PhoneTabValue.section(section)) {
          NavigationStack {
            AppSectionView(section: section)
          }
          .tint(activeTint)
        } label: {
          tabLabel(for: section, minimal: preferences.useMinimalIconTabBar)
        }
        .badge(section == .settings && appState.hasAvailableUpdate ? Text("新") : nil)
      }

      if preferences.showTabBarSearch && !isReconfiguringSearchTab {
        if preferences.separateTabBarSearchOrb {
          Tab(value: PhoneTabValue.standaloneSearch, role: Self.standaloneSearchTabRole) {
            searchTabContent(activeTint: activeTint)
          } label: {
            tabLabel(for: .search, minimal: preferences.useMinimalIconTabBar)
          }
        } else {
          Tab(value: PhoneTabValue.inlineSearch) {
            searchTabContent(activeTint: activeTint)
          } label: {
            tabLabel(for: .search, minimal: preferences.useMinimalIconTabBar)
          }
        }
      }
    }
    // 显式按当前 colorScheme 与 themePalette 提供静态高对比强调色，且外层不施加 foregroundStyle，
    // 完整保留 iOS 26 Liquid Glass TabBar 原生模板着色：选中态图标与文字均高亮清晰、未选中态自然降灰。
    .tint(activeTint)
    .subStoreTabBarMinimizeOnScrollDown()
    .onAppear {
      Self.syncActiveTabBar(with: currentTabBarConfig)
    }
    .onDisappear {
      searchReconfigureTask?.cancel()
      searchReconfigureTask = nil
    }
    .onChange(of: preferences.themePalette) { _, _ in
      Self.syncActiveTabBar(with: currentTabBarConfig)
    }
    .onChange(of: colorScheme) { _, _ in
      Self.syncActiveTabBar(with: currentTabBarConfig)
    }
    .onChange(of: coordinator.selectedSection) { _, _ in
      Self.syncActiveTabBar(with: currentTabBarConfig)
    }
    .onChange(of: preferences.useMinimalIconTabBar) { _, _ in
      Self.markActiveTabBarDirty()
      Self.scheduleTabBarSync(with: currentTabBarConfig)
    }
    .onChange(of: preferences.separateTabBarSearchOrb) { _, _ in
      Self.markActiveTabBarDirty()
      guard preferences.showTabBarSearch else { return }
      searchReconfigureTask?.cancel()
      isReconfiguringSearchTab = true
      searchReconfigureTask = Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(50))
        guard !Task.isCancelled else { return }
        isReconfiguringSearchTab = false
        Self.scheduleTabBarSync(with: currentTabBarConfig)
      }
    }
    .onChange(of: preferences.showTabBarSearch) { _, showSearch in
      Self.markActiveTabBarDirty()
      searchReconfigureTask?.cancel()
      isReconfiguringSearchTab = false
      if !showSearch && coordinator.selectedSection == .search {
        coordinator.selectedSection = .subscriptions
      }
      Self.scheduleTabBarSync(with: currentTabBarConfig)
    }
    .onChange(of: locale) { _, _ in
      Self.markActiveTabBarDirty()
      Self.scheduleTabBarSync(with: currentTabBarConfig)
    }
    .background {
      NativeTabBarBridge(
        syncConfig: tabBarConfig,
        isSearchRetapEnabled: preferences.showTabBarSearch,
        isSearchSelected: coordinator.selectedSection == .search,
        onRetapSearch: {
          coordinator.requestSearchFocus()
        }
      )
      .allowsHitTesting(false)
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
        Text(section.title)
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

  @MainActor
  private final class WeakTabBarBridgeBox {
    weak var coordinator: NativeTabBarBridge.Coordinator?
    init(_ coordinator: NativeTabBarBridge.Coordinator) {
      self.coordinator = coordinator
    }
  }

  @MainActor
  private static var activeTabBarBridges: [WeakTabBarBridgeBox] = []
  @MainActor
  private static var isApplyingTabsReload = false
  @MainActor
  fileprivate static var isSecondarySettingsPresented = false

  @MainActor
  fileprivate static func registerTabBarBridge(_ coordinator: NativeTabBarBridge.Coordinator) {
    activeTabBarBridges.removeAll { $0.coordinator == nil || $0.coordinator === coordinator }
    activeTabBarBridges.append(WeakTabBarBridgeBox(coordinator))
  }

  @MainActor
  private static func liveTabBarBridges() -> [NativeTabBarBridge.Coordinator] {
    activeTabBarBridges.removeAll { $0.coordinator == nil }
    return activeTabBarBridges.compactMap(\.coordinator)
  }

  /// 标记底栏存在待刷新配置（例如在隐藏底栏的二级设置页切换极简模式或搜索单列），待底栏恢复可见时第一帧强制同步。
  @MainActor
  static func markActiveTabBarDirty() {
    for bridge in liveTabBarBridges() {
      bridge.markPendingRefresh()
    }
  }

  /// 记录是否正处于隐藏底栏的二级设置页，防止在离屏态提前清空待刷新脏标记。
  @MainActor
  static func markSecondarySettingsPresented(_ isPresented: Bool) {
    isSecondarySettingsPresented = isPresented
  }

  /// 在二级设置页消失或设置首页重新出现时通知底栏桥接器立即执行可见态幂等刷新与强制布局。
  @MainActor
  static func notifyTabBarVisibilityTransition() {
    for bridge in liveTabBarBridges() {
      bridge.handleVisibilitySignal(forceVisibleTransition: false, fromNavigationLifecycle: true)
    }
  }

  /// 兼容历史调用入口：同步刷新当前窗口内活跃 `UITabBar` 实例的 `tintColor`。
  @MainActor
  static func syncActiveTabBarTint(for colorScheme: ColorScheme, palette: SubStoreThemePalette) {
    let tint = palette.resolvedControlUIColor(dark: colorScheme == .dark)
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    for scene in scenes {
      for window in scene.windows {
        updateTabBarTint(in: window, tintColor: tint)
      }
    }
  }

  /// 在 SwiftUI 完成当帧 diff 提交后异步再同步一次，确保有字/无字与搜索单列热切换即时生效。
  @MainActor
  private static func scheduleTabBarSync(with config: NativeTabBarSyncConfiguration) {
    syncActiveTabBar(with: config)
    DispatchQueue.main.async {
      syncActiveTabBar(with: config)
    }
  }

  @MainActor
  fileprivate static func syncActiveTabBar(with config: NativeTabBarSyncConfiguration) {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    for scene in scenes {
      for window in scene.windows {
        syncTabBars(in: window, config: config)
      }
    }
  }

  @MainActor
  private static func updateTabBarTint(in view: UIView, tintColor: UIColor) {
    if let tabBar = view as? UITabBar {
      if tabBar.tintColor != tintColor {
        tabBar.tintColor = tintColor
      }
    }
    for subview in view.subviews {
      updateTabBarTint(in: subview, tintColor: tintColor)
    }
  }

  @MainActor
  fileprivate static func syncTabBars(in view: UIView, config: NativeTabBarSyncConfiguration) {
    if let tabBar = view as? UITabBar {
      apply(config: config, to: tabBar, tabBarController: owningTabBarController(for: tabBar))
    }
    for subview in view.subviews {
      syncTabBars(in: subview, config: config)
    }
  }

  /// 判定 iOS 27+ 独立搜索圆钮是否应使用 `TabRole.prominent`。
  nonisolated static func usesProminentRoleForStandaloneSearch(majorOSVersion: Int) -> Bool {
    majorOSVersion >= 27
  }

  /// 解析 iOS 27+ `UITabBarController.prominentTabIdentifier` 目标值：
  /// 仅当开启「搜索按钮独立单列」且当前可见槽位包含 `.search` 时返回搜索 `UITab.identifier`，否则返回 `nil`。
  nonisolated static func resolvedProminentTabIdentifier(
    tabIdentifiers: [String],
    visibleSections: [AppSection],
    separateSearchOrb: Bool
  ) -> String? {
    guard separateSearchOrb,
      let searchIndex = visibleSections.firstIndex(of: .search),
      tabIdentifiers.indices.contains(searchIndex)
    else {
      return nil
    }
    return tabIdentifiers[searchIndex]
  }

  /// 解析底层 `UITab.title` 目标值：极简纯图标模式下所有 Tab（含搜索 Tab，无论独立或合并）一律清空为空串。
  nonisolated static func resolvedTabTitle(
    for section: AppSection,
    useMinimalIconTabBar: Bool,
    locale: Locale
  ) -> String {
    useMinimalIconTabBar ? "" : localizedTabTitle(for: section, locale: locale)
  }

  /// 解析底层 `UITabBarItem.title` 目标值：极简纯图标模式下所有 Tab（含搜索 Tab，无论独立或合并）一律置 `nil`。
  nonisolated static func resolvedTabBarItemTitle(
    for section: AppSection,
    useMinimalIconTabBar: Bool,
    locale: Locale
  ) -> String? {
    useMinimalIconTabBar ? nil : localizedTabTitle(for: section, locale: locale)
  }

  @MainActor
  static func apply(
    config: NativeTabBarSyncConfiguration,
    to tabBar: UITabBar,
    tabBarController: UITabBarController?,
    forceTabsReload: Bool = false,
    forceLayout: Bool = false
  ) {
    if tabBar.tintColor != config.tintColor {
      tabBar.tintColor = config.tintColor
    }

    var needsRelayout = false
    let sections = config.visibleSections
    let isLiquidGlassOS: Bool
    if #available(iOS 26.0, *) {
      isLiquidGlassOS = true
    } else {
      isLiquidGlassOS = false
    }

    // 1. 同步 iOS 18+ `UITabBarController.tabs`（无字模式下所有 Tab 含搜索 Tab 一律清空 title，保留 accessibilityLabel）
    if let tabs = tabBarController?.tabs, !tabs.isEmpty {
      let count = min(tabs.count, sections.count)
      for index in 0..<count {
        let section = sections[index]
        let tab = tabs[index]
        let localizedTitle = Self.localizedTabTitle(for: section, locale: config.locale)
        let desiredTitle = Self.resolvedTabTitle(
          for: section,
          useMinimalIconTabBar: config.useMinimalIconTabBar,
          locale: config.locale
        )
        let desiredIcon = MinimalTabIconRenderer.image(
          for: section,
          useMinimalIconTabBar: config.useMinimalIconTabBar,
          scale: config.displayScale
        )

        if tab.title != desiredTitle {
          tab.title = desiredTitle
          needsRelayout = true
        }
        if tab.image !== desiredIcon {
          tab.image = desiredIcon
          needsRelayout = true
        }
        if #available(iOS 26.1, *) {
          if tab.selectedImage !== desiredIcon {
            tab.selectedImage = desiredIcon
            needsRelayout = true
          }
        }
        if tab.accessibilityLabel != localizedTitle {
          tab.accessibilityLabel = localizedTitle
        }
      }
    }

    // 2. 当存在隐藏态积累的待刷新变更且底栏恢复可见时，通过 `setTabs(_:animated:false)` 强制触发液态玻璃重排（防重入且保持当前选中页不跳页）
    if forceTabsReload,
      !isApplyingTabsReload,
      let tabBarController,
      !tabBarController.tabs.isEmpty
    {
      let currentTabs = tabBarController.tabs
      let previousSelectedTab = tabBarController.selectedTab
      isApplyingTabsReload = true
      defer { isApplyingTabsReload = false }
      tabBarController.setTabs(currentTabs, animated: false)
      if let previousSelectedTab,
        tabBarController.selectedTab !== previousSelectedTab,
        currentTabs.contains(where: { $0 === previousSelectedTab })
      {
        tabBarController.selectedTab = previousSelectedTab
      }
      needsRelayout = true
    }

    // 3. 同步 iOS 27+ `prominentTabIdentifier`（显式控制右侧独立悬浮圆钮，在 `setTabs` 之后执行确保不被重置）
    if #available(iOS 27.0, *), let tabBarController {
      let desiredProminentID = Self.resolvedProminentTabIdentifier(
        tabIdentifiers: tabBarController.tabs.map(\.identifier),
        visibleSections: sections,
        separateSearchOrb: config.separateSearchOrb
      )
      if tabBarController.prominentTabIdentifier != desiredProminentID {
        tabBarController.setProminentTabIdentifier(desiredProminentID, animated: false)
        needsRelayout = true
      }
    }

    // 4. 同步 `UITabBar.items`（放在 `setTabs` 之后，确保无字模式下所有 item.title 为 nil、模板图标与无障碍标签一致）
    if let items = tabBar.items, !items.isEmpty {
      let count = min(items.count, sections.count)
      let desiredInsets: UIEdgeInsets =
        (!isLiquidGlassOS && config.useMinimalIconTabBar)
        ? UIEdgeInsets(top: 6, left: 0, bottom: -6, right: 0)
        : .zero
      let desiredTitleAdjustment: UIOffset =
        (!isLiquidGlassOS && config.useMinimalIconTabBar)
        ? UIOffset(horizontal: 0, vertical: 100)
        : .zero

      for index in 0..<count {
        let section = sections[index]
        let item = items[index]
        let localizedTitle = Self.localizedTabTitle(for: section, locale: config.locale)
        let desiredTitle = Self.resolvedTabBarItemTitle(
          for: section,
          useMinimalIconTabBar: config.useMinimalIconTabBar,
          locale: config.locale
        )
        let desiredIcon = MinimalTabIconRenderer.image(
          for: section,
          useMinimalIconTabBar: config.useMinimalIconTabBar,
          scale: config.displayScale
        )

        if item.title != desiredTitle {
          item.title = desiredTitle
          needsRelayout = true
        }
        if item.image !== desiredIcon {
          item.image = desiredIcon
          needsRelayout = true
        }
        if item.selectedImage !== desiredIcon {
          item.selectedImage = desiredIcon
          needsRelayout = true
        }
        if item.imageInsets != desiredInsets {
          item.imageInsets = desiredInsets
          needsRelayout = true
        }
        if item.titlePositionAdjustment != desiredTitleAdjustment {
          item.titlePositionAdjustment = desiredTitleAdjustment
          needsRelayout = true
        }
        if item.accessibilityLabel != localizedTitle {
          item.accessibilityLabel = localizedTitle
        }
      }
    }

    if needsRelayout || forceLayout {
      tabBar.setNeedsLayout()
      if forceLayout {
        tabBar.layoutIfNeeded()
      }
    }
  }

  @MainActor
  fileprivate static func owningTabBarController(for tabBar: UITabBar) -> UITabBarController? {
    var responder: UIResponder? = tabBar.next
    while let current = responder {
      if let controller = current as? UITabBarController {
        return controller
      }
      responder = current.next
    }
    if let root = tabBar.window?.rootViewController {
      return findTabBarController(in: root)
    }
    return nil
  }

  @MainActor
  private static func findTabBarController(in controller: UIViewController) -> UITabBarController? {
    if let tabBarController = controller as? UITabBarController {
      return tabBarController
    }
    for child in controller.children {
      if let found = findTabBarController(in: child) {
        return found
      }
    }
    return nil
  }

  nonisolated static func localizedTabTitle(for section: AppSection, locale: Locale) -> String {
    let key: String.LocalizationValue
    switch section {
    case .subscriptions: key = "订阅"
    case .files: key = "文件"
    case .distribution: key = "分发"
    case .sync: key = "同步"
    case .shares: key = "分享"
    case .archives: key = "归档"
    case .settings: key = "设置"
    case .search: key = "搜索"
    }
    return String(localized: key, bundle: .main, locale: locale)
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

struct NativeTabBarSyncConfiguration {
  struct LayoutSignature: Equatable {
    let visibleSections: [AppSection]
    let useMinimalIconTabBar: Bool
    let separateSearchOrb: Bool
    let displayScaleCentis: Int
    let localeIdentifier: String
  }

  let visibleSections: [AppSection]
  let useMinimalIconTabBar: Bool
  let separateSearchOrb: Bool
  let isReconfiguringSearchTab: Bool
  let displayScale: CGFloat
  let locale: Locale
  let tintColor: UIColor

  var layoutSignature: LayoutSignature {
    LayoutSignature(
      visibleSections: visibleSections,
      useMinimalIconTabBar: useMinimalIconTabBar,
      separateSearchOrb: separateSearchOrb,
      displayScaleCentis: Int((displayScale * 100).rounded()),
      localeIdentifier: locale.identifier
    )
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

/// 1. 幂等同步活跃 `UITabBarController.tabs` / `UITabBar.items` 的标题、模板图标、着色及 iOS 18–25 居中 inset，
///    确保在设置二级页热切换无字/有字与搜索独立单列返回主页面时立即生效且绝不掉栈。
/// 2. 监听已处于「搜索」Tab 时再次点击底栏右侧搜索按钮（包括从其他 Tab 双击搜索按钮的第二下），
///    使用非拦截（`cancelsTouchesInView = false`）并存手势识别，零侵入 `UITabBarController.delegate`。
private struct NativeTabBarBridge: UIViewControllerRepresentable {
  let syncConfig: NativeTabBarSyncConfiguration
  let isSearchRetapEnabled: Bool
  let isSearchSelected: Bool
  let onRetapSearch: @MainActor () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(
      syncConfig: syncConfig,
      isEnabled: isSearchRetapEnabled,
      isSearchSelected: isSearchSelected,
      onRetapSearch: onRetapSearch
    )
  }

  func makeUIViewController(context: Context) -> ObserverController {
    let controller = ObserverController()
    controller.onAttach = { [weak coordinator = context.coordinator] tabBar, tabBarController in
      coordinator?.attach(to: tabBar, tabBarController: tabBarController)
    }
    return controller
  }

  func updateUIViewController(_ uiViewController: ObserverController, context: Context) {
    context.coordinator.update(
      syncConfig: syncConfig,
      isEnabled: isSearchRetapEnabled,
      isSearchSelected: isSearchSelected,
      onRetapSearch: onRetapSearch
    )
    uiViewController.attachTabBarIfAvailable()
    context.coordinator.syncAttachedTabBar()
    DispatchQueue.main.async { [weak coordinator = context.coordinator, weak uiViewController] in
      uiViewController?.attachTabBarIfAvailable()
      coordinator?.syncAttachedTabBar()
    }
  }

  final class ObserverController: UIViewController {
    var onAttach: ((UITabBar, UITabBarController?) -> Void)?

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      attachTabBarIfAvailable()
    }

    override func viewDidLayoutSubviews() {
      super.viewDidLayoutSubviews()
      attachTabBarIfAvailable()
    }

    func attachTabBarIfAvailable() {
      if let tabBarController {
        onAttach?(tabBarController.tabBar, tabBarController)
        return
      }
      if let window = view.window, let tabBar = Self.findTabBar(in: window) {
        let controller = PhoneRootView.owningTabBarController(for: tabBar)
        onAttach?(tabBar, controller)
      }
    }

    private static func findTabBar(in view: UIView) -> UITabBar? {
      if let tabBar = view as? UITabBar { return tabBar }
      for subview in view.subviews {
        if let found = findTabBar(in: subview) { return found }
      }
      return nil
    }
  }

  @MainActor
  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    var syncConfig: NativeTabBarSyncConfiguration
    var isEnabled: Bool
    var isSearchSelected: Bool
    var onRetapSearch: @MainActor () -> Void

    private weak var attachedTabBar: UITabBar?
    private weak var attachedTabBarController: UITabBarController?
    private weak var recognizer: UITapGestureRecognizer?
    private var tabBarObservations: [NSKeyValueObservation] = []
    private var lastReceivedLayoutSignature: NativeTabBarSyncConfiguration.LayoutSignature?
    private var hasPendingRefresh = false
    private var wasTabBarVisible = false
    private var isFlushingVisibleRefresh = false
    private var deferredLayoutWorkItem: DispatchWorkItem?

    init(
      syncConfig: NativeTabBarSyncConfiguration,
      isEnabled: Bool,
      isSearchSelected: Bool,
      onRetapSearch: @MainActor @escaping () -> Void
    ) {
      self.syncConfig = syncConfig
      self.lastReceivedLayoutSignature = syncConfig.layoutSignature
      self.isEnabled = isEnabled
      self.isSearchSelected = isSearchSelected
      self.onRetapSearch = onRetapSearch
      super.init()
      PhoneRootView.registerTabBarBridge(self)
    }

    func update(
      syncConfig: NativeTabBarSyncConfiguration,
      isEnabled: Bool,
      isSearchSelected: Bool,
      onRetapSearch: @MainActor @escaping () -> Void
    ) {
      let nextSignature = syncConfig.layoutSignature
      if let previous = lastReceivedLayoutSignature, previous != nextSignature {
        hasPendingRefresh = true
      }
      lastReceivedLayoutSignature = nextSignature
      self.syncConfig = syncConfig
      self.isEnabled = isEnabled
      self.isSearchSelected = isSearchSelected
      self.onRetapSearch = onRetapSearch
    }

    func markPendingRefresh() {
      hasPendingRefresh = true
    }

    func attach(to tabBar: UITabBar, tabBarController: UITabBarController?) {
      attachedTabBarController = tabBarController
      if attachedTabBar !== tabBar {
        clearObservations()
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
        wasTabBarVisible = Self.isTabBarVisible(tabBar, controller: tabBarController)
        installVisibilityObservations(on: tabBar)
      }
      syncAttachedTabBar()
    }

    func syncAttachedTabBar() {
      guard !isFlushingVisibleRefresh else { return }
      guard let tabBar = attachedTabBar else { return }
      let controller = attachedTabBarController ?? PhoneRootView.owningTabBarController(for: tabBar)
      attachedTabBarController = controller

      let currentlyVisible = Self.isTabBarVisible(tabBar, controller: controller)
      let transitionedToVisible = !wasTabBarVisible && currentlyVisible
      wasTabBarVisible = currentlyVisible

      let canConsumePending =
        currentlyVisible
        && !PhoneRootView.isSecondarySettingsPresented
        && !syncConfig.isReconfiguringSearchTab

      if hasPendingRefresh && canConsumePending {
        performVisibleRefresh(
          tabBar: tabBar,
          controller: controller,
          reloadTabs: true,
          clearDirty: true,
          scheduleFollowUp: true
        )
      } else if transitionedToVisible {
        performVisibleRefresh(
          tabBar: tabBar,
          controller: controller,
          reloadTabs: hasPendingRefresh && !syncConfig.isReconfiguringSearchTab,
          clearDirty: canConsumePending,
          scheduleFollowUp: true
        )
      } else {
        PhoneRootView.apply(
          config: syncConfig,
          to: tabBar,
          tabBarController: controller,
          forceTabsReload: false,
          forceLayout: currentlyVisible && !PhoneRootView.isSecondarySettingsPresented
        )
      }
    }

    func handleVisibilitySignal(
      forceVisibleTransition: Bool,
      fromNavigationLifecycle: Bool
    ) {
      guard !isFlushingVisibleRefresh else { return }
      guard let tabBar = attachedTabBar else { return }
      let controller = attachedTabBarController ?? PhoneRootView.owningTabBarController(for: tabBar)
      attachedTabBarController = controller

      let currentlyVisible = Self.isTabBarVisible(tabBar, controller: controller)
      let transitionedToVisible = forceVisibleTransition || (!wasTabBarVisible && currentlyVisible)
      wasTabBarVisible = currentlyVisible

      guard currentlyVisible || transitionedToVisible || fromNavigationLifecycle else { return }

      let canConsumePending =
        currentlyVisible
        && !PhoneRootView.isSecondarySettingsPresented
        && !syncConfig.isReconfiguringSearchTab
      let shouldReloadTabs = hasPendingRefresh && !syncConfig.isReconfiguringSearchTab

      performVisibleRefresh(
        tabBar: tabBar,
        controller: controller,
        reloadTabs: shouldReloadTabs,
        clearDirty: shouldReloadTabs && canConsumePending,
        scheduleFollowUp: true
      )
    }

    private func performVisibleRefresh(
      tabBar: UITabBar,
      controller: UITabBarController?,
      reloadTabs: Bool,
      clearDirty: Bool,
      scheduleFollowUp: Bool
    ) {
      guard !isFlushingVisibleRefresh else { return }
      isFlushingVisibleRefresh = true
      defer { isFlushingVisibleRefresh = false }

      PhoneRootView.apply(
        config: syncConfig,
        to: tabBar,
        tabBarController: controller,
        forceTabsReload: reloadTabs,
        forceLayout: true
      )

      if clearDirty {
        hasPendingRefresh = false
      }

      if scheduleFollowUp {
        scheduleDeferredIdempotentLayoutChecks()
      }
    }

    private func scheduleDeferredIdempotentLayoutChecks() {
      deferredLayoutWorkItem?.cancel()

      DispatchQueue.main.async { [weak self] in
        self?.runDeferredIdempotentCheck()
      }

      let workItem = DispatchWorkItem { [weak self] in
        self?.runDeferredIdempotentCheck()
      }
      deferredLayoutWorkItem = workItem
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(120), execute: workItem)
    }

    private func runDeferredIdempotentCheck() {
      guard !isFlushingVisibleRefresh else { return }
      guard let tabBar = attachedTabBar else { return }
      let controller = attachedTabBarController ?? PhoneRootView.owningTabBarController(for: tabBar)
      attachedTabBarController = controller

      let currentlyVisible = Self.isTabBarVisible(tabBar, controller: controller)
      wasTabBarVisible = currentlyVisible

      let canConsumePending =
        currentlyVisible
        && !PhoneRootView.isSecondarySettingsPresented
        && !syncConfig.isReconfiguringSearchTab
      let shouldReloadTabs = hasPendingRefresh && canConsumePending

      performVisibleRefresh(
        tabBar: tabBar,
        controller: controller,
        reloadTabs: shouldReloadTabs,
        clearDirty: shouldReloadTabs,
        scheduleFollowUp: false
      )
    }

    private func clearObservations() {
      tabBarObservations.forEach { $0.invalidate() }
      tabBarObservations.removeAll()
    }

    private func installVisibilityObservations(on tabBar: UITabBar) {
      clearObservations()

      let hiddenObservation = tabBar.observe(\.isHidden, options: [.old, .new]) { [weak self] _, change in
        let becameVisible = (change.oldValue == true) && (change.newValue == false)
        Self.dispatchOnMainActor {
          self?.handleVisibilitySignal(
            forceVisibleTransition: becameVisible,
            fromNavigationLifecycle: false
          )
        }
      }

      let alphaObservation = tabBar.observe(\.alpha, options: [.old, .new]) { [weak self] _, change in
        let oldAlpha = change.oldValue ?? 1
        let newAlpha = change.newValue ?? 1
        let becameVisible = oldAlpha <= 0.01 && newAlpha > 0.01
        guard becameVisible || (oldAlpha > 0.01 && newAlpha <= 0.01) else { return }
        Self.dispatchOnMainActor {
          self?.handleVisibilitySignal(
            forceVisibleTransition: becameVisible,
            fromNavigationLifecycle: false
          )
        }
      }

      let windowObservation = tabBar.observe(\.window, options: [.old, .new]) { [weak self] _, change in
        let becameAttached = (change.oldValue ?? nil) == nil && (change.newValue ?? nil) != nil
        Self.dispatchOnMainActor {
          self?.handleVisibilitySignal(
            forceVisibleTransition: becameAttached,
            fromNavigationLifecycle: false
          )
        }
      }

      tabBarObservations = [hiddenObservation, alphaObservation, windowObservation]
    }

    private static func isTabBarVisible(
      _ tabBar: UITabBar,
      controller: UITabBarController?
    ) -> Bool {
      guard let window = tabBar.window else { return false }
      guard !tabBar.isHidden, tabBar.alpha > 0.01 else { return false }
      if let controller, controller.isTabBarHidden {
        return false
      }
      let frameInWindow = tabBar.convert(tabBar.bounds, to: window)
      return !frameInWindow.isEmpty && window.bounds.intersects(frameInWindow)
    }

    private nonisolated static func dispatchOnMainActor(_ work: @escaping @MainActor () -> Void) {
      if Thread.isMainThread {
        MainActor.assumeIsolated(work)
      } else {
        DispatchQueue.main.async {
          MainActor.assumeIsolated(work)
        }
      }
    }

    @objc
    private func handleTabBarTap(_ sender: UITapGestureRecognizer) {
      guard isEnabled, isSearchSelected, let tabBar = attachedTabBar else { return }
      let location = sender.location(in: tabBar)
      guard tabBar.bounds.width > 0 else { return }
      // 搜索入口固定位于底栏最右侧（iOS 26/27 独立搜索圆钮或第 5 个 Tab 槽位）。
      if location.x >= tabBar.bounds.width * 0.78 {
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
