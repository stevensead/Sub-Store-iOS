import SwiftUI

// MARK: - 自包含卡片与脚注容器（原生 Liquid Glass 完整无裁切 + 永不与脚注重叠）

struct AppearanceGlassSectionCard<Content: View>: View {
  let footnote: String
  @ViewBuilder var content: Content

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.formGroup, style: .continuous)

    VStack(alignment: .leading, spacing: SubStoreMetrics.Spacing.formFootnoteTop) {
      content
        .padding(.horizontal, SubStoreMetrics.Spacing.formCardInnerHorizontal)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .subStoreCardMaterial(in: shape, solidFill: SubStorePalette.card, allowsNativeGlass: true)

      Text(verbatim: footnote)
        .font(SubStoreTypography.footnote)
        .foregroundStyle(SubStorePalette.ink3)
        .lineSpacing(2)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, SubStoreMetrics.Spacing.formCardInnerHorizontal)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

// MARK: - 主题配色选择器（通栏默认外观 + 2×7 双色交叠圆点网格）

struct ThemePalettePickerBlock: View {
  @Environment(AppPreferences.self) private var preferences
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var accentColor: Color {
    SubStorePalette.tabBarSelectionTint(for: colorScheme, palette: preferences.themePalette)
  }

  private var innerTileFill: Color {
    if !reduceTransparency, preferences.cardMaterial != .solid {
      return colorScheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.46)
    }
    return SubStorePalette.subtle
  }

  var body: some View {
    VStack(spacing: 8) {
      // 通栏置顶「默认外观（极简黑白）」
      paletteTile(.system)

      // 2×7 精选双色网格（14 套）
      LazyVGrid(
        columns: [
          GridItem(.flexible(), spacing: 8),
          GridItem(.flexible(), spacing: 8),
        ],
        spacing: 8
      ) {
        ForEach(SubStoreThemePalette.named) { palette in
          paletteTile(palette)
        }
      }
    }
    .padding(.vertical, 6)
  }

  private func paletteTile(_ palette: SubStoreThemePalette) -> some View {
    let selected = preferences.themePalette == palette
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    return Button {
      guard preferences.themePalette != palette else { return }
      WindowCrossFade.perform(duration: 0.24) {
        preferences.applyThemePalette(palette)
      }
    } label: {
      HStack(spacing: 9) {
        SubStoreDualDots(
          primary: palette.primaryDotColor,
          secondary: palette.secondaryDotColor,
          diameter: 18
        )

        VStack(alignment: .leading, spacing: 1.5) {
          Text(verbatim: palette.title)
            .font(SubStoreTypography.scaled(13, .semibold, relativeTo: .subheadline))
            .foregroundStyle(SubStorePalette.ink)
            .lineLimit(1)

          Text(verbatim: palette.subtitle)
            .font(SubStoreTypography.scaled(10.5, .regular, relativeTo: .caption2))
            .foregroundStyle(SubStorePalette.ink3)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if selected {
          Image(systemName: "checkmark.circle.fill")
            .font(SubStoreTypography.icon(15, .semibold))
            .foregroundStyle(accentColor)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 9)
      .background {
        shape.fill(
          selected
            ? accentColor.opacity(colorScheme == .dark ? 0.18 : 0.11) : innerTileFill)
      }
      .overlay {
        shape.strokeBorder(
          selected ? accentColor.opacity(0.78) : SubStorePalette.lineSubtle,
          lineWidth: selected ? 1.25 : SubStoreMetrics.Size.hairline
        )
      }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("主题配色_\(palette.rawValue)")
  }
}

// MARK: - 画布背景与卡片材质选择块

struct BackdropAndMaterialBlock: View {
  @Environment(AppPreferences.self) private var preferences
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var accentColor: Color {
    SubStorePalette.tabBarSelectionTint(for: colorScheme, palette: preferences.themePalette)
  }

  private var innerTileFill: Color {
    if !reduceTransparency, preferences.cardMaterial != .solid {
      return colorScheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.46)
    }
    return SubStorePalette.subtle
  }

  var body: some View {
    @Bindable var preferences = preferences

    VStack(alignment: .leading, spacing: 12) {
      // 1. 画布背景 3 选 1（纯色默认 / 静谧渐变 / 缓流渐变）
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(L10n.tr("画布背景"))
            .font(SubStoreTypography.scaled(12.5, .semibold, relativeTo: .caption))
            .foregroundStyle(SubStorePalette.ink2)
          Spacer()
          Text(L10n.tr("后台与低电量时自动暂停流动"))
            .font(SubStoreTypography.scaled(11, .regular, relativeTo: .caption2))
            .foregroundStyle(SubStorePalette.ink3)
        }

        HStack(spacing: 8) {
          ForEach(SubStoreBackdropMode.allCases) { mode in
            backdropOptionTile(mode)
          }
        }

        // 缓流渐变速度调节条（0.5×–2.0×）
        if preferences.backdropMode == .flowing {
          flowSpeedControl(speed: $preferences.flowSpeed)
        }
      }

      Divider()
        .overlay(SubStorePalette.lineSubtle)

      // 2. 卡片材质 3 选 1（纯色实底 / 轻度磨砂 / 液态玻璃）
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(L10n.tr("卡片材质"))
            .font(SubStoreTypography.scaled(12.5, .semibold, relativeTo: .caption))
            .foregroundStyle(SubStorePalette.ink2)
          Spacer()
          Text(L10n.tr("全站列表与设置卡片即时生效"))
            .font(SubStoreTypography.scaled(11, .regular, relativeTo: .caption2))
            .foregroundStyle(SubStorePalette.ink3)
        }

        HStack(spacing: 8) {
          ForEach(SubStoreCardMaterial.allCases) { material in
            materialOptionTile(material)
          }
        }
      }
    }
    .padding(.vertical, 6)
  }

  private func backdropOptionTile(_ mode: SubStoreBackdropMode) -> some View {
    let selected = preferences.backdropMode == mode
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)

    return Button {
      guard preferences.backdropMode != mode else { return }
      preferences.backdropMode = mode
    } label: {
      VStack(alignment: .leading, spacing: 6) {
        backdropThumbnail(mode)
          .frame(height: 44)
          .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
              .strokeBorder(SubStorePalette.lineSubtle, lineWidth: SubStoreMetrics.Size.hairline)
          }

        HStack(spacing: 3) {
          Text(verbatim: mode.title)
            .font(SubStoreTypography.scaled(12, .semibold, relativeTo: .caption))
            .foregroundStyle(SubStorePalette.ink)
            .lineLimit(1)
          Spacer(minLength: 0)
          if selected {
            Image(systemName: "checkmark.circle.fill")
              .font(SubStoreTypography.icon(12, .semibold))
              .foregroundStyle(accentColor)
          }
        }

        Text(verbatim: mode.subtitle)
          .font(SubStoreTypography.scaled(10, .regular, relativeTo: .caption2))
          .foregroundStyle(SubStorePalette.ink3)
          .lineLimit(1)
      }
      .padding(7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background {
        shape.fill(
          selected
            ? accentColor.opacity(colorScheme == .dark ? 0.18 : 0.11) : innerTileFill)
      }
      .overlay {
        shape.strokeBorder(
          selected ? accentColor.opacity(0.78) : SubStorePalette.lineSubtle,
          lineWidth: selected ? 1.25 : SubStoreMetrics.Size.hairline
        )
      }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("画布背景_\(mode.rawValue)")
  }

  @ViewBuilder
  private func backdropThumbnail(_ mode: SubStoreBackdropMode) -> some View {
    switch mode {
    case .standard:
      SubStorePalette.desk
    case .immersive:
      SubStoreMeshBackdrop(palette: preferences.themePalette, flowing: false, fixedTime: 0.4)
    case .flowing:
      SubStoreMeshBackdrop(palette: preferences.themePalette, flowing: false, fixedTime: 3.6)
        .overlay(alignment: .topTrailing) {
          Image(systemName: "sparkles")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white.opacity(0.88))
            .shadow(color: .black.opacity(0.28), radius: 2)
            .padding(5)
        }
    }
  }

  private func flowSpeedControl(speed: Binding<Double>) -> some View {
    let isDefault = abs(speed.wrappedValue - SubStoreThemeRuntime.defaultFlowSpeed) < 0.01

    return VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(L10n.tr("流动速度"))
          .font(SubStoreTypography.scaled(12.5, .medium, relativeTo: .caption))
          .foregroundStyle(SubStorePalette.ink)
        Spacer()
        Button {
          speed.wrappedValue = SubStoreThemeRuntime.defaultFlowSpeed
        } label: {
          Text(String(format: "%.1f×", speed.wrappedValue))
            .font(SubStoreTypography.scaled(11.5, .semibold, relativeTo: .caption2))
            .monospacedDigit()
            .foregroundStyle(isDefault ? SubStorePalette.ink3 : accentColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(
              Capsule().fill(isDefault ? SubStorePalette.subtle : accentColor.opacity(0.14))
            )
        }
        .buttonStyle(.plain)
        .disabled(isDefault)
      }

      HStack(spacing: 8) {
        Text(L10n.tr("慢"))
          .font(SubStoreTypography.scaled(11, .regular, relativeTo: .caption2))
          .foregroundStyle(SubStorePalette.ink3)
        Slider(
          value: speed,
          in: SubStoreThemeRuntime.flowSpeedRange,
          step: 0.1
        )
        .tint(accentColor)
        .accessibilityLabel(L10n.tr("流动速度"))
        Text(L10n.tr("快"))
          .font(SubStoreTypography.scaled(11, .regular, relativeTo: .caption2))
          .foregroundStyle(SubStorePalette.ink3)
      }
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 9)
    .background(
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .fill(innerTileFill)
    )
  }

  private func materialOptionTile(_ material: SubStoreCardMaterial) -> some View {
    let selected = preferences.cardMaterial == material
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    return Button {
      guard preferences.cardMaterial != material else { return }
      withAnimation(.easeInOut(duration: 0.22)) {
        preferences.cardMaterial = material
      }
    } label: {
      VStack(spacing: 6) {
        materialSample(material)
        Text(verbatim: material.title)
          .font(SubStoreTypography.scaled(12, .semibold, relativeTo: .caption))
          .foregroundStyle(SubStorePalette.ink)
          .lineLimit(1)
        Text(verbatim: material.subtitle)
          .font(SubStoreTypography.scaled(10, .regular, relativeTo: .caption2))
          .foregroundStyle(SubStorePalette.ink3)
          .lineLimit(1)
      }
      .padding(.vertical, 8)
      .padding(.horizontal, 6)
      .frame(maxWidth: .infinity)
      .background {
        shape.fill(
          selected
            ? accentColor.opacity(colorScheme == .dark ? 0.18 : 0.11) : innerTileFill)
      }
      .overlay {
        shape.strokeBorder(
          selected ? accentColor.opacity(0.78) : SubStorePalette.lineSubtle,
          lineWidth: selected ? 1.25 : SubStoreMetrics.Size.hairline
        )
      }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("卡片材质_\(material.rawValue)")
  }

  private func materialSample(_ material: SubStoreCardMaterial) -> some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    let dark = colorScheme == .dark
    return ZStack {
      switch material {
      case .solid:
        shape
          .fill(dark ? Color(hex: 0x2C2E33) : Color.white)
          .overlay(shape.strokeBorder(SubStorePalette.line, lineWidth: 0.8))
      case .acrylic:
        shape
          .fill((dark ? Color(hex: 0x3A3D45) : Color(hex: 0xE5E7EB)).opacity(0.72))
          .overlay(shape.strokeBorder(SubStorePalette.line, lineWidth: 0.8))
      case .liquidGlass:
        shape
          .fill(
            LinearGradient(
              colors: [
                Color.white.opacity(dark ? 0.24 : 0.90),
                Color.white.opacity(dark ? 0.06 : 0.34),
              ],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            )
          )
          .overlay(
            shape.strokeBorder(Color.white.opacity(dark ? 0.38 : 0.92), lineWidth: 0.9)
          )
          .shadow(color: Color.black.opacity(dark ? 0.28 : 0.08), radius: 3, y: 1)
      }
    }
    .frame(width: 30, height: 22)
    .accessibilityHidden(true)
  }
}

// MARK: - 外观设置页内的「应用图标」导航入口行

struct AppIconSettingsEntryRow: View {
  @Environment(AppPreferences.self) private var preferences

  var body: some View {
    NavigationLink {
      AppIconPickerView()
        .toolbarVisibility(.hidden, for: .tabBar)
    } label: {
      HStack(spacing: 12) {
        Image(preferences.selectedAppIcon.previewAssetName)
          .renderingMode(.original)
          .resizable()
          .scaledToFit()
          .frame(width: 34, height: 34)
          .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
              .strokeBorder(SubStorePalette.line, lineWidth: SubStoreMetrics.Size.hairline)
          }

        VStack(alignment: .leading, spacing: 1.5) {
          Text(L10n.tr("应用图标"))
            .font(SubStoreTypography.body)
            .foregroundStyle(SubStorePalette.ink)
          Text(verbatim: preferences.selectedAppIcon.title)
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.ink3)
        }

        Spacer(minLength: 4)

        Text(L10n.tr("12 款"))
          .font(SubStoreTypography.formValue)
          .foregroundStyle(SubStorePalette.ink3)
      }
      .padding(.vertical, 2)
    }
    .accessibilityIdentifier("应用图标入口")
  }
}
