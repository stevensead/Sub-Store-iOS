import SwiftUI
import UIKit

struct ResourceTagPickerSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(ResourceSyncBus.self) private var syncBus

  @Binding private var tagsText: String
  private let suggestions: [String]
  private let otherModuleTags: [CrossModuleTagOption]
  private let showOtherModules: Bool
  private let allowsManagementEntry: Bool

  @State private var selectedTags: [String]
  @State private var searchText = ""
  @State private var newTag = ""
  @State private var editMode = EditMode.active
  @State private var showsTagManagement = false

  init(
    tagsText: Binding<String>,
    suggestions: [String],
    otherModuleTags: [CrossModuleTagOption] = [],
    showOtherModules: Bool = true,
    allowsManagementEntry: Bool = true
  ) {
    _tagsText = tagsText
    self.suggestions = suggestions
    self.otherModuleTags = otherModuleTags
    self.showOtherModules = showOtherModules
    self.allowsManagementEntry = allowsManagementEntry
    _selectedTags = State(initialValue: ResourceTags.parse(tagsText.wrappedValue))
  }

  var body: some View {
    NavigationStack {
      List {
        selectedSection
        availableSection
        if showOtherModules && !filteredOtherModuleTags.isEmpty {
          otherModulesSection
        }
        createSection
      }
      .scrollContentBackground(.hidden)
      .deskGround()
      .environment(\.editMode, $editMode)
      .scrollDismissesKeyboard(.interactively)
      .searchable(text: $searchText, prompt: L10n.tr("搜索已有标签"))
      .navigationTitle(L10n.tr("选择标签"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("取消")) { dismiss() }
        }
        ToolbarItemGroup(placement: .confirmationAction) {
          if allowsManagementEntry {
            Button(L10n.tr("管理")) {
              showsTagManagement = true
            }
            .accessibilityIdentifier("选择器打开标签管理")
          }
          Button(L10n.tr("完成")) { applySelection() }
            .fontWeight(.semibold)
        }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button(L10n.tr("完成")) {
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
      .safeAreaInset(edge: .bottom, spacing: 0) {
        FormBottomActionBar {
          Button {
            applySelection()
          } label: {
            Label(L10n.tr("应用 %lld 个标签", Int64(selectedTags.count)), systemImage: "checkmark")
          }
          .buttonStyle(.primary(.large, fill: true))
          .accessibilityIdentifier("应用标签")
        }
      }
      .sheet(isPresented: $showsTagManagement) {
        ResourceTagManagementSheet()
      }
      .onChange(of: syncBus.tagMutationRevision) { _, _ in
        guard let mutation = syncBus.lastTagMutation?.action.tagMutation else { return }
        selectedTags = ResourceTags.transform(selectedTags, mutation: mutation)
      }
    }
    .tint(SubStorePalette.control)
    .presentationDetents([.large])
    .subStoreSheet(desk: true)
  }

  private var selectedSection: some View {
    Section {
      if selectedTags.isEmpty {
        Text(L10n.tr("尚未选择标签"))
          .foregroundStyle(.secondary)
      } else {
        ForEach(selectedTags, id: \.self) { tag in
          HStack {
            Image(systemName: "line.3.horizontal")
              .foregroundStyle(.tertiary)
            Text(verbatim: tag)
            Spacer()
            Button(L10n.tr("移除 %@", tag), systemImage: "xmark.circle.fill") {
              selectedTags.removeAll { $0 == tag }
            }
            .labelStyle(.iconOnly)
            .foregroundStyle(.secondary)
            .buttonStyle(.plain)
          }
          .accessibilityElement(children: .combine)
        }
        .onMove { offsets, destination in
          selectedTags.move(fromOffsets: offsets, toOffset: destination)
        }
      }
    } header: {
      Text(L10n.tr("已选择 · 拖动可排序"))
    }
  }

  private var availableSection: some View {
    Section(L10n.tr("可用标签")) {
      if filteredAvailableTags.isEmpty {
        Text(searchText.isEmpty ? L10n.tr("没有其他可用标签") : L10n.tr("没有匹配的标签"))
          .foregroundStyle(.secondary)
      } else {
        ForEach(filteredAvailableTags, id: \.self) { tag in
          Button {
            selectedTags.append(tag)
          } label: {
            Label(tag, systemImage: "plus.circle")
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          .accessibilityIdentifier("添加标签-\(tag)")
        }
      }
    }
  }

  private var otherModulesSection: some View {
    Section {
      ForEach(filteredOtherModuleTags) { option in
        Button {
          if !selectedTags.contains(option.name) {
            selectedTags.append(option.name)
          }
        } label: {
          HStack(spacing: 8) {
            Image(systemName: "plus.circle")
              .foregroundStyle(SubStorePalette.control)
            Text(verbatim: option.name)
              .foregroundStyle(SubStorePalette.ink)
              .lineLimit(1)
            Spacer(minLength: 6)
            HStack(spacing: 4) {
              ForEach(option.scopes, id: \.self) { scope in
                Text(verbatim: scope.compactBadgeTitle)
                  .font(.caption2.weight(.medium))
                  .foregroundStyle(SubStorePalette.ink2)
                  .padding(.horizontal, 6)
                  .padding(.vertical, 2)
                  .background(SubStorePalette.ink.opacity(0.07), in: Capsule())
              }
            }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("复用其他模块标签-\(option.name)")
      }
    } header: {
      HStack {
        Text(L10n.tr("其他模块已有标签"))
        Spacer()
        Text(L10n.tr("点击即可复用"))
          .font(.caption2)
          .foregroundStyle(SubStorePalette.ink3)
      }
    }
  }

  private var createSection: some View {
    Section {
      HStack {
        TextField(L10n.tr("新建标签"), text: $newTag)
          .textInputAutocapitalization(.never)
          .submitLabel(.done)
          .onSubmit(addNewTag)
          .accessibilityIdentifier("新建标签")
        Button(L10n.tr("添加"), action: addNewTag)
          .disabled(normalizedNewTag == nil)
      }
    } header: {
      Text(L10n.tr("新建标签"))
    } footer: {
      Text(L10n.tr("标签最多 30 个字符，不能包含逗号。"))
    }
  }

  private var filteredAvailableTags: [String] {
    ResourceTags.merged(suggestions, selected: selectedTags)
      .filter { !selectedTags.contains($0) }
      .filter {
        searchText.isEmpty || $0.localizedCaseInsensitiveContains(searchText)
      }
  }

  private var filteredOtherModuleTags: [CrossModuleTagOption] {
    let availableSet = Set(suggestions)
    let selectedSet = Set(selectedTags)
    return otherModuleTags.filter { option in
      !selectedSet.contains(option.name)
        && !availableSet.contains(option.name)
        && (searchText.isEmpty || option.name.localizedCaseInsensitiveContains(searchText))
    }
  }

  private var normalizedNewTag: String? {
    let value = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
    guard
      !value.isEmpty,
      value.count <= 30,
      !value.contains(","),
      !selectedTags.contains(value)
    else {
      return nil
    }
    return value
  }

  private func addNewTag() {
    guard let value = normalizedNewTag else { return }
    selectedTags.append(value)
    newTag = ""
  }

  private func applySelection() {
    tagsText = ResourceTags.format(selectedTags)
    dismiss()
  }
}
