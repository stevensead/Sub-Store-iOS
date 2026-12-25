import SwiftUI
import UIKit

/// 订阅编辑器（Grouped Desk 风格 + 大尺寸 `.sheet` 承载 + 原生 `.interactiveDismissDisabled`，零延时 Hack）。
struct SubscriptionEditorView: View {
  enum WorkspaceTab: String, CaseIterable, Identifiable {
    case general
    case pipeline

    var id: Self { self }
  }

  let route: SubscriptionsRoute
  let store: SubscriptionsStore
  var presentedInSheet = true
  let onClose: () -> Void
  var onDidMutate: (() -> Void)?

  @Environment(AppState.self) private var appState
  @Environment(AppTabStores.self) private var tabStores
  @Environment(ResourceSyncBus.self) private var syncBus

  @State private var draft = SubscriptionDraft(kind: .subscription)
  @State private var baselineDraft = SubscriptionDraft(kind: .subscription)
  @State private var selectedTab = WorkspaceTab.general
  @State private var isLoading = true
  @State private var loadError: String?
  @State private var previewPresentation: PreviewPresentation?
  @State private var previewError: String?
  @State private var previewExcludedProcessIDs: Set<String> = []
  @State private var isPreviewing = false
  @State private var previewTask: Task<Void, Never>?
  @State private var showsDiscardConfirmation = false
  @State private var validationMessage: String?
  @State private var showsTagPicker = false
  @State private var showsSubscriptionTagPicker = false
  @State private var showsIconLibrary = false
  @State private var showsAgeKeyHelper = false
  @State private var showsLocalContentEditor = false
  @State private var expandsAdvanced = false

  var body: some View {
    ZStack {
      if isLoading {
        SubStoreFormDeskSkeleton(
          showsSegmented: true,
          showsIconCard: true,
          accessibilityLabelText: L10n.tr("正在加载订阅")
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
          .accessibilityIdentifier("关闭订阅编辑")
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
    .interactiveDismissDisabled(isDirty || store.writeState == .submitting)
    .task {
      await loadDraft()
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
        reason: L10n.tr("当前订阅的修改尚未保存，放弃后无法恢复。"),
        confirmTitle: L10n.tr("放弃更改"),
        cancelTitle: L10n.tr("继续编辑")
      ) {
        draft = baselineDraft
        onClose()
      }
    }
    .fullScreenCover(item: $previewPresentation) { presentation in
      SubscriptionPreviewView(result: presentation.result, store: store) {
        try await store.preview(presentation.draft)
      }
    }
    .sheet(isPresented: $showsTagPicker) {
      let crossModule = tabStores.crossModuleTagOptions(
        for: .subscriptions,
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
    .sheet(isPresented: $showsSubscriptionTagPicker) {
      // 组合订阅的关联订阅标签（subscriptionTags）严格关闭跨模块建议（对齐前端 :show-other-modules="tagType !== 'linkTag'"）
      ResourceTagPickerSheet(
        tagsText: $draft.subscriptionTags,
        suggestions: store.linkableSubscriptionTags,
        otherModuleTags: [],
        showOtherModules: false
      )
    }
    .onChange(of: syncBus.tagMutationRevision) { _, _ in
      guard let mutation = syncBus.lastTagMutation?.action.tagMutation else { return }
      draft.tags = ResourceTags.transformString(draft.tags, mutation: mutation)
      baselineDraft.tags = ResourceTags.transformString(baselineDraft.tags, mutation: mutation)
      draft.subscriptionTags = ResourceTags.transformString(
        draft.subscriptionTags,
        mutation: mutation
      )
      baselineDraft.subscriptionTags = ResourceTags.transformString(
        baselineDraft.subscriptionTags,
        mutation: mutation
      )
    }
    .sheet(isPresented: $showsIconLibrary) {
      IconLibrarySheet(iconURL: $draft.icon)
    }
    .sheet(isPresented: $showsAgeKeyHelper) {
      AgeKeyHelperSheet(value: $draft.agePublicKey, mode: .publicKey)
    }
    .fullScreenCover(isPresented: $showsLocalContentEditor) {
      LocalSubscriptionContentEditorView(
        title: draft.normalizedName.isEmpty ? L10n.tr("本地节点源码") : draft.normalizedName,
        content: $draft.content
      )
    }
    .onDisappear {
      previewTask?.cancel()
    }
  }

  private var navigationTitleKey: String {
    switch route {
    case .create(let kind):
      L10n.tr("新建%@", kind.title)
    case .editSubscription, .editCollection:
      L10n.tr("订阅编辑")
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
            Text(L10n.tr("基础与来源"))
          case .pipeline:
            Text(L10n.tr("节点操作管线 (%lld)", Int64(draft.processes.count)))
          }
        }
        .accessibilityIdentifier("订阅编辑分段")
        .formBareRow()
      }

      switch selectedTab {
      case .general:
        iconPreviewSection
        identitySection
        sourceSection
        advancedSection
      case .pipeline:
        CommonBlockView(quickSetting: $draft.quickSetting)
        ProcessChainEditor(
          processes: $draft.processes,
          previewExcludedProcessIDs: $previewExcludedProcessIDs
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
            name: draft.displayName.isEmpty ? draft.name : draft.displayName,
            isIconColor: draft.isIconColor,
            iconFit: draft.iconFit ?? .contain,
            fallbackSystemImage: draft.kind.icon,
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

  private var previewDisplayTitle: String {
    let display = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    if !display.isEmpty { return display }
    let name = draft.normalizedName
    if !name.isEmpty { return name }
    return L10n.tr("未命名%@", draft.kind.title)
  }

  // MARK: - 卡片 1：标识信息

  private var identitySection: some View {
    Section {
      VStack(alignment: .leading, spacing: 3) {
        TextField(L10n.tr("名称（必填，唯一键）"), text: $draft.name)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .accessibilityIdentifier("订阅名称")
        if draft.originalName != nil {
          Text(L10n.tr("修改唯一键会同步更新该订阅的下载路径"))
            .font(SubStoreTypography.pill)
            .foregroundStyle(SubStorePalette.ink3)
        }
      }

      TextField(L10n.tr("显示名称（可选）"), text: $draft.displayName)
        .accessibilityIdentifier("显示名称")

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
      .accessibilityValue(
        draft.normalizedTags.isEmpty ? L10n.tr("未选择") : draft.normalizedTags.joined(separator: "、")
      )
    } header: {
      Text(L10n.tr("标识信息"))
    }
  }

  // MARK: - 卡片 2：来源内容

  @ViewBuilder
  private var sourceSection: some View {
    if draft.kind == .subscription {
      Section {
        SubStoreSegmented(
          selection: $draft.source,
          options: SubscriptionSource.allCases
        ) { source in
          Text(source.title)
        }
        .padding(.vertical, 4)

        if draft.source == .remote {
          VStack(alignment: .leading, spacing: 6) {
            Text(L10n.tr("订阅地址（支持多行）"))
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.ink3)
            TextField(
              "https://example.com/sub",
              text: $draft.url,
              axis: .vertical
            )
            .font(SubStoreTypography.code)
            .lineLimit(3...8)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
            .accessibilityIdentifier("远程订阅链接")
          }
          .padding(.vertical, 4)
        } else {
          SubStoreCodePreviewCard(
            content: draft.content,
            language: SubStoreCodeLanguage.detect(content: draft.content),
            placeholder: L10n.tr("点击粘贴或编辑节点 URI / Base64 / YAML 内容"),
            previewLines: 6
          ) {
            showsLocalContentEditor = true
          }
          .padding(.vertical, 4)
          .accessibilityIdentifier("打开本地源码编辑")
        }
      } header: {
        Text(L10n.tr("来源内容"))
      }
    } else {
      Section {
        Button {
          showsSubscriptionTagPicker = true
        } label: {
          FormChevronRow {
            VStack(alignment: .leading, spacing: 6) {
              HStack {
                Text(L10n.tr("按标签动态包含"))
                  .foregroundStyle(SubStorePalette.ink)
                Spacer()
                if draft.normalizedSubscriptionTags.isEmpty {
                  Text(L10n.tr("未选择"))
                    .font(SubStoreTypography.formValue)
                    .foregroundStyle(SubStorePalette.ink3)
                }
              }
              if !draft.normalizedSubscriptionTags.isEmpty {
                ScrollView(.horizontal) {
                  HStack(spacing: 6) {
                    ForEach(draft.normalizedSubscriptionTags, id: \.self) { tag in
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
        .accessibilityIdentifier("选择关联订阅标签")
        .accessibilityValue(
          draft.normalizedSubscriptionTags.isEmpty
            ? L10n.tr("未选择")
            : draft.normalizedSubscriptionTags.joined(separator: "、")
        )

        Toggle(L10n.tr("透传首条订阅流量"), isOn: $draft.firstSubFlow)

        if !draft.subscriptions.isEmpty {
          VStack(alignment: .leading, spacing: 6) {
            Text(L10n.tr("合并顺序（已选 %lld 条）", Int64(draft.subscriptions.count)))
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.ink3)

            ForEach(Array(draft.subscriptions.enumerated()), id: \.element) { index, name in
              HStack(spacing: 8) {
                Text(verbatim: "\(index + 1).")
                  .font(SubStoreTypography.facts)
                  .monospacedDigit()
                  .foregroundStyle(SubStorePalette.ink3)
                  .frame(width: 22, alignment: .leading)
                Text(verbatim: subscriptionTitle(for: name))
                  .font(SubStoreTypography.body)
                  .foregroundStyle(SubStorePalette.ink)
                  .lineLimit(1)
                Spacer()
                Button {
                  moveSelectedSubscription(at: index, offset: -1)
                } label: {
                  Image(systemName: "arrow.up")
                    .font(SubStoreTypography.icon(13, .semibold))
                }
                .buttonStyle(.plain)
                .disabled(index == 0)
                .foregroundStyle(index == 0 ? SubStorePalette.disabled : SubStorePalette.ink2)

                Button {
                  moveSelectedSubscription(at: index, offset: 1)
                } label: {
                  Image(systemName: "arrow.down")
                    .font(SubStoreTypography.icon(13, .semibold))
                }
                .buttonStyle(.plain)
                .disabled(index == draft.subscriptions.count - 1)
                .foregroundStyle(
                  index == draft.subscriptions.count - 1
                    ? SubStorePalette.disabled
                    : SubStorePalette.ink2
                )
              }
              .padding(.vertical, 3)
            }
          }
        }

        ForEach(store.subscriptions) { subscription in
          Toggle(
            subscription.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? subscription.name,
            isOn: subscriptionSelectionBinding(subscription.name)
          )
        }
      } header: {
        Text(L10n.tr("关联单条订阅"))
      }
    }
  }

  // MARK: - 卡片 3：高级与安全

  private var advancedSection: some View {
    Section {
      DisclosureGroup(L10n.tr("高级与安全配置"), isExpanded: $expandsAdvanced) {
        if draft.kind == .subscription, draft.source == .remote {
          Toggle(L10n.tr("透传 User-Agent"), isOn: $draft.passThroughUA)
          TextField(L10n.tr("自定义 User-Agent"), text: $draft.userAgent)
            .disabled(draft.passThroughUA)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        }

        if draft.kind == .subscription {
          Picker(L10n.tr("合并来源"), selection: $draft.mergeSources) {
            Text(L10n.tr("不合并")).tag("")
            Text(L10n.tr("本地优先")).tag("localFirst")
            Text(L10n.tr("远程优先")).tag("remoteFirst")
          }

          if draft.source == .remote
            || ["localFirst", "remoteFirst"].contains(draft.mergeSources)
          {
            Toggle(L10n.tr("禁用远程缓存"), isOn: $draft.noCache)
          }

          Picker(L10n.tr("远程失败策略"), selection: $draft.ignoreFailedRemoteSub) {
            Text(L10n.tr("严格报错")).tag("disabled")
            Text(L10n.tr("静默忽略")).tag("quiet")
            Text(L10n.tr("使用缓存")).tag("cache")
          }
        }

        Toggle(L10n.tr("不查询订阅流量信息"), isOn: $draft.noFlow)

        TextField(L10n.tr("自定义流量信息（subUserinfo）"), text: $draft.subUserinfo, axis: .vertical)
          .lineLimit(1...3)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()

        TextField(L10n.tr("代理 / 节点 / 策略（proxy）"), text: $draft.proxy, axis: .vertical)
          .lineLimit(1...3)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()

        TextField(L10n.tr("age 加密公钥"), text: $draft.agePublicKey, axis: .vertical)
          .font(SubStoreTypography.code)
          .lineLimit(1...3)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .accessibilityIdentifier("age 加密公钥字段")

        Button {
          showsAgeKeyHelper = true
        } label: {
          Label(L10n.tr("打开 age 密钥助手"), systemImage: "key.horizontal")
            .labelStyle(FormTintedLabelStyle())
        }
        .accessibilityIdentifier("打开 age 密钥助手")
      }
      .tint(SubStorePalette.control)
    } header: {
      Text(L10n.tr("高级与安全"))
    }
  }

  // MARK: - 底部统一实色托盘

  private var bottomActionTray: some View {
    FormBottomActionBar {
      Button {
        dismissKeyboard()
        if isPreviewing {
          previewTask?.cancel()
        } else if validateDraft() {
          previewTask = Task { await preview() }
        }
      } label: {
        if isPreviewing {
          HStack(spacing: 6) {
            ProgressView()
              .controlSize(.small)
            Text(L10n.tr("取消预览"))
          }
        } else {
          Label(L10n.tr("即时预览"), systemImage: "eye")
        }
      }
      .buttonStyle(.secondary(.large, fill: true))
      .accessibilityIdentifier("即时预览")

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
      .accessibilityIdentifier("保存订阅")
    }
  }

  // MARK: - 状态与逻辑

  private func subscriptionTitle(for name: String) -> String {
    if let match = store.subscriptions.first(where: { $0.name == name }) {
      let display = match.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
      if let display, !display.isEmpty { return display }
    }
    return name
  }

  private func moveSelectedSubscription(at index: Int, offset: Int) {
    let target = index + offset
    guard draft.subscriptions.indices.contains(index),
      draft.subscriptions.indices.contains(target)
    else { return }
    draft.subscriptions.swapAt(index, target)
  }

  private func subscriptionSelectionBinding(_ name: String) -> Binding<Bool> {
    Binding {
      draft.subscriptions.contains(name)
    } set: { selected in
      if selected {
        if !draft.subscriptions.contains(name) {
          draft.subscriptions.append(name)
        }
      } else {
        draft.subscriptions.removeAll { $0 == name }
      }
    }
  }

  private func loadDraft() async {
    isLoading = true
    loadError = nil
    do {
      draft = try await store.detailDraft(for: route)
      baselineDraft = draft
      previewExcludedProcessIDs.removeAll()
      expandsAdvanced = hasNonDefaultAdvancedValues(draft)
      isLoading = false
    } catch {
      loadError = error.localizedDescription
      isLoading = false
    }
  }

  private func hasNonDefaultAdvancedValues(_ value: SubscriptionDraft) -> Bool {
    value.passThroughUA
      || !value.userAgent.isEmpty
      || !value.mergeSources.isEmpty
      || value.noCache
      || value.noFlow
      || !value.subUserinfo.isEmpty
      || !value.proxy.isEmpty
      || !value.agePublicKey.isEmpty
      || value.ignoreFailedRemoteSub != "disabled"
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

  private func validateDraft() -> Bool {
    guard let issue = store.validationIssue(for: draft) else { return true }
    selectedTab = .general
    validationMessage = issue.message
    return false
  }

  private func preview() async {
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
      previewPresentation = PreviewPresentation(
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

/// 本地订阅源码全屏高亮编辑器。
private struct LocalSubscriptionContentEditorView: View {
  let title: String
  @Binding var content: String
  @State private var language: SubStoreCodeLanguage

  init(title: String, content: Binding<String>) {
    self.title = title
    _content = content
    _language = State(initialValue: SubStoreCodeLanguage.detect(content: content.wrappedValue))
  }

  var body: some View {
    SubStoreCodeEditorView(
      title: title,
      text: $content,
      language: $language
    )
  }
}

private struct PreviewPresentation: Identifiable {
  let id = UUID()
  let result: SubscriptionPreviewResult
  let draft: SubscriptionDraft
}
