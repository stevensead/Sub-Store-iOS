import SwiftUI

struct AppCommands: Commands {
  let coordinator: NavigationCoordinator

  var body: some Commands {
    CommandMenu("导航") {
      Button("订阅") { coordinator.select(.subscriptions) }
        .keyboardShortcut("1", modifiers: .command)
      Button("文件") { coordinator.select(.files) }
        .keyboardShortcut("2", modifiers: .command)
      Button("同步") { coordinator.select(.sync) }
        .keyboardShortcut("3", modifiers: .command)
      Button("分享") { coordinator.select(.shares) }
        .keyboardShortcut("4", modifiers: .command)
      Button("归档") { coordinator.select(.archives) }
        .keyboardShortcut("5", modifiers: .command)
      Divider()
      Button("设置") {
        coordinator.select(.settings)
      }
      .keyboardShortcut("6", modifiers: .command)
    }

    CommandGroup(replacing: .newItem) {
      Button("新建资源") {
        coordinator.send(.create)
      }
      .keyboardShortcut("n", modifiers: .command)
    }

    CommandGroup(after: .toolbar) {
      Button("刷新当前页面") {
        coordinator.send(.refresh)
      }
      .keyboardShortcut("r", modifiers: .command)
    }
  }

}
