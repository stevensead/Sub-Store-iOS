import SwiftUI
import UIKit

/// 归档快照详情弹窗（`FittedSheet(desk: true)`，调用 `ArchiveService.detail`，通过 `SubStoreCodeView` 高亮展示格式化 JSON，支持一键复制与恢复联动 `ResourceSyncBus`）。
struct ArchiveSnapshotSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(ResourceSyncBus.self) private var syncBus

  let entry: ArchiveEntry
  let store: ArchivesStore

  @State private var detailedEntry: ArchiveEntry?
  @State private var isLoading = true
  @State private var loadError: String?
  @State private var isRestoring = false
  @State private var copyFeedbackTrigger = 0
  @State private var wrapsLines = false

  private var resolvedEntry: ArchiveEntry {
    detailedEntry ?? entry
  }

  private var formattedJSON: String {
    ArchivesStore.formattedSnapshotJSON(for: resolvedEntry)
  }

  var body: some View {
    FittedSheet(desk: true) {
      header
    } content: {
      VStack(alignment: .leading, spacing: 14) {
        metaSummaryRow

        ZStack {
          if isLoading {
            SubStoreCodeLinesSkeleton(
              lineCount: 8,
              cardStyle: true,
              accessibilityLabelText: L10n.tr("正在加载归档快照")
            )
            .transition(.opacity)
          } else if let loadError {
            EmptyStateCard(
              systemImage: "exclamationmark.triangle",
              title: L10n.tr("快照加载失败"),
              message: "\(loadError)",
              tone: .bad,
              actionTitle: L10n.tr("重试"),
              actionSystemImage: "arrow.clockwise"
            ) {
              Task { await loadDetail() }
            }
            .transition(.opacity)
          } else {
            VStack(alignment: .leading, spacing: 8) {
              HStack(spacing: 8) {
                Text(L10n.tr("快照 JSON"))
                  .font(SubStoreTypography.section)
                  .foregroundStyle(SubStorePalette.ink2)
                Spacer()
                Text(verbatim: L10n.tr("%lld 行", Int64(formattedJSON.split(separator: "\n").count)))
                  .font(SubStoreTypography.facts)
                  .monospacedDigit()
                  .foregroundStyle(SubStorePalette.ink3)

                Button {
                  wrapsLines.toggle()
                } label: {
                  Label(
                    wrapsLines ? L10n.tr("横向滚动") : L10n.tr("自动换行"),
                    systemImage: wrapsLines
                      ? "arrow.left.and.right.text.vertical"
                      : "text.word.spacing"
                  )
                }
                .buttonStyle(.secondary(.small))
                .accessibilityIdentifier("归档快照切换换行")
              }

              SubStoreCodeView(
                text: formattedJSON,
                language: .json,
                wrapsLines: wrapsLines,
                contentAccessibilityIdentifier: "归档快照JSON内容"
              )
              .frame(minHeight: 240, maxHeight: 380)
              .clipShape(RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.card, style: .continuous))
              .overlay {
                RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.card, style: .continuous)
                  .strokeBorder(SubStorePalette.line, lineWidth: SubStoreMetrics.Size.hairline)
              }
            }
            .transition(.opacity)
          }
        }
        .subStoreContentReveal(value: isLoading ? 0 : (loadError == nil ? 2 : 1))

        SheetFooter(showsTopDivider: true) {
          Button {
            UIPasteboard.general.string = formattedJSON
            copyFeedbackTrigger += 1
            notifications.show(
              title: L10n.tr("快照 JSON 已复制"),
              kind: .success,
              channel: "archives.snapshot.copy"
            )
          } label: {
            Label(L10n.tr("复制快照 JSON"), systemImage: "doc.on.doc")
          }
          .buttonStyle(.secondary(.large, fill: true))
          .disabled(isLoading || loadError != nil)
          .accessibilityIdentifier("复制快照JSON")

          Button {
            Task { await restoreArchive() }
          } label: {
            if isRestoring {
              ProgressView()
                .tint(SubStorePalette.primaryInk)
            } else {
              Label(L10n.tr("恢复此归档"), systemImage: "arrow.uturn.backward")
            }
          }
          .buttonStyle(.primary(.large, fill: true))
          .disabled(isRestoring)
          .accessibilityIdentifier("恢复此归档")
        }
        .padding(.horizontal, -SubStoreMetrics.Spacing.formHorizontalMargin)
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.bottom, 14)
    }
    .sensoryFeedback(.selection, trigger: copyFeedbackTrigger)
    .overlay(alignment: .bottom) {
      SubStoreToastHost(bottomPadding: 18)
    }
    .task {
      await loadDetail()
    }
  }

  private var header: some View {
    SheetHeader(
      title: Text(verbatim: resolvedEntry.displayTitle),
      note: Text(verbatim: archivedDateNote)
    )
  }

  private var metaSummaryRow: some View {
    HStack(spacing: 8) {
      KindTag(verbatim: resolvedEntry.sourceDescription)

      if let name = resolvedEntry.name, !name.isEmpty, name != resolvedEntry.displayTitle {
        Text(verbatim: name)
          .font(SubStoreTypography.code)
          .foregroundStyle(SubStorePalette.ink3)
          .lineLimit(1)
      }

      Spacer(minLength: 4)

      if let tags = resolvedEntry.tag, !tags.isEmpty {
        HStack(spacing: 6) {
          ForEach(tags, id: \.self) { tag in
            KindTag(verbatim: tag)
          }
        }
      }
    }
  }

  private var archivedDateNote: String {
    guard let date = resolvedEntry.archivedDate else { return resolvedEntry.sourceDescription }
    let formatted = date.formatted(
      Date.FormatStyle(date: .abbreviated, time: .shortened)
        .locale(AppLocalization.currentLocale)
    )
    return L10n.tr("归档于 %@", formatted)
  }

  private func loadDetail() async {
    isLoading = true
    loadError = nil
    do {
      detailedEntry = try await store.detail(for: entry)
      isLoading = false
    } catch {
      loadError = error.localizedDescription
      isLoading = false
    }
  }

  private func restoreArchive() async {
    isRestoring = true
    defer { isRestoring = false }
    if await store.restore(resolvedEntry) {
      ArchivesStore.notifySyncBus(syncBus, for: resolvedEntry.itemType)
      notifications.show(
        title: L10n.tr("已恢复「%@」", resolvedEntry.displayTitle),
        kind: .success,
        channel: "archives.restore"
      )
      dismiss()
    }
  }
}
