import SwiftUI
import UIKit

/// 缓存与日志配置页（Grouped Desk + 键盘完成条 + 底部统一保存托盘）。
struct CacheSettingsView: View {
  @Environment(AppState.self) private var appState
  let store: SettingsStore

  @State private var draft = SettingsDraft()
  @State private var showsClearConfirmation = false

  var body: some View {
    Form {
      Section {
        numberFieldRow(
          L10n.tr("缓存阈值（字节）"),
          placeholder: "1048576",
          text: $draft.cacheThreshold
        )
        numberFieldRow(
          L10n.tr("资源缓存 TTL（毫秒）"),
          placeholder: "300000",
          text: $draft.resourceCacheTTL
        )
        numberFieldRow(
          L10n.tr("响应头缓存 TTL（毫秒）"),
          placeholder: "300000",
          text: $draft.headersCacheTTL
        )
        numberFieldRow(
          L10n.tr("脚本缓存 TTL（毫秒）"),
          placeholder: "300000",
          text: $draft.scriptCacheTTL
        )
      } header: {
        Text(L10n.tr("缓存参数"))
      }

      Section {
        numberFieldRow(L10n.tr("最大持久日志条数"), placeholder: "1000", text: $draft.logsMaxCount)
      } header: {
        Text(L10n.tr("日志持久化"))
      } footer: {
        FormFootnoteMark {
          Text(L10n.tr("设置为 0 将禁用后端持久日志。"))
        }
      }

      Section {
        FormDestructiveRow(title: Text(L10n.tr("刷新 Artifact Store 并清理缓存"))) {
          dismissKeyboard()
          showsClearConfirmation = true
        }
      } footer: {
        FormFootnoteMark {
          Text(L10n.tr("清理后，下一次订阅预览或拉取将重新请求远程资源并重新计算。"))
        }
      }
    }
    .deskForm()
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle(L10n.tr("缓存与日志配置"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button(L10n.tr("完成")) {
          dismissKeyboard()
        }
        .fontWeight(.medium)
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      bottomSaveTray
    }
    .task {
      draft = store.draft
    }
    .sheet(isPresented: $showsClearConfirmation) {
      SubStoreConfirmSheet.destructive(
        title: L10n.tr("清理后端缓存"),
        headingIcon: "sparkles",
        subject: SubStoreConfirmSheet.Subject(
          icon: "internaldrive",
          name: L10n.tr("Artifact Store 与运行时缓存"),
          meta: L10n.tr("资源、响应头与脚本缓存")
        ),
        reason: L10n.tr("Artifact Store 会刷新，资源、响应头和脚本缓存将被清空。"),
        confirmTitle: L10n.tr("清理"),
        confirmIcon: "trash"
      ) {
        Task {
          if await store.refreshCache() {
            await appState.refreshEnvironmentSilently(force: true)
          }
        }
      }
    }
  }

  private func numberFieldRow(
    _ title: String,
    placeholder: String,
    text: Binding<String>
  ) -> some View {
    HStack {
      Text(verbatim: title)
        .foregroundStyle(SubStorePalette.ink)
      Spacer()
      TextField(placeholder, text: text)
        .keyboardType(.numberPad)
        .multilineTextAlignment(.trailing)
        .monospacedDigit()
        .frame(maxWidth: 130)
    }
  }

  private var bottomSaveTray: some View {
    FormBottomActionBar {
      Button {
        dismissKeyboard()
        Task { _ = await store.saveCache(draft) }
      } label: {
        if isSubmitting {
          ProgressView()
            .tint(SubStorePalette.primaryInk)
        } else {
          Label(L10n.tr("保存缓存配置"), systemImage: "checkmark")
        }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(!draft.isCacheValid || isSubmitting)
      .accessibilityIdentifier("保存缓存配置")
    }
  }

  private var isSubmitting: Bool {
    if case .submitting = store.writeState { return true }
    return false
  }

  private func dismissKeyboard() {
    UIApplication.shared.sendAction(
      #selector(UIResponder.resignFirstResponder),
      to: nil,
      from: nil,
      for: nil
    )
  }
}
