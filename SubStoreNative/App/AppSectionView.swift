import SwiftUI

struct AppSectionView: View {
  let section: AppSection

  var body: some View {
    switch section {
    case .subscriptions:
      SubscriptionListView()
    case .files:
      FileListView()
    case .distribution:
      DistributionRootView()
    case .sync:
      ArtifactListView()
    case .shares:
      ShareListView()
    case .archives:
      ArchiveListView()
    case .settings:
      SettingsHomeView()
    case .search:
      GlobalSearchView()
    }
  }
}
