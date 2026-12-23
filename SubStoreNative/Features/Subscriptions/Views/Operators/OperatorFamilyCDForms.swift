import SwiftUI
import UIKit

// MARK: - 禁用智能引号的正则输入控件（内置正则快捷符号键盘栏）

/// 专用于正则与技术字段输入的 UIKit 封装：强制关闭智能引号/破折号/自动更正，并附加常用正则符号键盘工具条。
struct RegexSafeTextField: UIViewRepresentable {
  let placeholder: String
  @Binding var text: String
  var showsRegexAccessory: Bool = true
  var accessibilityIdentifier: String?
  var onSubmit: (() -> Void)?

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  func makeUIView(context: Context) -> UITextField {
    let field = UITextField()
    field.attributedPlaceholder = NSAttributedString(
      string: placeholder,
      attributes: [.foregroundColor: SubStorePalette.uiInk3]
    )
    field.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
    field.textColor = SubStoreCodeColors.uiColor(.plain)
    field.autocorrectionType = .no
    field.autocapitalizationType = .none
    field.spellCheckingType = .no
    field.smartQuotesType = .no
    field.smartDashesType = .no
    field.smartInsertDeleteType = .no
    field.clearButtonMode = .whileEditing
    field.returnKeyType = onSubmit == nil ? .done : .next
    field.delegate = context.coordinator
    field.addTarget(
      context.coordinator,
      action: #selector(Coordinator.textDidChange(_:)),
      for: .editingChanged
    )
    if let accessibilityIdentifier {
      field.accessibilityIdentifier = accessibilityIdentifier
    }
    if showsRegexAccessory {
      field.inputAccessoryView = RegexKeyboardAccessoryView(textField: field)
    }
    field.text = text
    return field
  }

  func updateUIView(_ uiView: UITextField, context: Context) {
    context.coordinator.parent = self
    uiView.attributedPlaceholder = NSAttributedString(
      string: placeholder,
      attributes: [.foregroundColor: SubStorePalette.uiInk3]
    )
    if let accessibilityIdentifier {
      uiView.accessibilityIdentifier = accessibilityIdentifier
    }
    if uiView.markedTextRange == nil, uiView.text != text {
      uiView.text = text
    }
  }

  @MainActor
  final class Coordinator: NSObject, UITextFieldDelegate {
    var parent: RegexSafeTextField

    init(parent: RegexSafeTextField) {
      self.parent = parent
    }

    @objc func textDidChange(_ sender: UITextField) {
      guard sender.markedTextRange == nil else { return }
      let next = sender.text ?? ""
      if parent.text != next {
        parent.text = next
      }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
      if let onSubmit = parent.onSubmit {
        onSubmit()
      } else {
        textField.resignFirstResponder()
      }
      return true
    }
  }
}

@MainActor
private final class RegexKeyboardAccessoryView: UIInputView {
  private weak var textField: UITextField?
  private static let snippets = [".*", "(?i)", "^", "$", "|", "()", "[]", "\\", "\\d+", "\\s+"]

  init(textField: UITextField) {
    self.textField = textField
    super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 42), inputViewStyle: .keyboard)
    autoresizingMask = [.flexibleWidth]
    buildLayout()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func buildLayout() {
    let scrollView = UIScrollView()
    scrollView.showsHorizontalScrollIndicator = false
    scrollView.translatesAutoresizingMaskIntoConstraints = false

    let stack = UIStackView()
    stack.axis = .horizontal
    stack.spacing = 6
    stack.alignment = .center
    stack.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(stack)

    for snippet in Self.snippets {
      var config = UIButton.Configuration.filled()
      config.baseBackgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.92)
      config.baseForegroundColor = .label
      config.cornerStyle = .medium
      config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
      config.attributedTitle = AttributedString(
        snippet,
        attributes: AttributeContainer([
          .font: UIFont.monospacedSystemFont(ofSize: 13.5, weight: .medium)
        ])
      )
      let button = UIButton(
        configuration: config,
        primaryAction: UIAction { [weak self] _ in
          self?.insert(snippet)
        }
      )
      button.translatesAutoresizingMaskIntoConstraints = false
      NSLayoutConstraint.activate([button.heightAnchor.constraint(equalToConstant: 30)])
      stack.addArrangedSubview(button)
    }

    var dismissConfig = UIButton.Configuration.filled()
    dismissConfig.baseBackgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.92)
    dismissConfig.baseForegroundColor = .label
    dismissConfig.cornerStyle = .medium
    dismissConfig.image = UIImage(
      systemName: "keyboard.chevron.compact.down",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
    )
    let dismissButton = UIButton(
      configuration: dismissConfig,
      primaryAction: UIAction { [weak self] _ in
        self?.textField?.resignFirstResponder()
      }
    )
    dismissButton.accessibilityLabel = L10n.tr("收起键盘")
    dismissButton.translatesAutoresizingMaskIntoConstraints = false

    addSubview(scrollView)
    addSubview(dismissButton)

    NSLayoutConstraint.activate([
      scrollView.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 8),
      scrollView.topAnchor.constraint(equalTo: topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
      scrollView.trailingAnchor.constraint(equalTo: dismissButton.leadingAnchor, constant: -6),

      stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
      stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
      stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
      stack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),

      dismissButton.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -8),
      dismissButton.centerYAnchor.constraint(equalTo: centerYAnchor),
      dismissButton.widthAnchor.constraint(equalToConstant: 36),
      dismissButton.heightAnchor.constraint(equalToConstant: 30),
    ])
  }

  private func insert(_ snippet: String) {
    guard let textField else { return }
    textField.insertText(snippet)
    if snippet == "()" || snippet == "[]",
      let range = textField.selectedTextRange,
      let moved = textField.position(from: range.start, offset: -1)
    {
      textField.selectedTextRange = textField.textRange(from: moved, to: moved)
    }
  }
}

// MARK: - 家族 C：统一正则表单（Regex Filter / Sort / Delete / Rename）

struct RegexFilterForm: View {
  @Binding var draft: RegexFilterDraft

  var body: some View {
    Section {
      SubStoreSegmented(selection: $draft.keep, options: [true, false]) { keep in
        Text(keep ? L10n.tr("保留匹配节点") : L10n.tr("移除匹配节点"))
      }
      .formBareRow()
      .accessibilityIdentifier("正则过滤模式分段")
    } header: {
      Text(L10n.tr("过滤方式"))
    }

    RegexPatternListSection(
      title: L10n.tr("正则表达式列表"),
      placeholder: L10n.tr("输入匹配正则，如 (?i)香港|HK"),
      footnote: L10n.tr("支持拖动排序与左滑删除；输入已禁用系统智能引号，红色提示仅供参考不阻塞保存 JS 正则。"),
      rules: $draft.rules
    )
  }
}

struct RegexSortOperatorForm: View {
  @Binding var draft: RegexSortOperatorDraft

  var body: some View {
    Section {
      SubStoreSegmented(
        selection: $draft.order,
        options: RegexSortOperatorDraft.Order.allCases
      ) { order in
        Text(verbatim: order.title)
      }
      .formBareRow()
      .accessibilityIdentifier("正则排序方向分段")
    } header: {
      Text(L10n.tr("匹配后组内排序"))
    }

    RegexPatternListSection(
      title: L10n.tr("优先级正则列表（从上到下优先）"),
      placeholder: L10n.tr("输入优先匹配正则，如 HK|香港"),
      footnote: L10n.tr("节点将按列表中从上到下的正则优先级依次归组排序；可开启排序模式拖拽调整顺序。"),
      rules: $draft.expressions
    )
  }
}

struct RegexDeleteOperatorForm: View {
  @Binding var draft: RegexDeleteOperatorDraft

  var body: some View {
    RegexPatternListSection(
      title: L10n.tr("要删除的正则表达式"),
      placeholder: L10n.tr("输入要从节点名中删除的正则，如 \\[.*?\\]"),
      footnote: L10n.tr("将依次从节点名称中移除所有命中以下正则表达式的片段。"),
      rules: $draft.expressions
    )
  }
}

/// 就近置于规则列表分组标题右侧的排序切换按钮（避免与弹窗顶栏帮助按钮拥挤混排）。
private struct OperatorSectionReorderButton: View {
  let itemCount: Int
  @Environment(\.editMode) private var editMode

  private var isReordering: Bool {
    editMode?.wrappedValue == .active
  }

  var body: some View {
    if itemCount > 1 || isReordering {
      Button {
        withAnimation(.snappy(duration: 0.2)) {
          editMode?.wrappedValue = isReordering ? .inactive : .active
        }
      } label: {
        if isReordering {
          Text(L10n.tr("完成"))
        } else {
          Label(L10n.tr("排序"), systemImage: "arrow.up.arrow.down")
        }
      }
      .font(SubStoreTypography.buttonSmall)
      .foregroundStyle(SubStorePalette.primaryInk)
      .buttonStyle(.plain)
      .accessibilityLabel(isReordering ? L10n.tr("完成排序") : L10n.tr("调整规则顺序"))
    }
  }
}

/// 复用的单表达式正则规则列表（支持行内直改、新增、拖拽排序、左滑删除与实时语法提示）。
private struct RegexPatternListSection: View {
  let title: String
  let placeholder: String
  let footnote: String
  @Binding var rules: [RegexPatternRule]

  @State private var draftInput = ""
  @State private var expandedRuleID: UUID?

  private var draftSyntaxError: String? {
    RegexSyntaxChecker.validationMessage(for: draftInput)
  }

  var body: some View {
    Section {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          RegexSafeTextField(
            placeholder: placeholder,
            text: $draftInput,
            accessibilityIdentifier: "新增正则输入框"
          ) {
            appendDraft()
          }
          .frame(minHeight: 34)

          Button {
            appendDraft()
          } label: {
            Image(systemName: "plus.circle.fill")
              .font(SubStoreTypography.icon(22, .medium))
              .foregroundStyle(
                draftInput.isEmpty ? SubStorePalette.disabled : SubStorePalette.control
              )
          }
          .buttonStyle(.plain)
          .disabled(draftInput.isEmpty)
          .accessibilityLabel(L10n.tr("添加正则规则"))
          .accessibilityIdentifier("添加正则规则按钮")
        }

        if let draftSyntaxError {
          Label(draftSyntaxError, systemImage: "exclamationmark.triangle")
            .font(SubStoreTypography.pill)
            .foregroundStyle(SubStorePalette.danger)
        }
      }

      if rules.isEmpty {
        Text(L10n.tr("暂无正则规则，请在上方输入后点击加号添加。"))
          .font(SubStoreTypography.facts)
          .foregroundStyle(SubStorePalette.ink3)
          .padding(.vertical, 6)
      } else {
        ForEach($rules) { $rule in
          let isEditing = expandedRuleID == rule.id
          VStack(alignment: .leading, spacing: 6) {
            if isEditing {
              HStack(spacing: 8) {
                RegexSafeTextField(
                  placeholder: placeholder,
                  text: $rule.pattern
                ) {
                  expandedRuleID = nil
                }
                .frame(minHeight: 32)

                Button(L10n.tr("完成")) {
                  expandedRuleID = nil
                }
                .buttonStyle(.primary(.small))
              }
            } else {
              Button {
                expandedRuleID = rule.id
              } label: {
                HStack(spacing: 8) {
                  Text(verbatim: rule.pattern.isEmpty ? L10n.tr("(空表达式)") : rule.pattern)
                    .font(SubStoreTypography.code)
                    .foregroundStyle(
                      rule.pattern.isEmpty ? SubStorePalette.faint : SubStorePalette.ink
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                  Image(systemName: "pencil")
                    .font(SubStoreTypography.icon(13))
                    .foregroundStyle(SubStorePalette.faint)
                }
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }

            if let error = rule.syntaxError {
              Label(error, systemImage: "exclamationmark.triangle")
                .font(SubStoreTypography.pill)
                .foregroundStyle(SubStorePalette.danger)
            }
          }
          .padding(.vertical, 2)
          .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
              rules.removeAll { $0.id == rule.id }
            } label: {
              Label(L10n.tr("删除"), systemImage: "trash")
            }
          }
        }
        .onMove { offsets, destination in
          rules.move(fromOffsets: offsets, toOffset: destination)
        }
      }
    } header: {
      HStack(spacing: 8) {
        FormCountedHeader(title: Text(verbatim: title), count: rules.count)
        Spacer()
        OperatorSectionReorderButton(itemCount: rules.count)
      }
    } footer: {
      FormFootnoteMark {
        Text(verbatim: footnote)
      }
    }
  }

  private func appendDraft() {
    guard !draftInput.isEmpty else { return }
    rules.append(RegexPatternRule(pattern: draftInput))
    draftInput = ""
  }
}

struct RegexRenameOperatorForm: View {
  @Binding var draft: RegexRenameOperatorDraft
  @State private var newExpr = ""
  @State private var newNow = ""
  @State private var expandedRuleID: UUID?

  private var newExprError: String? {
    RegexSyntaxChecker.validationMessage(for: newExpr)
  }

  var body: some View {
    Section {
      VStack(alignment: .leading, spacing: 8) {
        RegexSafeTextField(
          placeholder: L10n.tr("匹配正则 (expr)，如 Hong\\s*Kong"),
          text: $newExpr,
          accessibilityIdentifier: "新增重命名匹配正则"
        )
        .frame(minHeight: 34)

        Divider()

        HStack(spacing: 8) {
          RegexSafeTextField(
            placeholder: L10n.tr("替换为 (now)，可留空表示删除"),
            text: $newNow,
            showsRegexAccessory: false,
            accessibilityIdentifier: "新增重命名替换文本"
          ) {
            appendRule()
          }
          .frame(minHeight: 34)

          Button {
            appendRule()
          } label: {
            Label(L10n.tr("添加"), systemImage: "plus")
          }
          .buttonStyle(.primary(.small))
          .disabled(newExpr.isEmpty)
          .accessibilityIdentifier("添加重命名规则按钮")
        }

        if let newExprError {
          Label(newExprError, systemImage: "exclamationmark.triangle")
            .font(SubStoreTypography.pill)
            .foregroundStyle(SubStorePalette.danger)
        }
      }
      .padding(.vertical, 2)
    } header: {
      Text(L10n.tr("添加重命名规则"))
    }

    Section {
      if draft.rules.isEmpty {
        Text(L10n.tr("暂无重命名规则，请在上方填写匹配正则与替换内容后添加。"))
          .font(SubStoreTypography.facts)
          .foregroundStyle(SubStorePalette.ink3)
          .padding(.vertical, 6)
      } else {
        ForEach($draft.rules) { $rule in
          let isEditing = expandedRuleID == rule.id
          VStack(alignment: .leading, spacing: 6) {
            if isEditing {
              VStack(alignment: .leading, spacing: 6) {
                RegexSafeTextField(placeholder: L10n.tr("匹配正则 (expr)"), text: $rule.expr)
                  .frame(minHeight: 30)
                Divider()
                HStack(spacing: 8) {
                  RegexSafeTextField(
                    placeholder: L10n.tr("替换为 (now)"),
                    text: $rule.now,
                    showsRegexAccessory: false
                  ) {
                    expandedRuleID = nil
                  }
                  .frame(minHeight: 30)
                  Button(L10n.tr("完成")) {
                    expandedRuleID = nil
                  }
                  .buttonStyle(.primary(.small))
                }
              }
            } else {
              Button {
                expandedRuleID = rule.id
              } label: {
                HStack(spacing: 8) {
                  VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: rule.expr.isEmpty ? L10n.tr("(空正则)") : rule.expr)
                      .font(SubStoreTypography.code)
                      .foregroundStyle(SubStorePalette.ink)
                    HStack(spacing: 4) {
                      Image(systemName: "arrow.right")
                        .font(SubStoreTypography.icon(11, .semibold))
                        .foregroundStyle(SubStorePalette.control)
                      Text(verbatim: rule.now.isEmpty ? L10n.tr("(替换为空)") : rule.now)
                        .font(SubStoreTypography.code)
                        .foregroundStyle(
                          rule.now.isEmpty ? SubStorePalette.faint : SubStorePalette.ink2
                        )
                    }
                  }
                  Spacer(minLength: 8)
                  Image(systemName: "pencil")
                    .font(SubStoreTypography.icon(13))
                    .foregroundStyle(SubStorePalette.faint)
                }
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }

            if let error = rule.syntaxError {
              Label(error, systemImage: "exclamationmark.triangle")
                .font(SubStoreTypography.pill)
                .foregroundStyle(SubStorePalette.danger)
            }
          }
          .padding(.vertical, 3)
          .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
              draft.rules.removeAll { $0.id == rule.id }
            } label: {
              Label(L10n.tr("删除"), systemImage: "trash")
            }
          }
        }
        .onMove { offsets, destination in
          draft.rules.move(fromOffsets: offsets, toOffset: destination)
        }
      }
    } header: {
      HStack(spacing: 8) {
        FormCountedHeader(title: Text(L10n.tr("重命名规则")), count: draft.rules.count)
        Spacer()
        OperatorSectionReorderButton(itemCount: draft.rules.count)
      }
    } footer: {
      FormFootnoteMark {
        Text(L10n.tr("按从上到下顺序依次执行替换；支持 $1 / $2 捕获组引用，单击任意行可直接编辑。"))
      }
    }
  }

  private func appendRule() {
    guard !newExpr.isEmpty else { return }
    draft.rules.append(RegexRenameRule(expr: newExpr, now: newNow))
    newExpr = ""
    newNow = ""
  }
}

// MARK: - 10. Handle Duplicate Operator 表单（含实时命名效果预览卡）

struct HandleDuplicateOperatorForm: View {
  @Binding var draft: HandleDuplicateOperatorDraft
  @State private var customFieldInput = ""

  private var previewSamples: [String] {
    draft.previewRenamedSamples(baseName: L10n.tr("香港"), count: 3)
  }

  var body: some View {
    Section {
      SubStoreFlowLayout(horizontalSpacing: 7, verticalSpacing: 8) {
        ForEach(HandleDuplicateOperatorDraft.presetFields, id: \.self) { field in
          let selected = draft.fields.contains(field)
          SubStoreFilterChip(Text(verbatim: field), selected: selected) {
            toggleField(field)
          }
          .accessibilityIdentifier("去重字段芯片-\(field)")
        }
      }
      .padding(.vertical, 4)

      HStack(spacing: 8) {
        TextField(
          text: $customFieldInput,
          prompt: Text(L10n.tr("添加自定义字段名，如 cipher")).foregroundStyle(SubStorePalette.ink3)
        ) {
          Text(L10n.tr("自定义去重字段"))
        }
          .font(SubStoreTypography.code)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .onSubmit { appendCustomField() }

        Button(L10n.tr("添加")) {
          appendCustomField()
        }
        .buttonStyle(.secondary(.small))
        .disabled(customFieldInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }

      if !draft.fields.isEmpty {
        ForEach(draft.fields, id: \.self) { field in
          HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
              .font(SubStoreTypography.icon(12))
              .foregroundStyle(SubStorePalette.faint)
            Text(verbatim: field)
              .font(SubStoreTypography.code)
              .foregroundStyle(SubStorePalette.ink)
            Spacer()
            if draft.fields.count > 1 {
              Button {
                draft.fields.removeAll { $0 == field }
              } label: {
                Image(systemName: "xmark.circle.fill")
                  .font(SubStoreTypography.icon(15))
                  .foregroundStyle(SubStorePalette.faint)
              }
              .buttonStyle(.plain)
            }
          }
          .swipeActions(edge: .trailing) {
            if draft.fields.count > 1 {
              Button(role: .destructive) {
                draft.fields.removeAll { $0 == field }
              } label: {
                Label(L10n.tr("删除"), systemImage: "trash")
              }
            }
          }
        }
        .onMove { offsets, destination in
          draft.fields.move(fromOffsets: offsets, toOffset: destination)
        }
      }
    } header: {
      HStack(spacing: 8) {
        FormCountedHeader(title: Text(L10n.tr("去重依据字段")), count: draft.fields.count)
        Spacer()
        OperatorSectionReorderButton(itemCount: draft.fields.count)
      }
    } footer: {
      FormFootnoteMark {
        Text(L10n.tr("按所选字段组合判定节点是否重复；默认按 name（节点名称）去重。"))
      }
    }

    Section {
      SubStoreSegmented(
        selection: $draft.action,
        options: HandleDuplicateOperatorDraft.Action.allCases
      ) { action in
        Text(verbatim: action.title)
      }
      .formBareRow()
      .accessibilityIdentifier("去重处理方式分段")
    } header: {
      Text(L10n.tr("重复处理方式"))
    }

    if draft.action == .rename {
      Section {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 6) {
            Image(systemName: "sparkles")
              .font(SubStoreTypography.icon(13, .semibold))
              .foregroundStyle(SubStorePalette.control)
            Text(L10n.tr("实时命名效果预览"))
              .font(SubStoreTypography.section)
              .foregroundStyle(SubStorePalette.ink2)
          }

          HStack(spacing: 6) {
            Text(L10n.tr("香港"))
              .font(SubStoreTypography.code)
              .foregroundStyle(SubStorePalette.ink3)
            Image(systemName: "arrow.right")
              .font(SubStoreTypography.icon(11, .semibold))
              .foregroundStyle(SubStorePalette.faint)
            Text(verbatim: previewSamples.joined(separator: "  ·  "))
              .font(SubStoreTypography.code)
              .foregroundStyle(SubStorePalette.ink)
              .lineLimit(2)
          }
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("去重实时预览卡")
      }

      Section {
        SubStoreSegmented(
          selection: $draft.position,
          options: HandleDuplicateOperatorDraft.Position.allCases
        ) { position in
          Text(verbatim: position.title)
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("去重序号位置分段")

        VStack(alignment: .leading, spacing: 8) {
          LabeledContent(L10n.tr("连接符")) {
            TextField(
              text: $draft.link,
              prompt: Text(L10n.tr("例如 - 或空格")).foregroundStyle(SubStorePalette.ink3)
            ) {
              Text(L10n.tr("连接符"))
            }
              .font(SubStoreTypography.code)
              .multilineTextAlignment(.trailing)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .frame(maxWidth: 120)
              .accessibilityIdentifier("去重连接符输入")
          }

          SubStoreFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach([("-", L10n.tr("连字符 -")), (" ", L10n.tr("空格")), ("_", L10n.tr("下划线 _")), ("", L10n.tr("无连接符"))], id: \.0) {
              value, label in
              SubStoreFilterChip(Text(verbatim: label), selected: draft.link == value) {
                draft.link = value
              }
            }
          }
        }
        .padding(.vertical, 2)

        VStack(alignment: .leading, spacing: 8) {
          Text(L10n.tr("编号字符模板（空格分隔）"))
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.ink3)
          TextField(
            text: $draft.template,
            prompt: Text("0 1 2 3 4 5 6 7 8 9").foregroundStyle(SubStorePalette.ink3)
          ) {
            Text(L10n.tr("编号字符模板"))
          }
            .font(SubStoreTypography.code)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .accessibilityIdentifier("去重模板输入")

          SubStoreFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(HandleDuplicateOperatorDraft.TemplatePreset.all) { preset in
              SubStoreFilterChip(
                Text(verbatim: preset.title),
                selected: draft.template == preset.value
              ) {
                draft.template = preset.value
              }
            }
          }
        }
        .padding(.vertical, 2)
      } header: {
        Text(L10n.tr("序号样式"))
      }
    }
  }

  private func toggleField(_ field: String) {
    if let idx = draft.fields.firstIndex(of: field) {
      if draft.fields.count > 1 {
        draft.fields.remove(at: idx)
      }
    } else {
      draft.fields.append(field)
    }
  }

  private func appendCustomField() {
    let trimmed = customFieldInput.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    if !draft.fields.contains(trimmed) {
      draft.fields.append(trimmed)
    }
    customFieldInput = ""
  }
}

// MARK: - 11. Add Proxies From Subscription Operator 表单（对齐 fdea554 按类型暂存 sourceName）

struct AddProxiesFromSubscriptionForm: View {
  @Environment(AppState.self) private var appState
  @Environment(ResourceSyncBus.self) private var syncBus

  @Binding var draft: AddProxiesFromSubscriptionDraft

  @State private var cachedNameByType: [AddProxiesFromSubscriptionDraft.SourceType: String] = [:]
  @State private var showsSourcePicker = false
  @State private var subscriptions: [Subscription] = []
  @State private var collections: [Collection] = []
  @State private var isLoadingSources = false

  private var availableCandidates: [SourcePickerCandidate] {
    switch draft.sourceType {
    case .subscription:
      subscriptions.map {
        SourcePickerCandidate(
          name: $0.name,
          displayTitle: $0.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? $0.name,
          subtitle: $0.source.title
        )
      }
    case .collection:
      collections.map {
        SourcePickerCandidate(
          name: $0.name,
          displayTitle: $0.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? $0.name,
          subtitle: L10n.tr("包含 %lld 条订阅", Int64($0.subscriptions.count))
        )
      }
    }
  }

  var body: some View {
    Section {
      SubStoreSegmented(
        selection: Binding(
          get: { draft.sourceType },
          set: { switchSourceType(to: $0) }
        ),
        options: AddProxiesFromSubscriptionDraft.SourceType.allCases
      ) { sourceType in
        Text(verbatim: sourceType.title)
      }
      .padding(.vertical, 2)
      .accessibilityIdentifier("合并节点来源类型分段")

      Button {
        showsSourcePicker = true
      } label: {
        FormChevronRow {
          VStack(alignment: .leading, spacing: 2) {
            Text("选择\(draft.sourceType.title)")
              .foregroundStyle(SubStorePalette.ink)
            Text(
              verbatim: draft.sourceName.isEmpty
                ? L10n.tr("点击从现有列表中选择")
                : displayTitle(for: draft.sourceName)
            )
            .font(SubStoreTypography.facts)
            .foregroundStyle(draft.sourceName.isEmpty ? SubStorePalette.ink3 : SubStorePalette.control)
            .lineLimit(1)
          }
        }
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("打开订阅来源选择器")

      TextField(
        text: $draft.sourceName,
        prompt: Text("或手动输入\(draft.sourceType.title)名称").foregroundStyle(SubStorePalette.ink3)
      ) {
        Text(L10n.tr("手动输入来源名称"))
      }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .accessibilityIdentifier("合并节点来源名称输入")
    } header: {
      Text(L10n.tr("节点来源"))
    } footer: {
      FormFootnoteMark {
        Text(L10n.tr("切换单条订阅与组合订阅时会自动暂存各自已选名称，切回不会丢失。"))
      }
    }

    Section {
      Toggle(L10n.tr("包含客户端不支持的协议"), isOn: $draft.includeUnsupportedProxy)
        .toggleStyle(.soft)
        .accessibilityIdentifier("包含未支持协议开关")

      SubStoreSegmented(
        selection: $draft.position,
        options: AddProxiesFromSubscriptionDraft.Position.allCases
      ) { position in
        Text(verbatim: position.title)
      }
      .padding(.vertical, 2)
      .accessibilityIdentifier("合并节点插入位置分段")
    } header: {
      Text(L10n.tr("写入策略"))
    } footer: {
      FormFootnoteMark {
        Text(L10n.tr("控制将来源订阅的代理节点写入 Mihomo 配置 `proxies` 列表的方式。"))
      }
    }
    .onAppear {
      cachedNameByType[draft.sourceType] = draft.sourceName
    }
    .onChange(of: draft.sourceName) { _, newValue in
      cachedNameByType[draft.sourceType] = newValue
    }
    .task(id: "\(appState.connectionContextID)-\(syncBus.subscriptionsRevision)") {
      await loadSources()
    }
    .sheet(isPresented: $showsSourcePicker) {
      SubscriptionSourcePickerFittedSheet(
        title: L10n.tr("选择%@", draft.sourceType.title),
        candidates: availableCandidates,
        selectedName: draft.sourceName,
        isLoading: isLoadingSources
      ) { chosen in
        draft.sourceName = chosen
        cachedNameByType[draft.sourceType] = chosen
      }
    }
  }

  private func switchSourceType(to next: AddProxiesFromSubscriptionDraft.SourceType) {
    guard next != draft.sourceType else { return }
    cachedNameByType[draft.sourceType] = draft.sourceName
    draft.sourceType = next
    draft.sourceName = cachedNameByType[next] ?? ""
  }

  private func displayTitle(for name: String) -> String {
    availableCandidates.first { $0.name == name }?.displayTitle ?? name
  }

  private func loadSources() async {
    guard let baseURL = appState.currentProfile?.baseURL else { return }
    isLoadingSources = true
    defer { isLoadingSources = false }
    let subService = SubscriptionService(client: appState.apiClient)
    let colService = CollectionService(client: appState.apiClient)
    async let subs = try? subService.list(baseURL: baseURL)
    async let cols = try? colService.list(baseURL: baseURL)
    subscriptions = await subs ?? []
    collections = await cols ?? []
  }
}

private struct SourcePickerCandidate: Identifiable, Equatable {
  let name: String
  let displayTitle: String
  let subtitle: String

  var id: String { name }
}

private struct SubscriptionSourcePickerFittedSheet: View {
  @Environment(\.dismiss) private var dismiss
  let title: String
  let candidates: [SourcePickerCandidate]
  let selectedName: String
  let isLoading: Bool
  let onSelect: (String) -> Void

  @State private var searchText = ""

  private var filtered: [SourcePickerCandidate] {
    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return candidates }
    return candidates.filter {
      $0.name.localizedCaseInsensitiveContains(query)
        || $0.displayTitle.localizedCaseInsensitiveContains(query)
    }
  }

  var body: some View {
    FittedSheet(desk: true) {
      SheetHeader(title: Text(verbatim: title))
    } content: {
      VStack(alignment: .leading, spacing: 12) {
        if candidates.count > 4 {
          SubStoreSearchField(L10n.tr("搜索订阅名称"), text: $searchText, desk: true)
        }

        ZStack {
          if isLoading && candidates.isEmpty {
            SubStoreSheetRowsSkeleton(
              rowCount: 4,
              accessibilityLabelText: L10n.tr("正在加载订阅列表")
            )
            .transition(.opacity)
          } else if filtered.isEmpty {
            EmptyStateCard(
              systemImage: "tray",
              title: L10n.tr("暂无可选来源"),
              message: L10n.tr("请先创建对应订阅或组合订阅，也可返回手动输入名称。")
            )
            .transition(.opacity)
          } else {
            VStack(spacing: 0) {
              ForEach(Array(filtered.enumerated()), id: \.element.id) { index, item in
                let isFirst = index == 0
                let isLast = index == filtered.count - 1
                let isSelected = item.name == selectedName
                Button {
                  onSelect(item.name)
                  dismiss()
                } label: {
                  HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                      Text(verbatim: item.displayTitle)
                        .font(SubStoreTypography.body.weight(.medium))
                        .foregroundStyle(SubStorePalette.ink)
                        .lineLimit(1)
                      Text(verbatim: item.name == item.displayTitle ? item.subtitle : "\(item.name) · \(item.subtitle)")
                        .font(SubStoreTypography.facts)
                        .foregroundStyle(SubStorePalette.ink3)
                        .lineLimit(1)
                    }
                    Spacer()
                    if isSelected {
                      Image(systemName: "checkmark")
                        .font(SubStoreTypography.icon(15, .semibold))
                        .foregroundStyle(SubStorePalette.control)
                    }
                  }
                  .padding(.horizontal, SubStoreMetrics.Spacing.formCardInnerHorizontal)
                  .padding(.vertical, 12)
                  .background(FormCardSlice(first: isFirst, last: isLast))
                  .overlay(alignment: .bottom) {
                    if !isLast {
                      Rectangle()
                        .fill(SubStorePalette.line)
                        .frame(height: SubStoreMetrics.Size.hairline)
                        .padding(.leading, SubStoreMetrics.Spacing.formCardInnerHorizontal)
                    }
                  }
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
              }
            }
            .transition(.opacity)
          }
        }
        .subStoreContentReveal(value: isLoading && candidates.isEmpty ? 0 : (filtered.isEmpty ? 1 : 2))
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.bottom, 20)
    }
  }
}
