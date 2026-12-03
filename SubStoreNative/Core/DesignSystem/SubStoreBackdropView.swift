import Combine
import SwiftUI
import UIKit

// MARK: - 4×4 曲面丝绸流光渐变背景（对齐 ClashSurf Mac 端 PageBackdrop.swift）

/// Sub-Store iOS 页面底层画布：
/// - `.standard`：纯净中性底板（`fallbackColor`）；
/// - `.immersive`：静止 4×4 GPU 双三次丝绸曲面柔光渐变；
/// - `.flowing`：60fps GPU 缓慢流转曲面丝绸渐变，进入后台 / 减弱动态效果 / 低电量模式时自动暂停省电。
struct SubStorePageBackdrop: View {
  var fallbackColor: Color = SubStorePalette.app

  @Environment(AppPreferences.self) private var preferences: AppPreferences?

  var body: some View {
    let snapshot = SubStoreThemeRuntime.snapshot
    let mode = preferences?.backdropMode ?? snapshot.backdrop
    let palette = preferences?.themePalette ?? snapshot.palette
    let speed = preferences?.flowSpeed ?? snapshot.flowSpeed

    Group {
      if mode.isThemed {
        SubStoreMeshBackdrop(
          palette: palette,
          flowing: mode.isAnimated,
          flowSpeed: speed
        )
      } else {
        fallbackColor
      }
    }
    .ignoresSafeArea()
    .allowsHitTesting(false)
  }
}

/// 原生 GPU 4×4 曲面丝绸渐变画布（iOS 18+ 全版本 `MeshGradient` 硬件加速，零色带断层）。
struct SubStoreMeshBackdrop: View {
  let palette: SubStoreThemePalette
  let flowing: Bool
  var flowSpeed: Double = SubStoreThemeRuntime.defaultFlowSpeed
  var fixedTime: Double? = nil

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var phaseClock = FlowPhaseClock()
  @State private var isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled

  /// 相位累加器：实时调节流动速度时按 `dt * speed` 平滑推进，彻底避免滑条跳变。
  @MainActor
  final class FlowPhaseClock {
    private var lastTimestamp: TimeInterval?
    private var phase: Double = 0

    func advance(to now: TimeInterval, speed: Double, active: Bool) -> Double {
      let clamped = SubStoreThemeRuntime.clampedFlowSpeed(speed)
      guard active else {
        lastTimestamp = nil
        return phase
      }
      if let last = lastTimestamp {
        let dt = min(max(now - last, 0), 0.1)
        phase += dt * clamped
      }
      lastTimestamp = now
      return phase
    }
  }

  private var shouldAnimate: Bool {
    flowing
      && fixedTime == nil
      && scenePhase == .active
      && !reduceMotion
      && !isLowPowerMode
  }

  var body: some View {
    TimelineView(.animation(paused: !shouldAnimate)) { timeline in
      let time: Double =
        if let fixedTime {
          fixedTime
        } else if flowing {
          phaseClock.advance(
            to: timeline.date.timeIntervalSinceReferenceDate,
            speed: flowSpeed,
            active: shouldAnimate
          )
        } else {
          0.4
        }

      meshView(time: time)
    }
    .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
      isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    }
  }

  private func meshView(time t: Double) -> some View {
    let dark = colorScheme == .dark
    let pair = palette.resolvedBackdropPair(dark: dark)
    let colors = Self.meshColors(primary: pair.primary, secondary: pair.secondary, dark: dark)
    let points = Self.meshPoints(time: t)

    return MeshGradient(
      width: 4,
      height: 4,
      points: points,
      colors: colors,
      smoothsColors: true
    )
  }

  /// 4×4 网格节点：四边锚定在边界不露缝，内部 4 个核心点与左右中段以 11.5–18s 错相周期柔和起伏。
  nonisolated static func meshPoints(time t: Double) -> [SIMD2<Float>] {
    func f(_ v: Double) -> Float { Float(v) }
    let w1 = 2.0 * Double.pi * t / 13.0
    let w2 = 2.0 * Double.pi * t / 16.5
    let w3 = 2.0 * Double.pi * t / 11.5
    let w4 = 2.0 * Double.pi * t / 18.0

    let x11 = 0.34 + 0.14 * sin(w1)
    let y11 = 0.34 + 0.11 * cos(w2 + 0.6)

    let x21 = 0.68 + 0.13 * cos(w3 + 1.4)
    let y21 = 0.32 + 0.12 * sin(w1 + 2.1)

    let x12 = 0.32 + 0.14 * cos(w4 + 2.8)
    let y12 = 0.68 + 0.11 * sin(w3 + 0.9)

    let x22 = 0.68 + 0.14 * sin(w2 + 3.7)
    let y22 = 0.67 + 0.12 * cos(w4 + 1.8)

    let ly1 = 0.34 + 0.08 * sin(w2 + 0.4)
    let ry1 = 0.33 + 0.08 * cos(w1 + 1.9)
    let ly2 = 0.67 + 0.08 * cos(w3 + 2.5)
    let ry2 = 0.66 + 0.08 * sin(w4 + 0.7)

    return [
      SIMD2(0.0, 0.0), SIMD2(0.33, 0.0), SIMD2(0.67, 0.0), SIMD2(1.0, 0.0),
      SIMD2(0.0, f(ly1)), SIMD2(f(x11), f(y11)), SIMD2(f(x21), f(y21)), SIMD2(1.0, f(ry1)),
      SIMD2(0.0, f(ly2)), SIMD2(f(x12), f(y12)), SIMD2(f(x22), f(y22)), SIMD2(1.0, f(ry2)),
      SIMD2(0.0, 1.0), SIMD2(0.34, 1.0), SIMD2(0.67, 1.0), SIMD2(1.0, 1.0),
    ]
  }

  /// 16 个顶点的丝绸曲面配色映射（与 ClashSurf Mac 端保持同源色相纯度与柔雾明暗曲线）。
  nonisolated static func meshColors(
    primary p: UIColor,
    secondary s: UIColor,
    dark: Bool
  ) -> [Color] {
    if dark {
      let dp = p.cappedBrightness(0.48).cappedSaturation(0.68)
      let ds = s.cappedBrightness(0.52).cappedSaturation(0.64)
      let mistTop = dp.cappedSaturation(0.26).mixed(with: UIColor(hex: 0x10131A), amount: 0.88)
      let mistMid = ds.cappedSaturation(0.30).mixed(with: UIColor(hex: 0x151A24), amount: 0.82)
      let pSoft = dp.mixed(with: UIColor(hex: 0x111520), amount: 0.44)
      let pRich = dp.mixed(with: UIColor(hex: 0x0C1018), amount: 0.24)
      let sSoft = ds.mixed(with: UIColor(hex: 0x141824), amount: 0.48)
      let sRich = ds.mixed(with: UIColor(hex: 0x0E121B), amount: 0.28)
      return [
        Color(uiColor: mistTop), Color(uiColor: mistTop), Color(uiColor: sSoft),
        Color(uiColor: mistTop),
        Color(uiColor: mistMid), Color(uiColor: sSoft), Color(uiColor: pRich),
        Color(uiColor: mistMid),
        Color(uiColor: pSoft), Color(uiColor: mistMid), Color(uiColor: pRich),
        Color(uiColor: sRich),
        Color(uiColor: sRich), Color(uiColor: pSoft), Color(uiColor: sSoft),
        Color(uiColor: mistTop),
      ]
    }

    let mp = p.cappedSaturation(0.58)
    let ms = s.cappedSaturation(0.52)
    let mistTop = mp.cappedSaturation(0.22).mixed(with: UIColor(hex: 0xECEFF5), amount: 0.82)
    let mistMid = ms.cappedSaturation(0.26).mixed(with: UIColor(hex: 0xE2E6EE), amount: 0.72)
    let pSoft = mp.mixed(with: UIColor(hex: 0xE6EAF2), amount: 0.52)
    let pRich = mp.mixed(with: UIColor(hex: 0xDDE3EE), amount: 0.38)
    let sSoft = ms.mixed(with: UIColor(hex: 0xEAEFF6), amount: 0.56)
    let sRich = ms.mixed(with: UIColor(hex: 0xE0E6F0), amount: 0.42)
    return [
      Color(uiColor: mistTop), Color(uiColor: mistTop), Color(uiColor: sSoft),
      Color(uiColor: mistTop),
      Color(uiColor: mistMid), Color(uiColor: sSoft), Color(uiColor: pRich),
      Color(uiColor: mistMid),
      Color(uiColor: pSoft), Color(uiColor: mistMid), Color(uiColor: pRich), Color(uiColor: sRich),
      Color(uiColor: sRich), Color(uiColor: pSoft), Color(uiColor: sSoft), Color(uiColor: mistMid),
    ]
  }
}

// MARK: - 卡片材质表面（纯色实底 / 轻度磨砂 / 液态玻璃）

extension View {
  /// 为独立卡片容器施加当前所选卡片材质（纯色实底 / 轻度磨砂 / iOS 26 原生 Liquid Glass）。
  /// 必须直接挂在带内边距的卡片内容外层，避免被外层 `.clipShape` 裁掉原生 `.glassEffect` 的边缘透镜折射与高光。
  func subStoreCardMaterial<S: InsettableShape>(
    in shape: S,
    solidFill: Color = SubStorePalette.card,
    allowsNativeGlass: Bool = true,
    interactive: Bool = false
  ) -> some View {
    modifier(
      SubStoreCardMaterialModifier(
        shape: shape,
        solidFill: solidFill,
        allowsNativeGlass: allowsNativeGlass,
        interactive: interactive
      )
    )
  }

  /// 代码块、链接片段与只读文本容器底板：液态玻璃与磨砂下采用纯中性高可读透光层，纯色实底保留 `SubStorePalette.codeBlock`。
  func subStoreCodeSurface<S: InsettableShape>(
    in shape: S,
    showsBorder: Bool = true
  ) -> some View {
    modifier(SubStoreCodeSurfaceModifier(shape: shape, showsBorder: showsBorder))
  }
}

private struct SubStoreCodeSurfaceModifier<S: InsettableShape>: ViewModifier {
  let shape: S
  let showsBorder: Bool

  @Environment(AppPreferences.self) private var preferences: AppPreferences?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var effectiveMaterial: SubStoreCardMaterial {
    if reduceTransparency { return .solid }
    return preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material
  }

  func body(content: Content) -> some View {
    let dark = colorScheme == .dark
    let fill: Color =
      switch effectiveMaterial {
      case .liquidGlass:
        dark ? Color.black.opacity(0.28) : Color.white.opacity(0.56)
      case .acrylic:
        dark ? Color.black.opacity(0.24) : Color.white.opacity(0.46)
      case .solid:
        SubStorePalette.codeBlock
      }
    let border: Color =
      switch effectiveMaterial {
      case .liquidGlass:
        dark ? Color.white.opacity(0.16) : Color.white.opacity(0.72)
      case .acrylic, .solid:
        SubStorePalette.line
      }

    content
      .background(fill, in: shape)
      .overlay {
        if showsBorder {
          shape.strokeBorder(border, lineWidth: SubStoreMetrics.Size.hairline)
        }
      }
  }
}

private struct SubStoreCardMaterialModifier<S: InsettableShape>: ViewModifier {
  let shape: S
  let solidFill: Color
  let allowsNativeGlass: Bool
  let interactive: Bool

  @Environment(AppPreferences.self) private var preferences: AppPreferences?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var isThemed: Bool {
    (preferences?.backdropMode ?? SubStoreThemeRuntime.snapshot.backdrop).isThemed
  }

  private var effectiveMaterial: SubStoreCardMaterial {
    if reduceTransparency { return .solid }
    return preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material
  }

  @ViewBuilder
  func body(content: Content) -> some View {
    let dark = colorScheme == .dark
    switch effectiveMaterial {
    case .solid:
      content
        .background {
          shape
            .fill(isThemed ? solidFill.opacity(0.96) : solidFill)
            .shadow(
              color: dark ? SubStorePalette.raiseContactShadow : Color.black.opacity(0.045),
              radius: dark ? 1 : 4,
              y: dark ? 1 : 1.5
            )
            .overlay {
              shape.strokeBorder(
                SubStorePalette.raiseCardRing, lineWidth: SubStoreMetrics.Size.hairline)
            }
        }

    case .acrylic:
      content
        .background {
          SubStoreThemedCardSurface(
            shape: shape,
            solidFill: solidFill,
            allowsNativeGlass: false
          )
        }

    case .liquidGlass:
      if allowsNativeGlass, #available(iOS 26.0, *) {
        let glass: Glass = interactive ? Glass.regular.interactive() : Glass.regular
        content
          .glassEffect(glass, in: shape)
          .overlay {
            shape
              .strokeBorder(
                LinearGradient(
                  colors: dark
                    ? [
                      Color.white.opacity(0.26),
                      Color.white.opacity(0.10),
                      Color.white.opacity(0.06),
                    ]
                    : [
                      Color.white.opacity(0.84),
                      Color.white.opacity(0.42),
                      Color.white.opacity(0.24),
                    ],
                  startPoint: .topLeading,
                  endPoint: .bottomTrailing
                ),
                lineWidth: 0.75
              )
              .allowsHitTesting(false)
          }
      } else {
        content
          .background {
            SubStoreThemedCardSurface(
              shape: shape,
              solidFill: solidFill,
              allowsNativeGlass: false
            )
          }
      }
    }
  }
}

/// 根据当前卡片材质，在任意形状内绘制自适应卡片底板与高光发丝描边（供切片背景或 iOS 18–25 回退使用）。
struct SubStoreThemedCardSurface<S: InsettableShape>: View {
  let shape: S
  var solidFill: Color = SubStorePalette.card
  var showsBorder: Bool = true
  var showsShadow: Bool = true
  var allowsNativeGlass: Bool = true

  @Environment(AppPreferences.self) private var preferences: AppPreferences?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var isThemed: Bool {
    (preferences?.backdropMode ?? SubStoreThemeRuntime.snapshot.backdrop).isThemed
  }

  private var effectiveMaterial: SubStoreCardMaterial {
    if reduceTransparency { return .solid }
    return preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material
  }

  var body: some View {
    let dark = colorScheme == .dark

    if effectiveMaterial == .liquidGlass, allowsNativeGlass, #available(iOS 26.0, *) {
      Color.clear
        .glassEffect(Glass.regular, in: shape)
        .overlay {
          if showsBorder {
            shape.strokeBorder(
              liquidGlassRimGradient(dark: dark),
              lineWidth: 0.75
            )
          }
        }
    } else {
      ZStack {
        switch effectiveMaterial {
        case .solid:
          shape.fill(isThemed ? solidFill.opacity(0.95) : solidFill)

        case .acrylic:
          shape.fill(.regularMaterial)
          shape.fill(dark ? Color.black.opacity(0.18) : Color.white.opacity(0.22))

        case .liquidGlass:
          // iOS 18–25 液态玻璃回退层：纯中性高通透镜面与柔和白高光，不掺入任何主题色。
          shape.fill(.ultraThinMaterial)
          shape.fill(
            LinearGradient(
              colors: dark
                ? [
                  Color.white.opacity(0.12),
                  Color.white.opacity(0.03),
                  Color.white.opacity(0.01),
                ]
                : [
                  Color.white.opacity(0.52),
                  Color.white.opacity(0.18),
                  Color.white.opacity(0.06),
                ],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            )
          )
        }
      }
      .shadow(
        color: showsShadow ? shadowColor(dark: dark) : .clear,
        radius: (effectiveMaterial == .liquidGlass && allowsNativeGlass) ? 10 : 1,
        y: (effectiveMaterial == .liquidGlass && allowsNativeGlass) ? 4 : 1
      )
      .overlay {
        if showsBorder {
          if effectiveMaterial == .liquidGlass {
            shape.strokeBorder(liquidGlassRimGradient(dark: dark), lineWidth: 0.75)
          } else {
            shape.strokeBorder(borderColor(dark: dark), lineWidth: SubStoreMetrics.Size.hairline)
          }
        }
      }
    }
  }

  private func liquidGlassRimGradient(dark: Bool) -> LinearGradient {
    LinearGradient(
      colors: dark
        ? [
          Color.white.opacity(0.26),
          Color.white.opacity(0.10),
          Color.white.opacity(0.06),
        ]
        : [
          Color.white.opacity(0.84),
          Color.white.opacity(0.42),
          Color.white.opacity(0.24),
        ],
      startPoint: .topLeading,
      endPoint: .bottomTrailing
    )
  }

  private func borderColor(dark: Bool) -> Color {
    switch effectiveMaterial {
    case .solid:
      SubStorePalette.raiseCardRing
    case .acrylic:
      dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)
    case .liquidGlass:
      dark ? Color.white.opacity(0.24) : Color.white.opacity(0.84)
    }
  }

  private func shadowColor(dark: Bool) -> Color {
    switch effectiveMaterial {
    case .solid:
      SubStorePalette.raiseContactShadow
    case .acrylic:
      dark ? Color.black.opacity(0.24) : Color.black.opacity(0.05)
    case .liquidGlass:
      dark ? Color.black.opacity(0.32) : Color.black.opacity(0.06)
    }
  }
}

// MARK: - 双色交叠圆点色样（ClashSurf PharosDualDots 同源）

struct SubStoreDualDots: View {
  let primary: Color
  let secondary: Color
  var diameter: CGFloat = 18

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let ringColor = colorScheme == .dark ? Color.black.opacity(0.55) : Color.white.opacity(0.92)
    ZStack(alignment: .leading) {
      Circle()
        .fill(secondary)
        .frame(width: diameter, height: diameter)
        .overlay(Circle().strokeBorder(ringColor, lineWidth: 1.4))
        .offset(x: diameter * 0.58)

      Circle()
        .fill(primary)
        .frame(width: diameter, height: diameter)
        .overlay(Circle().strokeBorder(ringColor, lineWidth: 1.4))
        .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
    }
    .frame(width: diameter * 1.58, height: diameter, alignment: .leading)
    .accessibilityHidden(true)
  }
}
