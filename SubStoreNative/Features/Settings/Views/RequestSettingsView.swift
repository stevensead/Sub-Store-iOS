import SwiftUI
import UIKit

/// 请求与后端并发配置页（Grouped Desk + 键盘完成条 + 底部统一保存托盘）。
struct RequestSettingsView: View {
  let store: SettingsStore

  @State private var draft = SettingsDraft()

  var body: some View {
    Form {
      Section {
        TextField(L10n.tr("默认代理／策略（可选）"), text: $draft.defaultProxy)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()

        TextField(L10n.tr("默认 User-Agent（可选）"), text: $draft.defaultUserAgent)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()

        TextField(L10n.tr("默认流量 User-Agent（可选）"), text: $draft.defaultFlowUserAgent)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()

        HStack {
          Text(L10n.tr("默认超时（毫秒）"))
            .foregroundStyle(SubStorePalette.ink)
          Spacer()
          TextField("15000", text: $draft.defaultTimeout)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(maxWidth: 120)
        }
      } header: {
        Text(L10n.tr("默认网络参数"))
      }

      Section {
        HStack {
          Text(L10n.tr("最大并发数"))
            .foregroundStyle(SubStorePalette.ink)
          Spacer()
          TextField("6", text: $draft.backendRequestConcurrency)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(maxWidth: 120)
        }

        HStack {
          Text(L10n.tr("并发等待时间（毫秒）"))
            .foregroundStyle(SubStorePalette.ink)
          Spacer()
          TextField("0", text: $draft.backendRequestConcurrencyWaitTime)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(maxWidth: 120)
        }
      } header: {
        Text(L10n.tr("后端并发控制"))
      } footer: {
        FormFootnoteMark {
          Text(L10n.tr("并发数必须为正整数，等待时间可以为 0。"))
        }
      }
    }
    .deskForm()
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle(L10n.tr("请求配置"))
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
  }

  private var bottomSaveTray: some View {
    FormBottomActionBar {
      Button {
        dismissKeyboard()
        Task { _ = await store.saveRequest(draft) }
      } label: {
        if isSubmitting {
          ProgressView()
            .tint(SubStorePalette.primaryInk)
        } else {
          Label(L10n.tr("保存请求配置"), systemImage: "checkmark")
        }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(!draft.isRequestValid || isSubmitting)
      .accessibilityIdentifier("保存请求配置")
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
