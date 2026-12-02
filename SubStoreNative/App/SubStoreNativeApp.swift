import SwiftUI

@main
struct SubStoreNativeApp: App {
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
        .tint(SubStorePalette.control)
        .preferredColorScheme(preferences.appearance.colorScheme)
    }
    .commands {
      AppCommands(coordinator: coordinator)
    }
  }
}

private struct LocalizedAppContentView: View {
  @Environment(AppPreferences.self) private var preferences

  var body: some View {
    RootView()
      .environment(\.locale, preferences.language.locale)
      .id(preferences.language)
  }
}
