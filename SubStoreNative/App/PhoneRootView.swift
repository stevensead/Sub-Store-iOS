import SwiftUI
import UIKit

struct PhoneRootView: View {
  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(NavigationCoordinator.self) private var coordinator
  @Environment(\.colorScheme) private var colorScheme

  init() {
    Self.configureTabBarAppearance()
  }

  var body: some View {
    @Bindable var coordinator = coordinator
    let _ = preferences.themeRevision
    let activeTint = SubStorePalette.tabBarSelectionTint(
      for: colorScheme,
      palette: preferences.themePalette
    )
    let tabSelection = Binding<AppSection>(
      get: { coordinator.selectedSection },
      set: { next in
        if next == .search && coordinator.selectedSection == .search {
          coordinator.requestSearchFocus()
        }
        coordinator.selectedSection = next
      }
    )

    TabView(selection: tabSelection) {
      ForEach(AppSection.phoneTabs) { section in
        Tab(value: section) {
          NavigationStack {
            AppSectionView(section: section)
          }
          .tint(activeTint)
        } label: {
          Label(section.title, systemImage: section.systemImage)
        }
        .badge(section == .settings && appState.hasAvailableUpdate ? Text("新") : nil)
      }

      if preferences.showTabBarSearch {
        Tab(value: AppSection.search, role: .search) {
          NavigationStack {
            GlobalSearchView()
          }
          .tint(activeTint)
        }
      }
    }
    // 显式按当前 colorScheme 与 themePalette 提供静态高对比强调色，且外层不施加 foregroundStyle，
    // 完整保留 iOS 26 Liquid Glass TabBar 原生模板着色：选中态图标与文字均高亮清晰、未选中态自然降灰。
    .tint(activeTint)
    .subStoreTabBarMinimizeOnScrollDown()
    .onAppear {
      Self.syncActiveTabBarTint(for: colorScheme, palette: preferences.themePalette)
    }
    .onChange(of: preferences.themePalette) { _, next in
      Self.syncActiveTabBarTint(for: colorScheme, palette: next)
    }
    .onChange(of: colorScheme) { _, next in
      Self.syncActiveTabBarTint(for: next, palette: preferences.themePalette)
    }
    .onChange(of: coordinator.selectedSection) { _, _ in
      Self.syncActiveTabBarTint(for: colorScheme, palette: preferences.themePalette)
    }
    .onChange(of: preferences.showTabBarSearch) { _, showSearch in
      if !showSearch && coordinator.selectedSection == .search {
        coordinator.selectedSection = .subscriptions
      }
    }
    .background {
      SearchTabRetapObserver(
        isEnabled: preferences.showTabBarSearch,
        isSearchSelected: coordinator.selectedSection == .search,
        onRetapSearch: {
          coordinator.requestSearchFocus()
        }
      )
      .allowsHitTesting(false)
    }
  }

  /// 同步刷新当前窗口内活跃 `UITabBar` 实例的 `tintColor`（不触碰全局 `UITabBar.appearance()`），
  /// 彻底避免在隐藏 TabBar 的二级设置页切换主题配色返回首页时，底栏仍残留旧主题强调色。
  @MainActor
  static func syncActiveTabBarTint(for colorScheme: ColorScheme, palette: SubStoreThemePalette) {
    let tint = palette.resolvedControlUIColor(dark: colorScheme == .dark)
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    for scene in scenes {
      for window in scene.windows {
        updateTabBars(in: window, tintColor: tint)
      }
    }
  }

  @MainActor
  private static func updateTabBars(in view: UIView, tintColor: UIColor) {
    if let tabBar = view as? UITabBar {
      if tabBar.tintColor != tintColor {
        tabBar.tintColor = tintColor
      }
    }
    for subview in view.subviews {
      updateTabBars(in: subview, tintColor: tintColor)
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

/// 监听已处于「搜索」Tab 时再次点击底栏右侧搜索按钮（包括从其他 Tab 双击搜索按钮的第二下），
/// 使用非拦截（`cancelsTouchesInView = false`）并存手势识别，零侵入 `UITabBarController.delegate`。
private struct SearchTabRetapObserver: UIViewControllerRepresentable {
  let isEnabled: Bool
  let isSearchSelected: Bool
  let onRetapSearch: @MainActor () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(
      isEnabled: isEnabled,
      isSearchSelected: isSearchSelected,
      onRetapSearch: onRetapSearch
    )
  }

  func makeUIViewController(context: Context) -> ObserverController {
    let controller = ObserverController()
    controller.onAttach = { [weak coordinator = context.coordinator] tabBar in
      coordinator?.attach(to: tabBar)
    }
    return controller
  }

  func updateUIViewController(_ uiViewController: ObserverController, context: Context) {
    context.coordinator.isEnabled = isEnabled
    context.coordinator.isSearchSelected = isSearchSelected
    context.coordinator.onRetapSearch = onRetapSearch
    uiViewController.attachTabBarIfAvailable()
  }

  final class ObserverController: UIViewController {
    var onAttach: ((UITabBar) -> Void)?

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      attachTabBarIfAvailable()
    }

    override func viewDidLayoutSubviews() {
      super.viewDidLayoutSubviews()
      attachTabBarIfAvailable()
    }

    func attachTabBarIfAvailable() {
      if let tabBar = tabBarController?.tabBar {
        onAttach?(tabBar)
        return
      }
      if let window = view.window, let tabBar = Self.findTabBar(in: window) {
        onAttach?(tabBar)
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
    var isEnabled: Bool
    var isSearchSelected: Bool
    var onRetapSearch: @MainActor () -> Void

    private weak var attachedTabBar: UITabBar?
    private weak var recognizer: UITapGestureRecognizer?

    init(
      isEnabled: Bool,
      isSearchSelected: Bool,
      onRetapSearch: @MainActor @escaping () -> Void
    ) {
      self.isEnabled = isEnabled
      self.isSearchSelected = isSearchSelected
      self.onRetapSearch = onRetapSearch
    }

    func attach(to tabBar: UITabBar) {
      guard attachedTabBar !== tabBar else { return }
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
    }

    @objc
    private func handleTabBarTap(_ sender: UITapGestureRecognizer) {
      guard isEnabled, isSearchSelected, let tabBar = attachedTabBar else { return }
      let location = sender.location(in: tabBar)
      guard tabBar.bounds.width > 0 else { return }
      // 搜索入口固定位于底栏最右侧（iOS 26 独立搜索圆钮或 iOS 18 第 5 个 Tab 槽位）。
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
