import SwiftUI
import UIKit

/// GitHub / Gist 后端高级配置页（Grouped Desk + 键盘完成条 + 底部统一保存托盘）。
struct GitHubSettingsView: View {
  let store: SettingsStore

  @State private var draft = SettingsDraft()
  @State private var showsAgeKeyHelper = false

  var body: some View {
    Form {
      Section {
        TextField(L10n.tr("GitHub／GitLab 用户名"), text: $draft.githubUser)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()

        SecureField("Gist Token", text: $draft.gistToken)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .accessibilityIdentifier("Gist Token")

        Picker(L10n.tr("上传编码方式"), selection: $draft.gistUpload) {
          ForEach(GistUploadMode.allCases) { mode in
            Text(mode.title).tag(mode)
          }
        }

        Picker(L10n.tr("下载 Token 策略"), selection: $draft.gistDownloadTokenStrategy) {
          ForEach(GistDownloadTokenStrategy.allCases) { strategy in
            Text(strategy.title).tag(strategy)
          }
        }
      } header: {
        Text(L10n.tr("账号与 Gist 同步"))
      }

      if draft.gistUpload == .age {
        Section {
          SecureField(L10n.tr("age 解密私钥（AGE-SECRET-KEY-…）"), text: $draft.ageSecretKey)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(SubStoreTypography.code)

          Button {
            showsAgeKeyHelper = true
          } label: {
            Label(L10n.tr("打开 age 密钥助手"), systemImage: "key.horizontal")
          }
          .buttonStyle(.secondary(.regular, fill: true))
          .accessibilityIdentifier("打开 age 密钥助手")
        } header: {
          Text(L10n.tr("age 加密同步"))
        } footer: {
          FormFootnoteMark {
            Text(L10n.tr("私钥仅同步至后端设置和本机系统钥匙串，不写入普通偏好或日志。"))
          }
        }
      }

      Section {
        TextField("GitHub API URL", text: $draft.githubApiURL)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .keyboardType(.URL)

        HStack {
          Text(L10n.tr("API 超时（毫秒）"))
            .foregroundStyle(SubStorePalette.ink)
          Spacer()
          TextField("15000", text: $draft.githubAPITimeout)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(maxWidth: 120)
        }

        HStack {
          Text(L10n.tr("Artifact 同步批次"))
            .foregroundStyle(SubStorePalette.ink)
          Spacer()
          TextField("5", text: $draft.artifactSyncBatchSize)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(maxWidth: 120)
        }

        TextField(L10n.tr("GitHub Proxy（可选）"), text: $draft.githubProxy)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .keyboardType(.URL)

        TextField(L10n.tr("Proxy 匹配正则（可选）"), text: $draft.githubProxyRegex)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .font(SubStoreTypography.code)
      } header: {
        Text(L10n.tr("GitHub 请求与代理"))
      }
    }
    .deskForm()
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle(L10n.tr("GitHub／Gist 配置"))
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
    .sheet(isPresented: $showsAgeKeyHelper) {
      AgeKeyHelperSheet(value: $draft.ageSecretKey, mode: .secretKey)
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
        Task { _ = await store.saveGitHub(draft) }
      } label: {
        if isSubmitting {
          ProgressView()
            .tint(SubStorePalette.primaryInk)
        } else {
          Label(L10n.tr("保存 GitHub／Gist 配置"), systemImage: "checkmark")
        }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(!draft.isGitHubValid || isSubmitting)
      .accessibilityIdentifier("保存 GitHub 配置")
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
