import SwiftUI
import UIKit

/// GitHub API 令牌配置与配额查询页（Grouped Desk 风格）：
/// - 说明匿名 60 次/小时 vs 令牌 5,000 次/小时配额差异与 ETag 零配额条件请求优化，直达 GitHub 创建页；
/// - 支持在「不使用（匿名）」「复用当前后端 GitHub Gist 令牌」「独立个人访问令牌」间切换；
/// - 支持明文显隐、系统剪贴板粘贴、保存并验证（写入系统钥匙串）、移除与实时 `/rate_limit` 配额查询。
struct AppGitHubTokenSettingsView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @Environment(AppState.self) private var appState
  @Environment(AppTabStores.self) private var tabStores
  @Environment(AppNotificationCenter.self) private var notifications

  var presentedInSheet = false
  var onDidUpdateTokenConfiguration: (@MainActor () -> Void)?

  @State private var tokenDraft = ""
  @State private var isTokenRevealed = false
  @State private var didChangeEffectiveConfiguration = false

  private var updateService: AppUpdateService { appState.updateService }

  private var isCheckingValidation: Bool {
    updateService.tokenValidationState == .checking
  }

  private var displayedRateLimit: (info: AppUpdateRateLimitInfo, login: String?)? {
    if case .verified(let result) = updateService.tokenValidationState {
      return (result.rateLimit, result.login)
    }
    if let cached = updateService.lastRateLimit {
      return (cached, cached.authenticatedLogin)
    }
    return nil
  }

  private var gistAvailability: AppUpdateGistTokenAvailability {
    // 观察当前后端与远端设置的内存变化，确保刚保存 Gist 配置后即时刷新状态。
    _ = appState.currentProfile?.id
    _ = tabStores.settings.loadState
    _ = tabStores.settings.writeState
    return updateService.currentGistTokenAvailability()
  }

  var body: some View {
    @Bindable var bindableUpdate = updateService

    Form {
      overviewSection
      tokenSourceSection(selection: $bindableUpdate.githubTokenSource)
      rateLimitSection
    }
    .deskForm()
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle(L10n.tr("GitHub API 令牌"))
    .navigationBarTitleDisplayMode(.inline)
    .accessibilityIdentifier("GitHub令牌配置页面")
    .toolbar {
      if presentedInSheet {
        ToolbarItem(placement: .confirmationAction) {
          Button(L10n.tr("完成")) {
            closeSheet()
          }
          .disabled(isCheckingValidation)
          .accessibilityIdentifier("完成GitHub令牌配置按钮")
        }
      }

      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button(L10n.tr("完成")) {
          dismissKeyboard()
        }
        .fontWeight(.medium)
      }
    }
    .onChange(of: updateService.githubTokenSource) { _, _ in
      didChangeEffectiveConfiguration = true
    }
    .onDisappear {
      if !presentedInSheet, didChangeEffectiveConfiguration {
        onDidUpdateTokenConfiguration?()
      }
    }
  }

  // MARK: - 顶部说明卡

  private var overviewSection: some View {
    Section {
      VStack(alignment: .leading, spacing: 10) {
        Text(
          L10n.tr(
            "未配置令牌时，GitHub API 按当前网络 IP 每小时共享 60 次请求（代理出口或共享网络容易触发限流）；配置个人访问令牌后可提升至每小时 5,000 次独享配额，且已内置 ETag 零配额条件请求优化。"
          )
        )
        .font(SubStoreTypography.facts)
        .foregroundStyle(SubStorePalette.ink2)
        .lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)

        Text(L10n.tr("只读公开仓库版本信息，创建令牌时无需勾选任何权限范围。"))
          .font(SubStoreTypography.pill)
          .foregroundStyle(SubStorePalette.ink3)
          .fixedSize(horizontal: false, vertical: true)

        Button {
          openURL(AppUpdateService.createTokenPageURL)
        } label: {
          Label(L10n.tr("在 GitHub 上创建令牌"), systemImage: "arrow.up.right.square")
        }
        .buttonStyle(.secondary(.regular, fill: true))
        .accessibilityIdentifier("在GitHub上创建令牌按钮")
      }
      .padding(.vertical, 4)
    } header: {
      Text(L10n.tr("配额说明"))
    }
  }

  // MARK: - 令牌来源切换

  private func tokenSourceSection(
    selection: Binding<AppUpdateGitHubTokenSource>
  ) -> some View {
    Section {
      SubStoreSegmented(
        selection: selection,
        options: AppUpdateGitHubTokenSource.allCases,
        small: true
      ) { option in
        Text(verbatim: option.title)
      }
      .accessibilityIdentifier("GitHub令牌来源分段选择")
      .padding(.vertical, 4)

      switch selection.wrappedValue {
      case .none:
        anonymousSourceDetail

      case .reuseGistToken:
        reuseGistSourceDetail

      case .custom:
        customTokenSourceDetail
      }
    } header: {
      Text(L10n.tr("令牌来源"))
    } footer: {
      if selection.wrappedValue == .custom {
        FormFootnoteMark {
          Text(
            L10n.tr(
              "支持 Classic PAT（ghp_）与 Fine-grained PAT（github_pat_）。令牌安全加密保存在系统钥匙串，严禁写入明文偏好、日志或诊断报告。"
            )
          )
        }
      }
    }
  }

  private var anonymousSourceDetail: some View {
    SubStoreBanner(tone: .neutral, systemImage: "globe") {
      Text(
        L10n.tr("当前以匿名方式检查更新（同网络 IP 每小时共享 60 次配额）。如遇限流，可随时切换为复用 Gist 令牌或独立个人访问令牌。")
      )
    }
    .padding(.vertical, 4)
  }

  @ViewBuilder
  private var reuseGistSourceDetail: some View {
    switch gistAvailability {
    case .available(_, let profileName):
      SubStoreBanner(tone: .ok, systemImage: "checkmark.circle.fill") {
        if let profileName, !profileName.isEmpty {
          Text(
            verbatim: L10n.tr(
              "已就绪 · 将安全复用后端「%@」的 GitHub Gist 令牌（从系统钥匙串读取）。",
              profileName
            )
          )
        } else {
          Text(L10n.tr("已就绪 · 将安全复用当前后端的 GitHub Gist 令牌（从系统钥匙串读取）。"))
        }
      }
      .padding(.vertical, 4)

    case .unsupportedPlatform(_, let profileName):
      VStack(alignment: .leading, spacing: 10) {
        SubStoreBanner(tone: .warn, systemImage: "exclamationmark.triangle.fill") {
          if let profileName, !profileName.isEmpty {
            Text(
              verbatim: L10n.tr(
                "后端「%@」当前使用 GitLab 同步，无法复用为 GitHub 令牌。系统已自动拦截，绝不会将 GitLab 令牌发送至 GitHub。",
                profileName
              )
            )
          } else {
            Text(L10n.tr("当前后端使用 GitLab 同步，无法复用为 GitHub 令牌。系统已自动拦截，绝不会将 GitLab 令牌发送至 GitHub。"))
          }
        }

        Button {
          updateService.githubTokenSource = .custom
        } label: {
          Label(L10n.tr("改用独立个人令牌"), systemImage: "key.horizontal")
        }
        .buttonStyle(.secondary(.regular, fill: true))
      }
      .padding(.vertical, 4)

    case .missingToken(let profileName):
      VStack(alignment: .leading, spacing: 10) {
        SubStoreBanner(tone: .warn, systemImage: "info.circle.fill") {
          if let profileName, !profileName.isEmpty {
            Text(
              verbatim: L10n.tr(
                "后端「%@」尚未配置 GitHub Gist 令牌，请前往「GitHub／Gist 配置」填写，或改用独立个人访问令牌。",
                profileName
              )
            )
          } else {
            Text(L10n.tr("当前后端尚未配置 GitHub Gist 令牌，请前往「GitHub／Gist 配置」填写，或改用独立个人访问令牌。"))
          }
        }

        Button {
          updateService.githubTokenSource = .custom
        } label: {
          Label(L10n.tr("改用独立个人令牌"), systemImage: "key.horizontal")
        }
        .buttonStyle(.secondary(.regular, fill: true))
      }
      .padding(.vertical, 4)

      if appState.currentProfile != nil {
        NavigationLink {
          GitHubSettingsView(store: tabStores.settings)
            .toolbarVisibility(.hidden, for: .tabBar)
        } label: {
          Label(L10n.tr("前往 GitHub／Gist 配置"), systemImage: "icloud.and.arrow.up")
        }
      }

    case .noActiveBackend:
      VStack(alignment: .leading, spacing: 10) {
        SubStoreBanner(tone: .neutral, systemImage: "server.rack") {
          Text(L10n.tr("当前尚未连接后端，无法读取后端的 GitHub Gist 令牌，建议改用独立个人访问令牌。"))
        }

        Button {
          updateService.githubTokenSource = .custom
        } label: {
          Label(L10n.tr("改用独立个人令牌"), systemImage: "key.horizontal")
        }
        .buttonStyle(.secondary(.regular, fill: true))
      }
      .padding(.vertical, 4)
    }
  }

  @ViewBuilder
  private var customTokenSourceDetail: some View {
    if updateService.hasCustomGitHubToken {
      HStack(spacing: 8) {
        if let login = updateService.customTokenLogin, !login.isEmpty {
          StatusPill(
            L10n.tr("已保存 · @%@", login),
            tone: .ok,
            systemImage: "checkmark.shield.fill"
          )
        } else {
          StatusPill(
            L10n.tr("已加密保存至系统钥匙串"),
            tone: .ok,
            systemImage: "checkmark.shield.fill"
          )
        }

        Spacer(minLength: 8)

        Button(role: .destructive) {
          removeCustomToken()
        } label: {
          Label(L10n.tr("移除"), systemImage: "trash")
        }
        .buttonStyle(.danger(.small))
        .disabled(isCheckingValidation)
        .accessibilityIdentifier("移除独立GitHub令牌按钮")
      }
      .padding(.vertical, 2)
    }

    HStack(spacing: 8) {
      Group {
        if isTokenRevealed {
          TextField(
            L10n.tr("粘贴 GitHub 个人访问令牌（ghp_… / github_pat_…）"),
            text: $tokenDraft
          )
        } else {
          SecureField(
            L10n.tr("粘贴 GitHub 个人访问令牌（ghp_… / github_pat_…）"),
            text: $tokenDraft
          )
        }
      }
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .font(SubStoreTypography.code)
      .accessibilityIdentifier("独立GitHub令牌输入框")

      Button {
        isTokenRevealed.toggle()
      } label: {
        Image(systemName: isTokenRevealed ? "eye.slash" : "eye")
          .font(SubStoreTypography.icon(15, .medium))
          .foregroundStyle(SubStorePalette.ink2)
          .frame(width: 32, height: 32)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(isTokenRevealed ? L10n.tr("隐藏令牌") : L10n.tr("显示令牌"))

      Button {
        pasteTokenFromClipboard()
      } label: {
        Image(systemName: "doc.on.clipboard")
          .font(SubStoreTypography.icon(15, .medium))
          .foregroundStyle(SubStorePalette.ink2)
          .frame(width: 32, height: 32)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(L10n.tr("从剪贴板粘贴令牌"))
    }

    Button {
      dismissKeyboard()
      Task { await saveAndVerifyCustomToken() }
    } label: {
      if isCheckingValidation {
        HStack(spacing: 6) {
          ProgressView()
            .controlSize(.small)
          Text(L10n.tr("验证中…"))
        }
      } else {
        Label(L10n.tr("保存并验证"), systemImage: "checkmark.shield")
      }
    }
    .buttonStyle(.primary(.regular, fill: true))
    .disabled(
      isCheckingValidation
        || tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    )
    .accessibilityIdentifier("保存并验证GitHub令牌按钮")
    .padding(.vertical, 4)
  }

  // MARK: - 实时配额查询

  private var rateLimitSection: some View {
    Section {
      Button {
        dismissKeyboard()
        Task { _ = await updateService.fetchCurrentRateLimit() }
      } label: {
        if isCheckingValidation {
          HStack(spacing: 6) {
            ProgressView()
              .controlSize(.small)
            Text(L10n.tr("查询中…"))
          }
        } else {
          Label(L10n.tr("查看当前配额"), systemImage: "gauge.with.dots.needle.50percent")
        }
      }
      .buttonStyle(.secondary(.regular, fill: true))
      .disabled(isCheckingValidation)
      .accessibilityIdentifier("查看当前GitHub配额按钮")
      .padding(.vertical, 4)

      if case .failed(let message) = updateService.tokenValidationState {
        SubStoreBanner(tone: .bad, systemImage: "exclamationmark.triangle.fill") {
          Text(verbatim: message)
        }
        .padding(.vertical, 4)
      }

      if let snapshot = displayedRateLimit {
        rateLimitDetailCard(info: snapshot.info, login: snapshot.login)
      } else if !isCheckingValidation {
        Text(L10n.tr("点击「查看当前配额」查看当前验证身份、本小时剩余额度与重置时间。"))
          .font(SubStoreTypography.facts)
          .foregroundStyle(SubStorePalette.ink3)
          .fixedSize(horizontal: false, vertical: true)
      }
    } header: {
      Text(L10n.tr("API 配额状态"))
    } footer: {
      FormFootnoteMark {
        Text(L10n.tr("调用 GitHub /rate_limit 接口验证当前身份与配额余量，不消耗核心配额。"))
      }
    }
  }

  private func rateLimitDetailCard(
    info: AppUpdateRateLimitInfo,
    login: String?
  ) -> some View {
    let ratio =
      info.limit > 0
      ? min(max(Double(info.remaining) / Double(info.limit), 0), 1)
      : 0
    let quotaTone: SubStoreTone =
      if info.remaining == 0 {
        .bad
      } else if ratio < 0.15 {
        .warn
      } else {
        .ok
      }

    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        if let login, !login.isEmpty {
          StatusPill(
            L10n.tr("已登录为 @%@", login),
            tone: .ok,
            systemImage: "person.crop.circle.badge.checkmark"
          )
        } else if info.usedToken {
          StatusPill(
            L10n.tr("令牌有效"),
            tone: .ok,
            systemImage: "checkmark.seal.fill"
          )
        } else {
          StatusPill(
            L10n.tr("匿名访问"),
            tone: .neutral,
            systemImage: "globe"
          )
        }

        Spacer(minLength: 8)

        StatusPill(
          L10n.tr("剩余 %lld / %lld", Int64(info.remaining), Int64(info.limit)),
          tone: quotaTone
        )
      }

      ProgressView(value: ratio, total: 1)
        .tint(quotaTone.ink)

      if let resetAt = info.resetAt {
        Text(
          verbatim: L10n.tr(
            "配额重置时间：%@",
            AppUpdateService.formattedResetTime(resetAt)
          )
        )
        .font(SubStoreTypography.facts)
        .monospacedDigit()
        .foregroundStyle(SubStorePalette.ink2)
      }

      if info.usedToken && (login == nil || login?.isEmpty == true) {
        Text(L10n.tr("细粒度令牌无用户信息权限，不影响更新检查。"))
          .font(SubStoreTypography.pill)
          .foregroundStyle(SubStorePalette.ink3)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.vertical, 6)
  }

  // MARK: - 交互操作

  private func saveAndVerifyCustomToken() async {
    let result = await updateService.saveAndVerifyCustomToken(tokenDraft)
    if case .verified(let verified) = result {
      tokenDraft = ""
      isTokenRevealed = false
      didChangeEffectiveConfiguration = true
      let toastTitle: String
      if let login = verified.login, !login.isEmpty {
        toastTitle = L10n.tr("已保存并验证 GitHub 令牌（@%@）", login)
      } else {
        toastTitle = L10n.tr("已保存并验证独立 GitHub 令牌")
      }
      notifications.show(
        title: toastTitle,
        kind: .success,
        channel: "update.githubToken"
      )
    }
  }

  private func removeCustomToken() {
    if updateService.removeCustomGitHubToken() {
      tokenDraft = ""
      didChangeEffectiveConfiguration = true
      notifications.show(
        title: L10n.tr("已移除独立 GitHub 令牌"),
        kind: .success,
        channel: "update.githubToken"
      )
    }
  }

  private func pasteTokenFromClipboard() {
    guard
      let content = UIPasteboard.general.string?
        .trimmingCharacters(in: .whitespacesAndNewlines),
      !content.isEmpty
    else {
      notifications.show(
        title: L10n.tr("剪贴板中没有可用的文本"),
        kind: .information,
        channel: "update.githubToken"
      )
      return
    }
    tokenDraft = content
  }

  private func closeSheet() {
    let shouldNotify = didChangeEffectiveConfiguration
    dismiss()
    if shouldNotify {
      onDidUpdateTokenConfiguration?()
    }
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
