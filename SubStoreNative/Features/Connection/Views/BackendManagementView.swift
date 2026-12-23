import SwiftUI
import UIKit

/// 后端管理页（Grouped Desk 风格，彻底清除局部不消失 `AppBanner`，统一走底部全局 Toast）。
struct BackendManagementView: View {
  var presentedInSheet = false

  @Environment(AppState.self) private var appState
  @Environment(AppNotificationCenter.self) private var notifications
  @State private var editingProfile: BackendProfile?
  @State private var pendingDeletion: BackendProfile?
  @State private var showsAddBackendSheet = false
  @State private var shouldDismissOuterSheetAfterAdd = false

  var body: some View {
    Form {
      Section {
        if appState.profiles.isEmpty {
          EmptyStateCard(
            systemImage: "server.rack",
            title: L10n.tr("暂无已保存后端"),
            message: L10n.tr("添加官方或自建 Sub-Store 后端以开始管理订阅、文件与同步。"),
            tone: .blue,
            actionTitle: L10n.tr("添加后端"),
            actionSystemImage: "plus"
          ) {
            showsAddBackendSheet = true
          }
          .formBareRow()
        } else {
          ForEach(appState.profiles) { profile in
            let isCurrent = appState.currentProfile?.id == profile.id
            let isSwitchingTarget = appState.switchingProfileID == profile.id
            Button {
              selectBackend(profile)
            } label: {
              HStack(spacing: 12) {
                SubStoreTile(
                  systemImage: "server.rack",
                  tone: isCurrent ? .blue : .neutral,
                  size: .small
                )

                VStack(alignment: .leading, spacing: 3) {
                  HStack(spacing: 6) {
                    Text(verbatim: profile.name)
                      .font(SubStoreTypography.rowTitle)
                      .foregroundStyle(SubStorePalette.ink)
                      .lineLimit(1)
                    if isSwitchingTarget {
                      StatusPill(L10n.tr("切换中"), tone: .warn)
                    } else if isCurrent {
                      StatusPill(L10n.tr("当前"), tone: .ok)
                    }
                  }
                  Text(verbatim: profile.baseURL.absoluteString)
                    .font(SubStoreTypography.facts)
                    .foregroundStyle(SubStorePalette.ink3)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                Button {
                  editingProfile = profile
                } label: {
                  Image(systemName: "slider.horizontal.3")
                    .font(SubStoreTypography.icon(15, .medium))
                    .foregroundStyle(SubStorePalette.ink2)
                    .frame(width: 34, height: 34)
                    .background(SubStorePalette.subtle, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.tr("编辑 %@", profile.name))
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
              Button(L10n.tr("删除")) {
                pendingDeletion = profile
              }
              .tint(SubStorePalette.swipeDanger)
              Button(L10n.tr("编辑")) {
                editingProfile = profile
              }
              .tint(SubStorePalette.swipeControl)
            }
            .contextMenu {
              Button(L10n.tr("切换至此后端"), systemImage: "checkmark.circle") {
                selectBackend(profile)
              }
              Button(L10n.tr("编辑与测速"), systemImage: "pencil") {
                editingProfile = profile
              }
              Divider()
              Button(L10n.tr("删除后端"), systemImage: "trash", role: .destructive) {
                pendingDeletion = profile
              }
            }
          }
        }
      } header: {
        Text(L10n.tr("已保存的后端"))
      } footer: {
        FormFootnoteMark {
          Text(L10n.tr("后端地址与独立分享地址可能包含访问凭据，均安全存储在系统钥匙串中。"))
        }
      }

      if !appState.profiles.isEmpty {
        Section {
          Button {
            showsAddBackendSheet = true
          } label: {
            Label(L10n.tr("添加新后端"), systemImage: "plus")
          }
          .buttonStyle(.primary(.large, fill: true))
          .environment(\.subStoreGlassButtons, true)
          .formBareRow(top: 0, bottom: 0)
        }
      }
    }
    .deskForm()
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle(L10n.tr("后端管理"))
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: $editingProfile) { profile in
      BackendProfileEditor(profile: profile)
    }
    .sheet(item: $pendingDeletion) { profile in
      SubStoreConfirmSheet.destructive(
        title: L10n.tr("删除后端"),
        subject: SubStoreConfirmSheet.Subject(
          icon: profile.usesInsecureHTTP ? "network" : "server.rack",
          name: profile.name,
          meta: AppState.redactedHostSummary(for: profile.baseURL)
        ),
        reason: L10n.tr("仅删除本机保存的连接与钥匙串凭据，不影响远端服务器数据。"),
        confirmTitle: L10n.tr("确认删除")
      ) {
        appState.removeBackend(profile, notifications: notifications)
      }
    }
    .sheet(
      isPresented: $showsAddBackendSheet,
      onDismiss: {
        if shouldDismissOuterSheetAfterAdd {
          shouldDismissOuterSheetAfterAdd = false
          appState.backendMenu.showsBackendManagement = false
        }
      }
    ) {
      ConnectionSetupView(mode: .addBackend) { _ in
        if presentedInSheet {
          shouldDismissOuterSheetAfterAdd = true
        }
      }
      .tint(SubStorePalette.control)
      .subStoreSheet(desk: true)
    }
  }

  private func selectBackend(_ profile: BackendProfile) {
    let isAlreadyCurrent =
      appState.currentProfile?.id == profile.id
      && appState.phase == .connected
      && !appState.isSwitchingBackend
    if !isAlreadyCurrent {
      appState.switchBackend(to: profile, notifications: notifications)
    }
    if presentedInSheet {
      withAnimation(.snappy) {
        appState.backendMenu.showsBackendManagement = false
      }
    }
  }
}

private struct BackendProfileEditor: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(AppState.self) private var appState
  @Environment(AppNotificationCenter.self) private var notifications

  let profile: BackendProfile

  @State private var name: String
  @State private var address: String
  @State private var shareBaseAddress: String
  @State private var errorMessage: String?
  @State private var probeSucceeded: Bool?
  @State private var probeMessage: String?
  @State private var isTesting = false
  @State private var copyFeedbackTrigger = 0
  @State private var showsDeleteConfirmation = false

  init(profile: BackendProfile) {
    self.profile = profile
    _name = State(initialValue: profile.name)
    _address = State(initialValue: profile.baseURL.absoluteString)
    _shareBaseAddress = State(initialValue: profile.shareBaseURL?.absoluteString ?? "")
  }

  var body: some View {
    NavigationStack {
      Form {
        Section(L10n.tr("后端连接")) {
          TextField(L10n.tr("名称"), text: $name)
            .font(SubStoreTypography.body)
          TextField(L10n.tr("API 地址"), text: $address)
            .font(SubStoreTypography.body)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
        }

        Section {
          TextField(L10n.tr("独立分享地址（shareBaseUrl，可选）"), text: $shareBaseAddress)
            .font(SubStoreTypography.body)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
        } header: {
          Text(L10n.tr("分享域名"))
        } footer: {
          FormFootnoteMark {
            Text(L10n.tr("生成公开分享链接时优先使用独立分享地址；与 API 地址一样安全存储在系统钥匙串。"))
          }
        }

        Section {
          Button {
            dismissKeyboard()
            testConnection()
          } label: {
            if isTesting {
              HStack(spacing: 8) {
                ProgressView()
                  .controlSize(.small)
                Text(L10n.tr("正在探测后端环境…"))
              }
            } else {
              Label(L10n.tr("测试连通性"), systemImage: "bolt.horizontal.circle")
            }
          }
          .buttonStyle(.secondary(.large, fill: true))
          .environment(\.subStoreGlassButtons, true)
          .disabled(isTesting)
          .formBareRow(top: 0, bottom: 0)

          if let probeMessage {
            SubStoreBanner(
              tone: probeSucceeded == true ? .ok : .bad,
              systemImage: probeSucceeded == true
                ? "checkmark.circle.fill"
                : "exclamationmark.triangle.fill"
            ) {
              Text(verbatim: probeMessage)
            }
            .formBareRow()
          }
        } header: {
          Text(L10n.tr("连通性探测"))
        } footer: {
          FormFootnoteMark {
            Text(L10n.tr("仅探测环境状态，不会切换当前后端或保存表单。"))
          }
        }

        Section(L10n.tr("快速导出与导入链接")) {
          Text(verbatim: connectionLink.absoluteString)
            .font(SubStoreTypography.code)
            .foregroundStyle(SubStorePalette.ink3)
            .textSelection(.enabled)

          HStack(spacing: 10) {
            Button {
              copy(connectionLink.absoluteString, message: L10n.tr("连接链接已复制"))
            } label: {
              Label(L10n.tr("复制链接"), systemImage: "doc.on.doc")
            }
            .buttonStyle(.secondary(.regular, fill: true))

            ShareLink(item: connectionLink) {
              Label(L10n.tr("分享配置"), systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.primary(.regular, fill: true))
          }
          .padding(.vertical, 4)
        }

        Section {
          LabeledContent("Magic Path") {
            Text(verbatim: magicPathValue)
              .font(SubStoreTypography.code)
              .foregroundStyle(SubStorePalette.ink2)
              .accessibilityIdentifier("Magic Path 值")
          }
          Button {
            copy(magicPathValue, message: L10n.tr("Magic Path 已复制"))
          } label: {
            Label(L10n.tr("复制 Magic Path"), systemImage: "wand.and.sparkles")
          }
          ShareLink(item: magicPathLink) {
            Label(L10n.tr("分享 Magic Path 导入链接"), systemImage: "link.badge.plus")
          }
        } footer: {
          FormFootnoteMark {
            Text(L10n.tr("Magic Path 可表示官方路径前缀或自建后端的主机、端口与路径。"))
          }
        }

        if let errorMessage {
          Section {
            SubStoreBanner(tone: .bad, systemImage: "exclamationmark.triangle.fill") {
              Text(verbatim: errorMessage)
            }
            .formBareRow()
          }
        }

        Section {
          FormDestructiveRow(title: Text(L10n.tr("删除此后端"))) {
            dismissKeyboard()
            showsDeleteConfirmation = true
          }
          .accessibilityIdentifier("删除此后端")
        } footer: {
          FormFootnoteMark {
            Text(L10n.tr("仅删除本机保存的连接与钥匙串凭据，不影响远端服务器数据。"))
          }
        }
      }
      .deskForm()
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle(L10n.tr("编辑后端"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("取消")) { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(L10n.tr("保存")) {
            dismissKeyboard()
            errorMessage = appState.updateBackend(
              profile,
              name: name,
              address: address,
              shareBaseAddress: shareBaseAddress
            )
            if errorMessage == nil {
              notifications.show(
                title: L10n.tr("后端配置已更新"),
                kind: .success,
                channel: "backend.edit"
              )
              dismiss()
            }
          }
          .fontWeight(.semibold)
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
    .tint(SubStorePalette.control)
    .subStoreSheet(desk: true)
    .sensoryFeedback(.selection, trigger: copyFeedbackTrigger)
    .sheet(isPresented: $showsDeleteConfirmation) {
      SubStoreConfirmSheet.destructive(
        title: L10n.tr("删除后端"),
        subject: SubStoreConfirmSheet.Subject(
          icon: profile.usesInsecureHTTP ? "network" : "server.rack",
          name: profile.name,
          meta: AppState.redactedHostSummary(for: profile.baseURL)
        ),
        reason: L10n.tr("仅删除本机保存的连接与钥匙串凭据，不影响远端服务器数据。"),
        confirmTitle: L10n.tr("确认删除")
      ) {
        appState.removeBackend(profile, notifications: notifications)
        dismiss()
      }
    }
    .overlay(alignment: .bottom) {
      SubStoreToastHost(bottomPadding: 18)
    }
  }

  private var connectionLink: URL {
    var components = URLComponents()
    components.scheme = "substore"
    components.host = "connect"
    var items = [URLQueryItem(name: "api", value: address)]
    if !shareBaseAddress.isEmpty {
      items.append(URLQueryItem(name: "shareBaseUrl", value: shareBaseAddress))
    }
    components.queryItems = items
    return components.url ?? profile.baseURL
  }

  private var magicPathValue: String {
    (try? BackendProfile.magicPath(from: address)) ?? address
  }

  private var magicPathLink: URL {
    var components = URLComponents()
    components.scheme = "substore"
    components.host = "connect"
    var items = [URLQueryItem(name: "magicpath", value: magicPathValue)]
    if !shareBaseAddress.isEmpty {
      items.append(URLQueryItem(name: "shareBaseUrl", value: shareBaseAddress))
    }
    components.queryItems = items
    return components.url ?? connectionLink
  }

  private func testConnection() {
    isTesting = true
    probeMessage = nil
    probeSucceeded = nil
    Task {
      do {
        let candidate = BackendProfile(
          id: profile.id,
          name: name,
          baseURL: try BackendProfile.normalizedURL(from: address),
          shareBaseURL: nil,
          createdAt: profile.createdAt
        )
        switch await appState.testBackend(candidate) {
        case .succeeded(let environment):
          let version = environment.version.map { " v\($0)" } ?? ""
          probeSucceeded = true
          probeMessage = L10n.tr("连接成功：%@%@", environment.backend, version)
        case .failed(let message):
          probeSucceeded = false
          probeMessage = L10n.tr("连接失败：%@", message)
        }
      } catch {
        probeSucceeded = false
        probeMessage = L10n.tr("连接失败：%@", error.localizedDescription)
      }
      isTesting = false
    }
  }

  private func copy(_ value: String, message: String) {
    UIPasteboard.general.string = value
    copyFeedbackTrigger += 1
    notifications.show(title: message, kind: .success, channel: "backend.copy")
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
