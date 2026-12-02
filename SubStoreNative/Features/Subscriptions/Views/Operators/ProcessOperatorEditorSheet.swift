import SwiftUI
import UIKit

/// 统一操作符编辑壳：
/// 顶部 `SubStoreSegmented` 切换「可视化配置 / JSON 原文（高亮代码编辑器双向同步）」，
/// 内置自定义名称、预览参与开关、拖拽排序开关与处理器帮助说明。
struct ProcessOperatorEditorSheet: View {
  enum EditorMode: String, CaseIterable, Identifiable {
    case visual
    case rawJSON

    var id: Self { self }
    var title: String { self == .visual ? "可视化配置" : "JSON 原文" }
  }

  @Environment(\.dismiss) private var dismiss

  @State private var process: SubscriptionProcess
  @State private var visualDraft: OperatorVisualDraft
  @State private var mode: EditorMode
  @State private var jsonText: String
  @State private var jsonLanguage: SubStoreCodeLanguage = .json
  @State private var jsonSyncError: String?
  @State private var participatesInPreview: Bool
  @State private var editMode: EditMode = .inactive
  @State private var showsHelpSheet = false

  let canPreview: Bool
  let onSave: (SubscriptionProcess, Bool) -> Void

  init(
    process: SubscriptionProcess,
    participatesInPreview: Bool,
    onSave: @escaping (SubscriptionProcess, Bool) -> Void
  ) {
    let parsedDraft = OperatorArgumentsContract.draft(from: process)
    _process = State(initialValue: process)
    _visualDraft = State(initialValue: parsedDraft)
    _mode = State(initialValue: parsedDraft.supportsVisualForm ? .visual : .rawJSON)
    _jsonText = State(initialValue: OperatorArgumentsContract.prettyJSONString(from: process.args))
    _participatesInPreview = State(initialValue: participatesInPreview)
    self.canPreview = ProcessPreviewContract.canPreview(process)
    self.onSave = onSave
  }

  private var definition: ProcessDefinition? {
    ProcessDefinition.definition(for: process.type)
  }

  private var supportsReorderInVisualForm: Bool {
    switch visualDraft {
    case .regexFilter, .regexSort, .regexDelete, .regexRename, .handleDuplicate:
      true
    default:
      false
    }
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        if visualDraft.supportsVisualForm {
          SubStoreSegmented(
            selection: Binding(
              get: { mode },
              set: { switchMode(to: $0) }
            ),
            options: EditorMode.allCases
          ) { item in
            Text(verbatim: item.title)
          }
          .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
          .padding(.top, 8)
          .padding(.bottom, 10)
          .background(SubStorePalette.desk)
          .accessibilityIdentifier("处理器编辑模式分段")
        }

        if let jsonSyncError {
          SubStoreBanner(tone: .bad, systemImage: "exclamationmark.triangle.fill") {
            Text(verbatim: jsonSyncError)
          }
          .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
          .padding(.bottom, 8)
          .background(SubStorePalette.desk)
        }

        if mode == .visual, visualDraft.supportsVisualForm {
          visualFormBody
        } else {
          rawJSONBody
        }
      }
      .background(SubStorePalette.desk.ignoresSafeArea())
      .navigationTitle(definition?.title ?? process.type)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
            .accessibilityIdentifier("取消处理器编辑")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
          if mode == .visual, supportsReorderInVisualForm {
            Button {
              withAnimation(.snappy(duration: 0.2)) {
                editMode = editMode == .active ? .inactive : .active
              }
            } label: {
              Image(systemName: editMode == .active ? "checkmark.circle.fill" : "arrow.up.arrow.down")
            }
            .accessibilityLabel(editMode == .active ? "完成排序" : "调整规则顺序")
          }

          Button {
            showsHelpSheet = true
          } label: {
            Image(systemName: "questionmark.circle")
          }
          .accessibilityLabel("处理器说明")
          .accessibilityIdentifier("编辑器内处理器说明")
        }

        SubStoreToolbarSpacer(placement: .topBarTrailing)

        ToolbarItem(placement: .confirmationAction) {
          Button("保存") {
            saveAndDismiss()
          }
          .subStoreToolbarConfirmAction()
          .accessibilityIdentifier("保存处理器编辑")
        }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("完成") {
            UIApplication.shared.sendAction(
              #selector(UIResponder.resignFirstResponder),
              to: nil,
              from: nil,
              for: nil
            )
          }
          .fontWeight(.medium)
        }
      }
      .sheet(isPresented: $showsHelpSheet) {
        ProcessChainHelpSheet(content: .process(process))
          .presentationDetents([.medium, .large])
          .presentationDragIndicator(.visible)
      }
    }
    .tint(SubStorePalette.control)
    .subStoreSheet(desk: true)
  }

  // MARK: - 可视化表单体

  private var visualFormBody: some View {
    Form {
      metadataSection

      operatorSpecificForm
    }
    .deskForm()
    .scrollDismissesKeyboard(.interactively)
    .environment(\.editMode, $editMode)
  }

  private var metadataSection: some View {
    Section {
      TextField(
        text: Binding(
          get: { process.customName ?? "" },
          set: { process.customName = $0.isEmpty ? nil : $0 }
        ),
        prompt: Text("自定义名称（可选）").foregroundStyle(SubStorePalette.ink3)
      ) {
        Text("自定义名称（可选）")
      }
      .accessibilityIdentifier("处理器自定义名称")

      if canPreview {
        Toggle("参与即时预览", isOn: $participatesInPreview)
          .toggleStyle(.soft)
          .accessibilityIdentifier("编辑器内预览开关")
      } else {
        LabeledContent("即时预览") {
          Text("仅下载响应阶段生效")
            .foregroundStyle(SubStorePalette.ink3)
        }
      }
    } header: {
      Text("基本设置")
    }
  }

  @ViewBuilder
  private var operatorSpecificForm: some View {
    switch visualDraft {
    case .flag:
      FlagOperatorForm(
        draft: Binding(
          get: {
            if case .flag(let value) = visualDraft { return value }
            return FlagOperatorDraft()
          },
          set: { visualDraft = .flag($0) }
        )
      )
    case .sort:
      SortOperatorForm(
        draft: Binding(
          get: {
            if case .sort(let value) = visualDraft { return value }
            return SortOperatorDraft()
          },
          set: { visualDraft = .sort($0) }
        )
      )
    case .resolveDomain:
      ResolveDomainOperatorForm(
        draft: Binding(
          get: {
            if case .resolveDomain(let value) = visualDraft { return value }
            return ResolveDomainOperatorDraft()
          },
          set: { visualDraft = .resolveDomain($0) }
        )
      )
    case .regionFilter:
      RegionFilterForm(
        draft: Binding(
          get: {
            if case .regionFilter(let value) = visualDraft { return value }
            return RegionFilterDraft()
          },
          set: { visualDraft = .regionFilter($0) }
        )
      )
    case .typeFilter:
      TypeFilterForm(
        draft: Binding(
          get: {
            if case .typeFilter(let value) = visualDraft { return value }
            return TypeFilterDraft()
          },
          set: { visualDraft = .typeFilter($0) }
        )
      )
    case .regexFilter:
      RegexFilterForm(
        draft: Binding(
          get: {
            if case .regexFilter(let value) = visualDraft { return value }
            return RegexFilterDraft()
          },
          set: { visualDraft = .regexFilter($0) }
        )
      )
    case .regexSort:
      RegexSortOperatorForm(
        draft: Binding(
          get: {
            if case .regexSort(let value) = visualDraft { return value }
            return RegexSortOperatorDraft()
          },
          set: { visualDraft = .regexSort($0) }
        )
      )
    case .regexDelete:
      RegexDeleteOperatorForm(
        draft: Binding(
          get: {
            if case .regexDelete(let value) = visualDraft { return value }
            return RegexDeleteOperatorDraft()
          },
          set: { visualDraft = .regexDelete($0) }
        )
      )
    case .regexRename:
      RegexRenameOperatorForm(
        draft: Binding(
          get: {
            if case .regexRename(let value) = visualDraft { return value }
            return RegexRenameOperatorDraft()
          },
          set: { visualDraft = .regexRename($0) }
        )
      )
    case .handleDuplicate:
      HandleDuplicateOperatorForm(
        draft: Binding(
          get: {
            if case .handleDuplicate(let value) = visualDraft { return value }
            return HandleDuplicateOperatorDraft()
          },
          set: { visualDraft = .handleDuplicate($0) }
        )
      )
    case .addProxiesFromSubscription:
      AddProxiesFromSubscriptionForm(
        draft: Binding(
          get: {
            if case .addProxiesFromSubscription(let value) = visualDraft { return value }
            return AddProxiesFromSubscriptionDraft()
          },
          set: { visualDraft = .addProxiesFromSubscription($0) }
        )
      )
    case .unsupported:
      EmptyView()
    }
  }

  // MARK: - JSON 原文高亮编辑体

  private var rawJSONBody: some View {
    VStack(spacing: 0) {
      if !visualDraft.supportsVisualForm {
        SubStoreBanner(tone: .blue, systemImage: "puzzlepiece.extension") {
          Text("检测到后端扩展处理器「\(process.type)」，已切换至 JSON 原文高亮模式并完整保留所有参数。")
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
        .padding(.vertical, 8)
      }

      SubStoreCodeEditorView(
        title: "参数 JSON",
        text: $jsonText,
        language: $jsonLanguage,
        embedded: true,
        allowsLanguageSwitching: false,
        allowsFileImport: false,
        allowsFormatting: true,
        editorAccessibilityIdentifier: "处理器参数JSON编辑器"
      )
      .clipShape(RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.option, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.option, style: .continuous)
          .strokeBorder(SubStorePalette.line, lineWidth: SubStoreMetrics.Size.hairline)
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.bottom, 12)
    }
  }

  // MARK: - 双向同步与保存

  private func switchMode(to target: EditorMode) {
    guard target != mode else { return }
    jsonSyncError = nil
    switch target {
    case .rawJSON:
      jsonText = OperatorArgumentsContract.prettyJSONString(from: visualDraft.encodeToJSONValue())
      editMode = .inactive
      mode = .rawJSON
    case .visual:
      do {
        let parsed = try OperatorArgumentsContract.parseJSONValue(from: jsonText)
        visualDraft = OperatorArgumentsContract.draft(type: process.type, args: parsed)
        mode = .visual
      } catch {
        jsonSyncError = "JSON 格式无效，无法切换回可视化模式，请先修正语法错误。"
      }
    }
  }

  private func saveAndDismiss() {
    jsonSyncError = nil
    if mode == .rawJSON || !visualDraft.supportsVisualForm {
      do {
        let parsed = try OperatorArgumentsContract.parseJSONValue(from: jsonText)
        process.args = parsed
        onSave(process, participatesInPreview)
        dismiss()
      } catch {
        jsonSyncError = "JSON 格式无效，请先修正语法或使用菜单中的「语法校验」定位问题。"
      }
    } else {
      let updated = OperatorArgumentsContract.applying(visualDraft, to: process)
      onSave(updated, participatesInPreview)
      dismiss()
    }
  }
}
