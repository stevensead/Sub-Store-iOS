import SwiftUI

/// 三级发丝描边与形状层微投影：卡片、控件与浮层。
/// 阴影与 0.5pt 发丝环严格绘制在底层 `Shape` 上，绝不直接叠加在含文本容器上导致文字发糊。
enum SubStoreRaise: Sendable {
  case card
  case control
  case popover
}

extension View {
  /// 在视图背后绘制带 0.5pt 发丝描边与接触微投影的抬升形状；`.card` 自动响应当前卡片材质（纯色 / 轻度磨砂 / 液态玻璃）。
  func raised<S: InsettableShape>(
    _ raise: SubStoreRaise,
    in shape: S,
    fill: Color = SubStorePalette.card,
    allowsNativeGlass: Bool = true
  ) -> some View {
    background {
      SubStoreRaisedShape(
        raise: raise,
        shape: shape,
        fill: fill,
        allowsNativeGlass: allowsNativeGlass
      )
    }
  }
}

private struct SubStoreRaisedShape<S: InsettableShape>: View {
  let raise: SubStoreRaise
  let shape: S
  let fill: Color
  let allowsNativeGlass: Bool

  @Environment(AppPreferences.self) private var preferences: AppPreferences?
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var usesThemedMaterial: Bool {
    guard raise == .card, !reduceTransparency else { return false }
    let material = preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material
    return material != .solid
  }

  var body: some View {
    if usesThemedMaterial {
      SubStoreThemedCardSurface(
        shape: shape,
        solidFill: fill,
        allowsNativeGlass: allowsNativeGlass
      )
    } else {
      let base = shape
        .fill(fill)
        .shadow(color: SubStorePalette.raiseContactShadow, radius: 1, y: 1)

      Group {
        if raise == .popover {
          base
            .shadow(color: SubStorePalette.raisePopoverDeepShadow, radius: 12, y: 10)
            .shadow(color: SubStorePalette.raisePopoverMidShadow, radius: 3, y: 2)
        } else {
          base
        }
      }
      .overlay {
        shape.strokeBorder(ringColor, lineWidth: SubStoreMetrics.Size.hairline)
      }
    }
  }

  private var ringColor: Color {
    switch raise {
    case .card: SubStorePalette.raiseCardRing
    case .control: SubStorePalette.raiseControlRing
    case .popover: SubStorePalette.raisePopoverRing
    }
  }
}
