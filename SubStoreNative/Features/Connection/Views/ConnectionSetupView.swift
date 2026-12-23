import SwiftUI
import UIKit

/// 首次启动与新增后端连接配置页（Grouped Desk 风格 + Magic Path 实时解析预览卡 + 统一按钮样式 + 键盘完成条）。
struct ConnectionSetupView: View {
  enum Mode: Equatable, Sendable {
    case onboarding
    case addBackend
  }

  let mode: Mode
  let onConnected: ((BackendProfile) -> Void)?

  @Environment(\.dismiss) private var dismiss
  @Environment(AppState.self) private var appState
  @Environment(NavigationCoordinator.self) private var coordinator
  @Environment(AppNotificationCenter.self) private var notifications

  @State private var customName = ""
  @State private var address = ""
  @State private var importedShareBaseURL = ""
  @State private var isAdding = false
  @State private var localErrorMessage: String?
  @State private var addTask: Task<Void, Never>?

  init(
    mode: Mode = .onboarding,
    onConnected: ((BackendProfile) -> Void)? = nil
  ) {
    self.mode = mode
    self.onConnected = onConnected
  }

  private var isAddBackendMode: Bool {
    mode == .addBackend
  }

  private var showsAddBackendCopy: Bool {
    isAddBackendMode || appState.currentProfile != nil
  }

  private var canReturnToExistingBackend: Bool {
    isAddBackendMode || appState.currentProfile != nil || !appState.profiles.isEmpty
  }

  private var isConnecting: Bool {
    isAddBackendMode ? isAdding : appState.phase == .connecting
  }

  private var activeErrorMessage: String? {
    if isAddBackendMode {
      return localErrorMessage
    }
    if case .failed(let message) = appState.phase {
      return message
    }
    return nil
  }

  var body: some View {
    NavigationStack {
      Form {
        // 欢迎头部
        Section {
          HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
              Text(showsAddBackendCopy ? L10n.tr("添加新后端") : L10n.tr("后端连接配置"))
                .font(SubStoreTypography.hello)
                .foregroundStyle(SubStorePalette.ink)
              Text(
                showsAddBackendCopy
                  ? L10n.tr("输入自建或官方 Sub-Store 后端地址，支持 Magic Path 自动解析，可随时取消返回当前后端。")
                  : L10n.tr("输入自建或官方 Sub-Store 后端地址，支持 Magic Path 自动解析。")
              )
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.ink3)
            }
            if !showsAddBackendCopy {
              Spacer(minLength: 8)
              LanguagePickerButton(style: .compact)
            }
          }
          .padding(.vertical, 4)
          .formBareRow()
        }

        // 输入与格式提示
        Section {
          TextField(L10n.tr("后端名称（可选，默认使用域名）"), text: $customName)
            .font(SubStoreTypography.body)
            .autocorrectionDisabled()
            .disabled(isConnecting)
            .submitLabel(.next)
            .accessibilityIdentifier("后端名称输入")

          TextField(L10n.tr("请输入后端路径或地址"), text: $address)
            .font(SubStoreTypography.body)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
            .disabled(isConnecting)
            .submitLabel(.go)
            .onSubmit(connect)
            .accessibilityIdentifier("请输入后端路径或地址")

          VStack(alignment: .leading, spacing: 4) {
            Text(L10n.tr("支持以下格式："))
              .font(SubStoreTypography.facts.weight(.semibold))
              .foregroundStyle(SubStorePalette.ink2)
            Text(L10n.tr("• 路径前缀（/path）\n• 主机与路径（host:port/path）\n• 完整地址（https://host:port/path）"))
              .font(SubStoreTypography.pill)
              .foregroundStyle(SubStorePalette.ink3)
          }
          .padding(.vertical, 2)
        } header: {
          Text(L10n.tr("后端地址"))
        }

        // 实时解析预览卡
        if let preview = magicPathPreview {
          Section {
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Label(L10n.tr("实时预览"), systemImage: "wand.and.sparkles")
                  .font(SubStoreTypography.section)
                  .foregroundStyle(SubStorePalette.ink)
                Spacer()
                KindTag(verbatim: preview.type.title)
                  .accessibilityIdentifier("Magic Path 输入类型")
              }

              Text(verbatim: preview.url.absoluteString)
                .font(SubStoreTypography.code)
                .foregroundStyle(SubStorePalette.ink)
                .textSelection(.enabled)
                .accessibilityIdentifier("Magic Path 预览地址")

              if preview.usesInsecureHTTP {
                SubStoreBanner(tone: .warn, systemImage: "lock.open") {
                  Text(L10n.tr("主机与端口格式按 Web 兼容规则使用 HTTP，仅适合受信任的局域网或内网环境。"))
                }
              }
            }
            .padding(.vertical, 4)
          }
        } else if let inputError {
          Section {
            SubStoreBanner(tone: .bad, systemImage: "exclamationmark.triangle.fill") {
              Text(verbatim: inputError)
                .accessibilityIdentifier("Magic Path 输入错误")
            }
            .formBareRow()
          }
        }

        if !importedShareBaseURL.isEmpty {
          Section {
            SubStoreBanner(tone: .blue, systemImage: "link") {
              Text(verbatim: L10n.tr("已从导入链接读取独立分享地址：%@", importedShareBaseURL))
            }
            .formBareRow()
          }
        }

        if let message = activeErrorMessage {
          Section {
            VStack(alignment: .leading, spacing: 10) {
              SubStoreBanner(tone: .bad, systemImage: "exclamationmark.triangle.fill") {
                Text(verbatim: message)
                  .accessibilityIdentifier("connection-error")
              }

              if !isAddBackendMode, appState.currentProfile != nil {
                Button {
                  appState.retry()
                } label: {
                  Label(L10n.tr("重试当前后端"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.secondary(.regular, fill: true))
              }
            }
            .formBareRow()
          }
        }

        if !isAddBackendMode, let warning = appState.securityWarning {
          Section {
            SubStoreBanner(tone: .warn, systemImage: "lock.open.trianglebadge.exclamationmark") {
              Text(verbatim: warning)
            }
            .formBareRow()
          }
        }

        if isConnecting {
          Section {
            HStack(spacing: 10) {
              ProgressView()
                .controlSize(.small)
              Text(L10n.tr("正在验证后端连通性…"))
                .font(SubStoreTypography.facts)
                .foregroundStyle(SubStorePalette.ink2)
              Spacer()
              Button(L10n.tr("取消")) {
                cancelInFlightConnection()
              }
              .buttonStyle(.quiet(.small))
            }
            .accessibilityIdentifier("connection-progress")
          }
        }

        // 主次操作按钮
        Section {
          VStack(spacing: 10) {
            Button {
              connect()
            } label: {
              if isConnecting {
                ProgressView()
                  .tint(SubStorePalette.primaryInk)
              } else {
                Label(L10n.tr("连接"), systemImage: "arrow.right.circle.fill")
              }
            }
            .buttonStyle(.primary(.large, fill: true))
            .disabled(magicPathPreview == nil || isConnecting)
            .accessibilityIdentifier("连接")

            if canReturnToExistingBackend {
              Button(L10n.tr("取消")) {
                handleCancel()
              }
              .buttonStyle(.secondary(.large, fill: true))
              .accessibilityIdentifier("取消添加后端")
            }
          }
          .formBareRow()
        }

        // 安全提醒与文档链接
        Section {
          SubStoreBanner(tone: .neutral, systemImage: "shield.lefthalf.filled") {
            Text(L10n.tr("你可以稍后在「设置 → 后端管理」中继续添加或切换后端。管理接口无统一鉴权，请勿直接暴露至公网。"))
          }
          .formBareRow(bottom: 12)

          if let guideURL = URL(string: "https://github.com/sub-store-org/Sub-Store") {
            Link(destination: guideURL) {
              HStack {
                Text(L10n.tr("访问发布与部署指南"))
                  .foregroundStyle(SubStorePalette.ink)
                Spacer()
                Image(systemName: "arrow.up.right")
                  .font(SubStoreTypography.icon(13, .semibold))
                  .foregroundStyle(SubStorePalette.faint)
              }
            }
          }
          if let troubleshootingURL = URL(string: "https://telegram.me/zhetengsha/218") {
            Link(destination: troubleshootingURL) {
              HStack {
                Text(L10n.tr("查看 Magic Path 排查说明"))
                  .foregroundStyle(SubStorePalette.ink)
                Spacer()
                Image(systemName: "arrow.up.right")
                  .font(SubStoreTypography.icon(13, .semibold))
                  .foregroundStyle(SubStorePalette.faint)
              }
            }
            .accessibilityIdentifier("Magic Path 排查说明")
          }
        } header: {
          Text(L10n.tr("帮助与安全"))
        }
      }
      .deskForm()
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle(showsAddBackendCopy ? L10n.tr("添加新后端") : L10n.tr("后端连接配置"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar(canReturnToExistingBackend ? .visible : .hidden, for: .navigationBar)
      .toolbar {
        if canReturnToExistingBackend {
          ToolbarItem(placement: .cancellationAction) {
            Button(isAddBackendMode ? L10n.tr("取消") : L10n.tr("返回")) {
              handleCancel()
            }
            .accessibilityIdentifier(isAddBackendMode ? "导航栏取消添加后端" : "返回当前后端")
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
    }
    .onAppear {
      if !isAddBackendMode {
        applyPendingLink()
      }
    }
    .onChange(of: coordinator.target) { _, _ in
      if !isAddBackendMode {
        applyPendingLink()
      }
    }
    .onDisappear {
      addTask?.cancel()
      addTask = nil
    }
  }

  private var magicPathPreview: MagicPathPreview? {
    try? MagicPathContract.preview(for: address)
  }

  private var inputError: String? {
    guard !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    do {
      _ = try MagicPathContract.preview(for: address)
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  private func connect() {
    dismissKeyboard()
    guard let preview = magicPathPreview else { return }

    if isAddBackendMode {
      addTask?.cancel()
      localErrorMessage = nil
      isAdding = true
      let targetAddress = preview.url.absoluteString
      let targetName = customName
      let shareBase = importedShareBaseURL
      addTask = Task { @MainActor in
        do {
          let profile = try await appState.addAndConnectBackend(
            address: targetAddress,
            name: targetName,
            shareBaseAddress: shareBase
          )
          isAdding = false
          addTask = nil
          notifications.show(
            title: L10n.tr("已添加并切换至 %@", profile.name),
            kind: .success,
            channel: "backend.add"
          )
          onConnected?(profile)
          dismiss()
        } catch let error as NetworkError where error == .canceled {
          isAdding = false
          addTask = nil
        } catch is CancellationError {
          isAdding = false
          addTask = nil
        } catch {
          isAdding = false
          addTask = nil
          localErrorMessage = error.localizedDescription
        }
      }
      return
    }

    appState.connect(
      address: preview.url.absoluteString,
      name: customName,
      shareBaseAddress: importedShareBaseURL
    )
  }

  private func cancelInFlightConnection() {
    if isAddBackendMode {
      addTask?.cancel()
      addTask = nil
      isAdding = false
    } else {
      appState.cancelConnection()
    }
  }

  private func handleCancel() {
    dismissKeyboard()
    if isAddBackendMode {
      addTask?.cancel()
      addTask = nil
      isAdding = false
      dismiss()
    } else {
      appState.dismissConnectionSetup()
    }
  }

  private func applyPendingLink() {
    guard
      case .connect(let api, let magicPath, let shareBaseURL, let sourceOrigin) =
        coordinator.target
    else { return }

    if let api, !api.isEmpty {
      address = api
    } else if let magicPath, !magicPath.isEmpty {
      let normalizedPath = magicPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
      if let sourceOrigin {
        address = sourceOrigin.appending(path: normalizedPath).absoluteString
      } else {
        address = "/\(normalizedPath)"
      }
    }
    importedShareBaseURL = shareBaseURL ?? ""
    coordinator.consumeTarget {
      if case .connect = $0 { return true }
      return false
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
