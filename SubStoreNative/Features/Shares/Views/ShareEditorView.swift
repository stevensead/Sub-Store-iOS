import SwiftUI
import UIKit

/// 分享编辑器（大尺寸 `.sheet` + `DeskFormStyle` + `SoftSwitch`，支持 3 种失效模式、Token 重复校验与实时链接/二维码预览，彻底清零 `.navigationBarBackButtonHidden` 与 `Task.sleep`）。
struct ShareEditorView: View {
  enum WorkspaceTab: String, CaseIterable, Identifiable {
    case general
    case policy

    var id: Self { self }
  }

  @Environment(AppState.self) private var appState
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(AppTabStores.self) private var tabStores
  @Environment(ResourceSyncBus.self) private var syncBus

  let route: SharesRoute
  let store: SharesStore
  let onClose: () -> Void
  var onDidMutate: (() -> Void)?

  @State private var draft = ShareDraft()
  @State private var baselineDraft = ShareDraft()
  @State private var selectedTab = WorkspaceTab.general
  @State private var loadError: String?
  @State private var showsDiscardConfirmation = false
  @State private var validationMessage: String?
  @State private var showsTagPicker = false
  @State private var showsIconLibrary = false
  @State private var showsAgeKeyHelper = false
  @State private var showsSourcePicker = false
  @State private var showsExpirationDatePicker = false
  @State private var compatibilityAlert: CompatibilityAlert?
  @State private var copyFeedbackTrigger = 0

  var body: some View {
    Group {
      if let loadError {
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
            loadDraft()
          }
          .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
          Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .deskGround()
      } else {
        editorBody
      }
    }
    .navigationTitle(isEditing ? L10n.tr("分享编辑") : L10n.tr("新建分享"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button(L10n.tr("取消")) {
          requestDismiss()
        }
        .disabled(store.writeState == .submitting)
        .accessibilityIdentifier("关闭分享编辑")
      }
      ToolbarItem(placement: .confirmationAction) {
        Button(L10n.tr("保存")) {
          Task { await submitSave() }
        }
        .fontWeight(.semibold)
        .disabled(loadError != nil || store.writeState == .submitting)
        .accessibilityIdentifier("顶栏保存分享")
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
    .sensoryFeedback(.selection, trigger: copyFeedbackTrigger)
    .task { loadDraft() }
    .sheet(isPresented: $showsTagPicker) {
      let crossModule = tabStores.crossModuleTagOptions(
        for: .shares,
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
          itemID: draft.sourceName
        )
      ) { selection in
        draft.type = ShareResourceType(rawValue: selection.groupID)
        draft.sourceName = selection.itemID
      }
    }
    .sheet(isPresented: $showsExpirationDatePicker) {
      ShareExpirationDatePickerSheet(selection: draft.exactDate) {
        draft.exactDate = $0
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
        reason: L10n.tr("当前分享的修改尚未保存，放弃后无法恢复。"),
        confirmTitle: L10n.tr("放弃更改"),
        cancelTitle: L10n.tr("继续编辑")
      ) {
        draft = baselineDraft
        onClose()
      }
    }
    .alert(
      compatibilityAlert?.title ?? "",
      isPresented: Binding(
        get: { compatibilityAlert != nil },
        set: { if !$0 { compatibilityAlert = nil } }
      )
    ) {
      Button(L10n.tr("好"), role: .cancel) {}
    } message: {
      Text(compatibilityAlert?.message ?? "")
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
            Text(L10n.tr("来源与策略"))
          case .policy:
            Text(L10n.tr("外观与安全"))
          }
        }
        .accessibilityIdentifier("分享编辑分段")
        .formBareRow()
      }

      switch selectedTab {
      case .general:
        sourceSection
        expirationSection
        tokenAndPreviewSection
      case .policy:
        iconPreviewSection
        identitySection
        encryptionSection
      }
    }
    .deskForm()
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      bottomActionTray
    }
  }

  // MARK: - 来源选择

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
      .disabled(isEditing)
      .accessibilityIdentifier("分享 来源选择")
      .accessibilityValue(sourceSummary)
    } header: {
      Text(L10n.tr("被分享的资源"))
    } footer: {
      if isEditing {
        FormFootnoteMark {
          Text(L10n.tr("编辑已有分享时来源资源不可变更；如需更换来源请新建分享。"))
        }
      }
    }
  }

  // MARK: - 3 种失效模式（按时长含长期有效 / 按日期时间 / 按次数）

  private var expirationSection: some View {
    Section {
      Picker(L10n.tr("失效方式"), selection: $draft.expirationMode) {
        ForEach(ShareExpirationMode.editorCases, id: \.self) { mode in
          Text(verbatim: mode.title).tag(mode)
        }
      }
      .accessibilityIdentifier("分享 失效方式")

      switch draft.expirationMode {
      case .forever:
        LabeledContent(L10n.tr("有效期"), value: L10n.tr("长期有效"))
      case .duration:
        if !draft.isLifetimeExpiration {
          HStack {
            Text(L10n.tr("有效时长"))
              .foregroundStyle(SubStorePalette.ink)
            Spacer()
            TextField(L10n.tr("例如 30"), text: $draft.expiresValue)
              .keyboardType(.decimalPad)
              .multilineTextAlignment(.trailing)
              .monospacedDigit()
              .frame(maxWidth: 120)
              .accessibilityIdentifier("分享有效时长")
          }
        }
        Picker(L10n.tr("时长单位"), selection: $draft.expiresUnit) {
          ForEach(ShareExpirationUnit.allCases) { unit in
            Text(verbatim: unit.title).tag(unit)
          }
        }
        .accessibilityIdentifier("分享时长单位")
      case .dateTime:
        Button {
          showsExpirationDatePicker = true
        } label: {
          FormChevronRow {
            HStack {
              Text(L10n.tr("失效时间"))
                .foregroundStyle(SubStorePalette.ink)
              Spacer()
              Text(verbatim: ShareExpirationDateContract.formatted(draft.exactDate))
                .font(SubStoreTypography.formValue)
                .monospacedDigit()
                .foregroundStyle(SubStorePalette.ink2)
            }
          }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("分享 失效时间选择")
        .accessibilityValue(ShareExpirationDateContract.formatted(draft.exactDate))
      case .count:
        HStack {
          Text(L10n.tr("可使用总次数"))
            .foregroundStyle(SubStorePalette.ink)
          Spacer()
          TextField(L10n.tr("例如 10"), text: $draft.count)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(maxWidth: 120)
            .accessibilityIdentifier("分享可用次数")
        }
        LabeledContent(L10n.tr("已使用次数")) {
          Text(verbatim: draft.usedCount.isEmpty ? "0" : draft.usedCount)
            .font(SubStoreTypography.formValue)
            .monospacedDigit()
            .foregroundStyle(SubStorePalette.ink3)
        }
      case .unknown:
        Text(L10n.tr("当前版本无法编辑此失效方式"))
          .foregroundStyle(SubStorePalette.ink3)
      }
    } header: {
      Text(L10n.tr("失效策略"))
    }
  }

  // MARK: - 自定义 Token 与实时链接 / 二维码预览

  private var tokenAndPreviewSection: some View {
    let duplicateToken = store.isTokenDuplicate(draft)
    return Section {
      VStack(alignment: .leading, spacing: 6) {
        TextField(L10n.tr("自定义 Token（留空自动生成）"), text: $draft.token)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .font(SubStoreTypography.code)
          .accessibilityIdentifier("分享 Token")

        if duplicateToken {
          SubStoreBanner(tone: .bad, systemImage: "exclamationmark.triangle.fill") {
            Text(L10n.tr("该 Token 已被其他分享使用，请更换唯一值。"))
          }
        }
      }

      if let previewURL = store.previewPublicURL(for: draft) {
        VStack(spacing: 12) {
          HStack {
            Text(L10n.tr("实时分享预览"))
              .font(SubStoreTypography.section)
              .foregroundStyle(SubStorePalette.ink2)
            Spacer()
            Button {
              UIPasteboard.general.string = previewURL.absoluteString
              copyFeedbackTrigger += 1
              notifications.show(
                title: L10n.tr("预览链接已复制"),
                kind: .success,
                channel: "shares.editor.preview"
              )
            } label: {
              Label(L10n.tr("复制"), systemImage: "doc.on.doc")
            }
            .buttonStyle(.quiet(.small))
          }

          QRCodeImage(
            value: previewURL.absoluteString,
            maximumDimension: 180,
            accessibilityLabel: L10n.tr("实时分享二维码")
          )
          .padding(12)
          .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

          Text(verbatim: previewURL.absoluteString)
            .font(SubStoreTypography.code)
            .foregroundStyle(SubStorePalette.ink3)
            .multilineTextAlignment(.center)
            .textSelection(.enabled)
            .lineLimit(3)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
      } else if let issue = store.sharePublicURLIssue {
        SubStoreBanner(tone: .warn, systemImage: "exclamationmark.triangle.fill") {
          Text(verbatim: issue)
        }
      } else {
        Text(L10n.tr("输入自定义 Token 或保存后将实时生成公开分享链接与二维码。"))
          .font(SubStoreTypography.facts)
          .foregroundStyle(SubStorePalette.ink3)
      }
    } header: {
      Text(L10n.tr("Token 与实时预览"))
    }
  }

  // MARK: - 外观与图标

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

  // MARK: - 名称与标签

  private var identitySection: some View {
    Section {
      TextField(L10n.tr("显示名称（可选）"), text: $draft.displayName)
        .accessibilityIdentifier("分享显示名称")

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

  // MARK: - Age 加密

  private var encryptionSection: some View {
    Section {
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
      Text(L10n.tr("加密保护"))
    }
  }

  // MARK: - 底部玻璃托盘

  private var bottomActionTray: some View {
    FormBottomActionBar {
      Button {
        Task { await submitSave() }
      } label: {
        if store.writeState == .submitting {
          ProgressView()
            .tint(SubStorePalette.primaryInk)
        } else {
          Label(L10n.tr("保存并复制链接"), systemImage: "checkmark")
        }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(store.writeState == .submitting || store.isTokenDuplicate(draft))
      .accessibilityIdentifier("保存分享")
    }
  }

  // MARK: - 辅助逻辑

  private var previewDisplayTitle: String {
    let display = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    if !display.isEmpty { return display }
    if !draft.normalizedSourceName.isEmpty { return draft.normalizedSourceName }
    return L10n.tr("未命名分享")
  }

  private var tagSummary: String {
    let tags = draft.normalizedTags
    return tags.isEmpty ? L10n.tr("未选择") : tags.joined(separator: "、")
  }

  private var sourceGroups: [ResourceSourceGroup] {
    var groups: [ResourceSourceGroup] =
      ShareResourceType.knownCases.map { type in
        var items = store.sourceNames(for: type).map {
          ResourceSourceItem(
            id: $0,
            title: store.sourceDisplayName(for: type, name: $0)
          )
        }
        if type == draft.type,
          !draft.sourceName.isEmpty,
          !items.contains(where: { $0.id == draft.sourceName })
        {
          items.insert(
            ResourceSourceItem(
              id: draft.sourceName,
              title: draft.sourceName,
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

    if !ShareResourceType.knownCases.contains(draft.type) {
      groups.insert(
        ResourceSourceGroup(
          id: draft.type.rawValue,
          title: draft.type.title,
          systemImage: draft.type.systemImage,
          items: draft.sourceName.isEmpty
            ? []
            : [
              ResourceSourceItem(
                id: draft.sourceName,
                title: draft.sourceName,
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
      draft.sourceName.isEmpty
      ? L10n.tr("请选择")
      : store.sourceDisplayName(for: draft.type, name: draft.sourceName)
    return "\(draft.type.title) · \(name)"
  }

  private var isEditing: Bool {
    if case .edit = route { return true }
    return false
  }

  private func loadDraft() {
    do {
      draft = try store.draft(for: route)
      baselineDraft = draft
      loadError = nil
    } catch {
      loadError = error.localizedDescription
    }
  }

  private var isDirty: Bool {
    loadError == nil && draft != baselineDraft
  }

  private func requestDismiss() {
    dismissKeyboard()
    if isDirty {
      showsDiscardConfirmation = true
    } else {
      onClose()
    }
  }

  private func submitSave() async {
    dismissKeyboard()
    guard draft.isValid, !store.isTokenDuplicate(draft) else {
      selectedTab = .general
      validationMessage =
        store.isTokenDuplicate(draft)
        ? L10n.tr("自定义 Token 已被占用，请更换")
        : L10n.tr("请检查来源资源与失效策略参数是否完整有效")
      return
    }

    if draft.expirationMode == .dateTime {
      do {
        let environment = try await appState.refreshEnvironment()
        guard ShareExpirationDateContract.supportsBackendVersion(environment.version) else {
          selectedTab = .general
          compatibilityAlert = CompatibilityAlert(
            title: L10n.tr("无法使用按日期时间失效"),
            message: L10n.tr(
              "当前后端版本为 %@，按日期时间失效需要 %@ 或更高版本。",
              environment.version ?? L10n.tr("未知"),
              ShareExpirationDateContract.minimumBackendVersion
            )
          )
          return
        }
      } catch is CancellationError {
        return
      } catch {
        selectedTab = .general
        compatibilityAlert = CompatibilityAlert(
          title: L10n.tr("无法使用按日期时间失效"),
          message: L10n.tr("无法刷新后端版本，请检查连接后重试。")
        )
        return
      }
    } else if draft.isLifetimeExpiration || draft.expirationMode == .forever {
      do {
        let environment = try await appState.refreshEnvironment()
        guard ShareExpirationDateContract.supportsLifetimeBackendVersion(environment.version) else {
          selectedTab = .general
          compatibilityAlert = CompatibilityAlert(
            title: L10n.tr("当前后端暂不支持长期有效"),
            message: L10n.tr(
              "检测到后端版本为 %@，需要升级到 %@ 或更高版本后，才能保存长期有效的分享。",
              environment.version ?? L10n.tr("未知"),
              ShareExpirationDateContract.minimumLifetimeBackendVersion
            )
          )
          return
        }
      } catch is CancellationError {
        return
      } catch {
        selectedTab = .general
        compatibilityAlert = CompatibilityAlert(
          title: L10n.tr("暂时无法验证后端版本"),
          message: L10n.tr("请检查当前后端连接是否正常，然后重试保存长期有效的分享。")
        )
        return
      }
    }

    if let url = await store.save(draft) {
      UIPasteboard.general.string = url.absoluteString
      onDidMutate?()
      onClose()
    } else if case .failed(let message) = store.writeState {
      validationMessage = message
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

private struct CompatibilityAlert: Equatable {
  let title: String
  let message: String
}
