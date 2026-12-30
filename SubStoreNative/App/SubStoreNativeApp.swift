import SwiftUI

@main
struct SubStoreNativeApp: App {
  @Environment(\.scenePhase) private var scenePhase
  @State private var appState = AppState()
  @State private var preferences = AppPreferences()
  @State private var coordinator = NavigationCoordinator()
  @State private var notifications = AppNotificationCenter()
  @State private var syncBus = ResourceSyncBus()

  var body: some Scene {
    WindowGroup {
      LocalizedAppContentView()
        .environment(appState)
        .environment(preferences)
        .environment(coordinator)
        .environment(notifications)
        .environment(syncBus)
        .toggleStyle(.soft)
        .preferredColorScheme(preferences.appearance.colorScheme)
        .task {
          preferences.syncLocalization()
          guard scenePhase == .active else { return }
          await preferences.restoreAlternateIconIfNeeded()
        }
    }
    .onChange(of: scenePhase) { oldPhase, newPhase in
      if appState.consumeScenePhaseRefreshTrigger(from: oldPhase, to: newPhase) {
        Task {
          await appState.refreshEnvironmentSilently()
        }
      }
      guard newPhase == .active else { return }
      Task {
        await preferences.restoreAlternateIconIfNeeded()
      }
    }
    .commands {
      AppCommands(coordinator: coordinator, preferences: preferences)
    }
  }
}

private struct LocalizedAppContentView: View {
  @Environment(AppPreferences.self) private var preferences

  var body: some View {
    let _ = preferences.languageRevision
    RootView()
      .environment(\.locale, preferences.effectiveLocale)
  }
}
