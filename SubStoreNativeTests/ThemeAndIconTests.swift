import CoreGraphics
import Foundation
import SwiftUI
import Testing
import UIKit

@testable import SubStoreNative

@Suite(.serialized)
struct ThemeAndIconTests {
  @Test
  func 全部15套主题配色与14套命名双色完备且主辅色解析有效() {
    #expect(SubStoreThemePalette.allCases.count == 15)
    #expect(SubStoreThemePalette.named.count == 14)
    #expect(!SubStoreThemePalette.named.contains(.system))

    for palette in SubStoreThemePalette.allCases {
      #expect(!palette.title.isEmpty)
      #expect(!palette.subtitle.isEmpty)

      let lightControl = palette.resolvedControlUIColor(dark: false)
      let darkControl = palette.resolvedControlUIColor(dark: true)
      #expect(lightControl.srgbComponents.a == 1)
      #expect(darkControl.srgbComponents.a == 1)

      let lightMesh = SubStoreMeshBackdrop.meshColors(
        primary: palette.resolvedBackdropPair(dark: false).primary,
        secondary: palette.resolvedBackdropPair(dark: false).secondary,
        dark: false
      )
      let darkMesh = SubStoreMeshBackdrop.meshColors(
        primary: palette.resolvedBackdropPair(dark: true).primary,
        secondary: palette.resolvedBackdropPair(dark: true).secondary,
        dark: true
      )
      #expect(lightMesh.count == 16)
      #expect(darkMesh.count == 16)
    }
  }

  @Test
  func 流光网格16个控制点严格锚定四边不露缝() {
    for sampleTime in [0.0, 2.7, 9.4, 17.8] {
      let pts = SubStoreMeshBackdrop.meshPoints(time: sampleTime)
      #expect(pts.count == 16)
      // 顶排 y == 0，底排 y == 1
      for idx in 0..<4 {
        #expect(pts[idx].y == 0)
      }
      for idx in 12..<16 {
        #expect(pts[idx].y == 1)
      }
      // 左列 x == 0，右列 x == 1
      for row in 0..<4 {
        #expect(pts[row * 4].x == 0)
        #expect(pts[row * 4 + 3].x == 1)
      }
    }
  }

  @Test
  @MainActor
  func preferences主题联动速度钳制与重置行为正确() throws {
    let suiteName = "org.substore.tests.theme.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let prefs = AppPreferences(defaults: defaults)
    #expect(prefs.themePalette == .system)
    #expect(prefs.backdropMode == .standard)
    #expect(prefs.cardMaterial == .liquidGlass)
    #expect(prefs.flowSpeed == SubStoreThemeRuntime.defaultFlowSpeed)

    // 切换主题配色时必须完整保留用户上一次选定的画布背景与卡片材质
    prefs.backdropMode = .immersive
    prefs.cardMaterial = .solid
    prefs.applyThemePalette(.lake)
    #expect(prefs.themePalette == .lake)
    #expect(prefs.backdropMode == .immersive)
    #expect(prefs.cardMaterial == .solid)

    // 速度钳制在 0.5...2.0
    prefs.flowSpeed = 5.0
    #expect(prefs.flowSpeed == 2.0)
    prefs.flowSpeed = 0.1
    #expect(prefs.flowSpeed == 0.5)

    // 切回默认外观同样保留当前画布背景与卡片材质
    prefs.backdropMode = .flowing
    prefs.cardMaterial = .acrylic
    prefs.applyThemePalette(.system)
    #expect(prefs.themePalette == .system)
    #expect(prefs.backdropMode == .flowing)
    #expect(prefs.cardMaterial == .acrylic)

    // 重置恢复出厂设置
    prefs.applyThemePalette(.sunset)
    prefs.cardMaterial = .acrylic
    prefs.brandFollowsIcon = false
    prefs.resetInterfacePreferences()
    #expect(prefs.themePalette == .system)
    #expect(prefs.backdropMode == .standard)
    #expect(prefs.cardMaterial == .liquidGlass)
    #expect(prefs.brandFollowsIcon == true)
  }

  @Test
  func 全部15套主题配色筛选胶囊选中文字对比度清晰且抹茶绿与默认外观配纯白字() {
    for palette in SubStoreThemePalette.allCases {
      for dark in [false, true] {
        let chipBg = palette.resolvedSolidChipUIColor(dark: dark)
        let ink = SubStoreThemePalette.contrastInk(on: chipBg)
        #expect(ink.srgbComponents.a == 1)
        if palette == .matcha {
          #expect(ink.srgbComponents.r == 1)
          #expect(ink.srgbComponents.g == 1)
          #expect(ink.srgbComponents.b == 1)
        } else if palette == .system {
          // 默认外观曜石纯黑白：浅色黑底白字，深色银白底深墨字
          if dark {
            #expect(ink.srgbComponents.r < 0.2)
          } else {
            #expect(ink.srgbComponents.r == 1)
            #expect(ink.srgbComponents.g == 1)
            #expect(ink.srgbComponents.b == 1)
          }
        }
      }
    }
  }

  @Test
  func 全部15套主题配色在浅深色下的滑动按钮底色均可清晰衬托纯白图标() {
    for palette in SubStoreThemePalette.allCases {
      for dark in [false, true] {
        let bg = palette.resolvedSwipeActionUIColor(dark: dark)
        let luminance = bg.srgbLuminance
        // 确保纯白图标在所有主题浅/深色滑动按钮上均具清晰对比度，彻底杜绝深色默认外观白底白图标
        #expect(luminance < 0.36, "主题 \(palette.rawValue) (dark=\(dark)) 滑动底色过亮: \(luminance)")
      }
    }
  }

  @Test
  @MainActor
  func 全部12款应用图标预览资源均可从主Bundle加载且映射唯一() {
    let all = SubStoreAppIcon.allCases
    #expect(all.count == 12)
    #expect(SubStoreAppIcon.original.alternateIconName == nil)

    let alternateNames = all.compactMap(\.alternateIconName)
    #expect(alternateNames.count == 11)
    #expect(Set(alternateNames).count == 11)

    for icon in all {
      let image = UIImage(named: icon.previewAssetName, in: Bundle.main, compatibleWith: nil)
      #expect(image != nil, "缺少应用图标预览资源：\(icon.previewAssetName)")
      #expect(SubStoreAppIcon.from(alternateIconName: icon.alternateIconName) == icon)
    }
  }

  @Test
  func coverflowMetrics循环偏移与居中透视参数对称() {
    #expect(CoverflowMetrics.circularOffset(index: 0, focus: 0, count: 12) == 0)
    #expect(CoverflowMetrics.circularOffset(index: 11, focus: 0, count: 12) == -1)
    #expect(CoverflowMetrics.circularOffset(index: 0, focus: 11, count: 12) == 1)

    let center = CoverflowMetrics(offset: 0, width: 320)
    let left = CoverflowMetrics(offset: -1, width: 320)
    let right = CoverflowMetrics(offset: 1, width: 320)
    #expect(center.scale == 1)
    #expect(center.angle == 0)
    #expect(left.x == -right.x)
    #expect(left.angle == -right.angle)
  }

  @Test
  func 启动应用图标解析在默认启动自签重置系统同步及不支持备用图标四种场景下均准确() {
    // 1. 默认启动：存储与系统均为默认图标，无需恢复
    let defaultLaunch = AppPreferences.resolveLaunchAppIcon(
      stored: .original,
      systemAlternateIconName: nil,
      supportsAlternateIcons: true
    )
    #expect(defaultLaunch.effectiveIcon == .original)
    #expect(defaultLaunch.needsSystemRestore == false)

    // 2. 自签/侧载更新后系统重置为 nil，但本地偏好保留非默认图标 -> 立即保持存储图标并触发恢复
    let resetAfterSideload = AppPreferences.resolveLaunchAppIcon(
      stored: .neon,
      systemAlternateIconName: nil,
      supportsAlternateIcons: true
    )
    #expect(resetAfterSideload.effectiveIcon == .neon)
    #expect(resetAfterSideload.needsSystemRestore == true)

    let resetWithEmptyName = AppPreferences.resolveLaunchAppIcon(
      stored: .blueprint,
      systemAlternateIconName: "",
      supportsAlternateIcons: true
    )
    #expect(resetWithEmptyName.effectiveIcon == .blueprint)
    #expect(resetWithEmptyName.needsSystemRestore == true)

    // 3. 系统已有备用图标 -> 以系统当前图标为准，无需恢复
    let syncedFromSystem = AppPreferences.resolveLaunchAppIcon(
      stored: .original,
      systemAlternateIconName: SubStoreAppIcon.liquidChrome.alternateIconName,
      supportsAlternateIcons: true
    )
    #expect(syncedFromSystem.effectiveIcon == .liquidChrome)
    #expect(syncedFromSystem.needsSystemRestore == false)

    let systemOverridesDifferentStored = AppPreferences.resolveLaunchAppIcon(
      stored: .neon,
      systemAlternateIconName: SubStoreAppIcon.pixel.alternateIconName,
      supportsAlternateIcons: true
    )
    #expect(systemOverridesDifferentStored.effectiveIcon == .pixel)
    #expect(systemOverridesDifferentStored.needsSystemRestore == false)

    // 4. 设备不支持备用图标 -> 回退存储值且不触发系统恢复
    let unsupportedWithNil = AppPreferences.resolveLaunchAppIcon(
      stored: .seal,
      systemAlternateIconName: nil,
      supportsAlternateIcons: false
    )
    #expect(unsupportedWithNil.effectiveIcon == .seal)
    #expect(unsupportedWithNil.needsSystemRestore == false)

    let unsupportedWithSystemName = AppPreferences.resolveLaunchAppIcon(
      stored: .seal,
      systemAlternateIconName: SubStoreAppIcon.terminal.alternateIconName,
      supportsAlternateIcons: false
    )
    #expect(unsupportedWithSystemName.effectiveIcon == .seal)
    #expect(unsupportedWithSystemName.needsSystemRestore == false)
  }

  @Test
  @MainActor
  func 极简纯图标底栏与搜索按钮独立单列偏好默认开启且持久化与重置正确() throws {
    let suiteName = "org.substore.tests.floating-tab-bar.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let prefs = AppPreferences(defaults: defaults)
    #expect(prefs.useMinimalIconTabBar == true)
    #expect(prefs.separateTabBarSearchOrb == true)

    prefs.useMinimalIconTabBar = false
    prefs.separateTabBarSearchOrb = false
    #expect(defaults.object(forKey: "app.use-minimal-icon-tab-bar") as? Bool == false)
    #expect(defaults.object(forKey: "app.separate-tab-bar-search-orb") as? Bool == false)

    let reloaded = AppPreferences(defaults: defaults)
    #expect(reloaded.useMinimalIconTabBar == false)
    #expect(reloaded.separateTabBarSearchOrb == false)

    reloaded.resetInterfacePreferences()
    #expect(reloaded.useMinimalIconTabBar == true)
    #expect(reloaded.separateTabBarSearchOrb == true)

    let afterReset = AppPreferences(defaults: defaults)
    #expect(afterReset.useMinimalIconTabBar == true)
    #expect(afterReset.separateTabBarSearchOrb == true)
  }

  @Test
  func 极简底栏5枚定制线性图标矢量路径均非空且映射完整() {
    #expect(MinimalTabIconShape.Kind.allCases.count == 5)

    let mappedKinds = (AppSection.phoneTabs + [.search])
      .compactMap(MinimalTabIconShape.Kind.init(section:))
    #expect(mappedKinds.count == 5)
    #expect(Set(mappedKinds) == Set(MinimalTabIconShape.Kind.allCases))
    #expect(MinimalTabIconShape.Kind(section: .sync) == nil)
    #expect(MinimalTabIconShape.Kind(section: .shares) == nil)
    #expect(MinimalTabIconShape.Kind(section: .archives) == nil)

    for kind in MinimalTabIconShape.Kind.allCases {
      for style in MinimalTabIconStyle.allCases {
        let side = style.pointSize
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        let path = MinimalTabIconShape(kind: kind).path(in: rect)
        #expect(!path.isEmpty, "图标 \(kind.rawValue) 在 \(style.rawValue) 模式下矢量路径不应为空")

        let bounds = path.boundingRect
        #expect(bounds.width > 0 && bounds.height > 0)
        #expect(bounds.minX >= 0 && bounds.minY >= 0)
        #expect(bounds.maxX <= side && bounds.maxY <= side)
      }

      let zeroPath = MinimalTabIconShape(kind: kind).path(in: .zero)
      #expect(zeroPath.isEmpty)
    }
  }

  @Test
  func 原生底栏模板图标渲染器在无字与有字双模式下尺寸着色及缓存均正确() throws {
    #expect(MinimalTabIconStyle.minimal.pointSize == 28)
    #expect(MinimalTabIconStyle.minimal.lineWidth == 2.3)
    #expect(MinimalTabIconStyle.labeled.pointSize == 24)
    #expect(MinimalTabIconStyle.labeled.lineWidth == 2.05)

    for kind in MinimalTabIconShape.Kind.allCases {
      let minimalImage = MinimalTabIconRenderer.image(for: kind, style: .minimal)
      let labeledImage = MinimalTabIconRenderer.image(for: kind, style: .labeled)

      #expect(minimalImage.renderingMode == .alwaysTemplate)
      #expect(labeledImage.renderingMode == .alwaysTemplate)
      #expect(minimalImage.size == CGSize(width: 28, height: 28))
      #expect(labeledImage.size == CGSize(width: 24, height: 24))
      #expect(minimalImage.scale == 3.0)
      #expect(labeledImage.scale == 3.0)

      let minimalCG = try #require(minimalImage.cgImage)
      let labeledCG = try #require(labeledImage.cgImage)
      #expect(minimalCG.width == 84 && minimalCG.height == 84)
      #expect(labeledCG.width == 72 && labeledCG.height == 72)

      // 同一规格命中内存缓存应返回同一对象，避免重复光栅化
      let minimalCached = MinimalTabIconRenderer.image(for: kind, style: .minimal, scale: 3.0)
      #expect(minimalImage === minimalCached)
      #expect(minimalImage !== labeledImage)

      // 2x 屏幕与非法 scale 回退默认 3x
      let twoX = MinimalTabIconRenderer.image(for: kind, style: .labeled, scale: 2.0)
      #expect(twoX.scale == 2.0)
      #expect(twoX.size == CGSize(width: 24, height: 24))
      #expect(try #require(twoX.cgImage).width == 48)

      let fallbackScale = MinimalTabIconRenderer.image(for: kind, style: .minimal, scale: 0)
      #expect(fallbackScale === minimalImage)
    }

    for section in AppSection.phoneTabs + [.search] {
      let minimalBySection = MinimalTabIconRenderer.image(for: section, useMinimalIconTabBar: true)
      let labeledBySection = MinimalTabIconRenderer.image(for: section, useMinimalIconTabBar: false)
      #expect(minimalBySection.renderingMode == .alwaysTemplate)
      #expect(labeledBySection.renderingMode == .alwaysTemplate)
      #expect(minimalBySection.size == CGSize(width: 28, height: 28))
      #expect(labeledBySection.size == CGSize(width: 24, height: 24))
    }
  }

  @Test
  func 极简模式下包括搜索在内的全部Tab标题均清空且有字模式完整恢复() {
    let locale = Locale(identifier: "zh_Hans")
    for section in AppSection.phoneTabs + [.search] {
      let localized = PhoneRootView.localizedTabTitle(for: section, locale: locale)
      #expect(!localized.isEmpty)

      #expect(
        PhoneRootView.resolvedTabTitle(for: section, useMinimalIconTabBar: true, locale: locale)
          == ""
      )
      #expect(
        PhoneRootView.resolvedTabBarItemTitle(
          for: section,
          useMinimalIconTabBar: true,
          locale: locale
        ) == nil
      )

      #expect(
        PhoneRootView.resolvedTabTitle(for: section, useMinimalIconTabBar: false, locale: locale)
          == localized
      )
      #expect(
        PhoneRootView.resolvedTabBarItemTitle(
          for: section,
          useMinimalIconTabBar: false,
          locale: locale
        ) == localized
      )
    }
  }

  @Test
  func iOS27独立搜索圆钮角色与prominentTabIdentifier解析规则准确() {
    #expect(PhoneRootView.usesProminentRoleForStandaloneSearch(majorOSVersion: 18) == false)
    #expect(PhoneRootView.usesProminentRoleForStandaloneSearch(majorOSVersion: 26) == false)
    #expect(PhoneRootView.usesProminentRoleForStandaloneSearch(majorOSVersion: 27) == true)
    #expect(PhoneRootView.usesProminentRoleForStandaloneSearch(majorOSVersion: 28) == true)

    let fiveSections = AppSection.phoneTabs + [.search]
    let fiveIDs = ["tab.subs", "tab.files", "tab.dist", "tab.settings", "tab.search"]

    // 开启独立单列且包含搜索槽位 -> 命中第 5 个搜索 Tab 标识
    #expect(
      PhoneRootView.resolvedProminentTabIdentifier(
        tabIdentifiers: fiveIDs,
        visibleSections: fiveSections,
        separateSearchOrb: true
      ) == "tab.search"
    )

    // 关闭独立单列 -> nil
    #expect(
      PhoneRootView.resolvedProminentTabIdentifier(
        tabIdentifiers: fiveIDs,
        visibleSections: fiveSections,
        separateSearchOrb: false
      ) == nil
    )

    // 隐藏底栏搜索（或短时卸载搜索槽位中）-> nil
    #expect(
      PhoneRootView.resolvedProminentTabIdentifier(
        tabIdentifiers: Array(fiveIDs.prefix(4)),
        visibleSections: AppSection.phoneTabs,
        separateSearchOrb: true
      ) == nil
    )

    // 底层 tabs 尚未追平 sections 数量时安全返回 nil 不越界
    #expect(
      PhoneRootView.resolvedProminentTabIdentifier(
        tabIdentifiers: Array(fiveIDs.prefix(4)),
        visibleSections: fiveSections,
        separateSearchOrb: true
      ) == nil
    )
  }

  @Test
  @MainActor
  func apply在极简模式下清空包含UISearchTab在内的全部标题并保留无障碍标签与选中页() {
    let sections = AppSection.phoneTabs + [.search]
    let locale = Locale(identifier: "zh_Hans")

    let controller = UITabBarController()
    let regularTabs = AppSection.phoneTabs.map { section in
      UITab(
        title: PhoneRootView.localizedTabTitle(for: section, locale: locale),
        image: nil,
        identifier: "id.\(section.rawValue)"
      ) { _ in UIViewController() }
    }
    let searchTab = UISearchTab { _ in UIViewController() }
    searchTab.title = PhoneRootView.localizedTabTitle(for: .search, locale: locale)
    controller.tabs = regularTabs + [searchTab]
    controller.selectedTab = regularTabs[3]  // 停留在「设置」Tab

    let tabBar = controller.tabBar
    let minimalConfig = NativeTabBarSyncConfiguration(
      visibleSections: sections,
      useMinimalIconTabBar: true,
      separateSearchOrb: true,
      isReconfiguringSearchTab: false,
      displayScale: 3.0,
      locale: locale,
      tintColor: .systemBlue
    )

    PhoneRootView.apply(
      config: minimalConfig,
      to: tabBar,
      tabBarController: controller,
      forceTabsReload: true,
      forceLayout: true
    )

    // 强制重载 tabs 后必须仍停留在原「设置」Tab 不跳页
    #expect(controller.selectedTab === regularTabs[3])

    // 所有 UITab（含 UISearchTab）标题均为空串，无障碍标签保留本地化文案
    for (index, section) in sections.enumerated() {
      let expectedLocalized = PhoneRootView.localizedTabTitle(for: section, locale: locale)
      #expect(controller.tabs[index].title == "")
      #expect(controller.tabs[index].accessibilityLabel == expectedLocalized)
      #expect(controller.tabs[index].image?.size == CGSize(width: 28, height: 28))
    }

    if let items = tabBar.items {
      for (index, section) in sections.enumerated() where index < items.count {
        let expectedLocalized = PhoneRootView.localizedTabTitle(for: section, locale: locale)
        #expect(items[index].title == nil)
        #expect(items[index].accessibilityLabel == expectedLocalized)
        #expect(items[index].image?.size == CGSize(width: 28, height: 28))
      }
    }

    // 切回有字模式后全部标题与 24pt 图标完整恢复
    let labeledConfig = NativeTabBarSyncConfiguration(
      visibleSections: sections,
      useMinimalIconTabBar: false,
      separateSearchOrb: false,
      isReconfiguringSearchTab: false,
      displayScale: 3.0,
      locale: locale,
      tintColor: .systemBlue
    )
    PhoneRootView.apply(
      config: labeledConfig,
      to: tabBar,
      tabBarController: controller,
      forceTabsReload: true,
      forceLayout: true
    )

    #expect(controller.selectedTab === regularTabs[3])
    for (index, section) in sections.enumerated() {
      let expectedLocalized = PhoneRootView.localizedTabTitle(for: section, locale: locale)
      #expect(controller.tabs[index].title == expectedLocalized)
      #expect(controller.tabs[index].image?.size == CGSize(width: 24, height: 24))
    }
    if let items = tabBar.items {
      for (index, section) in sections.enumerated() where index < items.count {
        let expectedLocalized = PhoneRootView.localizedTabTitle(for: section, locale: locale)
        #expect(items[index].title == expectedLocalized)
        #expect(items[index].image?.size == CGSize(width: 24, height: 24))
      }
    }
    #expect(minimalConfig.layoutSignature != labeledConfig.layoutSignature)
  }
}
