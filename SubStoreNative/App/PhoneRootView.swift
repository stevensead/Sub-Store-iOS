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

    TabView(selection: $coordinator.selectedSection) {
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
