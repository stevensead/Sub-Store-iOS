import SwiftUI
import Synchronization
import UIKit

/// 图标与徽章随动态字号缩放的上限锁（23 / 17 ≈ 1.35x），防止无障碍超大字号撑破胶囊与图标槽。
nonisolated enum IconGrowth {
  static let largest: CGFloat = 23.0 / 17.0
}

/// Sub-Store 11 级排版阶梯（SF Pro 主字体 + SF Mono 等宽代码/数字），全量跟随 Dynamic Type。
nonisolated enum SubStoreTypography {
  private struct FontKey: Hashable {
    let size: CGFloat
    let weight: CGFloat
    let mono: Bool
    let style: UIFont.TextStyle
    let maximum: CGFloat?
  }

  private struct ScaledFont: @unchecked Sendable {
    let ui: UIFont
    let font: Font
  }

  private static let cache = Mutex<[FontKey: ScaledFont]>([:])

  private static func scaledFont(
    _ size: CGFloat,
    _ weight: UIFont.Weight,
    mono: Bool = false,
    like style: UIFont.TextStyle,
    maximumPointSize: CGFloat? = nil
  ) -> ScaledFont {
    let key = FontKey(
      size: size,
      weight: weight.rawValue,
      mono: mono,
      style: style,
      maximum: maximumPointSize
    )
    if let cached = cache.withLock({ $0[key] }) {
      return cached
    }
    let base: UIFont =
      mono
      ? .monospacedSystemFont(ofSize: size, weight: weight)
      : .systemFont(ofSize: size, weight: weight)
    let metrics = UIFontMetrics(forTextStyle: style)
    let ui: UIFont =
      if let maximumPointSize {
        metrics.scaledFont(for: base, maximumPointSize: maximumPointSize)
      } else {
        metrics.scaledFont(for: base)
      }
    let made = ScaledFont(ui: ui, font: Font(ui))
    cache.withLock { $0[key] = made }
    return made
  }

  // MARK: - 11 级字号阶梯

  /// 26pt `.semibold`（relativeTo `.title`）— Tab 根页内容区大标题。
  static var hello: Font { scaled(26, .semibold, relativeTo: .title) }
  /// 17pt `.semibold`（`.headline`）— 导航栏 / SheetHeader。
  static let navTitle = Font.headline
  /// 16pt `.medium`（`.callout`）— 列表行主标题。
  static let rowTitle = Font.callout.weight(.medium)
  /// 16pt `.semibold`（`.callout`）— 大号按钮文字。
  static let buttonLarge = Font.callout.weight(.semibold)
  /// 16pt `.regular`（`.callout`）— 正文与常规表单行。
  static let body = Font.callout
  /// 15.5pt `.regular`（`.callout`）— 紧凑表单行与大标题副文。
  static var compactRow: Font { scaled(15.5, .regular, relativeTo: .callout) }
  /// 15pt `.medium`（`.subheadline`）— 常规按钮文字。
  static var button: Font { scaled(15, .medium, relativeTo: .subheadline) }
  /// 15pt `.regular`（`.subheadline`）— 表单右侧值。
  static var formValue: Font { scaled(15, .regular, relativeTo: .subheadline) }
  /// 14pt `.medium`（`.subheadline`）— FilterChip / Segmented 选项文字。
  static var chip: Font { scaled(14, .medium, relativeTo: .subheadline) }
  /// 14pt `.regular`（`.subheadline`）— Banner 正文。
  static var banner: Font { scaled(14, .regular, relativeTo: .subheadline) }
  /// 14pt `.medium`（`.subheadline`）— 分段控件常规选项。
  static var segmented: Font { scaled(14, .medium, relativeTo: .subheadline) }
  /// 13.5pt `.medium`（`.footnote`，严禁大写 `.textCase(nil)`）— 列表与表单分组标题。
  static var section: Font { scaled(13.5, .medium, relativeTo: .footnote) }
  /// 13.5pt `.medium`（`.footnote`）— 小号按钮文字。
  static var buttonSmall: Font { scaled(13.5, .medium, relativeTo: .footnote) }
  /// 13pt `.regular`（`.footnote`）— 列表副文、元信息、时间戳。
  static let facts = Font.footnote
  /// 13pt `.regular`（`.footnote`）— 表单分组脚注。
  static var footnote: Font { scaled(13, .regular, relativeTo: .footnote) }
  /// 12.5pt `.medium`（`.caption`）— StatusPill 胶囊标签。
  static var pill: Font { scaled(12.5, .medium, relativeTo: .caption) }
  /// 12.5pt `.regular` 等宽（`.caption`）— 代码块、路径与命令片段。
  static var code: Font { mono(12.5, relativeTo: .caption) }
  /// 11.5pt `.semibold`（`.caption2`）— 数量角标。
  static var badge: Font { scaled(11.5, .semibold, relativeTo: .caption2) }
  /// 11pt `.medium`（`.caption2`）— KindTag 协议细框标签。
  static var tag: Font { scaled(11, .medium, relativeTo: .caption2) }
  /// 11pt `.regular` 等宽（`.caption2`）— 代码视图行号。
  static var lineNumber: Font { mono(11, relativeTo: .caption2) }

  // MARK: - 通用缩放构造

  /// 按指定基础字号与字重跟随 Dynamic Type 缩放。
  static func scaled(
    _ size: CGFloat,
    _ weight: UIFont.Weight = .regular,
    relativeTo style: Font.TextStyle
  ) -> Font {
    scaledFont(size, weight, like: style.subStoreUIStyle).font
  }

  /// SF Mono 等宽字体（默认 14pt，relativeTo `.subheadline`）。
  static func mono(
    _ size: CGFloat = 14,
    relativeTo style: Font.TextStyle = .subheadline,
    weight: UIFont.Weight = .regular
  ) -> Font {
    scaledFont(size, weight, mono: true, like: style.subStoreUIStyle).font
  }

  /// 图标动态字体，上限锁定 `IconGrowth.largest`（约 1.35x）。
  static func icon(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> Font {
    scaledFont(
      size,
      weight,
      like: .body,
      maximumPointSize: size * IconGrowth.largest
    ).font
  }

  /// 图标容器尺寸随动态字号等比微调，上限锁定 `IconGrowth.largest`（约 1.35x）。
  static func iconSpace(_ length: CGFloat) -> CGFloat {
    let scaled = UIFontMetrics(forTextStyle: .body).scaledValue(for: length)
    return min(scaled, length * IconGrowth.largest)
  }
}

private nonisolated extension Font.TextStyle {
  var subStoreUIStyle: UIFont.TextStyle {
    switch self {
    case .largeTitle: .largeTitle
    case .title: .title1
    case .title2: .title2
    case .title3: .title3
    case .headline: .headline
    case .subheadline: .subheadline
    case .callout: .callout
    case .footnote: .footnote
    case .caption: .caption1
    case .caption2: .caption2
    default: .body
    }
  }
}
