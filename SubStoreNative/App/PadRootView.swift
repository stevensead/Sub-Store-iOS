import SwiftUI

struct PadRootView: View {
  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(NavigationCoordinator.self) private var coordinator
  @Environment(\.colorScheme) private var colorScheme
  @State private var columnVisibility = NavigationSplitViewVisibility.all

  private var sidebarSections: [AppSection] {
    if preferences.showTabBarSearch {
      return AppSection.padSidebarSections + [.search]
    }
    return AppSection.padSidebarSections
  }

  var body: some View {
    let _ = preferences.themeRevision
    let _ = preferences.languageRevision
    NavigationSplitView(columnVisibility: $columnVisibility) {
      List(
        sidebarSections,
        selection: Binding<AppSection?>(
          get: { coordinator.selectedSection },
          set: { section in
            if let section {
              coordinator.selectedSection = section
            }
          }
        )
      ) { section in
        Label(section.title, systemImage: section.systemImage)
          .tag(section)
      }
      .navigationTitle("Sub-Store")
      .safeAreaInset(edge: .bottom) {
        backendStatusFooter
      }
    } detail: {
      NavigationStack {
        AppSectionView(section: coordinator.selectedSection)
          .id(coordinator.selectedSection)
      }
      .tint(
        SubStorePalette.tabBarSelectionTint(
          for: colorScheme,
          palette: preferences.themePalette
        )
      )
    }
    .navigationSplitViewStyle(.balanced)
    .environment(\.inSplitLayout, true)
    .onChange(of: preferences.showTabBarSearch) { _, showSearch in
      if !showSearch && coordinator.selectedSection == .search {
        coordinator.selectedSection = .subscriptions
      }
    }
  }

  private var backendStatusFooter: some View {
    Button {
      appState.backendMenu.showsBackendManagement = true
    } label: {
      HStack(spacing: 10) {
        Circle()
          .fill(appState.backendStatusColor)
          .frame(width: 8, height: 8)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: appState.backendDisplayTitle)
            .font(SubStoreTypography.button)
            .foregroundStyle(SubStorePalette.ink)
            .lineLimit(1)
          Text(verbatim: appState.backendSummarySubtitle)
            .font(SubStoreTypography.pill)
            .foregroundStyle(SubStorePalette.ink3)
            .lineLimit(1)
            .truncationMode(.middle)
        }
        Spacer(minLength: 4)
        Image(systemName: "chevron.up.chevron.down")
          .font(SubStoreTypography.icon(12, .medium))
          .foregroundStyle(SubStorePalette.faint)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .subStoreCard(padding: 0, radius: SubStoreMetrics.Radius.option)
    }
    .buttonStyle(.plain)
    .padding(.horizontal, 12)
    .padding(.bottom, 10)
  }
}

extension EnvironmentValues {
  /// 标记当前处于 iPad `NavigationSplitView` 布局中。
  @Entry var inSplitLayout = false
}
