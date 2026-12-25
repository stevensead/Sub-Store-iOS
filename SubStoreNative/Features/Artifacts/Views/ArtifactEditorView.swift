import SwiftUI
import UIKit

/// Artifact 同步产物编辑器（大尺寸 `.sheet` + `DeskFormStyle` + `SoftSwitch`，彻底清零 `.navigationBarBackButtonHidden`、`Task.sleep` 与 `.ultraThinMaterial`）。
struct ArtifactEditorView: View {
  enum WorkspaceTab: String, CaseIterable, Identifiable {
    case general
    case output

    var id: Self { self }
  }

  let route: ArtifactsRoute
  let store: ArtifactsStore
  let isNodeBackend: Bool
  let onClose: () -> Void
  var onDidMutate: (() -> Void)?

  @Environment(AppState.self) private var appState
  @Environment(AppTabStores.self) private var tabStores
  @Environment(ResourceSyncBus.self) private var syncBus

  @State private var draft = ArtifactDraft()
  @State private var baselineDraft = ArtifactDraft()
  @State private var selectedTab = WorkspaceTab.general
  @State private var isLoading = true
  @State private var loadError: String?
  @State private var showsDiscardConfirmation = false
  @State private var validationMessage: String?
  @State private var showsTagPicker = false
  @State private var showsIconLibrary = false
  @State private var showsAgeKeyHelper = false
  @State private var showsSourcePicker = false

  var body: some View {
    ZStack {
      if isLoading {
        SubStoreFormDeskSkeleton(
          showsSegmented: true,
          showsIconCard: true,
          accessibilityLabelText: L10n.tr("正在加载 Artifact")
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
      ToolbarItem(placement: .cancellationAction) {
        Button(L10n.tr("取消")) {
          requestDismiss()
        }
        .disabled(store.writeState == .submitting)
        .accessibilityIdentifier("关闭 Artifact 编辑")
      }
      ToolbarItem(placement: .confirmationAction) {
        Button(L10n.tr("保存")) {
          submitSave()
        }
        .fontWeight(.semibold)
        .disabled(isLoading || loadError != nil || store.writeState == .submitting)
        .accessibilityIdentifier("顶栏保存 Artifact")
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
    .sheet(isPresented: $showsTagPicker) {
      let crossModule = tabStores.crossModuleTagOptions(
        for: .artifacts,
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
    .sheet(isPresented: $showsSourcePicker) {
      ResourceSourcePickerSheet(
        groups: sourceGroups,
        selection: ResourceSourceSelection(
          groupID: draft.type.rawValue,
          itemID: draft.source
        )
      ) { selection in
        draft.type = ArtifactSourceType(rawValue: selection.groupID)
        draft.source = selection.itemID
        if case .unknown(let value) = draft.platform, value.isEmpty {
          draft.platform = .stash
        }
      }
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
        reason: L10n.tr("当前 Artifact 的修改尚未保存，放弃后无法恢复。"),
        confirmTitle: L10n.tr("放弃更改"),
        cancelTitle: L10n.tr("继续编辑")
      ) {
        draft = baselineDraft
        onClose()
      }
    }
  }

  // MARK: - 主表单

  private var editorBody: some View {
    Form {
      Section {
        SubStoreSegmented(
          selection: $selectedTab,
          options: WorkspaceTab.allCases
        ) { tab in
          switch tab {
          case .general:
            Text(L10n.tr("基础与外观"))
          case .output:
            Text(L10n.tr("来源与同步"))
          }
        }
        .accessibilityIdentifier("Artifact 编辑分段")
        .formBareRow()
      }

      switch selectedTab {
      case .general:
        iconPreviewSection
        identitySection
      case .output:
        sourceSection
        syncSection
        if draft.type == .subscription || draft.type == .collection {
          outputPlatformSection
        }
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
            fallbackSystemImage: draft.type.systemImage,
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

  // MARK: - 标识与分组

  private var identitySection: some View {
    Section {
      TextField(L10n.tr("名称（必填，保存后不可修改）"), text: $draft.name)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .disabled(draft.originalName != nil)
        .accessibilityIdentifier("Artifact 名称")

      TextField(L10n.tr("显示名称（可选）"), text: $draft.displayName)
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
    } footer: {
      FormFootnoteMark {
        Text(L10n.tr("名称保存后不可修改，仅允许字母、数字、点、下划线和连字符。"))
      }
    }
  }

  // MARK: - 源资源

  private var sourceSection: some View {
    Section {
      Button {
        showsSourcePicker = true
      } label: {
        FormChevronRow {
          HStack {
            Label(L10n.tr("来源资源"), systemImage: draft.type.systemImage)
              .foregroundStyle(SubStorePalette.ink)
            Spacer()
            Text(verbatim: sourceSummary)
              .font(SubStoreTypography.formValue)
              .foregroundStyle(SubStorePalette.ink3)
              .lineLimit(1)
          }
        }
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("Artifact 来源选择")
      .accessibilityValue(sourceSummary)
    } header: {
      Text(L10n.tr("数据源"))
    }
  }

  // MARK: - 同步、定时与加密

  private var syncSection: some View {
    Section {
      Toggle(L10n.tr("加入全部同步"), isOn: $draft.sync)
      Toggle(L10n.tr("上传产物至云端 Gist"), isOn: $draft.upload)

      VStack(alignment: .leading, spacing: 4) {
        TextField(L10n.tr("独立 Cron 表达式（如 0 */6 * * *）"), text: $draft.cron)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .font(SubStoreTypography.code)
          .disabled(!isNodeBackend)
        if !isNodeBackend {
          Text(L10n.tr("当前后端不是 Node，独立 Cron 不会自动执行，仍可通过 API 或快捷指令触发。"))
            .font(SubStoreTypography.pill)
            .foregroundStyle(SubStorePalette.ink3)
        }
      }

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
    } header: {
      Text(L10n.tr("同步与加密"))
    }
  }

  // MARK: - 14 输出平台

  private var outputPlatformSection: some View {
    Section {
      Picker(L10n.tr("输出平台"), selection: $draft.platform) {
        ForEach(platformOptions, id: \.rawValue) { platform in
          Text(platform.title).tag(platform)
        }
      }
      Toggle(L10n.tr("包含不支持的代理协议"), isOn: $draft.includeUnsupportedProxy)
      Toggle(L10n.tr("格式化输出 YAML（prettyYaml）"), isOn: $draft.prettyYaml)
    } header: {
      Text(L10n.tr("客户端输出格式"))
    }
  }

  // MARK: - 底部玻璃托盘

  private var bottomActionTray: some View {
    FormBottomActionBar {
      Button {
        submitSave()
      } label: {
        if store.writeState == .submitting {
          ProgressView()
            .tint(SubStorePalette.primaryInk)
        } else {
          Label(L10n.tr("保存 Artifact"), systemImage: "checkmark")
        }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(store.writeState == .submitting)
      .accessibilityIdentifier("保存 Artifact")
    }
  }

  // MARK: - 辅助计算与动作

  private var previewDisplayTitle: String {
    let display = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    if !display.isEmpty { return display }
    let name = draft.normalizedName
    if !name.isEmpty { return name }
    return L10n.tr("未命名 Artifact")
  }

  private var tagSummary: String {
    let tags = draft.normalizedTags
    return tags.isEmpty ? L10n.tr("未选择") : tags.joined(separator: "、")
  }

  private var platformOptions: [ArtifactPlatform] {
    if ArtifactPlatform.knownCases.contains(draft.platform) {
      return ArtifactPlatform.knownCases
    }
    return [draft.platform] + ArtifactPlatform.knownCases
  }

  private var sourceNames: [String] {
    sourceNames(for: draft.type)
  }

  private func sourceNames(for type: ArtifactSourceType) -> [String] {
    switch type {
    case .subscription:
      store.subscriptions.map(\.name)
    case .collection:
      store.collections.map(\.name)
    case .file:
      store.files.map(\.name)
    case .unknown:
      []
    }
  }

  private func displayName(
    for name: String,
    type: ArtifactSourceType? = nil
  ) -> String {
    switch type ?? draft.type {
    case .subscription:
      store.subscriptions.first { $0.name == name }?.displayName ?? name
    case .collection:
      store.collections.first { $0.name == name }?.displayName ?? name
    case .file:
      store.files.first { $0.name == name }?.displayName ?? name
    case .unknown:
      name
    }
  }

  private var sourceGroups: [ResourceSourceGroup] {
    var groups: [ResourceSourceGroup] =
      ArtifactSourceType.knownCases.map { type in
        var items = sourceNames(for: type).map {
          ResourceSourceItem(
            id: $0,
            title: displayName(for: $0, type: type)
          )
        }
        if type == draft.type,
          !draft.source.isEmpty,
          !items.contains(where: { $0.id == draft.source })
        {
          items.insert(
            ResourceSourceItem(
              id: draft.source,
              title: draft.source,
              isAvailable: false
            ),
            at: 0
          )
        }
        return ResourceSourceGroup(
          id: type.rawValue,
          title: type.title,
          systemImage: type.systemImage,
          items: items
        )
      }

    if !ArtifactSourceType.knownCases.contains(draft.type) {
      groups.insert(
        ResourceSourceGroup(
          id: draft.type.rawValue,
          title: draft.type.title,
          systemImage: draft.type.systemImage,
          items: draft.source.isEmpty
            ? []
            : [
              ResourceSourceItem(
                id: draft.source,
                title: draft.source,
                isAvailable: false
              )
            ]
        ),
        at: 0
      )
    }
    return groups
  }

  private var sourceSummary: String {
    let name =
      draft.source.isEmpty
      ? L10n.tr("请选择")
      : displayName(for: draft.source)
    return "\(draft.type.title) · \(name)"
  }

  private func loadDraft() async {
    isLoading = true
    loadError = nil
    do {
      draft = try await store.draft(for: route)
      if draft.originalName == nil, draft.source.isEmpty {
        draft.source = sourceNames.first ?? ""
      }
      baselineDraft = draft
      isLoading = false
    } catch {
      loadError = error.localizedDescription
      isLoading = false
    }
  }

  private var navigationTitleKey: String {
    switch route {
    case .create:
      L10n.tr("新建 Artifact")
    case .edit:
      L10n.tr("Artifact 编辑")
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

  private func submitSave() {
    dismissKeyboard()
    if !draft.isValid {
      if draft.normalizedName.isEmpty {
        selectedTab = .general
        validationMessage = L10n.tr("请输入 Artifact 名称（字母、数字、点、下划线或连字符）")
      } else {
        selectedTab = .output
        validationMessage = L10n.tr("请先选择有效的源资源")
      }
      return
    }
    Task {
      if await store.save(draft) {
        onDidMutate?()
        onClose()
      } else if case .failed(let message) = store.writeState {
        validationMessage = message
      }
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
