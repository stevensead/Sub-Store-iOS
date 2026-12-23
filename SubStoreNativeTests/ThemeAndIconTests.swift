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
  func 底栏默认偏好统一配置且持久化与重置正确() throws {
    let suiteName = "org.substore.tests.floating-tab-bar.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let prefs = AppPreferences(defaults: defaults)
    #expect(prefs.useMinimalIconTabBar == true)
    #expect(prefs.showTabBarSearch == true)
    #expect(prefs.separateTabBarSearchOrb == false)
    #expect(prefs.tabBarScrollBehavior == .compactShrink)

    prefs.useMinimalIconTabBar = false
    prefs.showTabBarSearch = false
    prefs.separateTabBarSearchOrb = true
    prefs.tabBarScrollBehavior = .alwaysExpanded
    #expect(defaults.object(forKey: "app.use-minimal-icon-tab-bar") as? Bool == false)
    #expect(defaults.object(forKey: "app.show-tab-bar-search") as? Bool == false)
    #expect(defaults.object(forKey: "app.separate-tab-bar-search-orb") as? Bool == true)
    #expect(defaults.string(forKey: "app.tab-bar-scroll-behavior") == "alwaysExpanded")

    let reloaded = AppPreferences(defaults: defaults)
    #expect(reloaded.useMinimalIconTabBar == false)
    #expect(reloaded.showTabBarSearch == false)
    #expect(reloaded.separateTabBarSearchOrb == true)
    #expect(reloaded.tabBarScrollBehavior == .alwaysExpanded)

    reloaded.resetInterfacePreferences()
    #expect(reloaded.useMinimalIconTabBar == true)
    #expect(reloaded.showTabBarSearch == true)
    #expect(reloaded.separateTabBarSearchOrb == false)
    #expect(reloaded.tabBarScrollBehavior == .compactShrink)

    let afterReset = AppPreferences(defaults: defaults)
    #expect(afterReset.useMinimalIconTabBar == true)
    #expect(afterReset.showTabBarSearch == true)
    #expect(afterReset.separateTabBarSearchOrb == false)
    #expect(afterReset.tabBarScrollBehavior == .compactShrink)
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
  func tabBarSelectionTint返回纯静态sRGB颜色且覆盖全部15套主题浅深色() {
    let env = EnvironmentValues()
    for palette in SubStoreThemePalette.allCases {
      for scheme in [ColorScheme.light, .dark] {
        let tint = SubStorePalette.tabBarSelectionTint(for: scheme, palette: palette)
        let resolved = tint.resolve(in: env)
        let expected = palette.resolvedControlUIColor(dark: scheme == .dark).srgbComponents
        #expect(abs(Double(resolved.red) - Double(expected.r)) < 0.02)
        #expect(abs(Double(resolved.green) - Double(expected.g)) < 0.02)
        #expect(abs(Double(resolved.blue) - Double(expected.b)) < 0.02)
        #expect(abs(Double(resolved.opacity) - Double(expected.a)) < 0.01)
      }
    }
  }

  @Test
  func iOS27独立搜索圆钮角色prominentTabIdentifier与items槽位映射边界准确() {
    #expect(NativeTabBarPolicy.standaloneSearchRoleKind(iosMajorVersion: 18) == .search)
    #expect(NativeTabBarPolicy.standaloneSearchRoleKind(iosMajorVersion: 26) == .search)
    #expect(NativeTabBarPolicy.standaloneSearchRoleKind(iosMajorVersion: 27) == .prominent)
    #expect(NativeTabBarPolicy.standaloneSearchRoleKind(iosMajorVersion: 28) == .prominent)

    let fiveSections = AppSection.phoneTabs + [.search]
    #expect(
      NativeTabBarPolicy.sections(showSearch: true, isTransitioningSearchMode: false)
        == fiveSections
    )
    #expect(
      NativeTabBarPolicy.sections(showSearch: true, isTransitioningSearchMode: true)
        == AppSection.phoneTabs
    )
    #expect(
      NativeTabBarPolicy.sections(showSearch: false, isTransitioningSearchMode: false)
        == AppSection.phoneTabs
    )

    let fiveIDs = ["tab.subs", "tab.files", "tab.dist", "tab.settings", "tab.search"]
    let fourIDs = Array(fiveIDs.prefix(4))

    // 开启独立单列且包含 5 个槽位 -> 命中第 5 个搜索 Tab 标识
    #expect(
      NativeTabBarPolicy.resolvedProminentTabIdentifier(
        tabIdentifiers: fiveIDs,
        showSearch: true,
        separateSearchOrb: true,
        isTransitioningSearchMode: false
      ) == "tab.search"
    )

    // 关闭独立单列 / 隐藏搜索 / 过渡期 / 槽位未追平 -> 全部返回 nil
    #expect(
      NativeTabBarPolicy.resolvedProminentTabIdentifier(
        tabIdentifiers: fiveIDs,
        showSearch: true,
        separateSearchOrb: false,
        isTransitioningSearchMode: false
      ) == nil
    )
    #expect(
      NativeTabBarPolicy.resolvedProminentTabIdentifier(
        tabIdentifiers: fiveIDs,
        showSearch: false,
        separateSearchOrb: true,
        isTransitioningSearchMode: false
      ) == nil
    )
    #expect(
      NativeTabBarPolicy.resolvedProminentTabIdentifier(
        tabIdentifiers: fiveIDs,
        showSearch: true,
        separateSearchOrb: true,
        isTransitioningSearchMode: true
      ) == nil
    )
    #expect(
      NativeTabBarPolicy.resolvedProminentTabIdentifier(
        tabIdentifiers: fourIDs,
        showSearch: true,
        separateSearchOrb: true,
        isTransitioningSearchMode: false
      ) == nil
    )

    // tabBar.items 边界匹配：5 对 5 全部映射；5 对 4 仅映射前 4 主 Tab；错位数量返回 nil
    #expect(NativeTabBarPolicy.itemSections(itemCount: 5, sections: fiveSections) == fiveSections)
    #expect(
      NativeTabBarPolicy.itemSections(itemCount: 4, sections: fiveSections) == AppSection.phoneTabs
    )
    #expect(
      NativeTabBarPolicy.itemSections(itemCount: 4, sections: AppSection.phoneTabs)
        == AppSection.phoneTabs
    )
    #expect(NativeTabBarPolicy.itemSections(itemCount: 3, sections: fiveSections) == nil)
    #expect(NativeTabBarPolicy.itemSections(itemCount: 5, sections: AppSection.phoneTabs) == nil)
  }

  @Test
  func nativeTabBarRefreshTracker在隐藏期变更与返回可见第一帧刷新状态机准确() {
    var tracker = NativeTabBarRefreshTracker()
    #expect(!tracker.isDirty)
    #expect(!tracker.needsTabReload)

    // 二级设置页底栏隐藏时修改开关 -> 记录脏状态
    tracker.markConfigurationChanged(isTabBarVisible: false, requiresTabReload: true)
    #expect(tracker.isDirty)
    #expect(tracker.needsTabReload)

    // 底栏仍隐藏时不提前清空脏标记
    tracker.markSynced(
      isTabBarVisible: false,
      isTransitioningSearchMode: false,
      tabCountMatched: true
    )
    #expect(tracker.isDirty)
    #expect(tracker.needsTabReload)

    let stillHidden = tracker.handleVisibilityChange(
      isNowVisible: false,
      isTransitioningSearchMode: false
    )
    #expect(!stillHidden.shouldSync)
    #expect(!stillHidden.shouldReloadTabs)

    // 返回设置根页第一帧底栏变可见 -> 立即要求同步与重载 tabs 并清理脏标记
    let revealed = tracker.handleVisibilityChange(
      isNowVisible: true,
      isTransitioningSearchMode: false
    )
    #expect(revealed.shouldSync)
    #expect(revealed.shouldReloadTabs)
    #expect(!tracker.isDirty)
    #expect(!tracker.needsTabReload)

    // 搜索形态 50ms 过渡期间返回 -> 保留脏标记直至过渡完成且槽位数对齐
    tracker.markConfigurationChanged(isTabBarVisible: false, requiresTabReload: true)
    let revealedMidTransition = tracker.handleVisibilityChange(
      isNowVisible: true,
      isTransitioningSearchMode: true
    )
    #expect(revealedMidTransition.shouldSync)
    #expect(revealedMidTransition.shouldReloadTabs)
    #expect(tracker.isDirty)

    tracker.markSynced(
      isTabBarVisible: true,
      isTransitioningSearchMode: true,
      tabCountMatched: true
    )
    #expect(tracker.isDirty)

    tracker.markSynced(
      isTabBarVisible: true,
      isTransitioningSearchMode: false,
      tabCountMatched: false
    )
    #expect(tracker.isDirty)

    tracker.markSynced(
      isTabBarVisible: true,
      isTransitioningSearchMode: false,
      tabCountMatched: true
    )
    #expect(!tracker.isDirty)
    #expect(!tracker.needsTabReload)

    // 未修改配置普通离开再返回 -> 仅轻量校验不强制 reload
    _ = tracker.handleVisibilityChange(isNowVisible: false, isTransitioningSearchMode: false)
    let cleanReveal = tracker.handleVisibilityChange(
      isNowVisible: true,
      isTransitioningSearchMode: false
    )
    #expect(cleanReveal.shouldSync)
    #expect(!cleanReveal.shouldReloadTabs)
  }

  @Test
  @MainActor
  func syncActiveTabBar在极简与有字双模式下正确处理prominent与UISearchTab标题图标及选中页() {
    let sections = AppSection.phoneTabs + [.search]
    let locale = Locale(identifier: "zh_Hans")

    // 1) 普通 UITab（含 iOS 27 role: .prominent 与合并搜索）：极简模式全部清空标题、保留无障碍标签、保留选中页
    let tabs: [UITab] = sections.map { section in
      UITab(
        title: PhoneRootView.localizedTabTitle(for: section, locale: locale),
        image: nil,
        identifier: "id.\(section.rawValue)"
      ) { _ in UIViewController() }
    }
    let controller = UITabBarController(tabs: tabs)
    controller.selectedTab = tabs[3]  // 停留在「设置」Tab

    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    window.rootViewController = controller
    window.makeKeyAndVisible()
    window.layoutIfNeeded()
    defer {
      window.isHidden = true
      window.rootViewController = nil
    }

    var isReloadingTabs = false
    let minimalConfig = NativeTabBarSyncConfig(
      colorScheme: .light,
      palette: .lake,
      useMinimalIconTabBar: true,
      showSearch: true,
      separateSearchOrb: true,
      isTransitioningSearchMode: false,
      selectedSection: .settings,
      displayScale: 3.0,
      locale: locale
    )

    PhoneRootView.syncActiveTabBar(
      tabBarController: controller,
      tabBar: controller.tabBar,
      config: minimalConfig,
      forceTabReload: true,
      isReloadingTabs: &isReloadingTabs
    )

    #expect(!isReloadingTabs)
    #expect(controller.selectedTab === tabs[3])

    let scale = controller.tabBar.traitCollection.displayScale > 0
      ? controller.tabBar.traitCollection.displayScale
      : 3.0
    for (index, section) in sections.enumerated() {
      let expectedLocalized = PhoneRootView.localizedTabTitle(for: section, locale: locale)
      let expectedIcon = MinimalTabIconRenderer.image(
        for: section,
        useMinimalIconTabBar: true,
        scale: scale
      )
      #expect(controller.tabs[index].title == "")
      #expect(controller.tabs[index].accessibilityLabel == expectedLocalized)
      #expect(controller.tabs[index].image === expectedIcon)
      if #available(iOS 26.1, *) {
        #expect(controller.tabs[index].selectedImage === expectedIcon)
      }
    }

    if #available(iOS 27.0, *) {
      #expect(PhoneRootView.standaloneSearchTabRole == .prominent)
      #expect(controller.prominentTabIdentifier == tabs[4].identifier)
    } else {
      #expect(PhoneRootView.standaloneSearchTabRole == .search)
    }

    // 2) 切回有字 + 合并搜索：恢复全部本地化标题、清空 accessibilityLabel、24pt 图标、prominentTabIdentifier 归零
    let labeledInlineConfig = NativeTabBarSyncConfig(
      colorScheme: .dark,
      palette: .blue,
      useMinimalIconTabBar: false,
      showSearch: true,
      separateSearchOrb: false,
      isTransitioningSearchMode: false,
      selectedSection: .settings,
      displayScale: 3.0,
      locale: locale
    )
    #expect(labeledInlineConfig.requiresStructuralSync(comparedTo: minimalConfig))

    PhoneRootView.syncActiveTabBar(
      tabBarController: controller,
      tabBar: controller.tabBar,
      config: labeledInlineConfig,
      forceTabReload: true,
      isReloadingTabs: &isReloadingTabs
    )

    #expect(!isReloadingTabs)
    #expect(controller.selectedTab === tabs[3])
    for (index, section) in sections.enumerated() {
      let expectedLocalized = PhoneRootView.localizedTabTitle(for: section, locale: locale)
      let expectedIcon = MinimalTabIconRenderer.image(
        for: section,
        useMinimalIconTabBar: false,
        scale: scale
      )
      #expect(controller.tabs[index].title == expectedLocalized)
      #expect(controller.tabs[index].accessibilityLabel == nil)
      #expect(controller.tabs[index].image === expectedIcon)
      if #available(iOS 26.1, *) {
        #expect(controller.tabs[index].selectedImage === expectedIcon)
      }
    }
    if #available(iOS 27.0, *) {
      #expect(controller.prominentTabIdentifier == nil)
    }

    // 3) 仅切换 selectedSection 不应触发结构变更
    let switchedSectionConfig = NativeTabBarSyncConfig(
      colorScheme: .dark,
      palette: .blue,
      useMinimalIconTabBar: false,
      showSearch: true,
      separateSearchOrb: false,
      isTransitioningSearchMode: false,
      selectedSection: .subscriptions,
      displayScale: 3.0,
      locale: locale
    )
    #expect(!switchedSectionConfig.requiresStructuralSync(comparedTo: labeledInlineConfig))

    // 4) iOS 26 UISearchTab 在无字模式下保留非空本地化标题（保障 VoiceOver 且独立圆钮本身无视觉文字），前 4 主 Tab 清空标题
    let regularTabs = AppSection.phoneTabs.map { section in
      UITab(
        title: PhoneRootView.localizedTabTitle(for: section, locale: locale),
        image: nil,
        identifier: "mix.\(section.rawValue)"
      ) { _ in UIViewController() }
    }
    let searchTab = UISearchTab { _ in UIViewController() }
    controller.setTabs(regularTabs + [searchTab], animated: false)
    PhoneRootView.syncActiveTabBar(
      tabBarController: controller,
      tabBar: controller.tabBar,
      config: minimalConfig,
      forceTabReload: true,
      isReloadingTabs: &isReloadingTabs
    )
    for index in 0..<4 {
      #expect(regularTabs[index].title == "")
    }
    let expectedSearchTitle = PhoneRootView.localizedTabTitle(for: .search, locale: locale)
    #expect(searchTab.title == expectedSearchTitle)
    #expect(searchTab.accessibilityLabel == expectedSearchTitle)
  }

  @Test
  @MainActor
  func 底栏滚动收起偏好默认居中缩小且持久化与重置行为正确() throws {
    #expect(
      TabBarScrollBehavior.allCases == [.compactShrink, .systemMinimize, .alwaysExpanded]
    )
    AppLocalization.withLanguage("zh-Hans") {
      #expect(TabBarScrollBehavior.compactShrink.title == "居中缩小")
      #expect(TabBarScrollBehavior.systemMinimize.title == "系统折叠")
      #expect(TabBarScrollBehavior.alwaysExpanded.title == "始终展开")
    }

    let suiteName = "org.substore.tests.tab-bar-scroll-behavior.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let prefs = AppPreferences(defaults: defaults)
    #expect(prefs.tabBarScrollBehavior == .compactShrink)

    prefs.tabBarScrollBehavior = .systemMinimize
    #expect(defaults.string(forKey: "app.tab-bar-scroll-behavior") == "systemMinimize")
    #expect(AppPreferences(defaults: defaults).tabBarScrollBehavior == .systemMinimize)

    prefs.tabBarScrollBehavior = .alwaysExpanded
    #expect(defaults.string(forKey: "app.tab-bar-scroll-behavior") == "alwaysExpanded")
    let reloaded = AppPreferences(defaults: defaults)
    #expect(reloaded.tabBarScrollBehavior == .alwaysExpanded)

    reloaded.resetInterfacePreferences()
    #expect(reloaded.tabBarScrollBehavior == .compactShrink)
    #expect(defaults.string(forKey: "app.tab-bar-scroll-behavior") == "compactShrink")
    #expect(AppPreferences(defaults: defaults).tabBarScrollBehavior == .compactShrink)

    // 仅切换 tabBarScrollBehavior 不应触发结构重载或外观重刷
    let locale = Locale(identifier: "zh_Hans")
    let compactConfig = NativeTabBarSyncConfig(
      colorScheme: .light,
      palette: .system,
      useMinimalIconTabBar: true,
      showSearch: true,
      separateSearchOrb: true,
      isTransitioningSearchMode: false,
      selectedSection: .subscriptions,
      tabBarScrollBehavior: .compactShrink,
      displayScale: 3.0,
      locale: locale
    )
    let systemConfig = NativeTabBarSyncConfig(
      colorScheme: .light,
      palette: .system,
      useMinimalIconTabBar: true,
      showSearch: true,
      separateSearchOrb: true,
      isTransitioningSearchMode: false,
      selectedSection: .subscriptions,
      tabBarScrollBehavior: .systemMinimize,
      displayScale: 3.0,
      locale: locale
    )
    #expect(!systemConfig.requiresStructuralSync(comparedTo: compactConfig))
    #expect(!systemConfig.requiresTabBarAppearanceSync(comparedTo: compactConfig))
  }

  @Test
  func tabBarScrollShrinkStateMachine防抖阈值顶底回弹短页与复位边界全部准确() {
    var machine = TabBarScrollShrinkStateMachine()
    #expect(machine.phase == .expanded)

    // 1) 短内容（可滚动总高度 < 120pt）永不缩小
    #expect(
      machine.processScroll(contentOffsetY: 0, minOffsetY: 0, maxOffsetY: 119, isUserDragging: true)
        == .expanded
    )
    #expect(
      machine.processScroll(contentOffsetY: 110, minOffsetY: 0, maxOffsetY: 119, isUserDragging: true)
        == .expanded
    )

    // 2) 上滑 72pt 阈值 + minOffsetY + 48 激活区（覆盖负顶部内边距）
    machine.reset()
    let minY: CGFloat = -100
    let maxY: CGFloat = 700
    #expect(
      machine.processScroll(contentOffsetY: -100, minOffsetY: minY, maxOffsetY: maxY, isUserDragging: true)
        == .expanded
    )
    // 顶部区域（<= -84）强制展开并清零累计
    #expect(
      machine.processScroll(contentOffsetY: -84, minOffsetY: minY, maxOffsetY: maxY, isUserDragging: true)
        == .expanded
    )
    #expect(machine.accumulatedDelta == 0)

    // 累计 +71pt（未达 72pt）保持展开
    #expect(
      machine.processScroll(contentOffsetY: -13, minOffsetY: minY, maxOffsetY: maxY, isUserDragging: true)
        == .expanded
    )
    // 再上滑 1pt 达到 72pt 且 -12 > -52 -> 切换为 .shrunk
    #expect(
      machine.processScroll(contentOffsetY: -12, minOffsetY: minY, maxOffsetY: maxY, isUserDragging: true)
        == .shrunk
    )

    // 验证 contentOffsetY <= minOffsetY + 48 时即使累计 >= 72pt 也不缩小
    machine.reset(offsetY: -80)
    #expect(
      machine.processScroll(contentOffsetY: -5, minOffsetY: -50, maxOffsetY: 700, isUserDragging: true)
        == .expanded
    )

    // 3) 下滑 40pt 阈值展开
    machine.reset(offsetY: 0)
    _ = machine.processScroll(contentOffsetY: 100, minOffsetY: 0, maxOffsetY: 600, isUserDragging: true)
    #expect(machine.phase == .shrunk)
    #expect(
      machine.processScroll(contentOffsetY: 300, minOffsetY: 0, maxOffsetY: 600, isUserDragging: true)
        == .shrunk
    )
    // 下滑 39pt 保持缩小
    #expect(
      machine.processScroll(contentOffsetY: 261, minOffsetY: 0, maxOffsetY: 600, isUserDragging: true)
        == .shrunk
    )
    // 下滑至 40pt 还原展开
    #expect(
      machine.processScroll(contentOffsetY: 260, minOffsetY: 0, maxOffsetY: 600, isUserDragging: true)
        == .expanded
    )

    // 4) 方向反转立即清零累计位移
    machine.reset(offsetY: 100)
    #expect(
      machine.processScroll(contentOffsetY: 150, minOffsetY: 0, maxOffsetY: 600, isUserDragging: true)
        == .expanded
    )
    #expect(
      machine.processScroll(contentOffsetY: 140, minOffsetY: 0, maxOffsetY: 600, isUserDragging: true)
        == .expanded
    )
    // 反转后再上滑 50pt，不与反转前 50pt 叠加
    #expect(
      machine.processScroll(contentOffsetY: 190, minOffsetY: 0, maxOffsetY: 600, isUserDragging: true)
        == .expanded
    )
    // 继续同向上滑 22pt 满 72pt -> .shrunk
    #expect(
      machine.processScroll(contentOffsetY: 212, minOffsetY: 0, maxOffsetY: 600, isUserDragging: true)
        == .shrunk
    )

    // 5) 非用户拖动（惯性/程序滚动）不累计，但回到顶部区域强制展开
    #expect(
      machine.processScroll(contentOffsetY: 100, minOffsetY: 0, maxOffsetY: 600, isUserDragging: false)
        == .shrunk
    )
    #expect(
      machine.processScroll(contentOffsetY: 16, minOffsetY: 0, maxOffsetY: 600, isUserDragging: false)
        == .expanded
    )
    #expect(
      machine.processScroll(contentOffsetY: 240, minOffsetY: 0, maxOffsetY: 600, isUserDragging: false)
        == .expanded
    )

    // 6) 顶部下拉刷新回弹不误触发缩小
    machine.reset(offsetY: 200)
    #expect(
      machine.processScroll(contentOffsetY: -45, minOffsetY: 0, maxOffsetY: 600, isUserDragging: true)
        == .expanded
    )
    #expect(
      machine.processScroll(contentOffsetY: 60, minOffsetY: 0, maxOffsetY: 600, isUserDragging: true)
        == .expanded
    )

    // 7) 底部回弹区（>= maxOffsetY - 8 且 deltaY > 0）忽略，且底回弹释放不误展开
    machine.reset(offsetY: 450)
    #expect(
      machine.processScroll(contentOffsetY: 492, minOffsetY: 0, maxOffsetY: 500, isUserDragging: true)
        == .expanded
    )
    #expect(
      machine.processScroll(contentOffsetY: 560, minOffsetY: 0, maxOffsetY: 500, isUserDragging: true)
        == .expanded
    )

    machine.reset(offsetY: 100)
    _ = machine.processScroll(contentOffsetY: 200, minOffsetY: 0, maxOffsetY: 500, isUserDragging: true)
    #expect(machine.phase == .shrunk)
    _ = machine.processScroll(contentOffsetY: 500, minOffsetY: 0, maxOffsetY: 500, isUserDragging: true)
    _ = machine.processScroll(contentOffsetY: 570, minOffsetY: 0, maxOffsetY: 500, isUserDragging: true)
    // 底回弹松手/拉回至底边内保持缩小
    #expect(
      machine.processScroll(contentOffsetY: 500, minOffsetY: 0, maxOffsetY: 500, isUserDragging: true)
        == .shrunk
    )
    // 真正向下拉回 40pt 才展开
    #expect(
      machine.processScroll(contentOffsetY: 460, minOffsetY: 0, maxOffsetY: 500, isUserDragging: true)
        == .expanded
    )

    // 8) 缩小态若列表变短（< 120pt）或切换 Tab 复位，立即回到展开态
    machine.reset(offsetY: 100)
    _ = machine.processScroll(contentOffsetY: 200, minOffsetY: 0, maxOffsetY: 500, isUserDragging: true)
    #expect(machine.phase == .shrunk)
    #expect(
      machine.processScroll(contentOffsetY: 60, minOffsetY: 0, maxOffsetY: 100, isUserDragging: true)
        == .expanded
    )

    machine.reset(offsetY: 100)
    _ = machine.processScroll(contentOffsetY: 200, minOffsetY: 0, maxOffsetY: 500, isUserDragging: true)
    #expect(machine.phase == .shrunk)
    machine.reset()
    #expect(machine.phase == .expanded)
    #expect(machine.accumulatedDelta == 0)
    #expect(machine.lastOffsetY == nil)
  }

  @Test
  func tabBarScrollShrinkStateMachine居中缩小变换参数准确() {
    #expect(TabBarScrollShrinkStateMachine.shrinkScale == 0.75)
    #expect(TabBarScrollShrinkStateMachine.transform(for: .expanded, tabBarHeight: 83) == .identity)
    #expect(TabBarScrollShrinkStateMachine.transform(for: .expanded, tabBarHeight: 0) == .identity)

    let standard = TabBarScrollShrinkStateMachine.transform(for: .shrunk, tabBarHeight: 80)
    #expect(abs(standard.a - 0.75) < 0.0001)
    #expect(abs(standard.d - 0.75) < 0.0001)
    #expect(abs(standard.b) < 0.0001)
    #expect(abs(standard.c) < 0.0001)
    #expect(abs(standard.tx) < 0.0001)
    #expect(abs(standard.ty - (80 * 0.25 * 0.38)) < 0.0001)

    let compact = TabBarScrollShrinkStateMachine.transform(for: .shrunk, tabBarHeight: 62)
    #expect(abs(compact.a - 0.75) < 0.0001)
    #expect(abs(compact.d - 0.75) < 0.0001)
    #expect(abs(compact.tx) < 0.0001)
    #expect(abs(compact.ty - (62 * 0.25 * 0.38)) < 0.0001)

    // 极小/异常高度钳制至最小下沉量 4pt
    for edgeHeight in [CGFloat(0), 10, -12, .nan] {
      let edge = TabBarScrollShrinkStateMachine.transform(for: .shrunk, tabBarHeight: edgeHeight)
      #expect(abs(edge.a - 0.75) < 0.0001)
      #expect(abs(edge.d - 0.75) < 0.0001)
      #expect(abs(edge.tx) < 0.0001)
      #expect(abs(edge.ty - 4.0) < 0.0001)
    }

    // 子视图居中投影变换：单胶囊与「主胶囊 + 独立搜索圆钮」双子视图均严格围绕 UITabBar 中心等比收拢至 75%
    let tabBarBounds = CGRect(x: 0, y: 0, width: 402, height: 83)
    #expect(
      TabBarScrollShrinkStateMachine.subviewTransform(
        for: .expanded,
        subviewCenter: CGPoint(x: 166, y: 31),
        tabBarBounds: tabBarBounds
      ) == .identity
    )

    let centeredSingle = TabBarScrollShrinkStateMachine.subviewTransform(
      for: .shrunk,
      subviewCenter: CGPoint(x: tabBarBounds.midX, y: tabBarBounds.midY),
      tabBarBounds: tabBarBounds
    )
    let expectedBase = TabBarScrollShrinkStateMachine.transform(for: .shrunk, tabBarHeight: 83)
    #expect(abs(centeredSingle.a - expectedBase.a) < 0.0001)
    #expect(abs(centeredSingle.d - expectedBase.d) < 0.0001)
    #expect(abs(centeredSingle.tx) < 0.0001)
    #expect(abs(centeredSingle.ty - expectedBase.ty) < 0.0001)

    let platterFrame = CGRect(x: 21, y: 0, width: 290, height: 62)
    let searchOrbFrame = CGRect(x: 319, y: 0, width: 62, height: 62)
    let platterT = TabBarScrollShrinkStateMachine.subviewTransform(
      for: .shrunk,
      subviewCenter: CGPoint(x: platterFrame.midX, y: platterFrame.midY),
      tabBarBounds: tabBarBounds
    )
    let orbT = TabBarScrollShrinkStateMachine.subviewTransform(
      for: .shrunk,
      subviewCenter: CGPoint(x: searchOrbFrame.midX, y: searchOrbFrame.midY),
      tabBarBounds: tabBarBounds
    )
    let shrunkPlatterMinX = platterFrame.midX + platterT.tx - platterFrame.width * 0.75 / 2
    let shrunkOrbMaxX = searchOrbFrame.midX + orbT.tx + searchOrbFrame.width * 0.75 / 2
    #expect(abs((shrunkPlatterMinX + shrunkOrbMaxX) / 2 - tabBarBounds.midX) < 0.01)
    #expect(abs((shrunkOrbMaxX - shrunkPlatterMinX) - 360 * 0.75) < 0.01)
  }
}
