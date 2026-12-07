import SwiftUI
import UIKit
import os

/// Sub-Store 语义色彩系统（Light / Dark 双模式动态解析）。
/// 业务与组件视图严禁硬编码 `.black` / `.white` / `.blue` / `.gray`，所有颜色均由此处统一导出。
nonisolated enum SubStorePalette {
  /// 主题/通透态颜色实例缓存：同一快照复用同一 `Color`，切换主题或材质后立即返回全新实例，彻底避免 SwiftUI diff 判等跳过 GPU 图层重绘导致新旧强调色混杂。
  private struct DynamicColorCacheKey: Hashable, Sendable {
    let slot: String
    let palette: SubStoreThemePalette
    let translucent: Bool
  }

  private static let dynamicColorCache = OSAllocatedUnfairLock(initialState: [DynamicColorCacheKey: Color]())

  private static func cachedThemeColor(
    _ slot: String,
    tracksTranslucent: Bool = false,
    builder: @escaping @Sendable (SubStoreThemePalette, Bool, Bool) -> UIColor
  ) -> Color {
    let snapshot = SubStoreThemeRuntime.snapshot
    let palette = snapshot.palette
    let translucent = tracksTranslucent ? (snapshot.backdrop.isThemed || snapshot.material != .solid) : false
    let key = DynamicColorCacheKey(slot: slot, palette: palette, translucent: translucent)
    return dynamicColorCache.withLock { cache in
      if let existing = cache[key] {
        return existing
      }
      let color = Color(
        uiColor: UIColor { @Sendable traits in
          builder(palette, translucent, traits.userInterfaceStyle == .dark)
        }
      )
      cache[key] = color
      return color
    }
  }

  // MARK: - 表面 (Surfaces)

  /// 列表与工作台平铺底色。
  static let app = Color(light: 0xFFFFFF, dark: 0x141416)
  /// 表单与设置页微灰底色。
  static let desk = Color(light: 0xF6F6F7, dark: 0x0E0E10)
  /// 表单分组卡片、弹窗卡、输入卡底色。
  static let card = Color(light: 0xFFFFFF, dark: 0x212124)
  /// Chip、Segmented 轨道、SearchField、Quiet 按钮下沉底色（液态玻璃/流光下自动切为通透 Alpha 槽，避免实心死灰）。
  static var subtle: Color {
    adaptiveTone(
      "subtle",
      lightSolid: 0xF4F4F5,
      darkSolid: 0x2A2A2D,
      lightBlackAlpha: 0.06,
      darkWhiteAlpha: 0.11
    )
  }
  /// Segmented 选中滑块、悬浮 MenuCard 抬升底色（液态玻璃/流光下自动切为轻透亮白滑块）。
  static var raised: Color {
    cachedThemeColor("raised", tracksTranslucent: true) { _, translucent, dark in
      if translucent {
        return UIColor.white.withAlphaComponent(dark ? 0.22 : 0.84)
      }
      return UIColor(hex: dark ? 0x333336 : 0xFFFFFF)
    }
  }
  /// 按压态底色。
  static let hover = Color(light: 0x000000, 0.04, dark: 0xFFFFFF, 0.06)
  /// 选中态底色。
  static let selected = Color(light: 0x000000, 0.06, dark: 0xFFFFFF, 0.09)
  /// YAML / JSON / JS 代码预览块底色。
  static let codeBlock = Color(light: 0xF5F5F7, dark: 0x1B1B1F)
  /// 代码预览块暗色内描边（浅色透明）。
  static let codeBlockRing = Color(light: 0x000000, 0.0, dark: 0xFFFFFF, 0.05)
  /// 底部操作托盘底色。
  static let tray = Color(light: 0xF4F4F4, dark: 0x1D1D20)
  /// 浮层与菜单背景遮罩。
  static let scrim = Color(light: 0x10161E, 0.32, dark: 0x000000, 0.52)

  // MARK: - 文字 (Typography · 液态玻璃/流光画布自动切为纯净 Alpha 透明层级，消除脏灰感)

  /// 主文字（纯色模式柔和炭黑，液态玻璃/流光模式纯黑白高对比透明层级）。
  static var ink: Color {
    adaptiveTone(
      "ink",
      lightSolid: 0x1F1F1F,
      darkSolid: 0xE9E9EA,
      lightBlackAlpha: 0.90,
      darkWhiteAlpha: 0.96
    )
  }
  /// 次文字、表单右侧值、次按钮文字。
  static var ink2: Color {
    adaptiveTone(
      "ink2",
      lightSolid: 0x5C5C5C,
      darkSolid: 0xABABAD,
      lightBlackAlpha: 0.68,
      darkWhiteAlpha: 0.78
    )
  }
  /// 分组标题、脚注、时间戳、元信息。
  static var ink3: Color {
    adaptiveTone(
      "ink3",
      lightSolid: 0x6E6E6E,
      darkSolid: 0x98989B,
      lightBlackAlpha: 0.52,
      darkWhiteAlpha: 0.62
    )
  }
  /// 占位符、右箭头、最弱辅助文字。
  static var faint: Color {
    adaptiveTone(
      "faint",
      lightSolid: 0x9A9A9A,
      darkSolid: 0x77777A,
      lightBlackAlpha: 0.34,
      darkWhiteAlpha: 0.42
    )
  }
  /// 禁用态文字。
  static var disabled: Color {
    adaptiveTone(
      "disabled",
      lightSolid: 0xB0B0B0,
      darkSolid: 0x5E5E62,
      lightBlackAlpha: 0.28,
      darkWhiteAlpha: 0.32
    )
  }
  /// 静止线框图标色。
  static var iconInk: Color {
    adaptiveTone(
      "iconInk",
      lightSolid: 0x636363,
      darkSolid: 0xA5A5A7,
      lightBlackAlpha: 0.64,
      darkWhiteAlpha: 0.78
    )
  }

  private static func adaptiveTone(
    _ slot: String,
    lightSolid: UInt32,
    darkSolid: UInt32,
    lightBlackAlpha: CGFloat,
    darkWhiteAlpha: CGFloat
  ) -> Color {
    cachedThemeColor(slot, tracksTranslucent: true) { _, translucent, dark in
      if translucent {
        return dark
          ? UIColor.white.withAlphaComponent(darkWhiteAlpha)
          : UIColor.black.withAlphaComponent(lightBlackAlpha)
      }
      return UIColor(hex: dark ? darkSolid : lightSolid)
    }
  }

  // MARK: - 线框 (Hairlines)

  /// 图标 Tile 内弱描边。
  static let lineSubtle = Color(light: 0x000000, 0.06, dark: 0xFFFFFF, 0.08)
  /// 0.5pt 标准分割线与卡片边。
  static let line = Color(light: 0x000000, 0.10, dark: 0xFFFFFF, 0.12)
  /// 单选环、`KindTag` 描边。
  static let lineStrong = Color(light: 0x000000, 0.16, dark: 0xFFFFFF, 0.18)

  // MARK: - 反色与 Toast

  /// 选中态 `FilterChip`、极少数强主钮背景。
  static let inkFill = Color(light: 0x1B1C1F, dark: 0xECECEE)
  /// `inkFill` 上的反色文字与图标。
  static let onFill = Color(light: 0xFFFFFF, dark: 0x141416)
  /// 底部 Toast 胶囊底色。
  static let toast = Color(light: 0x161C24, dark: 0x2B2B2F)
  /// 底部 Toast 胶囊正文文字色。
  static let toastInk = Color(light: 0xE9EDF2, dark: 0xE9EDF2)
  /// Toast 胶囊高亮操作文字与深色强调面上的纯白文字。
  static let onAccent = Color(hex: 0xFFFFFF)

  // MARK: - 控制强调色 (Controls · 随主题配色动态解析，切换配色立即产出新 Color 实例避免旧色残影)

  /// 勾选、选中态、高亮强调色（默认外观采用曜石纯黑白，切换主题后自动联动）。
  static var control: Color {
    cachedThemeColor("control") { palette, _, dark in
      palette.resolvedControlUIColor(dark: dark)
    }
  }
  /// 选中选项轻强调底色。
  static var controlTint: Color {
    cachedThemeColor("controlTint") { palette, _, dark in
      palette.resolvedControlUIColor(dark: dark).withAlphaComponent(dark ? 0.13 : 0.08)
    }
  }
  /// `.primary` 轻盈主按钮与图标砖底色（默认外观为极简中性微灰，彩色主题为柔和主题淡底）。
  static var primaryBg: Color {
    cachedThemeColor("primaryBg") { palette, _, dark in
      if palette == .system {
        return dark
          ? UIColor.white.withAlphaComponent(0.13)
          : UIColor(hex: 0x18181B).withAlphaComponent(0.08)
      }
      return palette.resolvedControlUIColor(dark: dark).withAlphaComponent(dark ? 0.28 : 0.11)
    }
  }
  /// `.primary` 轻盈主按钮与图标砖文字色。
  static var primaryInk: Color {
    cachedThemeColor("primaryInk") { palette, _, dark in
      palette.resolvedPrimaryButtonInk(dark: dark)
    }
  }
  /// `.primary` 按钮深色模式发丝提亮边（浅色透明保持清透风格）。
  static var primaryBorder: Color {
    cachedThemeColor("primaryBorder") { palette, _, dark in
      guard dark else { return UIColor.clear }
      if palette == .system {
        return UIColor.white.withAlphaComponent(0.20)
      }
      return palette.resolvedControlUIColor(dark: true).withAlphaComponent(0.36)
    }
  }
  /// `SoftSwitch` 开启轨道色（默认外观为曜石炭黑/银白极简开关）。
  static var switchOn: Color {
    cachedThemeColor("switchOn") { palette, _, dark in
      if palette == .system {
        return UIColor(hex: dark ? 0xE4E4E7 : 0x27272A)
      }
      return palette.resolvedControlUIColor(dark: dark)
    }
  }
  /// `SoftSwitch` 关闭轨道色。
  static let track = Color(light: 0xD5DAE1, dark: 0x3A424D)
  /// `SoftSwitch` 实体滑块色。
  static let switchKnob = Color(hex: 0xFFFFFF)

  // MARK: - 滑动操作与纯白前景专用底色 (Swipe Actions · 永远衬托系统纯白图标)

  /// 滑动操作主强调色（复制链接、编辑、恢复、立即同步、参与预览等，全 15 套主题浅/深色均保证纯白图标高对比度）。
  static var swipeControl: Color {
    cachedThemeColor("swipeControl") { palette, _, dark in
      palette.resolvedSwipeActionUIColor(dark: dark)
    }
  }
  /// 滑动操作中性色（复制 JSON 等，深浅色均保持沉稳石墨灰衬托纯白图标）。
  static let swipeNeutral = Color(light: 0x525660, dark: 0x4E535D)
  /// 滑动操作成功绿（分享等）。
  static let swipeSuccess = Color(light: 0x1E8E5E, dark: 0x248A5E)
  /// 滑动操作紫罗兰（预览、二维码、远程直链等）。
  static let swipeViolet = Color(light: 0x6D4FB8, dark: 0x6F54B8)
  /// 滑动操作暖橘（克隆复制等）。
  static let swipeAttention = Color(light: 0xC85519, dark: 0xC96224)
  /// 滑动操作高危红（删除等）。
  static let swipeDanger = Color(light: 0xD63B36, dark: 0xCF443F)

  // MARK: - 注意 / 品牌橙 (Attention)

  /// 同步中/需注意文字色。
  static let attention = Color(light: 0xC2410C, dark: 0xFB8A55)
  /// 需注意/新版本角标圆点色。
  static let attentionDot = Color(light: 0xFA5615, dark: 0xFA6E28)
  /// 注意态底色。
  static let attentionTint = Color(light: 0xFFF4EE, dark: 0x2E211B)
  /// 注意态外环描边色。
  static let attentionRing = Color(light: 0xFA5615, 0.30, dark: 0xFA6E28, 0.34)

  // MARK: - 语义状态 (States)

  /// 在线、同步成功、低延迟文字色。
  static let success = Color(light: 0x2E7550, dark: 0x6FBF8F)
  /// 成功强图标色。
  static let ok = Color(light: 0x22A06B, dark: 0x3FBF86)
  /// 在线状态圆点色（与 `ok` 同源，语义清晰）。
  static let online = ok
  /// 成功浅底色。
  static let successTint = Color(light: 0xEAF1ED, dark: 0x1C2B25)
  /// 警告、即将过期、中延迟文字色。
  static let warning = Color(light: 0x936600, dark: 0xD9B463)
  /// 警告浅底色。
  static let warningTint = Color(light: 0xF9F4E6, dark: 0x2D281C)
  /// 删除、错误、高延迟/超时文字色。
  static let danger = Color(light: 0xAC3B2D, dark: 0xEA8A7D)
  /// 危险强调色（破坏性操作行与强标记）。
  static let dangerStrong = Color(light: 0xDC3F3A, dark: 0xE5605A)
  /// `.danger` 按钮底色。
  static let dangerTint = Color(light: 0xFAF3F2, dark: 0x2D2022)
  /// `.danger` 按钮 0.5pt 描边色。
  static let dangerBorder = Color(light: 0xF0DCD9, dark: 0x4A3034)
  /// 归档滑动操作、脚本标签文字色。
  static let violet = Color(light: 0x7A5CC0, dark: 0xA78DF0)
  /// 归档/脚本标签浅底色。
  static let violetTint = Color(light: 0xF2EEFA, dark: 0x29243A)
  /// 中性信息胶囊文字色。
  static let info = Color(light: 0x48525F, dark: 0xAEB6C1)
  /// 中性信息胶囊浅底色。
  static let infoTint = Color(light: 0xF1F2F4, dark: 0x26292E)

  // MARK: - 配额 / 延迟 (Limits & Rings)

  /// 配额 `<70%` 正常强调色（随当前主题联动，默认外观为克制炭黑/银灰）。
  static var limitOk: Color {
    cachedThemeColor("limitOk") { palette, _, dark in
      if palette == .system {
        return UIColor(hex: dark ? 0xD4D4D8 : 0x27272A)
      }
      return palette.resolvedControlUIColor(dark: dark)
    }
  }
  /// 配额 `70–89%` 琥珀。
  static let limitWarn = Color(light: 0xE5A000, dark: 0xD4A017)
  /// 配额 `>=90%` 红。
  static let limitBad = Color(light: 0xDC3F3A, dark: 0xE5605A)
  /// 进度环与配额条未填充轨道色。
  static let ringTrack = Color(light: 0x000000, 0.09, dark: 0xFFFFFF, 0.12)

  // MARK: - 订阅卡片进度背景 (Progress Background)

  /// 卡片进度背景未填充底色：浅色 `subtle`（`#F4F4F5`），深色 `card`（`#212124`）。
  static let progressCardBase = Color(light: 0xF4F4F5, dark: 0x212124)
  /// 卡片进度填充（剩余 > 30%）：随当前主题强调色动态联动，默认外观为柔和中性微灰。
  static var progressFillOk: Color {
    cachedThemeColor("progressFillOk") { palette, _, dark in
      if palette == .system {
        return dark
          ? UIColor.white.withAlphaComponent(0.15)
          : UIColor(hex: 0x18181B).withAlphaComponent(0.08)
      }
      return palette.resolvedControlUIColor(dark: dark).withAlphaComponent(dark ? 0.26 : 0.13)
    }
  }
  /// 卡片进度填充（剩余 15%–30%）：柔和琥珀浅底。
  static let progressFillWarn = Color(light: 0xE5A000, 0.16, dark: 0xD4A017, 0.24)
  /// 卡片进度填充（剩余 < 15%）：柔和警示红浅底。
  static let progressFillBad = Color(light: 0xDC3F3A, 0.15, dark: 0xE5605A, 0.25)

  // MARK: - 骨架屏占位色 (Skeleton)

  /// 骨架占位块底色（浅色微灰，深色柔亮灰）。
  static let skeletonBase = Color(light: 0x000000, 0.065, dark: 0xFFFFFF, 0.075)
  /// 骨架扫光高光色。
  static let skeletonHighlight = Color(light: 0xFFFFFF, 0.72, dark: 0xFFFFFF, 0.16)

  // MARK: - 发丝描边、微投影与玻璃回退内部色

  /// `.card` 发丝环。
  static let raiseCardRing = Color(light: 0x000000, 0.08, dark: 0xFFFFFF, 0.11)
  /// `.control` 发丝环。
  static let raiseControlRing = Color(light: 0x000000, 0.14, dark: 0xFFFFFF, 0.16)
  /// `.popover` 发丝环。
  static let raisePopoverRing = Color(light: 0x000000, 0.08, dark: 0xFFFFFF, 0.12)
  /// 基础接触微投影（r: 1, y: 1）。
  static let raiseContactShadow = Color(light: 0x000000, 0.05, dark: 0x000000, 0.30)
  /// `.popover` 深投影（r: 12, y: 10）。
  static let raisePopoverDeepShadow = Color(light: 0x000000, 0.16, dark: 0x000000, 0.70)
  /// `.popover` 浅色近景过渡投影（r: 3, y: 2）。
  static let raisePopoverMidShadow = Color(light: 0x000000, 0.06, dark: 0x000000, 0.0)
  /// 分段滑块接触投影。
  static let segmentedShadow = Color(light: 0x000000, 0.10, dark: 0x000000, 0.28)
  /// 开关滑块常态投影。
  static let switchShadow = Color(light: 0x000000, 0.22, dark: 0x000000, 0.34)
  /// 开关滑块按压态投影。
  static let switchPressedShadow = Color(light: 0x000000, 0.16, dark: 0x000000, 0.28)
  /// Toast 深投影。
  static let toastShadow = Color(light: 0x0A1018, 0.36, dark: 0x0A1018, 0.56)

  /// iOS 18 `.surface` 玻璃回退提亮层。
  static let glassSurfaceHighlight = Color(light: 0xFFFFFF, 0.62, dark: 0xFFFFFF, 0.06)
  /// iOS 18 `.surface` 玻璃回退描边。
  static let glassSurfaceBorder = Color(light: 0x000000, 0.08, dark: 0xFFFFFF, 0.15)
  /// iOS 18 `.surface` 玻璃回退投影（略收敛浅色扩散防止相邻圆钮投影粘连）。
  static let glassSurfaceShadow = Color(light: 0x000000, 0.06, dark: 0x000000, 0.40)
  /// iOS 18 `.tray` 玻璃回退投影。
  static let glassTrayShadow = Color(light: 0x000000, 0.09, dark: 0x000000, 0.46)
  /// iOS 18 `.darkOverlay` 玻璃回退压暗层。
  static let glassDarkOverlayFill = Color(light: 0x000000, 0.28, dark: 0x000000, 0.34)
  /// iOS 18 `.darkOverlay` 玻璃回退描边。
  static let glassDarkOverlayBorder = Color(light: 0xFFFFFF, 0.20, dark: 0xFFFFFF, 0.20)
  /// iOS 18 `.darkOverlay` 玻璃回退投影。
  static let glassDarkOverlayShadow = Color(light: 0x000000, 0.35, dark: 0x000000, 0.45)

  /// 图标回退首字 Tile 的柔和暖灰/语义色序列。
  static var fallbackTileTints: [(bg: Color, fg: Color)] {
    [
      (primaryBg, primaryInk),
      (successTint, success),
      (attentionTint, attention),
      (violetTint, violet),
      (warningTint, warning),
      (infoTint, info),
    ]
  }

  private static func staticSRGBColor(_ color: UIColor) -> Color {
    let c = color.srgbComponents
    return Color(
      .sRGB,
      red: min(max(Double(c.r), 0), 1),
      green: min(max(Double(c.g), 0), 1),
      blue: min(max(Double(c.b), 0), 1),
      opacity: min(max(Double(c.a), 0), 1)
    )
  }

  /// 按 SwiftUI `ColorScheme` 显式解析的 TabBar 选中强调色（纯静态 sRGB `Color`，规避 iOS 26/27 Liquid Glass TabBar 下 `UIColor` 桥接动态 trait 反置与 prominent 按钮失焦残留）。
  static func tabBarSelectionTint(
    for colorScheme: ColorScheme,
    palette: SubStoreThemePalette = SubStoreThemeRuntime.snapshot.palette
  ) -> Color {
    staticSRGBColor(palette.resolvedControlUIColor(dark: colorScheme == .dark))
  }

  /// 实心强调色上的高对比前景文字色（深墨或纯白）。
  static func onControlInk(
    for colorScheme: ColorScheme,
    palette: SubStoreThemePalette = SubStoreThemeRuntime.snapshot.palette
  ) -> Color {
    let bg = palette.resolvedControlUIColor(dark: colorScheme == .dark)
    return staticSRGBColor(SubStoreThemePalette.contrastInk(on: bg))
  }

  /// 实心筛选胶囊选中态底色（15 套主题均稳重饱满，兼顾浅/深色辨识度）。
  static func solidChipBackground(
    for colorScheme: ColorScheme,
    palette: SubStoreThemePalette = SubStoreThemeRuntime.snapshot.palette
  ) -> Color {
    staticSRGBColor(palette.resolvedSolidChipUIColor(dark: colorScheme == .dark))
  }

  /// 实心筛选胶囊选中态文字色（抹茶绿、青黛绿、樱花粉等均呈现清晰锐利纯白字）。
  static func onSolidChipInk(
    for colorScheme: ColorScheme,
    palette: SubStoreThemePalette = SubStoreThemeRuntime.snapshot.palette
  ) -> Color {
    let bg = palette.resolvedSolidChipUIColor(dark: colorScheme == .dark)
    return staticSRGBColor(SubStoreThemePalette.contrastInk(on: bg))
  }

  // MARK: - UIKit 动态色（TabBar iOS 18–25 回退与 UIKit 控件对齐）

  /// 动态解析的主文字炭黑色。
  static let uiInk = UIColor { @Sendable traits in
    traits.userInterfaceStyle == .dark ? UIColor(hex: 0xE9E9EA) : UIColor(hex: 0x1F1F1F)
  }
  /// 动态解析的控制强调色（iOS 18–25 TabBar 选中态）。
  static let uiControl = UIColor { @Sendable traits in
    let dark = traits.userInterfaceStyle == .dark
    return SubStoreThemeRuntime.snapshot.palette.resolvedControlUIColor(dark: dark)
  }
  /// 动态解析的次级辅助灰色（TabBar 未选中态标题与 UIKit 占位符）。
  static let uiInk3 = UIColor { @Sendable traits in
    traits.userInterfaceStyle == .dark ? UIColor(hex: 0x98989B) : UIColor(hex: 0x6E6E6E)
  }
  /// 动态解析的线框图标灰色（TabBar 未选中态图标）。
  static let uiIconInk = UIColor { @Sendable traits in
    traits.userInterfaceStyle == .dark ? UIColor(hex: 0xA5A5A7) : UIColor(hex: 0x636363)
  }
}

/// 代码语法高亮语义色板（YAML / JSON / JS），遵循 SwiftUI 离主线程解析安全要求。
nonisolated enum SubStoreCodeColors {
  enum Token: UInt8, Sendable {
    case plain
    case comment
    case keyword
    case constant
    case entity
    case function
    case tag
    case string
    case invalid
  }

  static let foreground = Color(light: 0x1F1F1F, dark: 0xF2F2F2)
  static let comment = Color(light: 0x6B7785, dark: 0x7F8C98)
  static let keyword = Color(light: 0xAD3DA4, dark: 0xFF7AB2)
  static let constant = Color(light: 0x272AD8, dark: 0xD9C97C)
  static let entity = foreground
  static let function = Color(light: 0x0F68A0, dark: 0x6BDFFF)
  static let tag = Color(light: 0x0F68A0, dark: 0x6BDFFF)
  static let string = Color(light: 0xC41A16, dark: 0xFF8170)
  static let invalid = Color(light: 0x82071E, dark: 0xFFA198)
  static let match = Color(light: 0xFBE8A7, dark: 0x5B4E2D)

  static func color(_ token: Token) -> Color {
    switch token {
    case .plain: foreground
    case .comment: comment
    case .keyword: keyword
    case .constant: constant
    case .entity: entity
    case .function: function
    case .tag: tag
    case .string: string
    case .invalid: invalid
    }
  }
}

// SwiftUI 可能在非主线程解析动态颜色，因此构造扩展显式标注 nonisolated。
nonisolated extension Color {
  init(hex: UInt32, opacity: Double = 1) {
    self.init(uiColor: UIColor(hex: hex).withAlphaComponent(opacity))
  }

  init(light: UInt32, dark: UInt32) {
    self.init(light: light, 1, dark: dark, 1)
  }

  init(light: UInt32, _ lightOpacity: Double, dark: UInt32, _ darkOpacity: Double) {
    self.init(
      uiColor: UIColor { @Sendable traits in
        traits.userInterfaceStyle == .dark
          ? UIColor(hex: dark).withAlphaComponent(darkOpacity)
          : UIColor(hex: light).withAlphaComponent(lightOpacity)
      }
    )
  }
}

nonisolated extension UIColor {
  convenience init(hex: UInt32) {
    self.init(
      red: CGFloat((hex >> 16) & 0xFF) / 255,
      green: CGFloat((hex >> 8) & 0xFF) / 255,
      blue: CGFloat(hex & 0xFF) / 255,
      alpha: 1
    )
  }
}
