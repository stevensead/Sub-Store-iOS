import SwiftUI
import UIKit

/// 3 种脚本处理器统一编辑器（`Script Filter` / `Script Operator` / `Response Transformer`）：
/// 全面迁移至 `DeskFormStyle` + `FormCardSlice` + `SoftSwitch` + 6 行语法高亮预览卡 + 全屏 `SubStoreCodeEditorView`。
struct ScriptProcessEditor: View {
  @Environment(\.dismiss) private var dismiss
  @State private var process: SubscriptionProcess
  @State private var draft: ScriptProcessDraft
  @State private var validationError: String?
  @State private var showsFullScreenCodeEditor = false
  let context: ProcessEditorContext
  let onSave: (SubscriptionProcess) -> Void

  init(
    process: SubscriptionProcess,
    context: ProcessEditorContext,
    onSave: @escaping (SubscriptionProcess) -> Void
  ) {
    _process = State(initialValue: process)
    _draft = State(initialValue: ScriptProcessContract.draft(from: process))
    self.context = context
    self.onSave = onSave
  }

  private var codeLanguageBinding: Binding<SubStoreCodeLanguage> {
    Binding(
      get: { SubStoreCodeLanguage(scriptEditorLanguage: draft.editorLanguage) },
      set: { draft.editorLanguage = $0.scriptLanguageRawValue }
    )
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField(
            "自定义名称（可选）",
            text: Binding(
              get: { process.customName ?? "" },
              set: { process.customName = $0.isEmpty ? nil : $0 }
            )
          )
          .accessibilityIdentifier("脚本自定义名称")
        } header: {
          Text("显示")
        }

        Section {
          SubStoreSegmented(
            selection: $draft.mode,
            options: ScriptProcessMode.allCases
          ) { mode in
            Text(verbatim: mode.title)
          }
          .padding(.vertical, 2)
          .accessibilityIdentifier("脚本来源分段")

          if draft.mode == .link {
            VStack(alignment: .leading, spacing: 6) {
              Text("脚本链接 URL")
                .font(SubStoreTypography.facts)
                .foregroundStyle(SubStorePalette.ink3)
              TextField("https://example.com/script.js", text: $draft.linkURL, axis: .vertical)
                .font(SubStoreTypography.code)
                .lineLimit(2...6)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("远程脚本链接")
            }
            .padding(.vertical, 2)
          } else {
            Picker("脚本语言", selection: $draft.editorLanguage) {
              Text("JavaScript").tag("javascript")
              Text("TypeScript").tag("typescript")
              Text("纯文本").tag("text")
            }

            SubStoreCodePreviewCard(
              content: draft.scriptContent,
              language: SubStoreCodeLanguage(scriptEditorLanguage: draft.editorLanguage),
              placeholder: "点击打开全屏语法高亮代码编辑器",
              previewLines: 6
            ) {
              showsFullScreenCodeEditor = true
            }
            .padding(.vertical, 4)
            .accessibilityIdentifier("本地脚本内容")

            Button {
              draft.scriptContent = ScriptProcessContract.placeholder(
                for: process.type,
                context: context
              )
            } label: {
              Label("填入参考脚本模板", systemImage: "text.badge.plus")
                .labelStyle(FormTintedLabelStyle())
            }
            .accessibilityIdentifier("填入参考脚本模板")
          }
        } header: {
          HStack {
            Text("脚本内容")
            Spacer()
            if let documentationURL {
              Link("使用说明", destination: documentationURL)
                .font(SubStoreTypography.buttonSmall)
                .foregroundStyle(SubStorePalette.primaryInk)
            }
          }
        } footer: {
          FormFootnoteMark {
            Text(
              draft.mode == .link
                ? "链接参数会写入 URL Fragment，不会发送到脚本托管服务器。"
                : "点击上方代码预览卡进入全屏高亮编辑器，支持行号、查找替换与键盘符号条。"
            )
          }
        }

        if draft.mode == .link {
          Section {
            Toggle("不使用缓存", isOn: $draft.noCache)
              .toggleStyle(.soft)
              .accessibilityIdentifier("脚本不使用缓存")
            Toggle("允许不安全证书", isOn: $draft.insecure)
              .toggleStyle(.soft)
              .accessibilityIdentifier("脚本允许不安全证书")
          } header: {
            Text("远程选项")
          }
        }

        Section {
          if draft.parameters.isEmpty {
            Text("暂无参数，可点击下方按钮添加；参数可在脚本中按键名读取。")
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.ink3)
              .padding(.vertical, 4)
          } else {
            ForEach($draft.parameters) { $parameter in
              parameterRow($parameter)
            }
            .onDelete { offsets in
              draft.parameters.remove(atOffsets: offsets)
            }
          }

          Button {
            draft.parameters.append(
              ScriptProcessParameter(key: "", value: "", isFlag: false)
            )
          } label: {
            Label("添加参数", systemImage: "plus.circle.fill")
              .labelStyle(FormTintedLabelStyle())
          }
          .accessibilityIdentifier("添加脚本参数")

          if let validationError {
            SubStoreBanner(tone: .bad, systemImage: "exclamationmark.triangle.fill") {
              Text(verbatim: validationError)
            }
            .formBareRow()
          }
        } header: {
          FormCountedHeader(title: Text("脚本参数"), count: draft.parameters.count)
        } footer: {
          FormFootnoteMark {
            Text("裸标记只写入 Key；普通参数写入 Key=Value。Key 必须唯一且不能为空。")
          }
        }
      }
      .deskForm()
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle(ProcessDefinition.definition(for: process.type)?.title ?? "脚本编辑器")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("完成") {
            dismissKeyboard()
          }
          .fontWeight(.medium)
        }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        bottomActions
      }
      .onChange(of: draft.mode) { _, mode in
        validationError = nil
        if mode == .script,
          draft.scriptContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
          draft.scriptContent = ScriptProcessContract.placeholder(
            for: process.type,
            context: context
          )
        }
      }
      .fullScreenCover(isPresented: $showsFullScreenCodeEditor) {
        SubStoreCodeEditorView(
          title: ProcessDefinition.definition(for: process.type)?.title ?? "本地脚本",
          text: $draft.scriptContent,
          language: codeLanguageBinding
        )
      }
    }
    .interactiveDismissDisabled()
  }

  private func parameterRow(_ parameter: Binding<ScriptProcessParameter>) -> some View {
    let key = parameter.wrappedValue.key.trimmingCharacters(in: .whitespacesAndNewlines)
    let isDuplicate = ScriptProcessContract.duplicateKeys(in: draft.parameters).contains(key)
    return VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        TextField("Key", text: parameter.key)
          .font(SubStoreTypography.code)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .accessibilityIdentifier("脚本参数Key")
        if !parameter.wrappedValue.isFlag {
          TextField("Value", text: parameter.value)
            .font(SubStoreTypography.code)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .accessibilityIdentifier("脚本参数Value")
        }
      }
      Toggle("裸标记（仅传 Key）", isOn: parameter.isFlag)
        .toggleStyle(.soft)
        .controlSize(.small)
        .font(SubStoreTypography.facts)
      if isDuplicate {
        Label("Key 与其他参数重复", systemImage: "exclamationmark.triangle.fill")
          .font(SubStoreTypography.pill)
          .foregroundStyle(SubStorePalette.danger)
      }
    }
    .padding(.vertical, 2)
  }

  private var bottomActions: some View {
    HStack(spacing: 10) {
      Button {
        dismissKeyboard()
        dismiss()
      } label: {
        Label("取消", systemImage: "xmark")
      }
      .buttonStyle(.secondary(.large, fill: true))
      .accessibilityIdentifier("取消脚本编辑")

      Button {
        dismissKeyboard()
        save()
      } label: {
        Label("保存", systemImage: "checkmark")
      }
      .buttonStyle(.primary(.large, fill: true))
      .accessibilityIdentifier("保存脚本编辑")
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .subStoreGlass(
      .tray,
      in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.tray, style: .continuous)
    )
    .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
    .padding(.bottom, 8)
  }

  private var documentationURL: URL? {
    URL(
      string:
        "https://github.com/sub-store-org/Sub-Store/wiki/%E8%84%9A%E6%9C%AC%E4%BD%BF%E7%94%A8%E8%AF%B4%E6%98%8E"
    )
  }

  private func save() {
    let duplicateKeys = ScriptProcessContract.duplicateKeys(in: draft.parameters)
    guard duplicateKeys.isEmpty else {
      validationError = "参数 Key 不能重复：\(duplicateKeys.sorted().joined(separator: "、"))"
      return
    }
    guard !ScriptProcessContract.hasEmptyKeys(in: draft.parameters) else {
      validationError = "参数 Key 不能为空"
      return
    }
    onSave(ScriptProcessContract.applying(draft, to: process))
    dismiss()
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
