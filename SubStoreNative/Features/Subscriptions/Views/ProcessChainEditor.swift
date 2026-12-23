import SwiftUI
import UIKit

/// 节点处理管线列表：
/// 摘要化卡片（`SubStoreBubble` + 标题 + `ProcessSummaryFormatter` 实时摘要 + `SoftSwitch`）+ 滑动/长按零拥挤菜单 + 原生 `EditMode` 拖拽排序。
struct ProcessChainEditor: View {
  @Binding var processes: [SubscriptionProcess]
  @Binding var previewExcludedProcessIDs: Set<String>
  var allowedTypes: Set<String>?
  var context: ProcessEditorContext = .subscription

  @State private var showsCatalog = false
  @State private var editingProcess: ProcessPresentation?
  @State private var editingScript: ProcessPresentation?
  @State private var helpContent: ProcessChainHelpContent?
  @State private var pendingDeletion: ProcessPresentation?
  @State private var importError: String?
  @State private var isReordering = false

  var body: some View {
    Section {
      if processes.isEmpty {
        EmptyStateCard(
          systemImage: "point.3.connected.trianglepath.dotted",
          title: L10n.tr("还没有节点操作"),
          message: L10n.tr("添加过滤、排序、重命名、去重或脚本处理器，按顺序编排你的节点管线。"),
          tone: .blue,
          actionTitle: L10n.tr("添加操作"),
          actionSystemImage: "plus"
        ) {
          showsCatalog = true
        }
        .formBareRow()
      } else {
        ForEach(Array(processes.enumerated()), id: \.element.id) { index, process in
          processCardRow(process, index: index)
        }
        .onMove { offsets, destination in
          processes.move(fromOffsets: offsets, toOffset: destination)
        }
      }
    } header: {
      HStack(spacing: 8) {
        FormCountedHeader(title: Text(L10n.tr("操作链")), count: processes.count)
        Spacer()
        if !processes.isEmpty {
          Button(isReordering ? L10n.tr("完成") : L10n.tr("排序")) {
            withAnimation(.snappy(duration: 0.2)) {
              isReordering.toggle()
            }
          }
          .font(SubStoreTypography.buttonSmall)
          .foregroundStyle(SubStorePalette.primaryInk)
          .accessibilityIdentifier("切换操作链排序模式")
        }

        Menu {
          Button(L10n.tr("从剪贴板导入"), systemImage: "doc.on.clipboard") {
            importFromPasteboard()
          }
          Button(L10n.tr("复制全部操作"), systemImage: "doc.on.doc") {
            copyAll()
          }
          .disabled(processes.isEmpty)
        } label: {
          Image(systemName: "ellipsis")
            .font(SubStoreTypography.icon(16, .medium))
            .foregroundStyle(SubStorePalette.ink2)
        }
        .accessibilityLabel(L10n.tr("操作链更多功能"))

        Button {
          helpContent = .overview
        } label: {
          Image(systemName: "questionmark.circle")
            .font(SubStoreTypography.icon(16, .medium))
            .foregroundStyle(SubStorePalette.ink2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.tr("节点操作帮助"))
        .accessibilityIdentifier("节点操作帮助")
      }
    } footer: {
      FormFootnoteMark {
        Text(L10n.tr("单击卡片配置参数，左滑删除，右滑复制或切换预览；操作按自上而下顺序执行。"))
      }
    }
    .environment(\.editMode, .constant(isReordering ? .active : .inactive))

    if !processes.isEmpty {
      Section {
        Button {
          showsCatalog = true
        } label: {
          Label(L10n.tr("添加操作"), systemImage: "plus.circle.fill")
            .labelStyle(FormTintedLabelStyle())
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .accessibilityIdentifier("添加操作")
      }
    }

    Color.clear
      .frame(height: 0)
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
      .listRowInsets(EdgeInsets())
      .sheet(isPresented: $showsCatalog) {
        ProcessCatalogSheet(allowedTypes: allowedTypes) { definition in
          let created = definition.makeProcess()
          processes.append(created)
          showsCatalog = false
        }
      }
      .sheet(item: $editingProcess) { presentation in
        ProcessOperatorEditorSheet(
          process: presentation.process,
          participatesInPreview: isParticipatingInPreview(presentation.process)
        ) { updated, participatesInPreview in
          if let index = processes.firstIndex(where: { $0.id == updated.id }) {
            processes[index] = updated
          }
          setPreviewParticipation(participatesInPreview, for: updated)
        }
      }
      .sheet(item: $editingScript) { presentation in
        ScriptProcessEditor(process: presentation.process, context: context) { updated in
          guard let index = processes.firstIndex(where: { $0.id == updated.id }) else { return }
          processes[index] = updated
        }
      }
      .sheet(item: $helpContent) { content in
        ProcessChainHelpSheet(content: content)
          .presentationDetents([.medium, .large])
          .presentationDragIndicator(.visible)
      }
      .sheet(item: $pendingDeletion) { presentation in
        let definition = ProcessDefinition.definition(for: presentation.process.type)
        SubStoreConfirmSheet.destructive(
          title: L10n.tr("删除操作"),
          subject: SubStoreConfirmSheet.Subject(
            icon: definition?.systemImage ?? "puzzlepiece.extension",
            name: displayName(presentation),
            meta: ProcessSummaryFormatter.summarize(presentation.process)
          ),
          reason: L10n.tr("删除后无法恢复；如果只是暂时停用，可以关闭右侧开关。"),
          confirmTitle: L10n.tr("删除操作")
        ) {
          deleteProcess(presentation.process)
        }
      }
      .alert(
        L10n.tr("无法导入操作链"),
        isPresented: Binding(
          get: { importError != nil },
          set: { if !$0 { importError = nil } }
        )
      ) {
        Button(L10n.tr("确定")) {}
      } message: {
        Text(importError ?? "")
      }
  }

  // MARK: - 摘要卡片行（零拥挤）

  private func processCardRow(_ process: SubscriptionProcess, index: Int) -> some View {
    let definition = ProcessDefinition.definition(for: process.type)
    let isDisabled = process.disabled == true
    let canPreview = ProcessPreviewContract.canPreview(process)
    let previewExcluded = !canPreview || (process.id.map(previewExcludedProcessIDs.contains) ?? false)
    let tone = categoryTone(for: definition?.category)
    let title = displayName(for: process, definition: definition)
    let hasCustomName = !(process.customName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    let summary = ProcessSummaryFormatter.summarize(process)

    return HStack(spacing: 12) {
      Button {
        openEditor(for: process)
      } label: {
        HStack(spacing: 11) {
          SubStoreBubble(size: 28, fill: tone.tint) {
            Image(systemName: definition?.systemImage ?? "puzzlepiece.extension")
              .font(SubStoreTypography.icon(13.5, .medium))
              .foregroundStyle(tone.ink)
          }
          .opacity(isDisabled ? 0.5 : 1)

          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(verbatim: title)
                .font(SubStoreTypography.rowTitle)
                .foregroundStyle(isDisabled ? SubStorePalette.disabled : SubStorePalette.ink)
                .lineLimit(1)

              if hasCustomName, let nativeTitle = definition?.title {
                KindTag(verbatim: nativeTitle)
              }
            }

            Text(verbatim: summary)
              .font(SubStoreTypography.facts)
              .foregroundStyle(isDisabled ? SubStorePalette.faint : SubStorePalette.ink3)
              .lineLimit(1)
          }

          Spacer(minLength: 4)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier(
        ScriptProcessContract.supports(process.type)
          ? "编辑\(definition?.title ?? process.type)"
          : "编辑处理器-\(process.type)"
      )

      if previewExcluded {
        Image(systemName: "eye.slash")
          .font(SubStoreTypography.icon(13, .medium))
          .foregroundStyle(SubStorePalette.faint)
          .accessibilityLabel(canPreview ? L10n.tr("已排除即时预览") : L10n.tr("不支持即时预览"))
      }

      SoftSwitch(on: enabledBinding(for: process, fallbackIndex: index))
        .controlSize(.small)
        .accessibilityLabel(L10n.tr("启用 %@", title))
        .accessibilityIdentifier("启用处理器-\(process.type)")
    }
    .padding(.vertical, 3)
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button {
        pendingDeletion = ProcessPresentation(process: process)
      } label: {
        Label(L10n.tr("删除"), systemImage: "trash")
      }
      .tint(SubStorePalette.swipeDanger)
      .accessibilityIdentifier("删除处理器-\(process.type)")
    }
    .swipeActions(edge: .leading, allowsFullSwipe: false) {
      if canPreview {
        Button {
          togglePreviewParticipation(for: process)
        } label: {
          Label(
            previewExcluded ? L10n.tr("参与预览") : L10n.tr("排除预览"),
            systemImage: previewExcluded ? "eye" : "eye.slash"
          )
        }
        .tint(SubStorePalette.swipeControl)
      }

      Button {
        copy(process)
      } label: {
        Label(L10n.tr("复制 JSON"), systemImage: "doc.on.doc")
      }
      .tint(SubStorePalette.swipeNeutral)
    }
    .contextMenu {
      Button(L10n.tr("编辑配置"), systemImage: "slider.horizontal.3") {
        openEditor(for: process)
      }
      Button(L10n.tr("复制 JSON"), systemImage: "doc.on.doc") {
        copy(process)
      }
      Button(
        isDisabled ? L10n.tr("启用处理器") : L10n.tr("停用处理器"),
        systemImage: isDisabled ? "power.circle" : "pause.circle"
      ) {
        let binding = enabledBinding(for: process, fallbackIndex: index)
        binding.wrappedValue.toggle()
      }
      if canPreview {
        Button(
          previewExcluded ? L10n.tr("参与即时预览") : L10n.tr("从即时预览中排除"),
          systemImage: previewExcluded ? "eye" : "eye.slash"
        ) {
          togglePreviewParticipation(for: process)
        }
      }
      Button(L10n.tr("查看处理器说明"), systemImage: "questionmark.circle") {
        helpContent = .process(process)
      }
      Divider()
      Button(L10n.tr("删除操作"), systemImage: "trash", role: .destructive) {
        pendingDeletion = ProcessPresentation(process: process)
      }
    }
  }

  private func openEditor(for process: SubscriptionProcess) {
    if ScriptProcessContract.supports(process.type) {
      editingScript = ProcessPresentation(process: process)
    } else {
      editingProcess = ProcessPresentation(process: process)
    }
  }

  private func categoryTone(for category: ProcessCategory?) -> SubStoreTone {
    switch category {
    case .filter: .blue
    case .sortAndRename: .ok
    case .networkAndMerge: .attention
    case .scriptAndResponse: .violet
    case nil: .neutral
    }
  }

  // MARK: - 安全绑定（兼容 ProcessChainBindingTests 合约）

  private func enabledBinding(for process: SubscriptionProcess, fallbackIndex: Int) -> Binding<Bool> {
    Self.makeEnabledBinding(for: process, fallbackIndex: fallbackIndex, processes: $processes)
  }

  static func resolvedProcessIndex(
    for process: SubscriptionProcess,
    fallbackIndex: Int,
    in processes: [SubscriptionProcess]
  ) -> Int? {
    if let id = process.id {
      return processes.firstIndex(where: { $0.id == id })
    }
    guard processes.indices.contains(fallbackIndex) else { return nil }
    return fallbackIndex
  }

  static func makeEnabledBinding(
    for process: SubscriptionProcess,
    fallbackIndex: Int,
    processes: Binding<[SubscriptionProcess]>
  ) -> Binding<Bool> {
    Binding(
      get: {
        let current = processes.wrappedValue
        guard
          let resolved = resolvedProcessIndex(
            for: process,
            fallbackIndex: fallbackIndex,
            in: current
          )
        else {
          return false
        }
        return current[resolved].disabled != true
      },
      set: { isEnabled in
        let current = processes.wrappedValue
        guard
          let resolved = resolvedProcessIndex(
            for: process,
            fallbackIndex: fallbackIndex,
            in: current
          )
        else {
          return
        }
        processes.wrappedValue[resolved].disabled = !isEnabled
      }
    )
  }

  private func isParticipatingInPreview(_ process: SubscriptionProcess) -> Bool {
    ProcessPreviewContract.canPreview(process)
      && !(process.id.map(previewExcludedProcessIDs.contains) ?? false)
  }

  private func setPreviewParticipation(_ participates: Bool, for process: SubscriptionProcess) {
    guard let id = process.id, ProcessPreviewContract.canPreview(process) else { return }
    if participates {
      previewExcludedProcessIDs.remove(id)
    } else {
      previewExcludedProcessIDs.insert(id)
    }
  }

  private func togglePreviewParticipation(for process: SubscriptionProcess) {
    setPreviewParticipation(!isParticipatingInPreview(process), for: process)
  }

  private func copy(_ process: SubscriptionProcess) {
    if let data = try? JSONEncoder.pretty.encode(process) {
      UIPasteboard.general.string = String(data: data, encoding: .utf8)
    }
  }

  private func displayName(
    for process: SubscriptionProcess,
    definition: ProcessDefinition?
  ) -> String {
    process.customName.flatMap { $0.isEmpty ? nil : $0 } ?? definition?.title ?? process.type
  }

  private func displayName(_ presentation: ProcessPresentation) -> String {
    displayName(
      for: presentation.process,
      definition: ProcessDefinition.definition(for: presentation.process.type)
    )
  }

  private func deleteProcess(_ process: SubscriptionProcess) {
    if let id = process.id, let index = processes.firstIndex(where: { $0.id == id }) {
      processes.remove(at: index)
    } else if let index = processes.firstIndex(of: process) {
      processes.remove(at: index)
    }
    if let id = process.id {
      previewExcludedProcessIDs.remove(id)
    }
  }

  private func copyAll() {
    if let data = try? JSONEncoder.pretty.encode(processes) {
      UIPasteboard.general.string = String(data: data, encoding: .utf8)
    }
  }

  private func importFromPasteboard() {
    guard let value = UIPasteboard.general.string, let data = value.data(using: .utf8)
    else {
      importError = L10n.tr("剪贴板中没有文本")
      return
    }
    do {
      if let values = try? JSONDecoder().decode([SubscriptionProcess].self, from: data) {
        processes.append(contentsOf: values.map(normalizingID))
      } else {
        let value = try JSONDecoder().decode(SubscriptionProcess.self, from: data)
        processes.append(normalizingID(value))
      }
    } catch {
      importError = L10n.tr("剪贴板内容不是有效的 Sub-Store 操作 JSON")
    }
  }

  private func normalizingID(_ process: SubscriptionProcess) -> SubscriptionProcess {
    var value = process
    if value.id == nil || processes.contains(where: { $0.id == value.id }) {
      value.id = UUID().uuidString
    }
    return value
  }
}

private struct ProcessPresentation: Identifiable {
  let process: SubscriptionProcess
  var id: String { process.id ?? process.type }
}

// MARK: - 4 分类处理器目录 FittedSheet

private struct ProcessCatalogSheet: View {
  let allowedTypes: Set<String>?
  let onSelect: (ProcessDefinition) -> Void

  private var groups: [(category: ProcessCategory, items: [ProcessDefinition])] {
    ProcessDefinition.grouped(allowedTypes: allowedTypes)
  }

  var body: some View {
    FittedSheet(desk: true) {
      SheetHeader(L10n.tr("添加操作"), note: L10n.tr("按场景选择节点处理器并追加到管线末尾"))
    } content: {
      VStack(alignment: .leading, spacing: 18) {
        ForEach(groups, id: \.category.id) { group in
          VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: group.category.title)
              .font(SubStoreTypography.section)
              .foregroundStyle(SubStorePalette.ink3)
              .padding(.horizontal, 12)

            VStack(spacing: 0) {
              ForEach(Array(group.items.enumerated()), id: \.element.id) { index, definition in
                let isFirst = index == 0
                let isLast = index == group.items.count - 1
                let tone = tone(for: group.category)
                Button {
                  onSelect(definition)
                } label: {
                  HStack(spacing: 12) {
                    SubStoreBubble(size: 30, fill: tone.tint) {
                      Image(systemName: definition.systemImage)
                        .font(SubStoreTypography.icon(14, .medium))
                        .foregroundStyle(tone.ink)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                      Text(verbatim: definition.title)
                        .font(SubStoreTypography.body.weight(.medium))
                        .foregroundStyle(SubStorePalette.ink)
                      Text(verbatim: definition.summary)
                        .font(SubStoreTypography.facts)
                        .foregroundStyle(SubStorePalette.ink3)
                        .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "plus.circle")
                      .font(SubStoreTypography.icon(17, .medium))
                      .foregroundStyle(SubStorePalette.faint)
                  }
                  .padding(.horizontal, SubStoreMetrics.Spacing.formCardInnerHorizontal)
                  .padding(.vertical, 11)
                  .background(FormCardSlice(first: isFirst, last: isLast))
                  .overlay(alignment: .bottom) {
                    if !isLast {
                      Rectangle()
                        .fill(SubStorePalette.line)
                        .frame(height: SubStoreMetrics.Size.hairline)
                        .padding(.leading, 56)
                    }
                  }
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("添加处理器-\(definition.type)")
              }
            }
          }
        }
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.bottom, 24)
    }
    .accessibilityIdentifier("添加操作目录")
  }

  private func tone(for category: ProcessCategory) -> SubStoreTone {
    switch category {
    case .filter: .blue
    case .sortAndRename: .ok
    case .networkAndMerge: .attention
    case .scriptAndResponse: .violet
    }
  }
}

extension JSONEncoder {
  fileprivate static var pretty: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return encoder
  }
}
