import SwiftUI

struct PadRootView: View {
  @Environment(AppState.self) private var appState
  @Environment(NavigationCoordinator.self) private var coordinator
  @State private var columnVisibility = NavigationSplitViewVisibility.all

  var body: some View {
    NavigationSplitView(columnVisibility: $columnVisibility) {
      List(
        AppSection.padSidebarSections,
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
      .navigationTitle("Sub Store")
      .safeAreaInset(edge: .bottom) {
        backendStatusFooter
      }
    } detail: {
      NavigationStack {
        ZStack {
          AppSectionView(section: coordinator.selectedSection)
            .id(coordinator.selectedSection)
            .transition(.opacity)
        }
        .subStorePageCrossFade(value: coordinator.selectedSection)
      }
      .tint(SubStorePalette.control)
    }
    .navigationSplitViewStyle(.balanced)
    .environment(\.inSplitLayout, true)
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
