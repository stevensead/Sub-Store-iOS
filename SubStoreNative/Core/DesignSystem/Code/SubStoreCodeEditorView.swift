import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 查找与替换引擎

nonisolated struct CodeSearchMatch: Equatable, Sendable {
  let range: NSRange
}

nonisolated enum CodeSearchEngine {
  static func matches(
    in text: String,
    query: String,
    caseSensitive: Bool,
    isRegex: Bool
  ) -> [NSRange] {
    guard !query.isEmpty, !text.isEmpty else { return [] }
    let fullRange = NSRange(location: 0, length: (text as NSString).length)
    if isRegex {
      let options: NSRegularExpression.Options = caseSensitive ? [] : [.caseInsensitive]
      guard let regex = try? NSRegularExpression(pattern: query, options: options) else {
        return []
      }
      return regex.matches(in: text, options: [], range: fullRange).map(\.range).filter {
        $0.length > 0
      }
    }

    let nsText = text as NSString
    let options: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
    var results: [NSRange] = []
    var searchLocation = 0
    while searchLocation < fullRange.length {
      let remaining = NSRange(location: searchLocation, length: fullRange.length - searchLocation)
      let found = nsText.range(of: query, options: options, range: remaining)
      guard found.location != NSNotFound, found.length > 0 else { break }
      results.append(found)
      searchLocation = found.location + found.length
    }
    return results
  }

  static func replacing(
    in text: String,
    range: NSRange,
    with replacement: String
  ) -> String {
    let nsText = text as NSString
    guard range.location >= 0, range.location + range.length <= nsText.length else { return text }
    return nsText.replacingCharacters(in: range, with: replacement)
  }

  static func replacingAll(
    in text: String,
    query: String,
    replacement: String,
    caseSensitive: Bool,
    isRegex: Bool
  ) -> (text: String, count: Int) {
    let found = matches(in: text, query: query, caseSensitive: caseSensitive, isRegex: isRegex)
    guard !found.isEmpty else { return (text, 0) }
    let mutable = NSMutableString(string: text)
    for range in found.reversed() {
      mutable.replaceCharacters(in: range, with: replacement)
    }
    return (mutable as String, found.count)
  }
}

// MARK: - 编辑器视图

/// 全屏高性能代码高亮编辑器（零第三方依赖，基于 `UITextView` + 同步行号 Gutter + 120ms 防抖高亮 + 150KB 保护）。
struct SubStoreCodeEditorView: View {
  @Environment(\.dismiss) private var dismiss

  let title: String
  @Binding var text: String
  @Binding var language: SubStoreCodeLanguage
  /// 嵌入其他页面（例如 `ProcessOperatorEditorSheet` 的 JSON 原文 Tab）时设为 `true`，隐藏独立导航壳与关闭钮。
  var embedded: Bool = false
  /// 是否允许在顶栏切换语言。
  var allowsLanguageSwitching: Bool = true
  /// 是否允许从本地文件导入。
  var allowsFileImport: Bool = true
  /// 是否允许直接格式化。
  var allowsFormatting: Bool = true
  /// UITextView 的无障碍标识，兼容既有 UI 自动化测试。
  var editorAccessibilityIdentifier: String = "全屏代码编辑器"
  /// 额外的关闭回调（为空时使用 `dismiss()`）。
  var onClose: (() -> Void)?

  @State private var wrapsLines = true
  @State private var showsFindBar = false
  @State private var showsReplaceRow = false
  @State private var searchQuery = ""
  @State private var replaceText = ""
  @State private var caseSensitive = false
  @State private var useRegex = false
  @State private var activeMatchIndex = 0
  @State private var scrollToRangeToken = UUID()
  @State private var targetScrollRange: NSRange?
  @State private var showsFileImporter = false
  @State private var bannerMessage: (text: String, tone: SubStoreTone)?
  @State private var bannerDismissTask: Task<Void, Never>?

  private var stats: (lines: Int, bytes: Int) {
    SubStoreSyntaxHighlighter.metrics(for: text)
  }

  private var byteSizeText: String {
    ByteCountFormatter.string(fromByteCount: Int64(stats.bytes), countStyle: .file)
  }

  private var subtitleText: String {
    L10n.tr("%@ · %lld 行 · %@", language.shortTitle, Int64(stats.lines), byteSizeText)
  }

  private var isLargeFileProtected: Bool {
    SubStoreSyntaxHighlighter.requiresLargeFileProtection(text)
  }

  private var searchMatches: [NSRange] {
    guard showsFindBar, !searchQuery.isEmpty else { return [] }
    return CodeSearchEngine.matches(
      in: text,
      query: searchQuery,
      caseSensitive: caseSensitive,
      isRegex: useRegex
    )
  }

  var body: some View {
    Group {
      if embedded {
        VStack(spacing: 0) {
          embeddedToolbar
          editorCore
        }
      } else {
        NavigationStack {
          editorCore
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
              ToolbarItem(placement: .cancellationAction) {
                Button(L10n.tr("完成")) {
                  if let onClose {
                    onClose()
                  } else {
                    dismiss()
                  }
                }
                .fontWeight(.semibold)
                .accessibilityIdentifier("关闭代码编辑器")
              }
              ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                  Text(verbatim: title)
                    .font(SubStoreTypography.navTitle)
                    .foregroundStyle(SubStorePalette.ink)
                    .lineLimit(1)
                  Text(verbatim: subtitleText)
                    .font(SubStoreTypography.pill)
                    .monospacedDigit()
                    .foregroundStyle(SubStorePalette.ink3)
                    .lineLimit(1)
                }
              }
              ToolbarItemGroup(placement: .topBarTrailing) {
                if allowsLanguageSwitching {
                  languageMenu
                }
                findToggleButton
                moreActionsMenu
              }
            }
        }
      }
    }
    .fileImporter(
      isPresented: $showsFileImporter,
      allowedContentTypes: [.plainText, .json, .yaml, .sourceCode, .data],
      allowsMultipleSelection: false
    ) { result in
      handleFileImport(result)
    }
    .onChange(of: searchQuery) { _, _ in
      activeMatchIndex = 0
      jumpToCurrentMatch()
    }
    .onChange(of: caseSensitive) { _, _ in
      activeMatchIndex = 0
      jumpToCurrentMatch()
    }
    .onChange(of: useRegex) { _, _ in
      activeMatchIndex = 0
      jumpToCurrentMatch()
    }
    .onDisappear {
      bannerDismissTask?.cancel()
    }
  }

  // MARK: - 主编辑区

  private var editorCore: some View {
    VStack(spacing: 0) {
      if isLargeFileProtected {
        largeFileCapsuleBar
      }

      if showsFindBar {
        findAndReplaceBar
      }

      if let bannerMessage {
        statusBanner(text: bannerMessage.text, tone: bannerMessage.tone)
      }

      CodeEditorTextViewRepresentable(
        text: $text,
        language: language,
        wrapsLines: wrapsLines,
        searchMatches: searchMatches,
        activeMatchIndex: searchMatches.isEmpty ? nil : min(activeMatchIndex, searchMatches.count - 1),
        targetScrollRange: targetScrollRange,
        scrollToRangeToken: scrollToRangeToken,
        accessibilityIdentifier: editorAccessibilityIdentifier
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(SubStorePalette.codeBlock)
    }
    .ignoresSafeArea(.container, edges: embedded ? [] : .bottom)
    .background(SubStorePalette.codeBlock.ignoresSafeArea(edges: embedded ? [] : .bottom))
  }

  private var embeddedToolbar: some View {
    HStack(spacing: 8) {
      KindTag(verbatim: language.shortTitle)
      Text(verbatim: L10n.tr("%lld 行 · %@", Int64(stats.lines), byteSizeText))
        .font(SubStoreTypography.facts)
        .monospacedDigit()
        .foregroundStyle(SubStorePalette.ink3)
      Spacer(minLength: 4)
      if allowsLanguageSwitching {
        languageMenu
      }
      findToggleButton
      moreActionsMenu
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .subStoreCardMaterial(in: Rectangle(), solidFill: SubStorePalette.card, allowsNativeGlass: false)
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(SubStorePalette.line)
        .frame(height: SubStoreMetrics.Size.hairline)
    }
  }

  private var languageMenu: some View {
    Menu {
      ForEach(SubStoreCodeLanguage.allCases) { item in
        Button {
          language = item
        } label: {
          if language == item {
            Label(item.title, systemImage: "checkmark")
          } else {
            Text(item.title)
          }
        }
      }
    } label: {
      Text(verbatim: language.shortTitle)
        .font(SubStoreTypography.pill)
        .foregroundStyle(SubStorePalette.ink2)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(SubStorePalette.subtle, in: Capsule())
    }
    .accessibilityLabel(L10n.tr("切换代码语言"))
    .accessibilityIdentifier("切换代码语言")
  }

  private var findToggleButton: some View {
    Button {
      withAnimation(.snappy(duration: 0.2)) {
        showsFindBar.toggle()
        if !showsFindBar {
          showsReplaceRow = false
        }
      }
    } label: {
      Image(systemName: "magnifyingglass")
        .foregroundStyle(showsFindBar ? SubStorePalette.control : SubStorePalette.ink2)
    }
    .accessibilityLabel(L10n.tr("查找与替换"))
    .accessibilityIdentifier("切换查找替换")
  }

  private var moreActionsMenu: some View {
    Menu {
      if allowsFormatting {
        Button(L10n.tr("格式化代码"), systemImage: "text.alignleft") {
          performFormat()
        }
      }
      Button(L10n.tr("语法校验"), systemImage: "checkmark.seal") {
        performValidation()
      }
      Divider()
      Button(
        wrapsLines ? L10n.tr("切换为横向滚动") : L10n.tr("切换为自动换行"),
        systemImage: wrapsLines ? "arrow.left.and.right.text.vertical" : "text.word.spacing"
      ) {
        wrapsLines.toggle()
      }
      if allowsFileImport {
        Button(L10n.tr("从本地文件导入…"), systemImage: "square.and.arrow.down") {
          showsFileImporter = true
        }
      }
      Button(L10n.tr("复制全文"), systemImage: "doc.on.doc") {
        UIPasteboard.general.string = text
        showBanner(L10n.tr("已复制全文"), tone: .ok)
      }
    } label: {
      Image(systemName: "ellipsis")
    }
    .accessibilityLabel(L10n.tr("更多代码操作"))
    .accessibilityIdentifier("代码编辑器更多菜单")
  }

  private var largeFileCapsuleBar: some View {
    HStack(spacing: 6) {
      Image(systemName: "bolt.shield")
        .font(SubStoreTypography.icon(12, .medium))
      Text(L10n.tr("大文件保护已开启（>150KB / 4000行）：自动降级纯文本以保持流畅输入"))
        .font(SubStoreTypography.pill)
        .lineLimit(1)
      Spacer(minLength: 0)
    }
    .foregroundStyle(SubStorePalette.warning)
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .background(SubStorePalette.warningTint)
  }

  private var findAndReplaceBar: some View {
    let matches = searchMatches
    let countLabel = matches.isEmpty
      ? (searchQuery.isEmpty ? "0" : "0 / 0")
      : "\(min(activeMatchIndex, matches.count - 1) + 1) / \(matches.count)"

    return VStack(spacing: 8) {
      HStack(spacing: 6) {
        Button {
          withAnimation(.snappy(duration: 0.18)) {
            showsReplaceRow.toggle()
          }
        } label: {
          Image(systemName: showsReplaceRow ? "chevron.down" : "chevron.right")
            .font(SubStoreTypography.icon(12, .semibold))
            .foregroundStyle(SubStorePalette.ink2)
            .frame(width: 24, height: 32)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showsReplaceRow ? L10n.tr("收起替换栏") : L10n.tr("展开替换栏"))

        TextField(L10n.tr("查找内容"), text: $searchQuery)
          .font(SubStoreTypography.code)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .padding(.horizontal, 9)
          .frame(height: 32)
          .subStoreCardMaterial(
            in: RoundedRectangle(cornerRadius: 8, style: .continuous),
            solidFill: SubStorePalette.card,
            allowsNativeGlass: false
          )
          .accessibilityIdentifier("代码查找输入框")

        Button {
          caseSensitive.toggle()
        } label: {
          Text("Aa")
            .font(SubStoreTypography.pill)
            .foregroundStyle(caseSensitive ? SubStorePalette.onFill : SubStorePalette.ink2)
            .frame(width: 28, height: 28)
            .background(
              caseSensitive ? SubStorePalette.inkFill : SubStorePalette.card,
              in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.tr("区分大小写"))

        Button {
          useRegex.toggle()
        } label: {
          Text(".*")
            .font(SubStoreTypography.pill)
            .foregroundStyle(useRegex ? SubStorePalette.onFill : SubStorePalette.ink2)
            .frame(width: 28, height: 28)
            .background(
              useRegex ? SubStorePalette.inkFill : SubStorePalette.card,
              in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.tr("正则表达式查找"))

        Text(verbatim: countLabel)
          .font(SubStoreTypography.pill)
          .monospacedDigit()
          .foregroundStyle(SubStorePalette.ink3)
          .frame(minWidth: 36, alignment: .trailing)

        Button {
          stepMatch(delta: -1)
        } label: {
          Image(systemName: "chevron.up")
            .font(SubStoreTypography.icon(13, .semibold))
            .frame(width: 26, height: 28)
        }
        .buttonStyle(.plain)
        .disabled(matches.isEmpty)
        .foregroundStyle(matches.isEmpty ? SubStorePalette.disabled : SubStorePalette.ink)

        Button {
          stepMatch(delta: 1)
        } label: {
          Image(systemName: "chevron.down")
            .font(SubStoreTypography.icon(13, .semibold))
            .frame(width: 26, height: 28)
        }
        .buttonStyle(.plain)
        .disabled(matches.isEmpty)
        .foregroundStyle(matches.isEmpty ? SubStorePalette.disabled : SubStorePalette.ink)
      }

      if showsReplaceRow {
        HStack(spacing: 6) {
          Spacer().frame(width: 24)

          TextField(L10n.tr("替换为"), text: $replaceText)
            .font(SubStoreTypography.code)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 9)
            .frame(height: 32)
            .subStoreCardMaterial(
              in: RoundedRectangle(cornerRadius: 8, style: .continuous),
              solidFill: SubStorePalette.card,
              allowsNativeGlass: false
            )
            .accessibilityIdentifier("代码替换输入框")

          Button(L10n.tr("替换")) {
            replaceCurrent()
          }
          .buttonStyle(.secondary(.small))
          .disabled(matches.isEmpty)

          Button(L10n.tr("全部替换")) {
            replaceAll()
          }
          .buttonStyle(.primary(.small))
          .disabled(matches.isEmpty)
        }
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(SubStorePalette.subtle)
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(SubStorePalette.line)
        .frame(height: SubStoreMetrics.Size.hairline)
    }
  }

  private func statusBanner(text: String, tone: SubStoreTone) -> some View {
    HStack(spacing: 8) {
      Image(systemName: tone == .bad ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
        .font(SubStoreTypography.icon(14, .medium))
      Text(verbatim: text)
        .font(SubStoreTypography.facts)
        .lineLimit(2)
      Spacer(minLength: 4)
      Button {
        bannerMessage = nil
      } label: {
        Image(systemName: "xmark")
          .font(SubStoreTypography.icon(11, .semibold))
      }
      .buttonStyle(.plain)
    }
    .foregroundStyle(tone.ink)
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(tone.tint)
  }

  // MARK: - 交互逻辑

  private func stepMatch(delta: Int) {
    let matches = searchMatches
    guard !matches.isEmpty else { return }
    activeMatchIndex = (activeMatchIndex + delta + matches.count) % matches.count
    jumpToCurrentMatch()
  }

  private func jumpToCurrentMatch() {
    let matches = searchMatches
    guard !matches.isEmpty else {
      targetScrollRange = nil
      return
    }
    let idx = min(activeMatchIndex, matches.count - 1)
    targetScrollRange = matches[idx]
    scrollToRangeToken = UUID()
  }

  private func replaceCurrent() {
    let matches = searchMatches
    guard !matches.isEmpty else { return }
    let idx = min(activeMatchIndex, matches.count - 1)
    text = CodeSearchEngine.replacing(in: text, range: matches[idx], with: replaceText)
    let remaining = searchMatches.count
    if remaining > 0 {
      activeMatchIndex = min(idx, remaining - 1)
      jumpToCurrentMatch()
    } else {
      activeMatchIndex = 0
    }
    showBanner(L10n.tr("已替换 1 处匹配"), tone: .ok)
  }

  private func replaceAll() {
    let result = CodeSearchEngine.replacingAll(
      in: text,
      query: searchQuery,
      replacement: replaceText,
      caseSensitive: caseSensitive,
      isRegex: useRegex
    )
    guard result.count > 0 else { return }
    text = result.text
    activeMatchIndex = 0
    showBanner(L10n.tr("已全部替换 %lld 处匹配", Int64(result.count)), tone: .ok)
  }

  private func performFormat() {
    do {
      let result = try SubStoreCodeFormatter.format(text, language: language)
      text = result.formatted
      showBanner(result.message, tone: .ok)
    } catch {
      showBanner(error.localizedDescription, tone: .bad)
    }
  }

  private func performValidation() {
    let result = SubStoreCodeFormatter.validate(text, language: language)
    showBanner(result.message, tone: result.isValid ? .ok : .bad)
  }

  private func handleFileImport(_ result: Result<[URL], Error>) {
    switch result {
    case .success(let urls):
      guard let url = urls.first else { return }
      let accessed = url.startAccessingSecurityScopedResource()
      defer { if accessed { url.stopAccessingSecurityScopedResource() } }
      do {
        let data = try Data(contentsOf: url)
        guard let imported = String(data: data, encoding: .utf8) else {
          showBanner(L10n.tr("文件不是有效的 UTF-8 文本"), tone: .bad)
          return
        }
        text = imported
        if allowsLanguageSwitching {
          let detected = SubStoreCodeLanguage.detect(content: imported, filenameHint: url.lastPathComponent)
          if detected != .plainText {
            language = detected
          }
        }
        showBanner(L10n.tr("已导入 %@", url.lastPathComponent), tone: .ok)
      } catch {
        showBanner(L10n.tr("读取文件失败：%@", error.localizedDescription), tone: .bad)
      }
    case .failure(let error):
      showBanner(L10n.tr("导入失败：%@", error.localizedDescription), tone: .bad)
    }
  }

  private func showBanner(_ message: String, tone: SubStoreTone) {
    bannerDismissTask?.cancel()
    bannerMessage = (message, tone)
    bannerDismissTask = Task {
      try? await Task.sleep(for: .seconds(3.2))
      guard !Task.isCancelled else { return }
      bannerMessage = nil
    }
  }
}

// MARK: - UIKit 底层：UITextView + 同步滚动行号 Gutter + 44pt 编程辅助工具条

private struct CodeEditorTextViewRepresentable: UIViewRepresentable {
  @Binding var text: String
  let language: SubStoreCodeLanguage
  let wrapsLines: Bool
  let searchMatches: [NSRange]
  let activeMatchIndex: Int?
  let targetScrollRange: NSRange?
  let scrollToRangeToken: UUID
  let accessibilityIdentifier: String

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  func makeUIView(context: Context) -> CodeEditorContainerView {
    let container = CodeEditorContainerView()
    let textView = container.textView
    textView.delegate = context.coordinator
    textView.accessibilityIdentifier = accessibilityIdentifier
    textView.inputAccessoryView = CodeKeyboardAccessoryView(textView: textView)
    container.applyWrapping(wrapsLines)
    context.coordinator.container = container
    context.coordinator.applyInitialContent(
      text: text,
      language: language,
      matches: searchMatches,
      activeIndex: activeMatchIndex
    )
    return container
  }

  func updateUIView(_ uiView: CodeEditorContainerView, context: Context) {
    let coordinator = context.coordinator
    coordinator.parent = self
    let textView = uiView.textView
    if textView.accessibilityIdentifier != accessibilityIdentifier {
      textView.accessibilityIdentifier = accessibilityIdentifier
    }
    uiView.applyWrapping(wrapsLines)

    let textChangedExternally =
      text != coordinator.lastEmittedText
      && textView.text != text
      && textView.markedTextRange == nil
    let styleChanged =
      coordinator.lastLanguage != language
      || coordinator.lastMatches != searchMatches
      || coordinator.lastActiveMatchIndex != activeMatchIndex

    if textChangedExternally {
      let savedRange = textView.selectedRange
      let savedOffset = textView.contentOffset
      coordinator.lastEmittedText = text
      coordinator.isProgrammaticUpdate = true
      coordinator.applyBaseAttributedText(text, to: textView)
      coordinator.isProgrammaticUpdate = false
      coordinator.applyHighlightImmediately(
        language: language,
        matches: searchMatches,
        activeIndex: activeMatchIndex
      )
      let clampedLocation = min(savedRange.location, (text as NSString).length)
      let clampedLength = min(savedRange.length, (text as NSString).length - clampedLocation)
      textView.selectedRange = NSRange(location: clampedLocation, length: clampedLength)
      textView.setContentOffset(savedOffset, animated: false)
      uiView.refreshGutter(textDidChange: true)
    } else if styleChanged && textView.markedTextRange == nil {
      coordinator.applyHighlightImmediately(
        language: language,
        matches: searchMatches,
        activeIndex: activeMatchIndex
      )
    }

    if coordinator.lastScrollToken != scrollToRangeToken {
      coordinator.lastScrollToken = scrollToRangeToken
      if let range = targetScrollRange,
        range.location + range.length <= (textView.text as NSString).length
      {
        textView.selectedRange = range
        textView.scrollRangeToVisible(range)
        uiView.redrawGutter()
      }
    }
  }

  @MainActor
  final class Coordinator: NSObject, UITextViewDelegate {
    var parent: CodeEditorTextViewRepresentable
    weak var container: CodeEditorContainerView?
    var isProgrammaticUpdate = false
    var lastEmittedText = ""
    var lastLanguage: SubStoreCodeLanguage?
    var lastMatches: [NSRange] = []
    var lastActiveMatchIndex: Int?
    var lastScrollToken = UUID()
    private var highlightTask: Task<Void, Never>?

    init(parent: CodeEditorTextViewRepresentable) {
      self.parent = parent
    }

    deinit {
      highlightTask?.cancel()
    }

    func applyBaseAttributedText(_ text: String, to textView: UITextView) {
      let baseAttributes = CodeEditorContainerView.baseTextAttributes
      // 中小文件（未触发 150KB / 4000 行大文件保护）关闭非连续布局，避免折行高度延迟估算导致输入时视口漂移
      textView.layoutManager.allowsNonContiguousLayout =
        SubStoreSyntaxHighlighter.requiresLargeFileProtection(text)
      textView.attributedText = NSAttributedString(string: text, attributes: baseAttributes)
      textView.typingAttributes = baseAttributes
    }

    func applyInitialContent(
      text: String,
      language: SubStoreCodeLanguage,
      matches: [NSRange],
      activeIndex: Int?
    ) {
      guard let container else { return }
      lastEmittedText = text
      isProgrammaticUpdate = true
      applyBaseAttributedText(text, to: container.textView)
      isProgrammaticUpdate = false
      container.refreshGutter(textDidChange: true)
      applyHighlightImmediately(language: language, matches: matches, activeIndex: activeIndex)
    }

    func textViewDidChange(_ textView: UITextView) {
      guard !isProgrammaticUpdate else { return }
      // 保护中文 / IME 组合态输入：组合态中绝不打断 markedTextRange 或重写属性
      if textView.markedTextRange != nil {
        container?.refreshGutter(textDidChange: true)
        return
      }
      let latest = textView.text ?? ""
      if latest.isEmpty {
        textView.typingAttributes = CodeEditorContainerView.baseTextAttributes
      }
      lastEmittedText = latest
      if parent.text != latest {
        parent.text = latest
      }
      container?.refreshGutter(textDidChange: true)
      scheduleDebouncedHighlight()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
      container?.redrawGutter()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
      container?.redrawGutter()
    }

    private func scheduleDebouncedHighlight() {
      highlightTask?.cancel()
      let language = parent.language
      let matches = parent.searchMatches
      let activeIndex = parent.activeMatchIndex
      highlightTask = Task { @MainActor [weak self] in
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled, let self else { return }
        guard let textView = self.container?.textView, textView.markedTextRange == nil else {
          return
        }
        self.applyHighlightImmediately(
          language: language,
          matches: matches,
          activeIndex: activeIndex
        )
      }
    }

    func applyHighlightImmediately(
      language: SubStoreCodeLanguage,
      matches: [NSRange],
      activeIndex: Int?
    ) {
      guard let container else { return }
      let textView = container.textView
      guard textView.markedTextRange == nil else { return }

      lastLanguage = language
      lastMatches = matches
      lastActiveMatchIndex = activeIndex

      let currentText = textView.text ?? ""
      let totalLength = textView.textStorage.length
      let isLargeFile = SubStoreSyntaxHighlighter.requiresLargeFileProtection(currentText)
      if textView.layoutManager.allowsNonContiguousLayout != isLargeFile {
        textView.layoutManager.allowsNonContiguousLayout = isLargeFile
      }

      guard totalLength > 0 else {
        container.redrawGutter()
        return
      }

      // 仅更新纯渲染视觉属性（foregroundColor / backgroundColor），绝不覆盖 font / paragraphStyle，
      // 避免 TextKit 1 触发全文断行重排；同时抑制高亮期间的隐式自动滚动，彻底消除输入跳动。
      let textStorage = textView.textStorage
      let fullRange = NSRange(location: 0, length: totalLength)
      let savedOffset = textView.contentOffset
      let wasDragging = textView.isDragging || textView.isDecelerating

      isProgrammaticUpdate = true
      textView.suppressesAutoScroll = true
      textStorage.beginEditing()
      textStorage.addAttribute(
        .foregroundColor,
        value: SubStoreCodeColors.uiColor(.plain),
        range: fullRange
      )
      textStorage.removeAttribute(.backgroundColor, range: fullRange)

      let shouldHighlight = language != .plainText && !isLargeFile

      if shouldHighlight {
        let spans = SubStoreSyntaxHighlighter.tokenize(currentText, language: language)
        for span in spans {
          guard span.utf16Location >= 0, span.utf16Location + span.utf16Length <= totalLength else {
            continue
          }
          textStorage.addAttribute(
            .foregroundColor,
            value: SubStoreCodeColors.uiColor(span.token),
            range: span.nsRange
          )
        }
      }

      if !matches.isEmpty {
        let matchBg = SubStoreCodeColors.matchUIColor
        let activeBg = UIColor { @Sendable traits in
          traits.userInterfaceStyle == .dark ? UIColor(hex: 0x9E7A2B) : UIColor(hex: 0xFFD060)
        }
        for (index, range) in matches.enumerated() {
          guard range.location >= 0, range.location + range.length <= totalLength else { continue }
          textStorage.addAttribute(
            .backgroundColor,
            value: index == activeIndex ? activeBg : matchBg,
            range: range
          )
        }
      }

      textStorage.endEditing()
      textView.typingAttributes = CodeEditorContainerView.baseTextAttributes
      if !wasDragging,
        abs(textView.contentOffset.y - savedOffset.y) > 0.5
          || abs(textView.contentOffset.x - savedOffset.x) > 0.5
      {
        textView.contentOffset = savedOffset
      }
      textView.suppressesAutoScroll = false
      isProgrammaticUpdate = false

      container.redrawGutter()
    }
  }
}

/// 强制纯文本粘贴且支持抑制高亮期间隐式滚动的 TextKit 1 代码编辑视图。
@MainActor
private final class CodeEditorTextView: UITextView {
  var suppressesAutoScroll = false

  override func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
    guard !suppressesAutoScroll else { return }
    super.scrollRectToVisible(rect, animated: animated)
  }

  override func paste(_ sender: Any?) {
    if let plainText = UIPasteboard.general.string {
      insertText(plainText)
    } else {
      super.paste(sender)
    }
  }
}

/// 包装 TextKit 1 `UITextView` 与左侧同步绘制行号槽的容器视图。
@MainActor
private final class CodeEditorContainerView: UIView {
  static let editorFont: UIFont = .monospacedSystemFont(ofSize: 13.5, weight: .regular)
  static let gutterFont: UIFont = .monospacedSystemFont(ofSize: 11, weight: .regular)
  static let gutterActiveFont: UIFont = .monospacedSystemFont(ofSize: 11, weight: .semibold)
  static var paragraphStyle: NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.lineSpacing = 3.5
    return style
  }
  static var baseTextAttributes: [NSAttributedString.Key: Any] {
    [
      .font: editorFont,
      .foregroundColor: SubStoreCodeColors.uiColor(.plain),
      .paragraphStyle: paragraphStyle,
    ]
  }

  let textView: CodeEditorTextView
  private let gutterView: CodeLineNumberGutterView
  private var wrapsLines = true
  private var lastAppliedWraps: Bool?
  private var lastBoundsSize: CGSize = .zero
  private var lastWrappedContainerWidth: CGFloat = 0
  private var currentGutterWidth: CGFloat = 40

  override init(frame: CGRect) {
    // 使用 TextKit 1 确保 layoutManager 精确枚举每行字形坐标以对齐行号，并支持零重排临时高亮属性
    let tv = CodeEditorTextView(usingTextLayoutManager: false)
    self.textView = tv
    self.gutterView = CodeLineNumberGutterView(textView: tv)
    super.init(frame: frame)

    backgroundColor = .clear
    tv.backgroundColor = .clear
    tv.font = Self.editorFont
    tv.textColor = SubStoreCodeColors.uiColor(.plain)
    tv.typingAttributes = Self.baseTextAttributes
    tv.autocorrectionType = .no
    tv.autocapitalizationType = .none
    tv.spellCheckingType = .no
    tv.smartQuotesType = .no
    tv.smartDashesType = .no
    tv.smartInsertDeleteType = .no
    tv.keyboardDismissMode = .interactive
    tv.alwaysBounceVertical = true
    tv.contentInsetAdjustmentBehavior = .automatic
    tv.textContainer.lineFragmentPadding = 0
    tv.textContainerInset = UIEdgeInsets(top: 10, left: currentGutterWidth + 10, bottom: 16, right: 12)

    addSubview(tv)
    addSubview(gutterView)

    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
      self.textView.setNeedsDisplay()
      self.gutterView.setNeedsDisplay()
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let previousSize = lastBoundsSize
    let widthChanged = abs(bounds.width - previousSize.width) > 0.5
    let heightShrankSignificantly = previousSize.height > 0 && bounds.height < previousSize.height - 40

    if textView.frame != bounds {
      textView.frame = bounds
    }

    let gutterFrame = CGRect(x: 0, y: 0, width: currentGutterWidth, height: bounds.height)
    if gutterView.frame != gutterFrame {
      gutterView.frame = gutterFrame
    }

    if widthChanged || lastAppliedWraps == nil {
      applyWrapping(wrapsLines)
    }

    lastBoundsSize = bounds.size
    gutterView.setNeedsDisplay()

    if heightShrankSignificantly && textView.isFirstResponder {
      textView.scrollRangeToVisible(textView.selectedRange)
    }
  }

  func applyWrapping(_ wraps: Bool) {
    wrapsLines = wraps
    if wraps {
      let availableWidth = max(
        100,
        bounds.width - textView.textContainerInset.left - textView.textContainerInset.right
      )
      let needsModeSwitch = lastAppliedWraps != true
      let needsWidthUpdate = bounds.width > 0 && abs(availableWidth - lastWrappedContainerWidth) > 0.5
      guard needsModeSwitch || needsWidthUpdate else { return }

      textView.textContainer.widthTracksTextView = true
      if bounds.width > 0 {
        textView.textContainer.size = CGSize(
          width: availableWidth,
          height: CGFloat.greatestFiniteMagnitude
        )
        lastWrappedContainerWidth = availableWidth
      }
      lastAppliedWraps = true
    } else {
      guard lastAppliedWraps != false else { return }
      textView.textContainer.widthTracksTextView = false
      textView.textContainer.size = CGSize(
        width: 100_000,
        height: CGFloat.greatestFiniteMagnitude
      )
      lastWrappedContainerWidth = 0
      lastAppliedWraps = false
    }
  }

  func refreshGutter(textDidChange: Bool = false) {
    if textDidChange {
      let text = textView.text ?? ""
      gutterView.updateLineIndexCache(for: text)
      updateGutterWidthIfNeeded(lineCount: gutterView.cachedLineCount)
    }
    gutterView.setNeedsDisplay()
  }

  func redrawGutter() {
    gutterView.setNeedsDisplay()
  }

  private func updateGutterWidthIfNeeded(lineCount: Int) {
    let digits = max(2, String(max(1, lineCount)).count)
    let desired = max(38, CGFloat(digits) * 7.5 + 16)
    if abs(desired - currentGutterWidth) > 0.5 {
      currentGutterWidth = desired
      textView.textContainerInset = UIEdgeInsets(
        top: 10,
        left: desired + 10,
        bottom: 16,
        right: 12
      )
      gutterView.frame = CGRect(x: 0, y: 0, width: desired, height: bounds.height)
      if wrapsLines && bounds.width > 0 {
        lastWrappedContainerWidth = 0
        applyWrapping(true)
      }
    }
  }
}

/// 同步滚动行号槽：自动高亮当前光标所在逻辑行。
@MainActor
private final class CodeLineNumberGutterView: UIView {
  private weak var textView: UITextView?
  private var lineStartOffsets: [Int] = [0]

  var cachedLineCount: Int {
    max(1, lineStartOffsets.count)
  }

  init(textView: UITextView) {
    self.textView = textView
    super.init(frame: .zero)
    isOpaque = false
    isUserInteractionEnabled = false
    backgroundColor = UIColor { @Sendable traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(hex: 0x18181C)
        : UIColor(hex: 0xEFEFF2)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func updateLineIndexCache(for text: String) {
    let nsText = text as NSString
    let length = nsText.length
    var starts: [Int] = [0]
    starts.reserveCapacity(max(16, length / 32))
    var index = 0
    while index < length {
      if nsText.character(at: index) == 0x0A {
        starts.append(index + 1)
      }
      index += 1
    }
    lineStartOffsets = starts
  }

  override func draw(_ rect: CGRect) {
    guard let textView else { return }
    let context = UIGraphicsGetCurrentContext()

    // 右侧 0.5pt 发丝分隔线
    let lineColor = UIColor { @Sendable traits in
      traits.userInterfaceStyle == .dark
        ? UIColor.white.withAlphaComponent(0.10)
        : UIColor.black.withAlphaComponent(0.08)
    }
    context?.setFillColor(lineColor.cgColor)
    context?.fill(CGRect(x: bounds.width - 0.5, y: rect.minY, width: 0.5, height: rect.height))

    let nsText = (textView.text ?? "") as NSString
    let totalLength = nsText.length
    let currentLine = lineNumber(atUTF16Offset: textView.selectedRange.location, totalLength: totalLength)

    let normalColor = UIColor { @Sendable traits in
      traits.userInterfaceStyle == .dark ? UIColor(hex: 0x8E8E93) : UIColor(hex: 0x6E6E6E)
    }
    let activeColor = UIColor { @Sendable traits in
      traits.userInterfaceStyle == .dark ? UIColor(hex: 0x5B9AFF) : UIColor(hex: 0x0060E2)
    }

    let layoutManager = textView.layoutManager
    let container = textView.textContainer
    let offsetY = textView.contentOffset.y
    let insetTop = textView.textContainerInset.top

    if totalLength == 0 {
      drawLineNumber(
        1,
        y: insetTop - offsetY + 2,
        height: 18,
        isActive: true,
        normalColor: normalColor,
        activeColor: activeColor
      )
      return
    }

    let visibleRect = CGRect(
      x: 0,
      y: max(0, offsetY - insetTop),
      width: max(bounds.width, textView.bounds.width),
      height: bounds.height + 40
    )
    let visibleGlyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: container)
    let visibleCharRange = layoutManager.characterRange(
      forGlyphRange: visibleGlyphRange,
      actualGlyphRange: nil
    )

    var lineIndex = lineNumber(atUTF16Offset: visibleCharRange.location, totalLength: totalLength)
    var charCursor = nsText.lineRange(for: NSRange(location: visibleCharRange.location, length: 0)).location
    let endChar = min(totalLength, visibleCharRange.location + visibleCharRange.length)

    while charCursor <= endChar && charCursor < totalLength {
      let lineRange = nsText.lineRange(for: NSRange(location: charCursor, length: 0))
      let glyphIndex = layoutManager.glyphIndexForCharacter(at: lineRange.location)
      let fragmentRect = layoutManager.lineFragmentRect(
        forGlyphAt: glyphIndex,
        effectiveRange: nil
      )
      let y = fragmentRect.minY + insetTop - offsetY
      if y + fragmentRect.height >= -20 && y <= bounds.height + 20 {
        drawLineNumber(
          lineIndex,
          y: y + 1.5,
          height: fragmentRect.height,
          isActive: lineIndex == currentLine,
          normalColor: normalColor,
          activeColor: activeColor
        )
      }
      lineIndex += 1
      let next = lineRange.location + lineRange.length
      if next <= charCursor { break }
      charCursor = next
    }

    // 处理末尾以换行结尾的额外空行
    if totalLength > 0, nsText.character(at: totalLength - 1) == 0x0A {
      let extraRect = layoutManager.extraLineFragmentRect
      if extraRect.height > 0 {
        let y = extraRect.minY + insetTop - offsetY
        if y <= bounds.height + 20 {
          drawLineNumber(
            lineIndex,
            y: y + 1.5,
            height: extraRect.height,
            isActive: lineIndex == currentLine,
            normalColor: normalColor,
            activeColor: activeColor
          )
        }
      }
    }
  }

  private func lineNumber(atUTF16Offset offset: Int, totalLength: Int) -> Int {
    guard !lineStartOffsets.isEmpty else { return 1 }
    let clamped = min(max(0, offset), totalLength)
    var low = 0
    var high = lineStartOffsets.count - 1
    while low <= high {
      let mid = (low + high) / 2
      if lineStartOffsets[mid] <= clamped {
        low = mid + 1
      } else {
        high = mid - 1
      }
    }
    return max(1, low)
  }

  private func drawLineNumber(
    _ number: Int,
    y: CGFloat,
    height: CGFloat,
    isActive: Bool,
    normalColor: UIColor,
    activeColor: UIColor
  ) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .right
    let attrs: [NSAttributedString.Key: Any] = [
      .font: isActive ? CodeEditorContainerView.gutterActiveFont : CodeEditorContainerView.gutterFont,
      .foregroundColor: isActive ? activeColor : normalColor,
      .paragraphStyle: paragraph,
    ]
    let label = "\(number)" as NSString
    let drawRect = CGRect(x: 4, y: y, width: bounds.width - 11, height: max(16, height))
    label.draw(in: drawRect, withAttributes: attrs)
  }
}

/// 键盘上方 44pt 原生编程辅助工具条（撤销/重做/缩进/反缩进/常用符号/收起键盘）。
@MainActor
private final class CodeKeyboardAccessoryView: UIInputView {
  private weak var textView: UITextView?
  private static let symbols = ["{", "}", "[", "]", ":", "\"", "'", "-", "/", "|", "=>", ".*"]

  init(textView: UITextView) {
    self.textView = textView
    super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 44), inputViewStyle: .keyboard)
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

    // 功能按钮：撤销 / 重做 / 缩进 / 反缩进
    stack.addArrangedSubview(makeIconButton("arrow.uturn.backward", label: L10n.tr("撤销"), action: #selector(handleUndo)))
    stack.addArrangedSubview(makeIconButton("arrow.uturn.forward", label: L10n.tr("重做"), action: #selector(handleRedo)))
    stack.addArrangedSubview(makeIconButton("increase.indent", label: L10n.tr("缩进"), action: #selector(handleIndent)))
    stack.addArrangedSubview(makeIconButton("decrease.indent", label: L10n.tr("反缩进"), action: #selector(handleOutdent)))

    let divider = UIView()
    divider.backgroundColor = UIColor.separator
    divider.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      divider.widthAnchor.constraint(equalToConstant: 1),
      divider.heightAnchor.constraint(equalToConstant: 20),
    ])
    stack.addArrangedSubview(divider)

    for symbol in Self.symbols {
      stack.addArrangedSubview(makeSymbolButton(symbol))
    }

    let dismissButton = makeIconButton(
      "keyboard.chevron.compact.down",
      label: L10n.tr("收起键盘"),
      action: #selector(handleDismissKeyboard)
    )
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
      dismissButton.heightAnchor.constraint(equalToConstant: 32),
    ])
  }

  private func makeIconButton(_ systemName: String, label: String, action: Selector) -> UIButton {
    var config = UIButton.Configuration.filled()
    config.baseBackgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.92)
    config.baseForegroundColor = .label
    config.cornerStyle = .medium
    config.image = UIImage(
      systemName: systemName,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
    )
    config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)

    let button = UIButton(configuration: config)
    button.accessibilityLabel = label
    button.addTarget(self, action: action, for: .touchUpInside)
    button.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      button.widthAnchor.constraint(equalToConstant: 34),
      button.heightAnchor.constraint(equalToConstant: 32),
    ])
    return button
  }

  private func makeSymbolButton(_ symbol: String) -> UIButton {
    var config = UIButton.Configuration.filled()
    config.baseBackgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.92)
    config.baseForegroundColor = .label
    config.cornerStyle = .medium
    config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
    config.attributedTitle = AttributedString(
      symbol,
      attributes: AttributeContainer([
        .font: UIFont.monospacedSystemFont(ofSize: 14, weight: .medium)
      ])
    )

    let button = UIButton(
      configuration: config,
      primaryAction: UIAction { [weak self] _ in
        self?.textView?.insertText(symbol)
      }
    )
    button.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      button.heightAnchor.constraint(equalToConstant: 32),
      button.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),
    ])
    return button
  }

  @objc private func handleUndo() {
    textView?.undoManager?.undo()
  }

  @objc private func handleRedo() {
    textView?.undoManager?.redo()
  }

  @objc private func handleIndent() {
    guard let textView else { return }
    let range = textView.selectedRange
    if range.length == 0 {
      textView.insertText("  ")
      return
    }
    let nsText = (textView.text ?? "") as NSString
    let lineRange = nsText.lineRange(for: range)
    let block = nsText.substring(with: lineRange)
    let indented = block
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map { $0.isEmpty ? "" : "  \($0)" }
      .joined(separator: "\n")
    replaceRange(lineRange, with: indented, in: textView)
  }

  @objc private func handleOutdent() {
    guard let textView else { return }
    let nsText = (textView.text ?? "") as NSString
    let lineRange = nsText.lineRange(for: textView.selectedRange)
    let block = nsText.substring(with: lineRange)
    let outdented = block
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map { rawLine -> String in
        let line = String(rawLine)
        if line.hasPrefix("  ") { return String(line.dropFirst(2)) }
        if line.hasPrefix("\t") || line.hasPrefix(" ") { return String(line.dropFirst()) }
        return line
      }
      .joined(separator: "\n")
    guard outdented != block else { return }
    replaceRange(lineRange, with: outdented, in: textView)
  }

  private func replaceRange(_ range: NSRange, with replacement: String, in textView: UITextView) {
    guard let start = textView.position(from: textView.beginningOfDocument, offset: range.location),
      let end = textView.position(from: start, offset: range.length),
      let uiRange = textView.textRange(from: start, to: end)
    else { return }
    textView.replace(uiRange, withText: replacement)
  }

  @objc private func handleDismissKeyboard() {
    textView?.resignFirstResponder()
  }
}
