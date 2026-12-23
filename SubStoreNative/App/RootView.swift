import SwiftUI

struct RootView: View {
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(NavigationCoordinator.self) private var coordinator
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(ResourceSyncBus.self) private var syncBus

  /// 会话级持久化 Tab Store 容器，跨 Tab / 跨分发子分段保持内存与流量缓存。
  @State private var tabStores = AppTabStores()

  var body: some View {
    @Bindable var backendMenu = appState.backendMenu
    let _ = preferences.themeRevision
    let activeTint = SubStorePalette.tabBarSelectionTint(
      for: colorScheme,
      palette: preferences.themePalette
    )

    ZStack(alignment: .bottom) {
      phaseContent
        .allowsHitTesting(!backendMenu.isOpen)

      SubStoreToastHost()
        .zIndex(900)

      if backendMenu.isOpen {
        BackendScopeMenuLayer()
          .zIndex(1_000)
          .transition(.opacity)
      }
    }
    .environment(tabStores)
    .tint(activeTint)
    .onChange(of: syncBus.subscriptionsRevision) { _, _ in
      tabStores.handleSubscriptionsChanged(source: syncBus.lastSubscriptionsSource)
    }
    .onChange(of: syncBus.filesRevision) { _, _ in
      tabStores.handleFilesChanged(source: syncBus.lastFilesSource)
    }
    .onChange(of: syncBus.artifactsRevision) { _, _ in
      tabStores.handleArtifactsChanged(source: syncBus.lastArtifactsSource)
    }
    .onChange(of: syncBus.sharesRevision) { _, _ in
      tabStores.handleSharesChanged(source: syncBus.lastSharesSource)
    }
    .onChange(of: horizontalSizeClass, initial: true) { _, newValue in
      coordinator.updateLayout(isRegular: newValue == .regular)
    }
    .task {
      appState.attachNotifications(notifications)
      coordinator.updateLayout(isRegular: horizontalSizeClass == .regular)
      appState.checkForUpdatesSilently()
      await appState.bootstrap()
      let arguments = ProcessInfo.processInfo.arguments
      if let index = arguments.firstIndex(of: "--ui-testing-deep-link"),
        arguments.indices.contains(index + 1),
        let url = URL(string: arguments[index + 1])
      {
        coordinator.handle(url, isRegular: horizontalSizeClass == .regular)
      }
    }
    .onOpenURL { url in
      coordinator.handle(url, isRegular: horizontalSizeClass == .regular)
    }
    .onChange(of: coordinator.selectedSection) { _, _ in
      appState.backendMenu.close()
    }
    .onChange(of: coordinator.target) { _, target in
      if case .connect = target {
        appState.showConnectionSetup()
      }
    }
    .alert(
      L10n.tr("无法打开链接"),
      isPresented: Binding(
        get: { coordinator.errorMessage != nil },
        set: { if !$0 { coordinator.dismissError() } }
      )
    ) {
      Button(L10n.tr("好")) { coordinator.dismissError() }
    } message: {
      Text(coordinator.errorMessage ?? "")
    }
    .sheet(isPresented: $backendMenu.showsBackendManagement) {
      NavigationStack {
        BackendManagementView(presentedInSheet: true)
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button(L10n.tr("完成")) {
                backendMenu.showsBackendManagement = false
              }
            }
          }
      }
      .subStoreSheet(desk: true)
    }
  }

  private enum RootStage: Equatable {
    case splash
    case connection
    case main
  }

  private var rootStage: RootStage {
    switch appState.phase {
    case .booting:
      .splash
    case .connecting:
      appState.isBootstrappingConnection ? .splash : .connection
    case .needsConnection, .failed:
      .connection
    case .connected:
      .main
    }
  }

  private var splashTransition: AnyTransition {
    reduceMotion
      ? .opacity
      : .asymmetric(
        insertion: .opacity,
        removal: .opacity.combined(with: .scale(scale: 1.06))
      )
  }

  private var mainTransition: AnyTransition {
    // 严禁对承载原生 TabView 的主容器施加 scale 缩放，否则过渡期间底部 Liquid Glass TabBar 会向屏幕中心上移并露出黑边。
    .opacity
  }

  @ViewBuilder
  private var phaseContent: some View {
    ZStack {
      switch rootStage {
      case .main:
        mainNavigation
          .transition(mainTransition)
          .zIndex(1)
      case .connection:
        ConnectionSetupView()
          .foregroundStyle(SubStorePalette.ink, SubStorePalette.ink2, SubStorePalette.ink3)
          .transition(.opacity)
          .zIndex(2)
      case .splash:
        SubStoreLaunchSplashView(backendName: appState.currentProfile?.name)
          .transition(splashTransition)
          .zIndex(3)
      }
    }
    .animation(
      reduceMotion ? SubStoreMetrics.Motion.pageFade : SubStoreMetrics.Motion.launchReveal,
      value: rootStage
    )
  }

  @ViewBuilder
  private var mainNavigation: some View {
    Group {
      if horizontalSizeClass == .regular {
        PadRootView()
      } else {
        PhoneRootView()
      }
    }
    .safeAreaInset(edge: .top, spacing: 0) {
      if let warning = appState.securityWarning {
        SubStoreBanner(tone: .warn, systemImage: "exclamationmark.triangle.fill") {
          Text(warning)
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
        .padding(.top, 6)
        .padding(.bottom, 4)
      }
    }
  }
}

#Preview("iPhone") {
  RootView()
    .environment(AppState())
    .environment(NavigationCoordinator())
    .environment(AppNotificationCenter())
    .environment(ResourceSyncBus())
}

#Preview("iPad", traits: .fixedLayout(width: 1_024, height: 768)) {
  RootView()
    .environment(AppState())
    .environment(NavigationCoordinator())
    .environment(AppNotificationCenter())
    .environment(ResourceSyncBus())
}
