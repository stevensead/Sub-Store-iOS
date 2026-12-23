import SwiftUI

struct AppCommands: Commands {
  let coordinator: NavigationCoordinator
  let preferences: AppPreferences

  private func menuText(_ localizedTitle: String) -> Text {
    let _ = preferences.languageRevision
    return Text(verbatim: localizedTitle)
  }

  var body: some Commands {
    let _ = preferences.languageRevision

    CommandMenu(Text(verbatim: L10n.tr("导航"))) {
      Button {
        coordinator.select(.subscriptions)
      } label: {
        menuText(L10n.tr("订阅"))
      }
      .keyboardShortcut("1", modifiers: .command)
      Button {
        coordinator.select(.files)
      } label: {
        menuText(L10n.tr("文件"))
      }
      .keyboardShortcut("2", modifiers: .command)
      Button {
        coordinator.select(.sync)
      } label: {
        menuText(L10n.tr("同步"))
      }
      .keyboardShortcut("3", modifiers: .command)
      Button {
        coordinator.select(.shares)
      } label: {
        menuText(L10n.tr("分享"))
      }
      .keyboardShortcut("4", modifiers: .command)
      Button {
        coordinator.select(.archives)
      } label: {
        menuText(L10n.tr("归档"))
      }
      .keyboardShortcut("5", modifiers: .command)
      Divider()
      Button {
        coordinator.select(.settings)
      } label: {
        menuText(L10n.tr("设置"))
      }
      .keyboardShortcut("6", modifiers: .command)
    }

    CommandGroup(replacing: .newItem) {
      Button {
        coordinator.send(.create)
      } label: {
        menuText(L10n.tr("新建资源"))
      }
      .keyboardShortcut("n", modifiers: .command)
    }

    CommandGroup(after: .toolbar) {
      Button {
        coordinator.send(.refresh)
      } label: {
        menuText(L10n.tr("刷新当前页面"))
      }
      .keyboardShortcut("r", modifiers: .command)
    }
  }
}
