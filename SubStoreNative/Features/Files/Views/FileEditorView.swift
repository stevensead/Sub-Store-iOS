import SwiftUI
import UIKit

/// 文件编辑器（Grouped Desk 风格 + 大尺寸 `.sheet` 承载 + 原生 `.interactiveDismissDisabled`，零延时 Hack）。
struct FileEditorView: View {
  enum WorkspaceTab: String, CaseIterable, Identifiable {
    case general
    case pipeline

    var id: Self { self }
  }

  let route: FilesRoute
  let store: FilesStore
  var presentedInSheet = true
  let onClose: () -> Void
  var onDidMutate: (() -> Void)?

  @Environment(AppState.self) private var appState
  @Environment(AppTabStores.self) private var tabStores
  @Environment(ResourceSyncBus.self) private var syncBus

  @State private var draft = FileDraft(kind: .regular)
  @State private var baselineDraft = FileDraft(kind: .regular)
  @State private var selectedTab = WorkspaceTab.general
  @State private var isLoading = true
  @State private var loadError: String?
  @State private var showsCodeEditor = false
  @State private var preview: FilePreviewPresentation?
  @State private var previewError: String?
  @State private var previewExcludedProcessIDs: Set<String> = []
  @State private var previewTask: Task<Void, Never>?
  @State private var isPreviewing = false
  @State private var showsDiscardConfirmation = false
  @State private var validationMessage: String?
  @State private var showsTagPicker = false
  @State private var showsIconLibrary = false
  @State private var showsAgeKeyHelper = false
  @State private var expandsAdvanced = false

  var body: some View {
    ZStack {
      if isLoading {
        SubStoreFormDeskSkeleton(
          showsSegmented: true,
          showsIconCard: true,
          accessibilityLabelText: L10n.tr("正在加载完整文件")
        )
        .transition(.opacity)
      } else if let loadError {
        VStack {
          Spacer()
          EmptyStateCard(
            systemImage: "exclamationmark.triangle",
            title: L10n.tr("加载失败"),
            message: "\(loadError)",
            tone: .bad,
            actionTitle: L10n.tr("重试"),
            actionSystemImage: "arrow.clockwise"
          ) {
            Task { await loadDraft() }
          }
          .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
          Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .deskGround()
        .transition(.opacity)
      } else {
        editorBody
          .transition(.opacity)
      }
    }
    .subStoreContentReveal(value: isLoading ? 0 : (loadError == nil ? 2 : 1))
    .navigationTitle(navigationTitleKey)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if presentedInSheet {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("取消")) {
            requestDismiss()
          }
          .disabled(store.writeState == .submitting)
          .accessibilityIdentifier("关闭文件编辑")
        }
      }
      ToolbarItem(placement: .confirmationAction) {
        Button(L10n.tr("保存")) {
          submitSave()
        }
        .fontWeight(.semibold)
        .disabled(isLoading || loadError != nil || store.writeState == .submitting)
        .accessibilityIdentifier("顶栏保存文件")
      }
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button(L10n.tr("完成")) {
          dismissKeyboard()
        }
        .fontWeight(.medium)
      }
    }
    .interactiveDismissDisabled(isDirty || store.writeState == .submitting)
    .task { await loadDraft() }
    .onDisappear { previewTask?.cancel() }
    .fullScreenCover(isPresented: $showsCodeEditor) {
      CodeEditorSheet(
        title: draft.normalizedName.isEmpty ? draft.kind.title : draft.normalizedName,
        language: $draft.editorLanguage,
        content: $draft.content
      )
    }
    .fullScreenCover(item: $preview) { value in
      FilePreviewView(
        fileName: value.draft.normalizedName.isEmpty ? value.draft.kind.title : value.draft.normalizedName,
        result: value.result,
        language: value.draft.kind == .mihomo ? .yaml : value.draft.editorLanguage,
        onRefresh: { try await store.preview(value.draft) },
        onLanguageChange: { newLanguage in
          draft.editorLanguage = newLanguage
          if let originalName = value.draft.originalName {
            return await store.persistPreviewLanguage(name: originalName, language: newLanguage)
          }
          return true
        }
      )
    }
    .sheet(isPresented: $showsTagPicker) {
      let crossModule = tabStores.crossModuleTagOptions(
        for: .files,
        contextID: appState.connectionContextID.uuidString,
        includeShares: appState.environment?.supportsShare ?? true,
        includeOtherModules: true
      )
      ResourceTagPickerSheet(
        tagsText: $draft.tags,
        suggestions: ResourceTags.merged(store.tags, selected: crossModule.currentTags),
        otherModuleTags: crossModule.otherTags,
        showOtherModules: true
      )
    }
    .onChange(of: syncBus.tagMutationRevision) { _, _ in
      guard let mutation = syncBus.lastTagMutation?.action.tagMutation else { return }
      draft.tags = ResourceTags.transformString(draft.tags, mutation: mutation)
      baselineDraft.tags = ResourceTags.transformString(baselineDraft.tags, mutation: mutation)
    }
    .sheet(isPresented: $showsIconLibrary) {
      IconLibrarySheet(iconURL: $draft.icon)
    }
    .sheet(isPresented: $showsAgeKeyHelper) {
      AgeKeyHelperSheet(value: $draft.agePublicKey, mode: .publicKey)
    }
    .alert(
      L10n.tr("预览失败"),
      isPresented: Binding(
        get: { previewError != nil },
        set: { if !$0 { previewError = nil } }
      )
    ) {
      Button(L10n.tr("确定")) {}
    } message: {
      Text(previewError ?? "")
    }
    .alert(
      L10n.tr("无法继续"),
      isPresented: Binding(
        get: { validationMessage != nil },
        set: { if !$0 { validationMessage = nil } }
      )
    ) {
      Button(L10n.tr("确定")) {}
    } message: {
      Text(validationMessage ?? "")
    }
    .sheet(isPresented: $showsDiscardConfirmation) {
      SubStoreConfirmSheet.destructive(
        title: L10n.tr("放弃未保存的更改"),
        headingIcon: "exclamationmark.triangle.fill",
        reason: L10n.tr("当前文件的修改尚未保存，放弃后无法恢复。"),
        confirmTitle: L10n.tr("放弃更改"),
        cancelTitle: L10n.tr("继续编辑")
      ) {
        draft = baselineDraft
        onClose()
      }
    }
  }

  // MARK: - 主表单（DeskFormStyle + SubStoreSegmented）

  private var editorBody: some View {
    Form {
      Section {
        SubStoreSegmented(
          selection: $selectedTab,
          options: WorkspaceTab.allCases
        ) { tab in
          switch tab {
          case .general:
            Text(L10n.tr("基础与内容"))
          case .pipeline:
            Text(L10n.tr("操作管线 (%lld)", Int64(draft.processes.count)))
          }
        }
        .accessibilityIdentifier("文件编辑分段")
        .formBareRow()
      }

      switch selectedTab {
      case .general:
        iconPreviewSection
        identitySection
        fileTypeAndLanguageSection
        if draft.kind == .mihomo {
          mihomoSourceSection
        } else {
          regularSourceSection
        }
        if showsFileSourceFields {
          sourceContentSection
        }
        advancedSection
      case .pipeline:
        ProcessChainEditor(
          processes: $draft.processes,
          previewExcludedProcessIDs: $previewExcludedProcessIDs,
          allowedTypes: allowedProcessTypes,
          context: .file(draft.kind)
        )
      }
    }
    .deskForm()
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      bottomActionTray
    }
  }

  // MARK: - 头部 56×56pt 实时图标预览卡

  private var iconPreviewSection: some View {
    Section {
      HStack(spacing: 14) {
        Button {
          showsIconLibrary = true
        } label: {
          ResourceIconView(
            urlString: draft.icon,
            name: previewDisplayTitle,
            isIconColor: draft.isIconColor,
            iconFit: draft.iconFit ?? .contain,
            fallbackSystemImage: draft.kind == .mihomo ? "slider.horizontal.3" : "doc.text",
            size: 56,
            cornerRadius: 15
          )
          .overlay(alignment: .bottomTrailing) {
            Image(systemName: "photo.badge.plus")
              .font(SubStoreTypography.icon(11, .semibold))
              .foregroundStyle(SubStorePalette.onAccent)
              .padding(4)
              .background(SubStorePalette.control, in: Circle())
              .offset(x: 4, y: 4)
          }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.tr("从图标仓库选择图标"))
        .accessibilityIdentifier("打开图标仓库")

        VStack(alignment: .leading, spacing: 4) {
          Text(verbatim: previewDisplayTitle)
            .font(SubStoreTypography.rowTitle)
            .foregroundStyle(SubStorePalette.ink)
            .lineLimit(1)
          Text(L10n.tr("点击左侧图标打开图标仓库，或在下方粘贴自定义图标地址"))
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.ink3)
            .lineLimit(2)
        }
        Spacer(minLength: 0)
      }
      .padding(.vertical, 4)

      TextField(L10n.tr("图标链接（可选）"), text: $draft.icon)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .keyboardType(.URL)
        .accessibilityIdentifier("图标链接")

      Toggle(L10n.tr("原色显示图标"), isOn: $draft.isIconColor)

      ImageFitPicker(selection: $draft.iconFit)
    } header: {
      Text(L10n.tr("外观与图标"))
    }
  }

  // MARK: - 标识信息

  private var identitySection: some View {
    Section {
      VStack(alignment: .leading, spacing: 3) {
        TextField(L10n.tr("名称（必填，唯一键）"), text: $draft.name)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .accessibilityIdentifier("文件名称")
        if draft.originalName != nil {
          Text(L10n.tr("修改唯一键会同步更新该文件的访问路径"))
            .font(SubStoreTypography.pill)
            .foregroundStyle(SubStorePalette.ink3)
        }
      }

      TextField(L10n.tr("显示名称（可选）"), text: $draft.displayName)
        .accessibilityIdentifier("显示名称")

      Toggle(L10n.tr("作为附件下载"), isOn: $draft.downloadEnabled)

      TextField(L10n.tr("备注（可选）"), text: $draft.remark, axis: .vertical)
        .lineLimit(1...4)

      Button {
        showsTagPicker = true
      } label: {
        FormChevronRow {
          VStack(alignment: .leading, spacing: 6) {
            HStack {
              Text(L10n.tr("标签"))
                .foregroundStyle(SubStorePalette.ink)
              Spacer()
              if draft.normalizedTags.isEmpty {
                Text(L10n.tr("未选择"))
                  .font(SubStoreTypography.formValue)
                  .foregroundStyle(SubStorePalette.ink3)
              }
            }
            if !draft.normalizedTags.isEmpty {
              ScrollView(.horizontal) {
                HStack(spacing: 6) {
                  ForEach(draft.normalizedTags, id: \.self) { tag in
                    KindTag(verbatim: tag)
                  }
                }
              }
              .scrollIndicators(.hidden)
            }
          }
        }
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("选择标签")
      .accessibilityValue(tagSummary)
    } header: {
      Text(L10n.tr("标识与分组"))
    }
  }

  // MARK: - 类型与语言

  private var fileTypeAndLanguageSection: some View {
    Section {
      SubStoreSegmented(
        selection: $draft.kind,
        options: FileKind.allCases
      ) { kind in
        Text(verbatim: kind.title)
      }
      .accessibilityIdentifier("文件类型分段")
      .formBareRow()

      Picker(L10n.tr("高亮与编辑语言"), selection: $draft.editorLanguage) {
        ForEach(EditorLanguage.allCases) { language in
          Text(language.title).tag(language)
        }
      }
    } header: {
      Text(L10n.tr("类型与语法"))
    }
  }

  // MARK: - 普通文件来源

  private var regularSourceSection: some View {
    Section {
      SubStoreSegmented(
        selection: $draft.source,
        options: [SubscriptionSource.local, SubscriptionSource.remote]
      ) { source in
        Text(source == .local ? L10n.tr("本地文件") : L10n.tr("远程文件"))
      }
      .formBareRow()
    } header: {
      Text(L10n.tr("内容来源"))
    }
  }

  // MARK: - Mihomo 5 来源（对齐 v2.34.6 fdea554 暂存已选名称）

  private var mihomoSourceSection: some View {
    let sourceTypeBinding = Binding<FileSourceType>(
      get: { draft.sourceType },
      set: { draft.selectMihomoSourceType($0) }
    )

    return Section {
      Picker(L10n.tr("来源类型"), selection: sourceTypeBinding) {
        ForEach(FileSourceType.allCases) { source in
          Text(source.title).tag(source)
        }
      }
      .accessibilityIdentifier("Mihomo来源类型")

      if [.subscription, .collection].contains(draft.sourceType) {
        Picker(L10n.tr("来源名称"), selection: $draft.sourceName) {
          Text(L10n.tr("请选择")).tag("")
          ForEach(sourceNames, id: \.self) { name in
            Text(verbatim: name).tag(name)
          }
        }
        .accessibilityIdentifier("Mihomo来源名称")
      }

      if [.local, .remote].contains(draft.sourceType) {
        Picker(L10n.tr("处理模式"), selection: $draft.mode) {
          Text(L10n.tr("作为配置（config）")).tag("config")
          Text(L10n.tr("转为节点（proxy）")).tag("proxy")
        }
      }

      if [.subscription, .collection].contains(draft.sourceType) || draft.mode == "proxy" {
        Toggle(L10n.tr("包含不支持的代理协议"), isOn: $draft.includeUnsupportedProxy)
      }

      TextField(L10n.tr("生成模式（produceType，可选）"), text: $draft.produceType)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    } header: {
      Text(L10n.tr("Mihomo 来源配置"))
    } footer: {
      FormFootnoteMark {
        Text(L10n.tr("切换单条订阅与组合订阅时会自动记住各自已选择的来源名称，来回切换不会丢失。"))
      }
    }
  }

  // MARK: - 源码或远程链接

  private var sourceContentSection: some View {
    Section {
      if effectiveSource == .remote {
        TextField(L10n.tr("远程链接（每行一条或单条 URL）"), text: $draft.url, axis: .vertical)
          .lineLimit(2...6)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .keyboardType(.URL)
          .accessibilityIdentifier("文件远程链接")

        TextField(L10n.tr("User-Agent（可选）"), text: $draft.userAgent)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
      } else {
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Text(L10n.tr("本地源码"))
              .font(SubStoreTypography.section)
              .foregroundStyle(SubStorePalette.ink2)
            Spacer()
            Text(verbatim: contentStatsText)
              .font(SubStoreTypography.facts)
              .monospacedDigit()
              .foregroundStyle(SubStorePalette.ink3)
          }

          SubStoreCodePreviewCard(
            content: draft.content,
            language: SubStoreCodeLanguage(
              editorLanguage: draft.kind == .mihomo ? .yaml : draft.editorLanguage,
              content: draft.content,
              filenameHint: draft.name
            ),
            placeholder: L10n.tr("点击打开全屏语法高亮代码编辑器"),
            previewLines: 6
          ) {
            showsCodeEditor = true
          }
          .accessibilityIdentifier("文件内容编辑器")

          Button {
            showsCodeEditor = true
          } label: {
            Label(L10n.tr("打开全屏代码编辑器"), systemImage: "arrow.up.left.and.arrow.down.right")
          }
          .buttonStyle(.secondary(.regular, fill: true))
          .accessibilityIdentifier("打开全屏代码编辑器")
        }
        .padding(.vertical, 4)
      }
    } header: {
      Text(effectiveSource == .remote ? L10n.tr("远程文件内容") : L10n.tr("本地文件内容"))
    }
  }

  // MARK: - 高级设置（可折叠）

  private var advancedSection: some View {
    Section {
      DisclosureGroup(isExpanded: $expandsAdvanced) {
        if showsFileSourceFields {
          TextField(L10n.tr("代理／节点／策略（可选）"), text: $draft.proxy, axis: .vertical)
            .lineLimit(1...4)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

          Picker(L10n.tr("合并来源"), selection: $draft.mergeSources) {
            Text(L10n.tr("不合并")).tag("")
            Text(L10n.tr("本地优先")).tag("localFirst")
            Text(L10n.tr("远程优先")).tag("remoteFirst")
          }

          if effectiveSource == .remote
            || ["localFirst", "remoteFirst"].contains(draft.mergeSources)
          {
            Toggle(L10n.tr("禁用远程缓存"), isOn: $draft.noCache)
          }
        }

        TextField(L10n.tr("订阅信息 URL（可选）"), text: $draft.subscriptionInfoURL)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .keyboardType(.URL)

        TextField(L10n.tr("订阅信息 User-Agent（可选）"), text: $draft.subscriptionInfoUserAgent)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()

        VStack(alignment: .leading, spacing: 8) {
          TextField(L10n.tr("age 输出加密公钥（可选）"), text: $draft.agePublicKey, axis: .vertical)
            .lineLimit(1...3)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(SubStoreTypography.code)
          Button {
            showsAgeKeyHelper = true
          } label: {
            Label(L10n.tr("打开 age 密钥助手"), systemImage: "key.horizontal")
          }
          .buttonStyle(.secondary(.small))
          .accessibilityIdentifier("打开 age 密钥助手")
        }
        .padding(.vertical, 2)

        Picker(L10n.tr("远程失败处理"), selection: $draft.failureMode) {
          Text(L10n.tr("严格报错")).tag("disabled")
          Text(L10n.tr("忽略并继续")).tag("enabled")
          Text(L10n.tr("静默忽略")).tag("quiet")
        }
      } label: {
        HStack {
          Text(L10n.tr("订阅信息、加密与远程策略"))
            .foregroundStyle(SubStorePalette.ink)
          Spacer()
          if hasNonDefaultAdvancedValues(draft) {
            KindTag(L10n.tr("已配置"))
          }
        }
      }
    } header: {
      Text(L10n.tr("高级选项"))
    }
  }

  // MARK: - 底部玻璃托盘

  private var bottomActionTray: some View {
    FormBottomActionBar {
      Button {
        if isPreviewing {
          previewTask?.cancel()
        } else {
          dismissKeyboard()
          guard validateDraft() else { return }
          previewTask = Task { await runPreview() }
        }
      } label: {
        if isPreviewing {
          Label(L10n.tr("取消预览"), systemImage: "xmark")
        } else {
          Label(L10n.tr("即时预览"), systemImage: "eye")
        }
      }
      .buttonStyle(.secondary(.large, fill: true))
      .disabled(!draft.isValid && !isPreviewing)
      .accessibilityIdentifier("文件即时预览")

      Button {
        submitSave()
      } label: {
        if store.writeState == .submitting {
          ProgressView()
            .tint(SubStorePalette.primaryInk)
        } else {
          Label(L10n.tr("保存"), systemImage: "checkmark")
        }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(store.writeState == .submitting)
      .accessibilityIdentifier("保存文件")
    }
  }

  // MARK: - 计算与状态逻辑

  private var previewDisplayTitle: String {
    let display = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    if !display.isEmpty { return display }
    let name = draft.normalizedName
    if !name.isEmpty { return name }
    return L10n.tr("未命名%@", draft.kind.title)
  }

  private var tagSummary: String {
    let tags = draft.normalizedTags
    return tags.isEmpty ? L10n.tr("未选择") : tags.joined(separator: "、")
  }

  private var contentStatsText: String {
    if draft.content.isEmpty { return L10n.tr("空内容") }
    let lineCount = draft.content.split(separator: "\n", omittingEmptySubsequences: false).count
    let byteCount = ByteCountFormatter.string(
      fromByteCount: Int64(draft.content.utf8.count),
      countStyle: .file
    )
    return L10n.tr("%lld 行 · %@", Int64(lineCount), byteCount)
  }

  private var effectiveSource: SubscriptionSource {
    draft.kind == .regular ? draft.source : draft.effectiveSource
  }

  private var showsFileSourceFields: Bool {
    draft.kind == .regular || [.local, .remote].contains(draft.sourceType)
  }

  private var sourceNames: [String] {
    switch draft.sourceType {
    case .subscription:
      store.subscriptions.map(\.name)
    case .collection:
      store.collections.map(\.name)
    default:
      []
    }
  }

  private var allowedProcessTypes: Set<String> {
    var types: Set<String> = ["Script Operator", "Response Transformer"]
    if draft.kind == .mihomo {
      types.insert("Add Proxies From Subscription Operator")
    }
    return types
  }

  private func hasNonDefaultAdvancedValues(_ value: FileDraft) -> Bool {
    !value.proxy.isEmpty
      || !value.mergeSources.isEmpty
      || value.noCache
      || !value.subscriptionInfoURL.isEmpty
      || !value.subscriptionInfoUserAgent.isEmpty
      || !value.agePublicKey.isEmpty
      || value.failureMode != "disabled"
  }

  private func loadDraft() async {
    isLoading = true
    loadError = nil
    do {
      draft = try await store.draft(for: route)
      baselineDraft = draft
      previewExcludedProcessIDs.removeAll()
      expandsAdvanced = hasNonDefaultAdvancedValues(draft)
      isLoading = false
    } catch {
      loadError = error.localizedDescription
      isLoading = false
    }
  }

  private var navigationTitleKey: String {
    switch route {
    case .create(let kind):
      L10n.tr("新建%@", kind.title)
    case .edit:
      L10n.tr("文件编辑")
    }
  }

  private var isDirty: Bool {
    !isLoading && draft != baselineDraft
  }

  private func requestDismiss() {
    dismissKeyboard()
    if isDirty {
      showsDiscardConfirmation = true
    } else {
      onClose()
    }
  }

  private func validateDraft() -> Bool {
    guard let issue = store.validationIssue(for: draft) else { return true }
    selectedTab = .general
    validationMessage = issue
    return false
  }

  private func submitSave() {
    dismissKeyboard()
    guard validateDraft() else { return }
    Task {
      if await store.save(draft) {
        onDidMutate?()
        onClose()
      } else if case .failed(let message) = store.writeState {
        validationMessage = message
      }
    }
  }

  private func runPreview() async {
    isPreviewing = true
    defer {
      isPreviewing = false
      previewTask = nil
    }
    do {
      var previewDraft = draft
      previewDraft.processes = ProcessPreviewContract.processesForPreview(
        draft.processes,
        excluding: previewExcludedProcessIDs
      )
      preview = FilePreviewPresentation(
        result: try await store.preview(previewDraft),
        draft: previewDraft
      )
    } catch NetworkError.canceled {
      return
    } catch {
      previewError = error.localizedDescription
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

private struct FilePreviewPresentation: Identifiable {
  let id = UUID()
  let result: FilePreviewResult
  let draft: FileDraft
}
