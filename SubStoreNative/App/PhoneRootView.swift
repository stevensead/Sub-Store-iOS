import SwiftUI
import UIKit

struct PhoneRootView: View {
  @Environment(AppState.self) private var appState
  @Environment(NavigationCoordinator.self) private var coordinator
  @Environment(\.colorScheme) private var colorScheme

  init() {
    Self.configureTabBarAppearance()
  }

  var body: some View {
    @Bindable var coordinator = coordinator
    TabView(selection: $coordinator.selectedSection) {
      ForEach(AppSection.phoneTabs) { section in
        Tab(value: section) {
          NavigationStack {
            AppSectionView(section: section)
              .subStoreTabReveal(isActive: coordinator.selectedSection == section)
          }
          .tint(SubStorePalette.control)
        } label: {
          Label(section.title, systemImage: section.systemImage)
        }
        .badge(section == .settings && appState.hasAvailableUpdate ? Text("新") : nil)
      }
    }
    // 显式按当前 colorScheme 提供静态高对比控制蓝，且外层不施加 foregroundStyle，
    // 完整保留 iOS 26 Liquid Glass TabBar 原生模板着色：选中态图标与文字均高亮清晰、未选中态自然降灰。
    .tint(SubStorePalette.tabBarSelectionTint(for: colorScheme))
    .subStoreTabBarMinimizeOnScrollDown()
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
