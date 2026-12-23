import SwiftUI

/// 应用图标切换页（复刻 ClashSurf Mac 端 3D Coverflow 封面流 + iOS 主屏预览 + 12 款快速宫格）。
struct AppIconPickerView: View {
  @Environment(AppPreferences.self) private var preferences
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private let icons = SubStoreAppIcon.allCases
  @State private var focusIndex = 0
  @State private var didInitialize = false
  @State private var isApplying = false
  @State private var hapticTrigger = 0

  private var focusedIcon: SubStoreAppIcon {
    icons.indices.contains(focusIndex) ? icons[focusIndex] : .original
  }

  private var accentColor: Color {
    SubStorePalette.tabBarSelectionTint(for: colorScheme, palette: preferences.themePalette)
  }

  private var onAccentInk: Color {
    SubStorePalette.onControlInk(for: colorScheme, palette: preferences.themePalette)
  }

  var body: some View {
    @Bindable var preferences = preferences

    Form {
      // 区块 1：3D 封面流主舞台
      Section {
        VStack(spacing: 0) {
          coverflowCarousel
            .frame(height: 196)
            .padding(.top, 12)

          detailsBlock
            .padding(.top, 10)

          pageIndicatorDots
            .padding(.top, 14)

          applyActionButton
            .padding(.top, 16)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity)
      }

      // 区块 2：iOS 主屏幕 Dock 实时预览
      Section(L10n.tr("主屏幕预览")) {
        homeScreenPreview
          .padding(.vertical, 6)
      }

      // 区块 3：全部 12 款图标一览（快捷定位）
      Section(L10n.tr("全部风格（%lld 款）", Int64(icons.count))) {
        quickGrid
          .padding(.vertical, 6)
      }

      // 区块 4：品牌图标联动
      Section {
        Toggle(L10n.tr("应用内标志跟随所选图标"), isOn: $preferences.brandFollowsIcon)
      } header: {
        Text(L10n.tr("品牌联动"))
      } footer: {
        FormFootnoteMark {
          Text(L10n.tr("开启后，冷启动动画页与「关于 Sub-Store」页中的品牌图标将同步显示为当前选定的风格。"))
        }
      }
    }
    .deskForm()
    .navigationTitle(L10n.tr("应用图标"))
    .navigationBarTitleDisplayMode(.inline)
    .sensoryFeedback(.selection, trigger: hapticTrigger)
    .onAppear {
      guard !didInitialize else { return }
      didInitialize = true
      focusIndex = icons.firstIndex(of: preferences.selectedAppIcon) ?? 0
    }
  }

  // MARK: - 3D 封面流

  private var coverflowCarousel: some View {
    GeometryReader { proxy in
      ZStack {
        ForEach(Array(icons.enumerated()), id: \.element.id) { index, icon in
          let offset = CoverflowMetrics.circularOffset(
            index: index,
            focus: focusIndex,
            count: icons.count
          )
          let layout = CoverflowMetrics(offset: offset, width: proxy.size.width)

          iconTile(icon, size: 132, radius: 30)
            .scaleEffect(layout.scale)
            .rotation3DEffect(
              .degrees(layout.angle),
              axis: (x: 0, y: 1, z: 0),
              perspective: 0.55
            )
            .offset(x: layout.x)
            .opacity(layout.opacity)
            .zIndex(layout.zIndex)
            .allowsHitTesting(abs(offset) <= 2)
            .onTapGesture {
              moveFocus(to: index)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(icon.title)
            .accessibilityAddTraits(offset == 0 ? [.isButton, .isSelected] : .isButton)
        }

        HStack {
          arrowButton(systemImage: "chevron.left", label: L10n.tr("上一个图标")) {
            stepFocus(by: -1)
          }
          Spacer()
          arrowButton(systemImage: "chevron.right", label: L10n.tr("下一个图标")) {
            stepFocus(by: 1)
          }
        }
        .padding(.horizontal, 4)
        .zIndex(20)
      }
      .frame(width: proxy.size.width, height: proxy.size.height)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 16)
          .onEnded { value in
            if value.translation.width < -36 {
              stepFocus(by: 1)
            } else if value.translation.width > 36 {
              stepFocus(by: -1)
            }
          }
      )
    }
  }

  private func arrowButton(
    systemImage: String,
    label: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .font(SubStoreTypography.icon(13, .semibold))
        .foregroundStyle(SubStorePalette.ink2)
        .frame(width: 34, height: 34)
        .background(Circle().fill(SubStorePalette.subtle))
        .overlay(
          Circle().strokeBorder(SubStorePalette.line, lineWidth: SubStoreMetrics.Size.hairline))
    }
    .buttonStyle(PressScaleButtonStyle(scale: 0.92))
    .accessibilityLabel(label)
  }

  private func stepFocus(by delta: Int) {
    moveFocus(to: (focusIndex + delta + icons.count) % icons.count)
  }

  private func moveFocus(to index: Int) {
    guard icons.indices.contains(index), index != focusIndex else { return }
    hapticTrigger &+= 1
    if reduceMotion {
      focusIndex = index
    } else {
      withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
        focusIndex = index
      }
    }
  }

  // MARK: - 文案、指示点与应用按钮

  private var detailsBlock: some View {
    VStack(spacing: 5) {
      HStack(spacing: 6) {
        Text(verbatim: focusedIcon.title)
          .font(SubStoreTypography.scaled(17, .semibold, relativeTo: .headline))
          .foregroundStyle(SubStorePalette.ink)

        if focusedIcon == preferences.selectedAppIcon {
          Text(L10n.tr("当前图标"))
            .font(SubStoreTypography.scaled(10.5, .bold, relativeTo: .caption2))
            .foregroundStyle(accentColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(accentColor.opacity(0.14)))
        }
      }

      Text(verbatim: focusedIcon.subtitle)
        .font(SubStoreTypography.facts)
        .foregroundStyle(SubStorePalette.ink3)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
    }
  }

  private var pageIndicatorDots: some View {
    HStack(spacing: 6) {
      ForEach(icons.indices, id: \.self) { index in
        let isFocused = index == focusIndex
        Capsule()
          .fill(isFocused ? accentColor : SubStorePalette.faint.opacity(0.45))
          .frame(width: isFocused ? 16 : 6, height: 6)
          .onTapGesture { moveFocus(to: index) }
          .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: focusIndex)
      }
    }
  }

  private var applyActionButton: some View {
    let isCurrent = focusedIcon == preferences.selectedAppIcon
    return Button {
      Task { await applyFocusedIcon() }
    } label: {
      HStack(spacing: 6) {
        if isApplying {
          ProgressView()
            .controlSize(.small)
            .tint(onAccentInk)
        } else if isCurrent {
          Image(systemName: "checkmark")
            .font(SubStoreTypography.icon(12, .bold))
        }
        Text(verbatim: isCurrent ? L10n.tr("正在使用") : L10n.tr("使用此图标"))
          .font(SubStoreTypography.button)
      }
      .foregroundStyle(isCurrent ? SubStorePalette.ink2 : onAccentInk)
      .frame(minWidth: 152, minHeight: 38)
      .padding(.horizontal, 18)
      .background(Capsule().fill(isCurrent ? SubStorePalette.subtle : accentColor))
      .contentShape(Capsule())
    }
    .buttonStyle(PressScaleButtonStyle(scale: 0.96))
    .disabled(isCurrent || isApplying)
    .accessibilityIdentifier("应用当前选中图标")
  }

  private func applyFocusedIcon() async {
    let target = focusedIcon
    isApplying = true
    defer { isApplying = false }
    if let message = await preferences.applyAppIcon(target) {
      notifications.show(title: message, kind: .information, channel: "settings.app-icon")
    } else {
      hapticTrigger &+= 1
      notifications.show(
        title: L10n.tr("已切换为「%@」图标", target.title),
        kind: .success,
        channel: "settings.app-icon"
      )
    }
  }

  // MARK: - 主屏 Dock 预览与全部图标宫格

  private var homeScreenPreview: some View {
    HStack(spacing: 0) {
      previewDockItem(name: "Sub-Store", bold: true) {
        iconTile(focusedIcon, size: 52, radius: 13)
      }
      previewDockItem(name: "Safari", bold: false) {
        mockSystemIcon(colors: [Color(hex: 0x38BDF8), Color(hex: 0x2563EB)], symbol: "safari.fill")
      }
      previewDockItem(name: L10n.tr("快捷指令"), bold: false) {
        mockSystemIcon(
          colors: [Color(hex: 0x2DD4BF), Color(hex: 0x0D9488)], symbol: "square.stack.3d.up.fill")
      }
      previewDockItem(name: L10n.tr("设置"), bold: false) {
        mockSystemIcon(
          colors: [Color(hex: 0x94A3B8), Color(hex: 0x475569)], symbol: "gearshape.fill")
      }
    }
    .padding(.vertical, 12)
    .padding(.horizontal, 8)
    .background {
      RoundedRectangle(cornerRadius: 22, style: .continuous)
        .fill(SubStorePalette.subtle)
        .overlay {
          RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(SubStorePalette.lineSubtle, lineWidth: SubStoreMetrics.Size.hairline)
        }
    }
  }

  private func previewDockItem<Icon: View>(
    name: String,
    bold: Bool,
    @ViewBuilder icon: () -> Icon
  ) -> some View {
    VStack(spacing: 6) {
      icon()
      Text(verbatim: name)
        .font(SubStoreTypography.scaled(10.5, bold ? .semibold : .regular, relativeTo: .caption2))
        .foregroundStyle(bold ? SubStorePalette.ink : SubStorePalette.ink3)
        .lineLimit(1)
    }
    .frame(maxWidth: .infinity)
  }

  private func mockSystemIcon(colors: [Color], symbol: String) -> some View {
    RoundedRectangle(cornerRadius: 13, style: .continuous)
      .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
      .frame(width: 52, height: 52)
      .overlay {
        Image(systemName: symbol)
          .font(SubStoreTypography.icon(24, .medium))
          .foregroundStyle(.white)
      }
      .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
  }

  private var quickGrid: some View {
    let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)
    return LazyVGrid(columns: columns, spacing: 12) {
      ForEach(Array(icons.enumerated()), id: \.element.id) { index, icon in
        let isFocused = index == focusIndex
        let isCurrent = icon == preferences.selectedAppIcon
        Button {
          moveFocus(to: index)
        } label: {
          VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
              iconTile(icon, size: 58, radius: 14)
                .overlay {
                  RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                      isFocused ? accentColor : Color.clear,
                      lineWidth: isFocused ? 2.2 : 0
                    )
                }

              if isCurrent {
                Image(systemName: "checkmark.circle.fill")
                  .font(.system(size: 15, weight: .bold))
                  .foregroundStyle(accentColor)
                  .background(Circle().fill(SubStorePalette.card).padding(1))
                  .offset(x: 4, y: -4)
              }
            }

            Text(verbatim: icon.title.replacingOccurrences(of: " · ", with: "\n"))
              .font(
                SubStoreTypography.scaled(
                  10.5, isFocused ? .semibold : .regular, relativeTo: .caption2)
              )
              .foregroundStyle(isFocused ? SubStorePalette.ink : SubStorePalette.ink3)
              .lineLimit(1)
              .minimumScaleFactor(0.8)
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
      }
    }
  }

  private func iconTile(_ icon: SubStoreAppIcon, size: CGFloat, radius: CGFloat) -> some View {
    Image(icon.previewAssetName)
      .renderingMode(.original)
      .resizable()
      .scaledToFit()
      .frame(width: size, height: size)
      .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
          .strokeBorder(
            colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.08),
            lineWidth: SubStoreMetrics.Size.hairline
          )
      }
      .shadow(
        color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.18),
        radius: size * 0.08,
        y: size * 0.05
      )
  }
}

// MARK: - 3D 封面流透视几何计算（对齐 ClashSurf SettingsIconPicker.CoverflowLayout）

struct CoverflowMetrics: Equatable, Sendable {
  let x: CGFloat
  let angle: Double
  let scale: CGFloat
  let opacity: Double
  let zIndex: Double

  init(offset d: Int, width: CGFloat) {
    let distance = abs(d)
    let side: CGFloat = d < 0 ? -1 : 1
    let first = min(98, width * 0.28)
    let step: CGFloat = 38
    x = d == 0 ? 0 : side * (first + CGFloat(distance - 1) * step)
    angle = d == 0 ? 0 : Double(-side) * 42
    scale = d == 0 ? 1 : max(0.50, 0.74 - CGFloat(distance - 1) * 0.10)
    opacity = d == 0 ? 1 : (distance >= 3 ? 0 : 0.92 - Double(distance - 1) * 0.34)
    zIndex = Double(10 - distance)
  }

  static func circularOffset(index: Int, focus: Int, count: Int) -> Int {
    guard count > 0 else { return 0 }
    let half = count / 2
    return ((index - focus) % count + count + half) % count - half
  }
}
