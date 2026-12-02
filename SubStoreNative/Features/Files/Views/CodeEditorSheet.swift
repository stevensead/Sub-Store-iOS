import SwiftUI

/// 统一全屏代码编辑器弹窗壳（升级为新 `SubStoreCodeEditorView` 高性能词法高亮引擎，兼容 `EditorLanguage` 绑定）。
struct CodeEditorSheet: View {
  let title: String
  @Binding var language: EditorLanguage
  @Binding var content: String

  @State private var resolvedLanguage: SubStoreCodeLanguage

  init(
    title: String,
    language: Binding<EditorLanguage>,
    content: Binding<String>
  ) {
    self.title = title
    _language = language
    _content = content
    _resolvedLanguage = State(
      initialValue: SubStoreCodeLanguage(
        editorLanguage: language.wrappedValue,
        content: content.wrappedValue,
        filenameHint: title
      )
    )
  }

  var body: some View {
    SubStoreCodeEditorView(
      title: title,
      text: $content,
      language: Binding(
        get: { resolvedLanguage },
        set: { next in
          resolvedLanguage = next
          language = next.editorLanguage
        }
      ),
      editorAccessibilityIdentifier: "全屏代码编辑器"
    )
  }
}
