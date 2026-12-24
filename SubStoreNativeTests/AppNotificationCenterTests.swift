import Foundation
import Testing

@testable import SubStoreNative

@MainActor
struct AppNotificationCenterTests {
  @Test
  func 通知会规范文案类型与展示时长() throws {
    try AppLocalization.withLanguage("zh-Hans") {
      let center = AppNotificationCenter(
        defaultDuration: 2.5,
        minimumDuration: 0.8,
        maximumDuration: 10
      )

      center.show(
        title: "   ",
        content: "\n  请求失败详情  ",
        kind: .error,
        duration: 30
      )

      let current = try #require(center.current)
      #expect(current.title == "操作失败")
      #expect(current.content == "请求失败详情")
      #expect(current.kind == .error)
      #expect(current.duration == 10)
    }
  }

  @Test
  func 同频道替换当前通知且不同频道按顺序排队() throws {
    let center = AppNotificationCenter()

    center.show(title: "正在同步", kind: .progress, channel: "sync")
    center.show(title: "第二条", kind: .success, channel: "files")
    center.show(title: "同步失败", kind: .error, channel: "sync")

    #expect(center.current?.title == "同步失败")
    #expect(center.current?.kind == .error)
    #expect(center.pending.map(\.title) == ["第二条"])

    center.dismissCurrent()
    #expect(center.current?.title == "第二条")
    #expect(center.pending.isEmpty)
  }

  @Test
  func 写入状态可以替换进度并清理指定频道() {
    let center = AppNotificationCenter()

    center.update(
      SettingsStore.WriteState.submitting("正在上传"),
      channel: "settings.write"
    )
    #expect(center.current?.kind == .progress)
    #expect(center.current?.duration == nil)

    center.update(
      SettingsStore.WriteState.succeeded("上传完成"),
      channel: "settings.write"
    )
    #expect(center.current?.title == "上传完成")
    #expect(center.current?.kind == .success)

    center.update(SettingsStore.WriteState.ready, channel: "settings.write")
    #expect(center.current == nil)
  }

  @Test
  func 临时通知到期后自动关闭() async {
    let center = AppNotificationCenter(
      defaultDuration: 0.02,
      minimumDuration: 0.01,
      maximumDuration: 1
    )

    center.show(title: "短通知")
    #expect(center.current != nil)
    try? await Task.sleep(for: .milliseconds(80))
    #expect(center.current == nil)
  }

  @Test
  func 单宿主注册后成为唯一活跃宿主并在注销后清空() {
    let center = AppNotificationCenter()
    let rootHost = UUID()
    let unknownHost = UUID()

    #expect(center.activeToastHostID == nil)
    #expect(!center.isActiveToastHost(rootHost))

    center.registerToastHost(rootHost)
    #expect(center.activeToastHostID == rootHost)
    #expect(center.isActiveToastHost(rootHost))
    #expect(!center.isActiveToastHost(unknownHost))

    // 清空通知队列不应影响已挂载的宿主栈。
    center.show(title: "已复制")
    center.clearAll()
    #expect(center.current == nil)
    #expect(center.isActiveToastHost(rootHost))

    center.unregisterToastHost(rootHost)
    #expect(center.activeToastHostID == nil)
    #expect(!center.isActiveToastHost(rootHost))
  }

  @Test
  func 双层与三层嵌套弹窗仅栈顶宿主活跃且关闭后逐层回落() {
    let center = AppNotificationCenter()
    let rootHost = UUID()
    let sheetHost = UUID()
    let nestedSheetHost = UUID()

    center.registerToastHost(rootHost)
    #expect(center.isActiveToastHost(rootHost))

    // 打开一层半屏 / FormSheet 弹窗
    center.registerToastHost(sheetHost)
    #expect(!center.isActiveToastHost(rootHost))
    #expect(center.isActiveToastHost(sheetHost))
    #expect(center.activeToastHostID == sheetHost)

    // 再叠加嵌套子弹窗（如导出原文预览或日志弹窗）
    center.registerToastHost(nestedSheetHost)
    #expect(!center.isActiveToastHost(rootHost))
    #expect(!center.isActiveToastHost(sheetHost))
    #expect(center.isActiveToastHost(nestedSheetHost))
    #expect(center.activeToastHostID == nestedSheetHost)

    // 关闭最顶层弹窗，自动回落到父弹窗
    center.unregisterToastHost(nestedSheetHost)
    #expect(!center.isActiveToastHost(rootHost))
    #expect(center.isActiveToastHost(sheetHost))
    #expect(!center.isActiveToastHost(nestedSheetHost))
    #expect(center.activeToastHostID == sheetHost)

    // 关闭父弹窗，自动回落到 RootView
    center.unregisterToastHost(sheetHost)
    #expect(center.isActiveToastHost(rootHost))
    #expect(!center.isActiveToastHost(sheetHost))
    #expect(center.activeToastHostID == rootHost)
  }

  @Test
  func 重复注册会幂等置顶且注销不存在或中间宿主安全无副作用() {
    let center = AppNotificationCenter()
    let rootHost = UUID()
    let firstSheetHost = UUID()
    let secondSheetHost = UUID()
    let ghostHost = UUID()

    // 空栈注销不存在 ID 安全无副作用
    center.unregisterToastHost(ghostHost)
    #expect(center.activeToastHostID == nil)

    center.registerToastHost(rootHost)
    center.registerToastHost(firstSheetHost)
    center.registerToastHost(secondSheetHost)

    // 重复注册当前栈顶保持幂等
    center.registerToastHost(secondSheetHost)
    #expect(center.isActiveToastHost(secondSheetHost))

    // 重复注册旧宿主会将其置顶且不产生重复栈项
    center.registerToastHost(firstSheetHost)
    #expect(center.isActiveToastHost(firstSheetHost))
    #expect(!center.isActiveToastHost(secondSheetHost))

    // 注销不存在的 ID 不影响当前栈顶
    center.unregisterToastHost(ghostHost)
    #expect(center.isActiveToastHost(firstSheetHost))

    // 异常情况下中间层先注销，不影响当前栈顶；栈顶注销后直接回落到剩余父宿主
    center.unregisterToastHost(secondSheetHost)
    #expect(center.isActiveToastHost(firstSheetHost))

    center.unregisterToastHost(firstSheetHost)
    #expect(center.isActiveToastHost(rootHost))

    // 再次注销已移除的宿主保持安全无副作用
    center.unregisterToastHost(firstSheetHost)
    #expect(center.isActiveToastHost(rootHost))
  }
}
