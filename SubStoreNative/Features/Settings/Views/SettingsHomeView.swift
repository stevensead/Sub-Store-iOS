import SwiftUI

/// 设置中心首页（Grouped Desk 风格：`SubStoreTabTopBar` + `TabHello("设置")` + `DeskFormStyle` 5 大分组，零裸玻璃卡片与清背景 Hack）。
struct SettingsHomeView: View {
  enum StorageMode: String, CaseIterable, Identifiable {
    case gist
    case manual

    var id: Self { self }
    var title: String { self == .gist ? L10n.tr("Gist 同步") : L10n.tr("手动 JSON 备份") }
  }

  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(NavigationCoordinator.self) private var coordinator
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(ResourceSyncBus.self) private var syncBus
  @Environment(AppTabStores.self) private var tabStores

  private var store: SettingsStore { tabStores.settings }
  private var isTabActive: Bool { coordinator.isActive(logicalSection: .settings) }

  @State private var storageMode = StorageMode.gist
  @State private var sharedFile: SettingsSharedFile?
  @State private var showsImporter = false
  @State private var confirmSheet: SettingsConfirmSheet?
  @State private var rememberDownloadTokenStrategy = false
  @State private var pushedRoute: SettingsRoute?
  @State private var showsTagManagement = false
  @State private var showsAgeHelper = false
  @State private var showsIconLibrary = false
  @State private var browsedIconURL = ""

  var body: some View {
    @Bindable var store = store
    let _ = preferences.themeRevision

    ZStack {
      switch store.loadState {
      case .idle, .loading:
        SubStoreSettingsDeskSkeleton()
          .transition(.opacity)
      case .failed(let message):
        ScrollView {
          VStack(spacing: 16) {
            TabHello(L10n.tr("设置"), horizontalPadding: SubStoreMetrics.Spacing.formSectionIndent)
            EmptyStateCard(
              systemImage: "exclamationmark.triangle",
              title: L10n.tr("加载失败"),
              message: "\(message)",
              tone: .bad,
              actionTitle: L10n.tr("重试"),
              actionSystemImage: "arrow.clockwise"
            ) {
              Task { await store.load(force: true) }
            }
            .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
          }
          .padding(.bottom, 24)
        }
        .deskGround()
        .subStoreScrollEdgeSoftBottom()
        .transition(.opacity)
      case .loaded, .refreshing:
        settingsForm
          .transition(.opacity)
      }
    }
    .subStoreContentReveal(value: store.loadState.skeletonVisualStage)
    .subStoreTabTopBar(bottomFadeColor: SubStorePalette.desk) {
      LanguagePickerButton(style: .glassCircle)
    }
    .navigationDestination(item: $pushedRoute) { route in
      switch route {
      case .archives:
        ArchiveListView()
          .toolbarVisibility(.hidden, for: .tabBar)
      case .backends:
        BackendManagementView()
          .toolbarVisibility(.hidden, for: .tabBar)
      }
    }
    .subStoreDocumentPicker(isPresented: $showsImporter) { result in
      importBackup(result)
    }
    .sheet(item: $confirmSheet) { sheet in
      switch sheet {
      case .tokenStrategy:
        SubStoreConfirmSheet(
          tone: .attention,
          headingIcon: "key.fill",
          title: L10n.tr("下载备份时如何处理 Gist Token？"),
          subject: SubStoreConfirmSheet.Subject(
            icon: "icloud.and.arrow.down",
            name: store.draft.githubUser.nilIfEmpty ?? L10n.tr("云端 Gist 备份"),
            meta: L10n.tr("Gist Token 覆盖策略")
          ),
          reason: L10n.tr("使用远程 Token 会覆盖当前后端保存的 Token；保留本地 Token 仅同步配置数据（需要后端 >= 2.19.83）。"),
          optionToggle: SubStoreConfirmSheet.OptionToggle(
            title: L10n.tr("不再询问（可在 GitHub 配置中修改）"),
            isOn: $rememberDownloadTokenStrategy,
            accessibilityIdentifier: "Gist下载Token策略不再询问"
          ),
          isIrreversible: false,
          layout: .ternary(
            primary: SubStoreConfirmSheet.Action(
              title: L10n.tr("保留本地 Token"),
              systemImage: "checkmark.shield",
              kind: .primary
            ) {
              let remember = rememberDownloadTokenStrategy
              Task {
                await store.syncGist(
                  action: .download,
                  tokenStrategy: .keep,
                  rememberStrategy: remember
                )
                syncBus.notifyAllChanged()
              }
            },
            destructive: SubStoreConfirmSheet.Action(
              title: L10n.tr("使用远程 Token"),
              systemImage: "arrow.triangle.2.circlepath",
              kind: .danger
            ) {
              let remember = rememberDownloadTokenStrategy
              Task {
                await store.syncGist(
                  action: .download,
                  tokenStrategy: .overwrite,
                  rememberStrategy: remember
                )
                syncBus.notifyAllChanged()
              }
            },
            cancelTitle: L10n.tr("取消")
          )
        )
      case .restoreBackup(let restore):
        SubStoreConfirmSheet.destructive(
          title: L10n.tr("恢复完整备份"),
          headingIcon: "arrow.up.doc.fill",
          subject: SubStoreConfirmSheet.Subject(
            icon: "externaldrive.fill",
            name: restore.displayName,
            meta: SubStoreByteFormatter.string(fromByteCount: Int64(restore.data.count))
          ),
          reason: L10n.tr("恢复会覆盖后端现有数据，请确认备份来源可信。"),
          confirmTitle: L10n.tr("恢复"),
          confirmIcon: "arrow.uturn.backward"
        ) {
          Task {
            if await store.restoreBackup(data: restore.data) {
              syncBus.notifyAllChanged()
            }
          }
        }
      }
    }
    .sheet(item: $sharedFile) { file in
      ActivityView(items: [file.url])
        .presentationDetents([.medium])
    }
    .sheet(isPresented: $showsTagManagement) {
      ResourceTagManagementSheet()
    }
    .sheet(isPresented: $showsAgeHelper) {
      AgeKeyHelperSheet(standaloneMode: .publicKey)
    }
    .sheet(isPresented: $showsIconLibrary) {
      IconLibrarySheet(iconURL: $browsedIconURL, browseOnly: true)
    }
    .onChange(of: store.writeState) { _, state in
      notifications.update(state, channel: "settings.write")
    }
    .task(id: "\(appState.connectionContextID.uuidString)-\(isTabActive)") {
      guard isTabActive else { return }
      store.bindContext(
        appState.connectionContextID.uuidString,
        client: appState.apiClient,
        baseURL: appState.currentProfile?.baseURL,
        profileID: appState.currentProfile?.id
      )
      let hadLoaded = store.loadState == .loaded
      await store.loadIfNeeded()
      await store.loadRemoteTagSummary(supportsTags: appState.environment?.supportsTags ?? false)
      if !hadLoaded && store.loadState == .loaded {
        preferences.applyRemoteAppearance(store.draft)
      }
      applyImportedBackup()
    }
    .refreshable {
      await store.load(force: true)
      await store.loadArchiveCount()
      await store.loadRemoteTagSummary(supportsTags: appState.environment?.supportsTags ?? false)
    }
    .onChange(of: coordinator.target) { _, _ in
      applyImportedBackup()
    }
    .onChange(of: coordinator.pendingSettingsRoute) { _, _ in
      applyPendingSettingsRoute()
    }
    .onAppear {
      applyPendingSettingsRoute()
      NotificationCenter.default.post(name: .subStoreNativeTabBarRevealRequested, object: nil)
    }
  }

  // MARK: - Grouped Desk 主表单（5 大清晰分组）

  private var settingsForm: some View {
    Form {
      Section {
        TabHello(
          L10n.tr("设置"),
          horizontalPadding:
            SubStoreMetrics.Spacing.formSectionIndent - SubStoreMetrics.Spacing.formHorizontalMargin
        ) {
          Text(verbatim: appState.backendSummarySubtitle)
            .monospacedDigit()
        }
        .accessibilityIdentifier("设置页面标题")
        .formBareRow()
      }

      // 1. 当前后端状态卡
      backendStatusSection

      // 2. 数据备份与云同步
      backupAndSyncSection

      // 3. 工具箱
      toolboxSection

      // 4. 后端高级配置
      backendConfigSection

      // 5. 外观、语言与关于
      appearanceAndAboutSection
    }
    .deskForm(bottomMargin: SubStoreMetrics.Spacing.tabBottomClearance)
    .subStoreScrollEdgeSoftBottom()
    .scrollDismissesKeyboard(.interactively)
  }

  // MARK: - 分组 1：当前后端状态卡

  private var backendStatusSection: some View {
    Section {
      NavigationLink {
        BackendManagementView()
          .toolbarVisibility(.hidden, for: .tabBar)
      } label: {
        HStack(spacing: 12) {
          ZStack {
            Circle()
              .fill(appState.backendStatusColor.opacity(0.16))
              .frame(width: 40, height: 40)
            Circle()
              .fill(appState.backendStatusColor)
              .frame(width: 11, height: 11)
          }

          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
              Text(verbatim: appState.backendDisplayTitle)
                .font(SubStoreTypography.rowTitle)
                .foregroundStyle(SubStorePalette.ink)
                .lineLimit(1)

              if appState.environment?.hasNewVersion == true {
                StatusPill("NEW", tone: .warn)
              }
            }

            Text(verbatim: backendVersionSummary)
              .font(SubStoreTypography.facts)
              .monospacedDigit()
              .foregroundStyle(SubStorePalette.ink3)
              .lineLimit(1)
          }

          Spacer(minLength: 4)

          Text(L10n.tr("后端管理"))
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.ink3)
        }
        .padding(.vertical, 4)
      }
      .accessibilityIdentifier("后端管理")
    } header: {
      Text(L10n.tr("当前后端"))
    }
  }

  // MARK: - 分组 2：数据备份与云同步

  private var backupAndSyncSection: some View {
    Section {
      SubStoreSegmented(
        selection: $storageMode,
        options: StorageMode.allCases
      ) { mode in
        Text(verbatim: mode.title)
      }
      .formBareRow(bottom: 12)

      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 12) {
          SubStoreTile(
            systemImage: storageMode == .gist ? "icloud.fill" : "externaldrive.fill",
            tone: storageMode == .gist ? .blue : .violet,
            size: .regular
          )

          VStack(alignment: .leading, spacing: 2) {
            Text(
              storageMode == .gist
                ? (store.draft.githubUser.nilIfEmpty ?? L10n.tr("尚未配置 GitHub 用户"))
                : L10n.tr("完整 JSON 快照备份")
            )
            .font(SubStoreTypography.rowTitle)
            .foregroundStyle(SubStorePalette.ink)

            Text(storageMode == .gist ? syncDescription : L10n.tr("导入或导出后端全部数据（上限 20 MB）"))
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.ink3)
              .lineLimit(2)
          }

          Spacer(minLength: 0)
        }

        if storageMode == .gist {
          HStack(spacing: 10) {
            Button {
              Task { await store.syncGist(action: .upload) }
            } label: {
              Label(L10n.tr("上传到 Gist"), systemImage: "icloud.and.arrow.up")
            }
            .buttonStyle(.primary(.regular, fill: true))
            .disabled(isSubmitting)

            Button {
              if store.draft.gistDownloadTokenStrategy == .ask {
                rememberDownloadTokenStrategy = false
                confirmSheet = .tokenStrategy
              } else {
                Task {
                  await store.syncGist(
                    action: .download,
                    tokenStrategy: store.draft.gistDownloadTokenStrategy
                  )
                  syncBus.notifyAllChanged()
                }
              }
            } label: {
              Label(L10n.tr("从 Gist 恢复"), systemImage: "icloud.and.arrow.down")
            }
            .buttonStyle(.secondary(.regular, fill: true))
            .disabled(isSubmitting)
          }
        } else {
          HStack(spacing: 10) {
            Button {
              Task {
                if let url = await store.downloadBackup() {
                  sharedFile = SettingsSharedFile(url: url)
                }
              }
            } label: {
              Label(L10n.tr("导出备份"), systemImage: "arrow.down.doc")
            }
            .buttonStyle(.primary(.regular, fill: true))
            .disabled(isSubmitting)

            Button {
              showsImporter = true
            } label: {
              Label(L10n.tr("导入恢复"), systemImage: "arrow.up.doc")
            }
            .buttonStyle(.secondary(.regular, fill: true))
            .disabled(isSubmitting)
          }
        }
      }
      .padding(.vertical, 4)
    } header: {
      Text(L10n.tr("数据备份与云同步"))
    } footer: {
      if storageMode == .manual {
        FormFootnoteMark {
          Text(L10n.tr("导入前会自动校验 JSON 结构与 20 MB 上限，恢复前需二次确认。"))
        }
      }
    }
  }

  // MARK: - 分组 3：工具箱

  private var toolboxSection: some View {
    Section {
      Button {
        showsTagManagement = true
      } label: {
        FormChevronRow {
          HStack {
            Label(L10n.tr("标签管理"), systemImage: "tag")
              .foregroundStyle(SubStorePalette.ink)
            Spacer()
            Text(L10n.tr("%lld 个标签", Int64(globalTagCount)))
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.ink3)
              .monospacedDigit()
          }
        }
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("设置标签管理")

      if appState.environment?.supportsArchive ?? true {
        NavigationLink {
          ArchiveListView()
            .toolbarVisibility(.hidden, for: .tabBar)
        } label: {
          HStack {
            Label(L10n.tr("归档回收站"), systemImage: "archivebox")
            Spacer()
            if let count = store.archiveCount, count > 0 {
              KindTag(verbatim: "\(count)")
            }
          }
        }
        .accessibilityIdentifier("归档管理")
      }

      NavigationLink {
        LogsView()
          .toolbarVisibility(.hidden, for: .tabBar)
      } label: {
        Label(L10n.tr("实时日志"), systemImage: "list.bullet.rectangle")
      }
      .accessibilityIdentifier("后端日志")

      Button {
        showsAgeHelper = true
      } label: {
        FormChevronRow {
          Label(L10n.tr("Age 密钥助手"), systemImage: "lock.shield")
            .foregroundStyle(SubStorePalette.ink)
        }
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("工具箱Age密钥助手")

      Button {
        showsIconLibrary = true
      } label: {
        FormChevronRow {
          Label(L10n.tr("图标仓库浏览"), systemImage: "photo")
            .foregroundStyle(SubStorePalette.ink)
        }
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("工具箱图标仓库")
    } header: {
      Text(L10n.tr("工具箱"))
    }
  }

  // MARK: - 分组 4：后端高级配置

  private var backendConfigSection: some View {
    Section {
      NavigationLink {
        GitHubSettingsView(store: store)
          .toolbarVisibility(.hidden, for: .tabBar)
      } label: {
        Label(L10n.tr("GitHub／Gist 配置"), systemImage: "key")
      }

      NavigationLink {
        RequestSettingsView(store: store)
          .toolbarVisibility(.hidden, for: .tabBar)
      } label: {
        Label(L10n.tr("请求配置"), systemImage: "network")
      }

      NavigationLink {
        CacheSettingsView(store: store)
          .toolbarVisibility(.hidden, for: .tabBar)
      } label: {
        Label(L10n.tr("缓存与日志配置"), systemImage: "internaldrive")
      }
    } header: {
      Text(L10n.tr("后端高级配置"))
    }
  }

  // MARK: - 分组 5：外观、语言与关于

  private var appearanceAndAboutSection: some View {
    Section {
      NavigationLink {
        AppearanceSettingsView(store: store)
          .toolbarVisibility(.hidden, for: .tabBar)
      } label: {
        Label(L10n.tr("外观与主题"), systemImage: "paintbrush")
      }
      .accessibilityIdentifier("外观与语言")

      NavigationLink {
        AppIconPickerView()
          .toolbarVisibility(.hidden, for: .tabBar)
      } label: {
        HStack(spacing: 10) {
          Label(L10n.tr("应用图标"), systemImage: "app.badge")
          Spacer(minLength: 8)
          Image(preferences.selectedAppIcon.previewAssetName)
            .renderingMode(.original)
            .resizable()
            .scaledToFit()
            .frame(width: 24, height: 24)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(SubStorePalette.line, lineWidth: SubStoreMetrics.Size.hairline)
            }
        }
      }
      .accessibilityIdentifier("设置应用图标")

      NavigationLink {
        AboutView()
          .toolbarVisibility(.hidden, for: .tabBar)
      } label: {
        HStack(spacing: 8) {
          Label(L10n.tr("关于 Sub-Store"), systemImage: "info.circle")
          Spacer(minLength: 8)
          if let update = appState.availableUpdate {
            StatusPill(Text(verbatim: L10n.tr("新版本 v%@", update.version)), tone: .attention)
              .accessibilityIdentifier("设置关于新版本提醒")
          }
        }
      }
      .accessibilityIdentifier("关于 Sub-Store")
    } header: {
      Text(L10n.tr("外观与关于"))
    } footer: {
      FormFootnoteMark {
        Text(L10n.tr("Sub-Store iOS 原生客户端 · 零第三方依赖"))
      }
    }
  }

  // MARK: - 辅助逻辑

  private var globalTagCount: Int {
    let _ = tabStores.tagPreferences.revision
    return tabStores.globalTagSummaries(
      contextID: appState.connectionContextID.uuidString,
      includeShares: appState.environment?.supportsShare ?? true
    ).count
  }

  private var backendVersionSummary: String {
    guard let environment = appState.environment else { return L10n.tr("Sub-Store 后端") }
    if let version = environment.version, !version.isEmpty {
      return "\(environment.backend) · v\(version)"
    }
    return environment.backend
  }

  private var syncDescription: String {
    guard let date = store.settings.syncDate else { return L10n.tr("尚未同步至云端 Gist") }
    let style = Date.RelativeFormatStyle(presentation: .named)
      .locale(AppLocalization.currentLocale)
    let spaced = date.formatted(style).replacingOccurrences(
      of: #"(\d)([\u4e00-\u9fff])"#,
      with: "$1 $2",
      options: .regularExpression
    )
    return L10n.tr("最近同步 %@", spaced)
  }

  private var isSubmitting: Bool {
    if case .submitting = store.writeState { return true }
    return false
  }

  private func importBackup(_ result: Result<ImportedDocument, Error>) {
    do {
      let document = try result.get()
      confirmSheet = .restoreBackup(
        PendingBackupRestore(data: document.data, filename: document.filename)
      )
    } catch {
      confirmSheet = nil
      guard !DocumentFileReader.isUserCancelled(error) else { return }
      notifications.show(
        title: L10n.tr("读取备份文件失败"),
        content: error.localizedDescription,
        kind: .error,
        channel: "settings.import"
      )
    }
  }

  private func applyImportedBackup() {
    guard case .importedFile(let url, .backup) = coordinator.target else { return }
    importBackup(Result { try DocumentFileReader.read(url: url) })
    storageMode = .manual
    coordinator.consumeTarget {
      if case .importedFile = $0 { return true }
      return false
    }
  }

  private func applyPendingSettingsRoute() {
    guard let route = coordinator.pendingSettingsRoute else { return }
    pushedRoute = route
    coordinator.consumePendingSettingsRoute(route)
  }
}

private struct SettingsSharedFile: Identifiable {
  let id = UUID()
  let url: URL
}

private enum SettingsConfirmSheet: Identifiable {
  case tokenStrategy
  case restoreBackup(PendingBackupRestore)

  var id: String {
    switch self {
    case .tokenStrategy: "token-strategy"
    case .restoreBackup(let restore): "restore-\(restore.id.uuidString)"
    }
  }
}

private struct PendingBackupRestore: Identifiable {
  let id = UUID()
  let data: Data
  let filename: String?

  var displayName: String {
    filename?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? L10n.tr("完整 JSON 快照备份")
  }
}

extension String {
  fileprivate var nilIfEmpty: String? { isEmpty ? nil : self }
}
