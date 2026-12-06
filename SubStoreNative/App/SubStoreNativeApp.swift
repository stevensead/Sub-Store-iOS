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
          guard scenePhase == .active else { return }
          await preferences.restoreAlternateIconIfNeeded()
        }
    }
    .onChange(of: scenePhase) { _, newPhase in
      guard newPhase == .active else { return }
      Task {
        await preferences.restoreAlternateIconIfNeeded()
      }
    }
    .commands {
      AppCommands(coordinator: coordinator)
    }
  }
}

private struct LocalizedAppContentView: View {
  @Environment(AppPreferences.self) private var preferences
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let _ = preferences.themeRevision
    RootView()
      .environment(\.locale, preferences.language.locale)
      .tint(
        SubStorePalette.tabBarSelectionTint(
          for: colorScheme,
          palette: preferences.themePalette
        )
      )
      .id(preferences.language)
  }
}
