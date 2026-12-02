import Foundation
import Testing

@testable import SubStoreNative

@MainActor
struct NavigationCoordinatorTests {
  @Test
  func 分发子分页默认选中分享且顺序为分享在前同步在后() {
    #expect(DistributionSubTab.allCases == [.shares, .sync])

    let coordinator = NavigationCoordinator()
    #expect(coordinator.distributionSubTab == .shares)
  }

  @Test
  func iPhone端深链正确映射至4Tab聚合与设置子路由() throws {
    let coordinator = NavigationCoordinator()
    coordinator.updateLayout(isRegular: false)

    // .artifact -> 分发 Tab + 同步子分页
    let artifactURL = try #require(URL(string: "substore://artifacts/StashConfig"))
    coordinator.handle(artifactURL, isRegular: false)
    #expect(coordinator.selectedSection == .distribution)
    #expect(coordinator.distributionSubTab == .sync)
    #expect(coordinator.target == .artifact("StashConfig"))
    #expect(coordinator.isActive(logicalSection: .sync))
    #expect(!coordinator.isActive(logicalSection: .shares))

    // .share -> 分发 Tab + 分享子分页
    let shareURL = try #require(URL(string: "substore://share/sub/Flower?token=abc"))
    coordinator.handle(shareURL, isRegular: false)
    #expect(coordinator.selectedSection == .distribution)
    #expect(coordinator.distributionSubTab == .shares)
    #expect(coordinator.target == .share(type: .subscription, name: "Flower", token: "abc"))
    #expect(coordinator.isActive(logicalSection: .shares))
    #expect(!coordinator.isActive(logicalSection: .sync))

    // .section(.archives) -> 设置 Tab + pendingSettingsRoute = .archives
    let archivesURL = try #require(URL(string: "substore://archives"))
    coordinator.handle(archivesURL, isRegular: false)
    #expect(coordinator.selectedSection == .settings)
    #expect(coordinator.pendingSettingsRoute == .archives)
    coordinator.consumePendingSettingsRoute(.archives)
    #expect(coordinator.pendingSettingsRoute == nil)
  }

  @Test
  func iPad端深链正确映射至6项独立侧栏分区() throws {
    let coordinator = NavigationCoordinator()
    coordinator.updateLayout(isRegular: true)

    let artifactURL = try #require(URL(string: "substore://artifacts/StashConfig"))
    coordinator.handle(artifactURL, isRegular: true)
    #expect(coordinator.selectedSection == .sync)
    #expect(coordinator.pendingSettingsRoute == nil)
    #expect(coordinator.isActive(logicalSection: .sync))

    let shareURL = try #require(URL(string: "substore://share/sub/Flower?token=abc"))
    coordinator.handle(shareURL, isRegular: true)
    #expect(coordinator.selectedSection == .shares)
    #expect(coordinator.isActive(logicalSection: .shares))

    let archivesURL = try #require(URL(string: "substore://archives"))
    coordinator.handle(archivesURL, isRegular: true)
    #expect(coordinator.selectedSection == .archives)
    #expect(coordinator.pendingSettingsRoute == nil)
  }

  @Test
  func 窗口尺寸在Compact与Regular之间切换时保持选区一致() {
    let coordinator = NavigationCoordinator()
    coordinator.updateLayout(isRegular: false)
    coordinator.open(.section(.shares), isRegular: false)
    #expect(coordinator.selectedSection == .distribution)
    #expect(coordinator.distributionSubTab == .shares)

    // 切宽屏自动还原到 .shares
    coordinator.updateLayout(isRegular: true)
    #expect(coordinator.selectedSection == .shares)

    // 宽屏切到 .archives 再缩回窄屏自动落到 .settings + pendingSettingsRoute = .archives
    coordinator.select(.archives, isRegular: true)
    #expect(coordinator.selectedSection == .archives)
    coordinator.updateLayout(isRegular: false)
    #expect(coordinator.selectedSection == .settings)
    #expect(coordinator.pendingSettingsRoute == .archives)
  }
}
