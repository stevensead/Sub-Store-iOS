import SwiftUI
import UIKit
import os

// MARK: - 15 套主题配色（对齐 ClashSurf Mac 端：默认外观 + 14 套正宗标准双色）

/// Sub-Store iOS 主题配色方案。
/// - `.system`：极简默认外观，沿用 Sub-Store 原生克制底色与控制蓝；
/// - 其余 14 套：与 ClashSurf Mac 端完全同源的正宗标准双色体系。
enum SubStoreThemePalette: String, CaseIterable, Identifiable, Sendable {
  case system
  case blue
  case klein
  case indigoNight
  case periwinkle
  case lake
  case emerald
  case matcha
  case sakura
  case vivaMagenta
  case livingCoral
  case sunset
  case mocha
  case morandi
  case graphite

  var id: Self { self }

  /// 外观设置页 2×7 网格展示的 14 套精选双色（不含顶部通栏的 `.system`）。
  static var named: [Self] {
    allCases.filter { $0 != .system }
  }

  var title: String {
    switch self {
    case .system: L10n.tr("默认外观")
    case .blue: L10n.tr("主题蓝")
    case .klein: L10n.tr("克莱因蓝")
    case .indigoNight: L10n.tr("靛紫夜")
    case .periwinkle: L10n.tr("长春花蓝")
    case .lake: L10n.tr("湖水青")
    case .emerald: L10n.tr("祖母绿")
    case .matcha: L10n.tr("抹茶绿")
    case .sakura: L10n.tr("樱花粉")
    case .vivaMagenta: L10n.tr("非凡洋红")
    case .livingCoral: L10n.tr("活珊瑚橘")
    case .sunset: L10n.tr("落日橙")
    case .mocha: L10n.tr("摩卡慕斯")
    case .morandi: L10n.tr("莫兰迪灰蓝")
    case .graphite: L10n.tr("石墨灰")
    }
  }

  var subtitle: String {
    switch self {
    case .system: L10n.tr("极简黑白，原生克制")
    case .blue: L10n.tr("系统蓝调，清晰克制")
    case .klein: L10n.tr("国际克莱因蓝")
    case .indigoNight: L10n.tr("系统靛蓝与烟熏紫")
    case .periwinkle: L10n.tr("Pantone 2022 年度色")
    case .lake: L10n.tr("热带泻湖的青绿")
    case .emerald: L10n.tr("Pantone 2013 年度色")
    case .matcha: L10n.tr("日式抹茶与草灰绿")
    case .sakura: L10n.tr("春日烟熏樱花粉")
    case .vivaMagenta: L10n.tr("Pantone 2023 年度色")
    case .livingCoral: L10n.tr("Pantone 2019 年度色")
    case .sunset: L10n.tr("黄金时刻的暖橙")
    case .mocha: L10n.tr("Pantone 2025 年度色")
    case .morandi: L10n.tr("莫兰迪低饱和灰蓝")
    case .graphite: L10n.tr("经典石墨灰")
    }
  }

  /// 双色圆点色值（主色、辅色）。
  var stopHexes: (primary: UInt32, secondary: UInt32) {
    switch self {
    case .system: (0x18181B, 0xE4E4E7)
    case .blue: (0x007AFF, 0x5AC8FA)
    case .klein: (0x002FA7, 0x2E5CE6)
    case .indigoNight: (0x5856D6, 0x8964E8)
    case .periwinkle: (0x6667AB, 0x8C8DD4)
    case .lake: (0x0D9488, 0x38BDF8)
    case .emerald: (0x009B77, 0x2EC49E)
    case .matcha: (0x7FA650, 0xA8C675)
    case .sakura: (0xF08CA8, 0xF9BFD0)
    case .vivaMagenta: (0xBB2649, 0xDF5B7B)
    case .livingCoral: (0xFF6F61, 0xFF9A8B)
    case .sunset: (0xF57C00, 0xFFB04F)
    case .mocha: (0xA47864, 0xC69F8A)
    case .morandi: (0x6C8496, 0x93AAB8)
    case .graphite: (0x636870, 0x8E939B)
    }
  }

  var primaryDotColor: Color { Color(hex: stopHexes.primary) }
  var secondaryDotColor: Color { Color(hex: stopHexes.secondary) }

  /// 解析当前明暗模式下的强调主色（默认外观采用曜石纯黑白方案，彻底无彩色，确保浅/深色下克制清晰）。
  func resolvedControlUIColor(dark: Bool) -> UIColor {
    if self == .system {
      return UIColor(hex: dark ? 0xF4F4F5 : 0x18181B)
    }
    let primary = UIColor(hex: stopHexes.primary)
    let secondary = UIColor(hex: stopHexes.secondary)
    if dark {
      // 深色模式下优先抬升亮度，对偏暗色相（如克莱因蓝、非凡洋红）向辅色与白色温和混合。
      let lifted = primary.mixed(with: secondary, amount: 0.42)
      return lifted.ensuredMinBrightness(0.76)
    }
    // 浅色模式下对高亮柔色（如樱花粉）轻微收敛亮度以保障白底/轻玻璃上的文字与图标对比度。
    return primary.cappedBrightness(0.84)
  }

  /// 解析当前明暗模式下的实心筛选胶囊选中底色（默认外观为高对比曜石黑/银白反色，其余 14 套配色饱满稳重并清晰衬托纯白文字）。
  func resolvedSolidChipUIColor(dark: Bool) -> UIColor {
    if self == .system {
      return UIColor(hex: dark ? 0xECECEE : 0x18181B)
    }
    let primary = UIColor(hex: stopHexes.primary)
    let secondary = UIColor(hex: stopHexes.secondary)
    if dark {
      return primary
        .mixed(with: secondary, amount: 0.20)
        .cappedBrightness(0.76)
        .ensuredMinBrightness(0.54)
    }
    return primary.cappedBrightness(0.78)
  }

  /// 解析当前明暗模式下的滑动操作与系统实底主钮背景色（系统强制绘制纯白图标/文字，因此深色与浅色均必须保持沉稳深色阶，杜绝白底白图标）。
  func resolvedSwipeActionUIColor(dark: Bool) -> UIColor {
    if self == .system {
      return UIColor(hex: dark ? 0x4B4F58 : 0x27272A)
    }
    let primary = UIColor(hex: stopHexes.primary)
    if dark {
      return primary.cappedBrightness(0.64).ensuredMinBrightness(0.42)
    }
    return primary.cappedBrightness(0.72)
  }

  /// 解析当前明暗模式下的流光画布双色（`.system` 呈现柔和中性云雾灰）。
  func resolvedBackdropPair(dark: Bool) -> (primary: UIColor, secondary: UIColor) {
    if self == .system {
      return dark
        ? (UIColor(hex: 0x525663), UIColor(hex: 0x2E323D))
        : (UIColor(hex: 0x94A0B4), UIColor(hex: 0xC8D1DF))
    }
    return (UIColor(hex: stopHexes.primary), UIColor(hex: stopHexes.secondary))
  }

  /// `.primary` 柔和主按钮与图标文字色（默认外观为曜石黑/银白，彩色主题为深色高明度浅彩字、浅色高对比深彩字）。
  func resolvedPrimaryButtonInk(dark: Bool) -> UIColor {
    if self == .system {
      return UIColor(hex: dark ? 0xF4F4F5 : 0x18181B)
    }
    let base = resolvedControlUIColor(dark: dark)
    if dark {
      return base.mixed(with: .white, amount: 0.45)
    }
    return base.cappedBrightness(0.68)
  }

  /// 实心强调背景上的自适应对比文字色（仅在极浅高亮色相上使用深墨，其余含抹茶绿/樱花粉/落日橙等均配纯净白字）。
  static func contrastInk(on background: UIColor) -> UIColor {
    background.srgbLuminance > 0.56 ? UIColor(hex: 0x111111) : UIColor(hex: 0xFFFFFF)
  }
}

// MARK: - 画布背景模式（3 档）

enum SubStoreBackdropMode: String, CaseIterable, Identifiable, Sendable {
  case standard
  case immersive
  case flowing

  var id: Self { self }

  /// 是否启用了流光/静谧曲面渐变画布。
  var isThemed: Bool { self != .standard }
  /// 是否实时流动。
  var isAnimated: Bool { self == .flowing }

  var title: String {
    switch self {
    case .standard: L10n.tr("纯色默认")
    case .immersive: L10n.tr("静谧渐变")
    case .flowing: L10n.tr("缓流渐变")
    }
  }

  var subtitle: String {
    switch self {
    case .standard: L10n.tr("干净中性底板")
    case .immersive: L10n.tr("静止曲面柔光")
    case .flowing: L10n.tr("丝绸缓缓流转")
    }
  }
}

// MARK: - 卡片材质（3 档）

enum SubStoreCardMaterial: String, CaseIterable, Identifiable, Sendable {
  case solid
  case acrylic
  case liquidGlass

  var id: Self { self }

  var title: String {
    switch self {
    case .solid: L10n.tr("纯色实底")
    case .acrylic: L10n.tr("轻度磨砂")
    case .liquidGlass: L10n.tr("液态玻璃")
    }
  }

  var subtitle: String {
    switch self {
    case .solid: L10n.tr("干净不透")
    case .acrylic: L10n.tr("柔和透雾")
    case .liquidGlass: L10n.tr("高光折射")
    }
  }
}

// MARK: - 12 款应用图标（全部基于原版正对称四叶交叉 + <> 结构）

enum SubStoreAppIcon: String, CaseIterable, Identifiable, Sendable {
  case original
  case minimalLight
  case glassSunset
  case liquidChrome
  case blueprint
  case fluted
  case neon
  case terminal
  case pixel
  case seal
  case constellation
  case sunsetGradient

  var id: Self { self }

  var title: String {
    switch self {
    case .original: L10n.tr("默认 · 暗夜流光")
    case .minimalLight: L10n.tr("米白 · 极简")
    case .glassSunset: L10n.tr("磨砂玻璃")
    case .liquidChrome: L10n.tr("液态全息")
    case .blueprint: L10n.tr("极客蓝图")
    case .fluted: L10n.tr("棱纹玻璃")
    case .neon: L10n.tr("霓虹灯管")
    case .terminal: L10n.tr("终端荧光")
    case .pixel: L10n.tr("像素点阵")
    case .seal: L10n.tr("火漆封印")
    case .constellation: L10n.tr("星云节点")
    case .sunsetGradient: L10n.tr("流霞渐变")
    }
  }

  var subtitle: String {
    switch self {
    case .original: L10n.tr("深墨底上的青绿正对称四叶结，Sub-Store 的起点。")
    case .minimalLight: L10n.tr("暖米白底上的炭黑四叶结，干净克制的日间质感。")
    case .glassSunset: L10n.tr("晚霞柔光底板上，半透明磨砂白结折射微光。")
    case .liquidChrome: L10n.tr("黑曜石深底上，流动珠光铬银折射全息彩虹。")
    case .blueprint: L10n.tr("钴蓝工程网格纸与白色制图轮廓，标注几何坐标。")
    case .fluted: L10n.tr("青绿渐变底板上，竖向棱纹玻璃切出通透折射层次。")
    case .neon: L10n.tr("深夜暗砖墙上，青蓝与品红双色霓虹灯管勾勒轮廓。")
    case .terminal: L10n.tr("CRT 绿色荧光屏与扫描线，极客专属命令行风格。")
    case .pixel: L10n.tr("暖灰点阵底纸与严格正对称像素四叶结硬边投影。")
    case .seal: L10n.tr("复古牛皮纸与麻绳之上，盖一枚深红立体火漆印章。")
    case .constellation: L10n.tr("午夜星海连线织成的全球节点几何星轨。")
    case .sunsetGradient: L10n.tr("珊瑚橘到紫罗兰对角流霞，纯白标志轻盈悬浮。")
    }
  }

  /// 传给 `UIApplication.shared.setAlternateIconName(_:)` 的 Asset Catalog 名称（默认图标传 `nil`）。
  var alternateIconName: String? {
    switch self {
    case .original: nil
    case .minimalLight: "AppIconMinimalLight"
    case .glassSunset: "AppIconGlassSunset"
    case .liquidChrome: "AppIconLiquidChrome"
    case .blueprint: "AppIconBlueprint"
    case .fluted: "AppIconFluted"
    case .neon: "AppIconNeon"
    case .terminal: "AppIconTerminal"
    case .pixel: "AppIconPixel"
    case .seal: "AppIconSeal"
    case .constellation: "AppIconConstellation"
    case .sunsetGradient: "AppIconSunsetGradient"
    }
  }

  /// App 内预览与品牌展示用的高质量 imageset 名称（与桌面图标完全同源）。
  var previewAssetName: String {
    switch self {
    case .original: "BrandAppIcon"
    default: "icon_preview_\(rawValue)"
    }
  }

  /// 根据 `UIApplication.shared.alternateIconName` 反查当前图标枚举。
  static func from(alternateIconName: String?) -> Self {
    guard let alternateIconName, !alternateIconName.isEmpty else { return .original }
    return allCases.first { $0.alternateIconName == alternateIconName } ?? .original
  }
}

// MARK: - 并发安全的主题运行时快照（供 SubStorePalette 动态色任意线程读取）

nonisolated struct SubStoreThemeSnapshot: Sendable, Equatable {
  var palette: SubStoreThemePalette = .system
  var backdrop: SubStoreBackdropMode = .standard
  var material: SubStoreCardMaterial = .liquidGlass
  var flowSpeed: Double = 1.0
}

nonisolated enum SubStoreThemeRuntime {
  static let flowSpeedRange: ClosedRange<Double> = 0.5...2.0
  static let defaultFlowSpeed: Double = 1.0

  private static let lock = OSAllocatedUnfairLock(initialState: SubStoreThemeSnapshot())

  static var snapshot: SubStoreThemeSnapshot {
    lock.withLock { $0 }
  }

  static func update(
    palette: SubStoreThemePalette,
    backdrop: SubStoreBackdropMode,
    material: SubStoreCardMaterial,
    flowSpeed: Double
  ) {
    let clamped = clampedFlowSpeed(flowSpeed)
    lock.withLock { state in
      state.palette = palette
      state.backdrop = backdrop
      state.material = material
      state.flowSpeed = clamped
    }
  }

  static func clampedFlowSpeed(_ value: Double) -> Double {
    guard value.isFinite else { return defaultFlowSpeed }
    return min(max(value, flowSpeedRange.lowerBound), flowSpeedRange.upperBound)
  }
}

// MARK: - UIColor 色彩数学工具（对齐 ClashSurf 柔化与对比度算法）

nonisolated extension UIColor {
  var srgbComponents: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
    var r: CGFloat = 0
    var g: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    if getRed(&r, green: &g, blue: &b, alpha: &a) {
      return (r, g, b, a)
    }
    var white: CGFloat = 0
    if getWhite(&white, alpha: &a) {
      return (white, white, white, a)
    }
    return (0, 0, 0, 1)
  }

  var srgbLuminance: Double {
    let c = srgbComponents
    func lin(_ v: CGFloat) -> Double {
      let x = Double(min(max(v, 0), 1))
      return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
  }

  func mixed(with other: UIColor, amount: CGFloat) -> UIColor {
    let a = srgbComponents
    let b = other.srgbComponents
    let t = min(max(amount, 0), 1)
    return UIColor(
      red: a.r + (b.r - a.r) * t,
      green: a.g + (b.g - a.g) * t,
      blue: a.b + (b.b - a.b) * t,
      alpha: a.a + (b.a - a.a) * t
    )
  }

  func cappedSaturation(_ limit: CGFloat) -> UIColor {
    var h: CGFloat = 0
    var s: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    guard getHue(&h, saturation: &s, brightness: &b, alpha: &a), s > limit else { return self }
    return UIColor(hue: h, saturation: limit, brightness: b, alpha: a)
  }

  func cappedBrightness(_ limit: CGFloat) -> UIColor {
    var h: CGFloat = 0
    var s: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    guard getHue(&h, saturation: &s, brightness: &b, alpha: &a), b > limit else { return self }
    return UIColor(hue: h, saturation: s, brightness: limit, alpha: a)
  }

  func ensuredMinBrightness(_ floor: CGFloat) -> UIColor {
    var h: CGFloat = 0
    var s: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    guard getHue(&h, saturation: &s, brightness: &b, alpha: &a), b < floor else { return self }
    return UIColor(hue: h, saturation: max(s * 0.88, 0.28), brightness: floor, alpha: a)
  }
}
