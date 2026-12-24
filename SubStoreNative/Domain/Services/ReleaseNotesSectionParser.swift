import Foundation
import SwiftUI

/// 更新日志中的单个展示条目。
nonisolated struct ReleaseNotesItem: Identifiable, Equatable, Sendable {
  let id: String
  /// 清洗掉列表前缀与多余 raw Markdown 语法后的文本（保留行内 `**加粗**` 与 `` `行内代码` ``）。
  let text: String
  /// 去除所有行内样式标记后的纯文本（供无障碍与测试校验）。
  let plainText: String
  /// 是否为列表条目（显示主题色圆点标记）。
  let isBullet: Bool
}

/// 更新日志中的单个分组。
nonisolated struct ReleaseNotesSection: Identifiable, Equatable, Sendable {
  let id: String
  let title: String?
  let items: [ReleaseNotesItem]
}

/// 行内富文本片段（支持常规文本、加粗与行内代码）。
nonisolated enum ReleaseNotesInlineSpan: Equatable, Sendable {
  case plain(String)
  case bold(String)
  case code(String)
}

/// 轻量、零第三方依赖的 GitHub Release Markdown 结构化解析器：
/// - 识别 Markdown 标题（`#` / `##` / `###`）与常见中英文分类行；
/// - 识别无序/有序列表项（`- ` / `* ` / `+ ` / `• ` / `1. `），清洗冗余 raw Markdown 符号；
/// - 支持行内 `**加粗**` 与 `` `行内代码` `` 分段解析与 `AttributedString` 渲染。
nonisolated enum ReleaseNotesSectionParser {
  /// 解析 GitHub Release 正文为结构化分组列表。
  static func parse(_ markdown: String) -> [ReleaseNotesSection] {
    let normalized = stripHTMLComments(
      markdown
        .replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n")
    )
    let rawLines = normalized.components(separatedBy: "\n")

    var sections: [(title: String?, items: [(text: String, isBullet: Bool)])] = []
    var currentTitle: String?
    var currentItems: [(text: String, isBullet: Bool)] = []
    var inCodeFence = false

    func flushCurrentSection() {
      guard !currentItems.isEmpty else { return }
      sections.append((title: currentTitle, items: currentItems))
      currentTitle = nil
      currentItems = []
    }

    for rawLine in rawLines {
      let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

      if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
        inCodeFence.toggle()
        continue
      }
      if inCodeFence {
        continue
      }

      if trimmed.isEmpty || isHorizontalRule(trimmed) || isIgnorableHTMLTagLine(trimmed) {
        continue
      }

      if let heading = parseHeadingLine(trimmed) {
        flushCurrentSection()
        currentTitle = heading
        continue
      }

      if let bulletContent = parseListItemLine(trimmed) {
        let cleaned = cleanInlineMarkdown(bulletContent)
        if !cleaned.isEmpty {
          currentItems.append((text: cleaned, isBullet: true))
        }
        continue
      }

      let strippedQuote = stripBlockquotePrefix(trimmed)
      if let heading = parseHeadingLine(strippedQuote) {
        flushCurrentSection()
        currentTitle = heading
        continue
      }
      if let bulletContent = parseListItemLine(strippedQuote) {
        let cleaned = cleanInlineMarkdown(bulletContent)
        if !cleaned.isEmpty {
          currentItems.append((text: cleaned, isBullet: true))
        }
        continue
      }

      let cleanedParagraph = cleanInlineMarkdown(strippedQuote)
      if !cleanedParagraph.isEmpty {
        currentItems.append((text: cleanedParagraph, isBullet: false))
      }
    }

    flushCurrentSection()

    return sections.enumerated().map { sectionIndex, entry in
      let items = entry.items.enumerated().map { itemIndex, item in
        ReleaseNotesItem(
          id: "section-\(sectionIndex)-item-\(itemIndex)",
          text: item.text,
          plainText: plainText(from: item.text),
          isBullet: item.isBullet
        )
      }
      return ReleaseNotesSection(
        id: "section-\(sectionIndex)-\(entry.title ?? "general")",
        title: entry.title,
        items: items
      )
    }
  }

  /// 将包含 `**加粗**` 与 `` `行内代码` `` 的文本切分为行内片段。
  static func parseInlineSpans(_ input: String) -> [ReleaseNotesInlineSpan] {
    var spans: [ReleaseNotesInlineSpan] = []
    var buffer = ""
    let chars = Array(input)
    var index = 0

    func flushPlain() {
      guard !buffer.isEmpty else { return }
      spans.append(.plain(buffer))
      buffer = ""
    }

    while index < chars.count {
      // 行内代码 `code`
      if chars[index] == "`" {
        if let closing = findNext("`", in: chars, from: index + 1), closing > index + 1 {
          flushPlain()
          let content = String(chars[(index + 1)..<closing])
          spans.append(.code(content))
          index = closing + 1
          continue
        }
      }

      // 行内加粗 **bold**
      if index + 1 < chars.count, chars[index] == "*", chars[index + 1] == "*" {
        if let closing = findDoubleAsterisk(in: chars, from: index + 2), closing > index + 2 {
          flushPlain()
          let content = String(chars[(index + 2)..<closing])
          spans.append(.bold(content))
          index = closing + 2
          continue
        }
      }

      buffer.append(chars[index])
      index += 1
    }

    flushPlain()
    return spans
  }

  /// 去除行内 `**加粗**` 与 `` `行内代码` `` 标记，返回纯文本。
  static func plainText(from input: String) -> String {
    parseInlineSpans(input)
      .map { span in
        switch span {
        case .plain(let s), .bold(let s), .code(let s): s
        }
      }
      .joined()
  }

  /// 构造供 SwiftUI `Text` 渲染的富文本 `AttributedString`。
  static func attributedString(
    from input: String,
    bodyFont: Font,
    boldFont: Font,
    codeFont: Font,
    bodyColor: Color,
    boldColor: Color,
    codeColor: Color,
    codeBackground: Color
  ) -> AttributedString {
    var result = AttributedString()
    for span in parseInlineSpans(input) {
      switch span {
      case .plain(let text):
        var segment = AttributedString(text)
        segment.font = bodyFont
        segment.foregroundColor = bodyColor
        result.append(segment)
      case .bold(let text):
        var segment = AttributedString(text)
        segment.font = boldFont
        segment.foregroundColor = boldColor
        result.append(segment)
      case .code(let text):
        var segment = AttributedString(" \(text) ")
        segment.font = codeFont
        segment.foregroundColor = codeColor
        segment.backgroundColor = codeBackground
        result.append(segment)
      }
    }
    return result
  }

  // MARK: - 行级识别辅助

  private static func parseHeadingLine(_ line: String) -> String? {
    // 1. 标准 Markdown 标题（# / ## / ### / ####）
    if line.hasPrefix("#") {
      let hashes = line.prefix { $0 == "#" }
      if hashes.count >= 1, hashes.count <= 6 {
        let rest = line.dropFirst(hashes.count)
        if rest.first == " " || rest.first == "\t" {
          let cleaned = sanitizeHeadingTitle(String(rest))
          return cleaned.isEmpty ? nil : cleaned
        }
      }
    }

    // 2. 独立分类关键词行（支持 **新增**、新增：、✨ New Features 等）
    let candidate = sanitizeHeadingTitle(line)
    guard !candidate.isEmpty, candidate.count <= 32 else { return nil }
    let normalizedKey = normalizeCategoryKey(candidate)
    if recognizedCategoryKeywords.contains(normalizedKey) {
      return candidate
    }
    return nil
  }

  private static func parseListItemLine(_ line: String) -> String? {
    // 无序列表：- / * / + / • / ·
    let bulletMarkers: [String] = ["- ", "* ", "+ ", "• ", "· "]
    for marker in bulletMarkers where line.hasPrefix(marker) {
      var rest = String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
      // 剥离任务列表勾选框 [ ] / [x] / [X]
      if rest.hasPrefix("[ ] ") || rest.hasPrefix("[x] ") || rest.hasPrefix("[X] ") {
        rest = String(rest.dropFirst(4)).trimmingCharacters(in: .whitespaces)
      }
      return rest
    }

    // 紧贴的 •item（无空格）
    if line.hasPrefix("•"), line.count > 1 {
      return String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
    }

    // 有序列表：1. / 1) / 1、
    let digits = line.prefix { $0.isNumber }
    if !digits.isEmpty, digits.count <= 3 {
      let afterDigits = line.dropFirst(digits.count)
      if afterDigits.hasPrefix(". ") || afterDigits.hasPrefix(") ") {
        return String(afterDigits.dropFirst(2)).trimmingCharacters(in: .whitespaces)
      }
      if afterDigits.hasPrefix("、") {
        return String(afterDigits.dropFirst()).trimmingCharacters(in: .whitespaces)
      }
    }

    return nil
  }

  private static func sanitizeHeadingTitle(_ raw: String) -> String {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    // 剥离尾部装饰性 #
    while text.hasSuffix("#") {
      text.removeLast()
      text = text.trimmingCharacters(in: .whitespaces)
    }
    // 剥离整行包裹的 **...** 或 __...__
    if text.hasPrefix("**"), text.hasSuffix("**"), text.count > 4 {
      text = String(text.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
    } else if text.hasPrefix("__"), text.hasSuffix("__"), text.count > 4 {
      text = String(text.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
    }
    // 剥离尾部冒号
    while text.hasSuffix(":") || text.hasSuffix("：") {
      text.removeLast()
      text = text.trimmingCharacters(in: .whitespaces)
    }
    return text
  }

  private static func normalizeCategoryKey(_ title: String) -> String {
    // 去除首尾 emoji、标点与空白后转小写用于关键词匹配
    let filteredScalars = title.unicodeScalars.filter { scalar in
      CharacterSet.letters.contains(scalar)
        || CharacterSet.decimalDigits.contains(scalar)
        || scalar == " "
        || scalar == "'"
    }
    return String(String.UnicodeScalarView(filteredScalars))
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
  }

  private static func cleanInlineMarkdown(_ raw: String) -> String {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return "" }

    // 移除 Markdown 图片 ![alt](url) -> alt
    text = replaceRegex(in: text, pattern: #"!\[([^\]]*)\]\([^)]+\)"#, template: "$1")
    // 转换 Markdown 链接 [label](url) -> label
    text = replaceRegex(in: text, pattern: #"\[([^\]]+)\]\([^)]+\)"#, template: "$1")
    // 将 __bold__ 统一为 **bold**
    text = replaceRegex(in: text, pattern: #"__([^_]+)__"#, template: "**$1**")
    // 去除删除线 ~~text~~ -> text
    text = replaceRegex(in: text, pattern: #"~~([^~]+)~~"#, template: "$1")
    // 去除简单内联 HTML 标签（如 <br>, <b>, <code>）
    text = replaceRegex(in: text, pattern: #"<[^>]+>"#, template: "")
    // 压缩连续多余空格
    text = replaceRegex(in: text, pattern: #"\s{2,}"#, template: " ")

    return text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func stripBlockquotePrefix(_ line: String) -> String {
    var text = line
    while text.hasPrefix(">") {
      text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
    }
    return text
  }

  private static func stripHTMLComments(_ text: String) -> String {
    replaceRegex(in: text, pattern: #"<!--[\s\S]*?-->"#, template: "")
  }

  private static func isHorizontalRule(_ line: String) -> Bool {
    let stripped = line.replacingOccurrences(of: " ", with: "")
    guard stripped.count >= 3 else { return false }
    return stripped.allSatisfy { $0 == "-" }
      || stripped.allSatisfy { $0 == "*" }
      || stripped.allSatisfy { $0 == "_" }
  }

  private static func isIgnorableHTMLTagLine(_ line: String) -> Bool {
    let lower = line.lowercased()
    return lower == "<details>"
      || lower == "</details>"
      || (lower.hasPrefix("<summary>") && lower.hasSuffix("</summary>"))
  }

  private static func replaceRegex(in text: String, pattern: String, template: String) -> String {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
    let range = NSRange(text.startIndex..., in: text)
    return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
  }

  private static func findNext(
    _ target: Character,
    in chars: [Character],
    from start: Int
  ) -> Int? {
    var i = start
    while i < chars.count {
      if chars[i] == target {
        return i
      }
      i += 1
    }
    return nil
  }

  private static func findDoubleAsterisk(in chars: [Character], from start: Int) -> Int? {
    var i = start
    while i + 1 < chars.count {
      if chars[i] == "*", chars[i + 1] == "*" {
        return i
      }
      i += 1
    }
    return nil
  }

  /// 常见中英文更新日志独立分类标题关键词（仅用于解析远端 Markdown 标题，非界面显示文案）。
  private static let recognizedCategoryKeywords: Set<String> = [
    "new",
    "new features",
    "features",
    "added",
    "highlights",
    "what's new",
    "whats new",
    "what's changed",
    "whats changed",
    "improvements",
    "improved",
    "enhancements",
    "optimization",
    "optimizations",
    "performance",
    "changed",
    "changes",
    "fixed",
    "fixes",
    "bug fixes",
    "bugfixes",
    "security",
    "breaking changes",
    "notes",
    "新功能",
    "新增",
    "新增功能",
    "更新亮点",
    "亮点",
    "功能更新",
    "优化",
    "体验优化",
    "性能优化",
    "改进",
    "变更",
    "调整",
    "修复",
    "问题修复",
    "安全",
    "注意事项",
  ]
}
