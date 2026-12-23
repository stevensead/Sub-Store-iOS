import SwiftUI
import UIKit

/// 文件代码高亮预览页（零局部 `AppBanner`，统一走底部全局 Toast，支持语言切换持久化、搜索跳转、自动换行与失败态详情展示）。
struct FilePreviewView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(AppNotificationCenter.self) private var notifications

  let fileName: String?
  let onRefresh: (@MainActor () async throws -> FilePreviewResult)?
  let onLanguageChange: (@MainActor (EditorLanguage) async -> Bool)?

  @State private var result: FilePreviewResult
  @State private var selectedLanguage: EditorLanguage
  @State private var side = FilePreviewSide.processed
  @State private var searchText = ""
  @State private var wrapsLines = true
  @State private var showsLogs = false
  @State private var isRefreshing = false
  @State private var failureDetail: String?
  @State private var copyFeedbackTrigger = 0

  init(
    fileName: String? = nil,
    result: FilePreviewResult,
    language: EditorLanguage,
    onRefresh: (@MainActor () async throws -> FilePreviewResult)? = nil,
    onLanguageChange: (@MainActor (EditorLanguage) async -> Bool)? = nil
  ) {
    self.fileName = fileName
    _result = State(initialValue: result)
    _selectedLanguage = State(initialValue: language)
    self.onRefresh = onRefresh
    self.onLanguageChange = onLanguageChange
  }

  private var codeLanguage: SubStoreCodeLanguage {
    SubStoreCodeLanguage(
      editorLanguage: selectedLanguage,
      content: displayedContent,
      filenameHint: fileName
    )
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        SubStoreSegmented(
          selection: $side,
          options: FilePreviewSide.allCases
        ) { item in
          Text(verbatim: item.title)
        }
        .accessibilityIdentifier("文件预览侧")
        .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
        .padding(.top, 10)

        HStack(spacing: 8) {
          SubStoreSearchField(L10n.tr("搜索预览内容"), text: $searchText, desk: true)
            .accessibilityIdentifier("文件预览搜索")

          Menu {
            ForEach(EditorLanguage.allCases) { language in
              Button {
                changeLanguage(to: language)
              } label: {
                if language == selectedLanguage {
                  Label(language.title, systemImage: "checkmark")
                } else {
                  Text(language.title)
                }
              }
            }
          } label: {
            Text(verbatim: selectedLanguage == .auto ? L10n.tr("自动") : selectedLanguage.title)
              .font(SubStoreTypography.pill)
              .foregroundStyle(SubStorePalette.ink2)
              .padding(.horizontal, 10)
              .frame(height: 38)
              .subStoreCardMaterial(
                in: RoundedRectangle(cornerRadius: 10, style: .continuous),
                solidFill: SubStorePalette.selected,
                allowsNativeGlass: true,
                interactive: true
              )
          }
          .accessibilityLabel(L10n.tr("切换代码高亮语言"))
          .accessibilityIdentifier("文件预览语言选择")

          Button {
            wrapsLines.toggle()
          } label: {
            Image(systemName: wrapsLines ? "text.word.spacing" : "arrow.left.and.right.text.vertical")
              .font(SubStoreTypography.icon(15, .medium))
              .foregroundStyle(SubStorePalette.ink2)
              .frame(width: 38, height: 38)
              .subStoreCardMaterial(
                in: RoundedRectangle(cornerRadius: 10, style: .continuous),
                solidFill: SubStorePalette.selected,
                allowsNativeGlass: true,
                interactive: true
              )
          }
          .buttonStyle(.plain)
          .accessibilityLabel(wrapsLines ? L10n.tr("切换为横向滚动") : L10n.tr("切换为自动换行"))
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
        .padding(.vertical, 10)

        if let failureDetail {
          ScrollView {
            EmptyStateCard(
              systemImage: "exclamationmark.triangle.fill",
              title: L10n.tr("预览返回失败"),
              message: "\(failureDetail)",
              tone: .bad,
              actionTitle: onRefresh != nil ? L10n.tr("重新拉取预览") : nil,
              actionSystemImage: "arrow.clockwise"
            ) {
              Task { await refresh() }
            }
            .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
            .padding(.top, 20)
          }
          .scrollDismissesKeyboard(.interactively)
        } else {
          SubStoreCodeView(
            text: filteredContent,
            language: codeLanguage,
            searchQuery: searchText,
            wrapsLines: wrapsLines,
            contentAccessibilityIdentifier: "文件预览内容"
          )
        }
      }
      .deskGround()
      .navigationTitle(L10n.tr("文件预览 · %@", selectedLanguage.title))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("关闭"), systemImage: "xmark") { dismiss() }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
          Button(L10n.tr("复制全文"), systemImage: "doc.on.doc") {
            UIPasteboard.general.string = displayedContent
            copyFeedbackTrigger += 1
            notifications.show(
              title: L10n.tr("预览内容已复制"),
              kind: .success,
              channel: "files.preview.copy"
            )
          }
          .disabled(failureDetail != nil)

          ShareLink(item: displayedContent) {
            Label(L10n.tr("分享"), systemImage: "square.and.arrow.up")
          }
          .disabled(failureDetail != nil)

          if onRefresh != nil {
            Button {
              Task { await refresh() }
            } label: {
              if isRefreshing {
                ProgressView()
                  .controlSize(.small)
              } else {
                Label(L10n.tr("刷新预览"), systemImage: "arrow.clockwise")
              }
            }
            .disabled(isRefreshing)
          }

          Button(L10n.tr("后端日志"), systemImage: "doc.text.magnifyingglass") {
            showsLogs = true
          }
          .accessibilityIdentifier("文件预览打开日志")
        }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button(L10n.tr("完成")) {
            dismissKeyboard()
          }
          .fontWeight(.medium)
        }
      }
      .sensoryFeedback(.selection, trigger: copyFeedbackTrigger)
      .overlay(alignment: .bottom) {
        SubStoreToastHost(bottomPadding: 18)
      }
      .sheet(isPresented: $showsLogs) {
        BackendLogsSheet()
      }
    }
  }

  private var displayedContent: String {
    FilePreviewContract.content(result, side: side)
  }

  private var filteredContent: String {
    FilePreviewContract.filteredContent(displayedContent, query: searchText)
  }

  private func changeLanguage(to language: EditorLanguage) {
    guard language != selectedLanguage else { return }
    selectedLanguage = language
    guard let onLanguageChange else { return }
    Task {
      let persisted = await onLanguageChange(language)
      if persisted {
        notifications.show(
          title: L10n.tr("已切换为 %@ 并保存偏好", language.title),
          kind: .success,
          channel: "files.preview.language"
        )
      } else {
        notifications.show(
          title: L10n.tr("已临时切换高亮为 %@", language.title),
          kind: .information,
          channel: "files.preview.language"
        )
      }
    }
  }

  private func refresh() async {
    guard let onRefresh else { return }
    isRefreshing = true
    defer { isRefreshing = false }
    do {
      result = try await onRefresh()
      failureDetail = nil
      notifications.show(
        title: L10n.tr("预览内容已刷新"),
        kind: .success,
        channel: "files.preview.refresh"
      )
    } catch NetworkError.canceled {
      return
    } catch is CancellationError {
      return
    } catch {
      failureDetail = error.localizedDescription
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
