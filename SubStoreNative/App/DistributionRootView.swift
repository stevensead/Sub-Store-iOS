import SwiftUI

/// iPhone「分发」聚合页：在「分享（Share）」与「同步（Artifact）」之间无缝切换。
/// 顶栏 `SubStoreTabTopBar`、`TabHello("分发")` 与 `SubStoreSegmented` 由子列表页统一承载，
/// 确保滚动渐隐顶栏与右侧自适应菜单动作零冲突。
struct DistributionRootView: View {
  @Environment(AppState.self) private var appState
  @Environment(NavigationCoordinator.self) private var coordinator

  private var supportsShare: Bool {
    appState.environment?.supportsShare ?? true
  }

  private var activeSubTab: DistributionSubTab {
    supportsShare ? coordinator.distributionSubTab : .sync
  }

  var body: some View {
    ZStack {
      switch activeSubTab {
      case .shares:
        ShareListView(inDistributionShell: true)
          .transition(.opacity)
      case .sync:
        ArtifactListView(inDistributionShell: true)
          .transition(.opacity)
      }
    }
    .subStorePageCrossFade(value: activeSubTab)
    .onChange(of: supportsShare, initial: true) { _, supported in
      if !supported && coordinator.distributionSubTab == .shares {
        coordinator.distributionSubTab = .sync
      }
    }
  }
}
