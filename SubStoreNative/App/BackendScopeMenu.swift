import SwiftUI

/// 顶部多后端滑选菜单状态（按住即开、全局坐标滑选、松手触发的交互状态机）。
@MainActor
@Observable
final class BackendScopeMenuState {
  enum Row: Hashable, Sendable {
    case profile(UUID)
    case refreshCache
    case manageBackends
  }

  var isOpen = false
  /// 顶部后端胶囊在窗口中的全局坐标，菜单卡紧贴其下方弹出。
  var anchor: CGRect = .zero
  /// 手指滑动当前悬停命中的菜单行。
  var pressed: Row?
  /// 是否弹出后端管理 Sheet。
  var showsBackendManagement = false
  /// 每行在窗口中的全局坐标，用于按住滑选命中检测。
  @ObservationIgnored var frames: [Row: CGRect] = [:]

  func row(at point: CGPoint) -> Row? {
    frames.first { $0.value.contains(point) }?.key
  }

  func close() {
    pressed = nil
    frames.removeAll()
    withAnimation(.snappy) {
      isOpen = false
    }
  }

  func pick(
    _ row: Row,
    appState: AppState,
    notifications: AppNotificationCenter,
    syncBus: ResourceSyncBus
  ) {
    pressed = nil
    frames.removeAll()
    withAnimation(.snappy) {
      isOpen = false
    }

    switch row {
    case .profile(let id):
      guard let profile = appState.profiles.first(where: { $0.id == id }) else { return }
      if appState.currentProfile?.id == profile.id,
        appState.phase == .connected,
        !appState.isSwitchingBackend
      {
        return
      }
      appState.switchBackend(to: profile, notifications: notifications)
    case .refreshCache:
      notifications.show(
        title: L10n.tr("正在刷新后端缓存…"),
        kind: .progress,
        channel: "backend.cache"
      )
      Task { @MainActor in
        do {
          try await appState.refreshBackendCache()
          syncBus.notifyAllChanged()
          notifications.show(
            title: L10n.tr("后端缓存已刷新"),
            kind: .success,
            channel: "backend.cache"
          )
        } catch {
          notifications.show(
            title: L10n.tr("刷新缓存失败：%@", error.localizedDescription),
            kind: .error,
            channel: "backend.cache"
          )
        }
      }
    case .manageBackends:
      showsBackendManagement = true
    }
  }
}

/// 顶栏左侧多后端滑选胶囊：按下即展开锚点浮层 `MenuCard`，手指滑选松手即切后端。
struct BackendScopeButton: View {
  @Environment(AppState.self) private var appState
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(ResourceSyncBus.self) private var syncBus

  @State private var touching = false
  @State private var wasOpen = false
  @State private var sliding = false

  var body: some View {
    let menu = appState.backendMenu
    let capsuleTitle = appState.switchingProfile?.name ?? appState.backendDisplayTitle

    HStack(spacing: 7) {
      if appState.isSwitchingBackend {
        ProgressView()
          .controlSize(.mini)
          .tint(SubStorePalette.attentionDot)
          .frame(width: 12, height: 12)
          .transition(.opacity.combined(with: .scale(scale: 0.75)))
      } else {
        Circle()
          .fill(appState.backendStatusColor)
          .frame(width: 8, height: 8)
          .transition(.opacity.combined(with: .scale(scale: 0.75)))
      }

      Text(verbatim: capsuleTitle)
        .font(SubStoreTypography.scaled(15, .medium, relativeTo: .subheadline))
        .foregroundStyle(appState.isSwitchingBackend ? SubStorePalette.ink2 : SubStorePalette.ink)
        .lineLimit(1)
        .contentTransition(.numericText())
        .frame(maxWidth: 180, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)

      if appState.hasAvailableUpdate && !appState.isSwitchingBackend {
        Circle()
          .fill(SubStorePalette.attentionDot)
          .frame(width: 6, height: 6)
      }

      Image(systemName: "chevron.down")
        .font(SubStoreTypography.icon(10, .semibold))
        .foregroundStyle(SubStorePalette.ink3)
        .rotationEffect(.degrees(menu.isOpen ? 180 : 0))
        .animation(.snappy(duration: 0.2), value: menu.isOpen)
    }
    .animation(.snappy(duration: 0.24), value: appState.switchingProfileID)
    .padding(.leading, 11)
    .padding(.trailing, 12)
    .frame(height: 38)
    .contentShape(Capsule())
    .subStoreGlass(.surface, in: Capsule(), interactive: true)
    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { menu.anchor = $0 }
    .onChange(of: menu.isOpen) { _, open in
      if !open {
        touching = false
        wasOpen = false
        sliding = false
      }
    }
    .gesture(slideGesture)
    .sensoryFeedback(.selection, trigger: appState.currentProfile?.id)
    .sensoryFeedback(.selection, trigger: menu.pressed) { _, now in now != nil }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(L10n.tr("切换后端"))
    .accessibilityValue(
      appState.isSwitchingBackend ? L10n.tr("正在切换至 %@", capsuleTitle) : capsuleTitle
    )
    .accessibilityIdentifier("多后端切换胶囊")
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { toggle() }
  }

  private var slideGesture: some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .global)
      .onChanged { drag in
        let menu = appState.backendMenu
        if !touching {
          touching = true
          wasOpen = menu.isOpen
          sliding = false
          if !menu.isOpen {
            withAnimation(.snappy) { menu.isOpen = true }
          }
        }
        if !sliding && hypot(drag.translation.width, drag.translation.height) > 10 {
          sliding = true
        }
        if sliding {
          menu.pressed = menu.row(at: drag.location)
        }
      }
      .onEnded { drag in
        let menu = appState.backendMenu
        touching = false
        if sliding {
          if let row = menu.row(at: drag.location) {
            menu.pick(row, appState: appState, notifications: notifications, syncBus: syncBus)
          } else {
            menu.close()
          }
        } else if wasOpen {
          menu.close()
        }
      }
  }

  private func toggle() {
    let menu = appState.backendMenu
    if menu.isOpen {
      menu.close()
    } else {
      withAnimation(.snappy) { menu.isOpen = true }
    }
  }
}

/// 窗口级多后端浮层菜单（由 `RootView` 根 `ZStack` 条件挂载于顶层，全屏遮罩拦截点击/滑动，复用 `MenuCard` + `FloatingMenuLayout`）。
struct BackendScopeMenuLayer: View {
  @Environment(AppState.self) private var appState
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let menu = appState.backendMenu
    GeometryReader { geometry in
      let topOffset = max(menu.anchor.maxY + 6, geometry.safeAreaInsets.top + 56)
      let maxHeight = FloatingMenuLayout.maxHeightBelow(
        containerHeight: geometry.size.height,
        topOffset: topOffset,
        bottomInset: geometry.safeAreaInsets.bottom
      )
      ZStack(alignment: .topLeading) {
        Color.black.opacity(colorScheme == .dark ? 0.42 : 0.14)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .ignoresSafeArea()
          .contentShape(Rectangle())
          .onTapGesture { menu.close() }
          .simultaneousGesture(
            DragGesture(minimumDistance: 6).onChanged { _ in menu.close() }
          )
          .accessibilityHidden(true)

        BackendScopeMenuCard(maxHeight: maxHeight)
          .frame(maxWidth: 360)
          .padding(.top, topOffset)
          .padding(.horizontal, 16)
          .transition(.scale(scale: 0.92, anchor: .topLeading).combined(with: .opacity))
          .zIndex(1)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .ignoresSafeArea()
  }
}

private struct BackendScopeMenuCard: View {
  let maxHeight: CGFloat

  @Environment(AppState.self) private var appState
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(ResourceSyncBus.self) private var syncBus

  var body: some View {
    let menu = appState.backendMenu
    let selectedID: AnyHashable? = appState.currentProfile?.id.uuidString

    MenuCard(maxHeight: maxHeight, scrollToID: selectedID) {
      profileRows
    } header: {
      headerView
    } footer: {
      footerView
    }
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(.isModal)
    .accessibilityIdentifier("多后端滑选菜单")
    .accessibilityAction(.escape) { menu.close() }
  }

  private var headerView: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 6) {
        Circle()
          .fill(appState.backendStatusColor)
          .frame(width: 7, height: 7)
        Text(verbatim: appState.backendEnvironmentSummary)
          .font(SubStoreTypography.pill)
          .foregroundStyle(SubStorePalette.ink2)
          .lineLimit(1)
      }
      Text(verbatim: appState.backendSummarySubtitle)
        .font(SubStoreTypography.facts)
        .foregroundStyle(SubStorePalette.ink3)
        .lineLimit(1)
        .truncationMode(.middle)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.top, 8)
    .padding(.bottom, 6)
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(SubStorePalette.line)
        .frame(height: SubStoreMetrics.Size.hairline)
        .padding(.horizontal, 12)
    }
  }

  @ViewBuilder
  private var profileRows: some View {
    if appState.profiles.isEmpty {
      HStack(spacing: 12) {
        SubStoreTile(systemImage: "server.rack", tone: .neutral, size: .small)
        VStack(alignment: .leading, spacing: 2) {
          Text(L10n.tr("未配置后端"))
            .font(SubStoreTypography.body.weight(.medium))
            .foregroundStyle(SubStorePalette.ink)
          Text(L10n.tr("请点击下方“管理后端”添加连接"))
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.ink3)
        }
        Spacer(minLength: 8)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .frame(minHeight: 54)
      .background(
        SubStorePalette.hover,
        in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.menuRow, style: .continuous)
      )
    } else {
      ForEach(appState.profiles) { profile in
        let row = BackendScopeMenuState.Row.profile(profile.id)
        let isCurrent = appState.currentProfile?.id == profile.id
        let isSwitchingTarget = appState.switchingProfileID == profile.id
        Button {
          appState.backendMenu.pick(
            row,
            appState: appState,
            notifications: notifications,
            syncBus: syncBus
          )
        } label: {
          HStack(spacing: 12) {
            SubStoreTile(
              systemImage: profile.usesInsecureHTTP ? "network" : "server.rack",
              tone: isCurrent ? .blue : .neutral,
              size: .small
            )
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: profile.name)
                .font(SubStoreTypography.body.weight(isCurrent ? .medium : .regular))
                .foregroundStyle(SubStorePalette.ink)
                .lineLimit(1)
              Text(verbatim: AppState.redactedHostSummary(for: profile.baseURL))
                .font(SubStoreTypography.facts)
                .foregroundStyle(SubStorePalette.ink3)
                .lineLimit(1)
                .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if isSwitchingTarget {
              ProgressView()
                .controlSize(.small)
                .tint(SubStorePalette.attentionDot)
            } else if isCurrent {
              Image(systemName: "checkmark")
                .font(SubStoreTypography.icon(15, .semibold))
                .foregroundStyle(SubStorePalette.control)
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .frame(minHeight: 54)
          .background(
            isCurrent ? SubStorePalette.hover : Color.clear,
            in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.menuRow, style: .continuous)
          )
        }
        .buttonStyle(MenuCardRowStyle(lifted: appState.backendMenu.pressed == row))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
          appState.backendMenu.frames[row] = $0
        }
        .id(profile.id.uuidString)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
      }
    }
  }

  private var footerView: some View {
    VStack(spacing: 0) {
      MenuRule()
      HStack(spacing: 6) {
        footerButton(
          row: .refreshCache,
          systemImage: "arrow.clockwise",
          title: L10n.tr("刷新缓存")
        )
        footerButton(
          row: .manageBackends,
          systemImage: "server.rack",
          title: L10n.tr("管理后端")
        )
      }
      .padding(.horizontal, 4)
      .padding(.bottom, 2)
    }
  }

  private func footerButton(
    row: BackendScopeMenuState.Row,
    systemImage: String,
    title: String
  ) -> some View {
    Button {
      appState.backendMenu.pick(
        row,
        appState: appState,
        notifications: notifications,
        syncBus: syncBus
      )
    } label: {
      HStack(spacing: 6) {
        Image(systemName: systemImage)
          .font(SubStoreTypography.icon(15, .medium))
          .foregroundStyle(SubStorePalette.iconInk)
        Text(verbatim: title)
          .lineLimit(1)
      }
      .font(SubStoreTypography.button)
      .foregroundStyle(SubStorePalette.ink)
      .frame(maxWidth: .infinity, minHeight: 42)
      .background(
        SubStorePalette.subtle,
        in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.cardButton, style: .continuous)
      )
    }
    .buttonStyle(MenuCardRowStyle(lifted: appState.backendMenu.pressed == row))
    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
      appState.backendMenu.frames[row] = $0
    }
  }
}
