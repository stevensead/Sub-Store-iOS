import SwiftUI

struct ResourceSourceSelection: Equatable, Sendable {
  let groupID: String
  let itemID: String
}

struct ResourceSourceItem: Identifiable, Equatable, Sendable {
  let id: String
  let title: String
  var isAvailable = true
}

struct ResourceSourceGroup: Identifiable, Equatable, Sendable {
  let id: String
  let title: String
  let systemImage: String
  var items: [ResourceSourceItem]
}

extension [ResourceSourceGroup] {
  func contains(_ selection: ResourceSourceSelection) -> Bool {
    first { $0.id == selection.groupID }?.items.contains { $0.id == selection.itemID }
      == true
  }
}

struct ResourceSourcePickerSheet: View {
  @Environment(\.dismiss) private var dismiss

  let groups: [ResourceSourceGroup]
  let onApply: (ResourceSourceSelection) -> Void

  @State private var selectedGroupID: String
  @State private var selectedItemID: String

  init(
    groups: [ResourceSourceGroup],
    selection: ResourceSourceSelection,
    onApply: @escaping (ResourceSourceSelection) -> Void
  ) {
    self.groups = groups
    self.onApply = onApply
    _selectedGroupID = State(
      initialValue: groups.contains { $0.id == selection.groupID }
        ? selection.groupID
        : groups.first?.id ?? ""
    )
    _selectedItemID = State(
      initialValue: groups.contains(selection) ? selection.itemID : ""
    )
  }

  var body: some View {
    NavigationStack {
      Group {
        if groups.isEmpty {
          ContentUnavailableView(
            L10n.tr("没有可用来源"),
            systemImage: "tray",
            description: Text(L10n.tr("请先创建订阅、组合订阅或文件。"))
          )
        } else {
          sourceList
        }
      }
      .navigationTitle(L10n.tr("选择来源"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("取消")) { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(L10n.tr("应用")) {
            onApply(selection)
            dismiss()
          }
          .disabled(!groups.contains(selection))
          .accessibilityIdentifier("应用来源选择")
        }
      }
    }
    .tint(SubStorePalette.control)
    .presentationDetents([.medium, .large])
    .subStoreSheet(desk: true)
  }

  private var sourceList: some View {
    List {
      Section(L10n.tr("来源类型")) {
        ScrollView(.horizontal) {
          SubStoreGlassContainer(spacing: DesignToken.Spacing.small) {
            HStack(spacing: DesignToken.Spacing.small) {
              ForEach(groups) { group in
                groupButton(group)
              }
            }
          }
          .padding(.vertical, DesignToken.Spacing.extraSmall)
        }
        .scrollIndicators(.hidden)
      }

      Section(selectedGroup?.title ?? L10n.tr("具体来源")) {
        if selectedGroup?.items.isEmpty != false {
          ContentUnavailableView(
            L10n.tr("该类型暂无来源"),
            systemImage: selectedGroup?.systemImage ?? "tray",
            description: Text(L10n.tr("请先创建对应资源，或选择其他来源类型。"))
          )
        } else {
          ForEach(selectedGroup?.items ?? []) { item in
            Button {
              selectedItemID = item.id
            } label: {
              HStack(spacing: DesignToken.Spacing.medium) {
                Image(
                  systemName: item.isAvailable
                    ? selectedItemID == item.id ? "checkmark.circle.fill" : "circle"
                    : "exclamationmark.triangle"
                )
                .foregroundStyle(
                  item.isAvailable
                    ? selectedItemID == item.id ? Color.accentColor : Color.secondary
                    : Color.orange
                )
                Text(item.title)
                  .foregroundStyle(.primary)
                Spacer()
                if !item.isAvailable {
                  Text(L10n.tr("已失效"))
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
              }
              .contentShape(.rect)
            }
            .disabled(!item.isAvailable)
            .accessibilityIdentifier("来源选择项目-\(item.id)")
          }
        }
      }
    }
    .listStyle(.insetGrouped)
  }

  @ViewBuilder
  private func groupButton(_ group: ResourceSourceGroup) -> some View {
    let button = Button {
      guard selectedGroupID != group.id else { return }
      selectedGroupID = group.id
      selectedItemID = ""
    } label: {
      Label(group.title, systemImage: group.systemImage)
    }
    .accessibilityIdentifier("来源选择类型-\(group.id)")

    button.subStoreGlassButton(prominent: selectedGroupID == group.id)
  }

  private var selectedGroup: ResourceSourceGroup? {
    groups.first { $0.id == selectedGroupID }
  }

  private var selection: ResourceSourceSelection {
    ResourceSourceSelection(
      groupID: selectedGroupID,
      itemID: selectedItemID
    )
  }
}
