import SwiftUI

extension EnvironmentValues {
  /// 标记当前处于无外框悬浮底栏内，液态玻璃模式下按钮直接采用纯净无掺色的原生 Liquid Glass。
  @Entry var subStoreGlassButtons = false
}

// MARK: - 统一 6 语义 × 3 尺寸按钮样式

/// Sub-Store 统一按钮体系（6 种语义 × 3 档尺寸）。
/// - `.primary`：轻盈淡蓝底 + 深蓝字，视觉零压迫感；
/// - `.secondary`：白卡 + 0.5pt 发丝环微投影；
/// - `.danger`：淡红底 + 0.5pt 淡红边 + 警示红字；
/// - `.ghost`：纯文字次按钮；
/// - `.quiet`：微灰下沉底按钮；
/// - `.ink`：极少数高对比反色强主钮。
struct SubStoreButtonStyle: ButtonStyle {
  enum Kind: CaseIterable, Sendable {
    case primary
    case secondary
    case danger
    case ghost
    case quiet
    case ink
  }

  /// `.small` 30pt、`.regular` 36pt、`.large` 48pt。
  enum Size: CaseIterable, Sendable {
    case small
    case regular
    case large
  }

  var kind: Kind = .secondary
  var size: Size = .regular
  /// 撑满可用宽度。
  var fill = false
  /// 使用胶囊圆角而非连续圆角矩形。
  var pill = false
  /// 卡片操作按钮变体（42pt 高、圆角 13pt）。
  var card = false
  /// 底部托盘操作按钮变体（50pt 高、圆角 17pt）。
  var dock = false

  @Environment(AppPreferences.self) private var preferences: AppPreferences?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.subStoreGlassButtons) private var usesGlassButtons

  private var currentPalette: SubStoreThemePalette {
    preferences?.themePalette ?? SubStoreThemeRuntime.snapshot.palette
  }

  private var isLiquidGlassMaterial: Bool {
    guard !reduceTransparency else { return false }
    return (preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material) == .liquidGlass
  }

  /// 默认外观（曜石纯黑白）下的非悬浮主按钮采用炭黑反色实底白字，与次按钮形成清晰克制的主次层级。
  private var usesMonoSolidPrimary: Bool {
    kind == .primary && currentPalette == .system && !(usesGlassButtons && isLiquidGlassMaterial)
  }

  func makeBody(configuration: Configuration) -> some View {
    let _ = preferences?.themeRevision
    let shape = RoundedRectangle(cornerRadius: pill ? height / 2 : radius, style: .continuous)
    let hitExpandY = max(0, (SubStoreMetrics.Size.minHitTarget - height) / 2)

    let baseButton = configuration.label
      .font(font)
      .lineLimit(1)
      .labelStyle(SubStoreButtonLabelStyle(gap: size == .small ? 5 : 6))
      .foregroundStyle(ink)
      .padding(.horizontal, horizontalPadding)
      .frame(maxWidth: fill ? .infinity : nil, minHeight: height)

    Group {
      if usesGlassButtons && isLiquidGlassMaterial && (kind == .primary || kind == .secondary || kind == .danger) {
        let dark = colorScheme == .dark
        let isDanger = kind == .danger
        let strokeColor: Color =
          if isDanger {
            SubStorePalette.danger.opacity(dark ? 0.36 : 0.26)
          } else {
            dark ? Color.white.opacity(0.22) : Color.white.opacity(0.82)
          }

        if #available(iOS 26.0, *) {
          baseButton
            .background {
              if isDanger {
                shape.fill(SubStorePalette.danger.opacity(dark ? 0.16 : 0.10))
              }
            }
            .glassEffect(Glass.regular.interactive(), in: shape)
            .overlay {
              shape.strokeBorder(strokeColor, lineWidth: 0.75)
                .allowsHitTesting(false)
            }
            .overlay {
              if !dark && !isDanger {
                shape.strokeBorder(Color.black.opacity(0.06), lineWidth: SubStoreMetrics.Size.hairline)
                  .allowsHitTesting(false)
              }
            }
        } else {
          baseButton
            .background {
              ZStack {
                shape.fill(.ultraThinMaterial)
                if isDanger {
                  shape.fill(SubStorePalette.danger.opacity(dark ? 0.18 : 0.10))
                }
              }
              .overlay {
                shape.strokeBorder(strokeColor, lineWidth: 0.75)
              }
              .overlay {
                if !dark && !isDanger {
                  shape.strokeBorder(Color.black.opacity(0.06), lineWidth: SubStoreMetrics.Size.hairline)
                }
              }
            }
        }
      } else {
        baseButton
          .background { ground(shape) }
      }
    }
    // 视觉保持 30/36pt 精致高度，同时通过外扩点击区保障 >= 44pt 触控热区。
    .contentShape(Rectangle().inset(by: -hitExpandY))
    .opacity(configuration.isPressed ? 0.72 : isEnabled ? 1 : 0.45)
    .animation(
      reduceMotion ? nil : SubStoreMetrics.Motion.pressEaseOut,
      value: configuration.isPressed
    )
  }

  @ViewBuilder
  private func ground(_ shape: RoundedRectangle) -> some View {
    switch kind {
    case .primary:
      if usesMonoSolidPrimary {
        shape.fill(SubStorePalette.inkFill)
      } else if isLiquidGlassMaterial {
        shape
          .fill(colorScheme == .dark ? Color.white.opacity(0.11) : Color.white.opacity(0.48))
          .overlay {
            shape.strokeBorder(
              colorScheme == .dark ? Color.white.opacity(0.20) : Color.white.opacity(0.78),
              lineWidth: SubStoreMetrics.Size.hairline
            )
          }
          .overlay {
            if colorScheme != .dark {
              shape.strokeBorder(Color.black.opacity(0.07), lineWidth: SubStoreMetrics.Size.hairline)
            }
          }
      } else {
        shape
          .fill(SubStorePalette.primaryBg)
          .overlay {
            shape.strokeBorder(SubStorePalette.primaryBorder, lineWidth: SubStoreMetrics.Size.hairline)
          }
      }
    case .secondary:
      if isLiquidGlassMaterial {
        shape
          .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.38))
          .overlay {
            shape.strokeBorder(
              colorScheme == .dark ? Color.white.opacity(0.16) : Color.white.opacity(0.70),
              lineWidth: SubStoreMetrics.Size.hairline
            )
          }
          .overlay {
            if colorScheme != .dark {
              shape.strokeBorder(Color.black.opacity(0.07), lineWidth: SubStoreMetrics.Size.hairline)
            }
          }
      } else {
        Color.clear.raised(.control, in: shape)
      }
    case .danger:
      shape
        .fill(SubStorePalette.dangerTint)
        .overlay {
          shape.strokeBorder(SubStorePalette.dangerBorder, lineWidth: SubStoreMetrics.Size.hairline)
        }
    case .ghost:
      Color.clear
    case .quiet:
      shape.fill(SubStorePalette.subtle)
    case .ink:
      shape.fill(SubStorePalette.inkFill)
    }
  }

  private var ink: Color {
    switch kind {
    case .primary: usesMonoSolidPrimary ? SubStorePalette.onFill : SubStorePalette.primaryInk
    case .secondary, .quiet: SubStorePalette.ink
    case .danger: SubStorePalette.danger
    case .ghost: SubStorePalette.ink2
    case .ink: SubStorePalette.onFill
    }
  }

  private var height: CGFloat {
    if dock { return 50 }
    if card { return 42 }
    return switch size {
    case .small: SubStoreMetrics.Size.buttonSmallHeight
    case .regular: SubStoreMetrics.Size.buttonRegularHeight
    case .large: SubStoreMetrics.Size.buttonLargeHeight
    }
  }

  private var radius: CGFloat {
    if dock { return 17 }
    if card { return SubStoreMetrics.Radius.cardButton }
    return switch size {
    case .small: SubStoreMetrics.Radius.smallButton
    case .regular: SubStoreMetrics.Radius.regularButton
    case .large: SubStoreMetrics.Radius.largeButton
    }
  }

  private var horizontalPadding: CGFloat {
    if dock { return 12 }
    if fill { return 8 }
    return switch size {
    case .small: 11
    case .regular: 14
    case .large: 18
    }
  }

  private var font: Font {
    if dock { return SubStoreTypography.rowTitle }
    if card { return SubStoreTypography.scaled(15.5, .medium, relativeTo: .subheadline) }
    return switch size {
    case .small: SubStoreTypography.buttonSmall
    case .regular: SubStoreTypography.button
    case .large: SubStoreTypography.buttonLarge
    }
  }
}

private struct SubStoreButtonLabelStyle: LabelStyle {
  let gap: CGFloat

  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: gap) {
      configuration.icon.imageScale(.small)
      configuration.title
    }
  }
}

extension ButtonStyle where Self == SubStoreButtonStyle {
  static var primary: SubStoreButtonStyle { SubStoreButtonStyle(kind: .primary) }
  static var secondary: SubStoreButtonStyle { SubStoreButtonStyle(kind: .secondary) }
  static var danger: SubStoreButtonStyle { SubStoreButtonStyle(kind: .danger) }
  static var ghost: SubStoreButtonStyle { SubStoreButtonStyle(kind: .ghost) }
  static var quiet: SubStoreButtonStyle { SubStoreButtonStyle(kind: .quiet) }
  static var ink: SubStoreButtonStyle { SubStoreButtonStyle(kind: .ink) }

  static func primary(
    _ size: SubStoreButtonStyle.Size = .regular,
    fill: Bool = false,
    pill: Bool = false
  ) -> SubStoreButtonStyle {
    SubStoreButtonStyle(kind: .primary, size: size, fill: fill, pill: pill)
  }

  static func secondary(
    _ size: SubStoreButtonStyle.Size = .regular,
    fill: Bool = false,
    pill: Bool = false
  ) -> SubStoreButtonStyle {
    SubStoreButtonStyle(kind: .secondary, size: size, fill: fill, pill: pill)
  }

  static func danger(
    _ size: SubStoreButtonStyle.Size = .regular,
    fill: Bool = false,
    pill: Bool = false
  ) -> SubStoreButtonStyle {
    SubStoreButtonStyle(kind: .danger, size: size, fill: fill, pill: pill)
  }

  static func ghost(
    _ size: SubStoreButtonStyle.Size = .regular,
    fill: Bool = false
  ) -> SubStoreButtonStyle {
    SubStoreButtonStyle(kind: .ghost, size: size, fill: fill)
  }

  static func quiet(
    _ size: SubStoreButtonStyle.Size = .regular,
    fill: Bool = false,
    pill: Bool = false
  ) -> SubStoreButtonStyle {
    SubStoreButtonStyle(kind: .quiet, size: size, fill: fill, pill: pill)
  }

  static func ink(
    _ size: SubStoreButtonStyle.Size = .regular,
    fill: Bool = false,
    pill: Bool = false
  ) -> SubStoreButtonStyle {
    SubStoreButtonStyle(kind: .ink, size: size, fill: fill, pill: pill)
  }

  static func card(_ kind: SubStoreButtonStyle.Kind) -> SubStoreButtonStyle {
    SubStoreButtonStyle(kind: kind, size: .regular, fill: true, card: true)
  }

  static func dock(_ kind: SubStoreButtonStyle.Kind) -> SubStoreButtonStyle {
    SubStoreButtonStyle(kind: kind, size: .large, fill: true, dock: true)
  }
}

// MARK: - 按压缩放与顶栏 42pt 玻璃圆钮

/// 轻按微缩反馈样式，自动尊重“减弱动态效果”。
struct PressScaleButtonStyle: ButtonStyle {
  var scale: CGFloat = 0.94
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
      .animation(
        reduceMotion ? nil : SubStoreMetrics.Motion.pressEaseOut,
        value: configuration.isPressed
      )
  }
}

/// 顶栏 42pt 玻璃圆钮（44×44pt 最小触控热区）：iOS 26 原生 Liquid Glass，iOS 18 等价磨砂 + 轻缩放。
struct GlassCircleButton<Label: View>: View {
  var prominent = false
  let action: () -> Void
  @ViewBuilder var label: Label
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  init(
    prominent: Bool = false,
    action: @escaping () -> Void,
    @ViewBuilder label: () -> Label
  ) {
    self.prominent = prominent
    self.action = action
    self.label = label()
  }

  var body: some View {
    let button = Button(action: action) {
      label
        .font(SubStoreTypography.icon(17, .medium))
        .foregroundStyle(prominent ? SubStorePalette.primaryInk : SubStorePalette.ink)
        .frame(
          minWidth: SubStoreMetrics.Size.glassCircleButton,
          minHeight: SubStoreMetrics.Size.glassCircleButton
        )
        .contentShape(Circle().inset(by: -1))
    }

    if !reduceTransparency, #available(iOS 26.0, *) {
      button
        .buttonStyle(.plain)
        .subStoreGlass(.surface, in: Capsule(), interactive: true)
    } else {
      button
        .buttonStyle(PressScaleButtonStyle(scale: 0.93))
        .subStoreGlass(.surface, in: Capsule(), interactive: true)
    }
  }
}

extension GlassCircleButton where Label == AnyView {
  init(
    systemImage: String,
    accessibilityLabel: LocalizedStringKey,
    prominent: Bool = false,
    action: @escaping () -> Void
  ) {
    self.init(prominent: prominent, action: action) {
      AnyView(
        Image(systemName: systemImage)
          .font(SubStoreTypography.icon(19, .medium))
          .accessibilityLabel(Text(accessibilityLabel))
      )
    }
  }
}
