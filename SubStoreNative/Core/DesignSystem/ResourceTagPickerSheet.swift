import SwiftUI
import UIKit

struct ResourceTagPickerSheet: View {
  @Environment(\.dismiss) private var dismiss

  @Binding private var tagsText: String
  private let suggestions: [String]

  @State private var selectedTags: [String]
  @State private var searchText = ""
  @State private var newTag = ""
  @State private var editMode = EditMode.active

  init(tagsText: Binding<String>, suggestions: [String]) {
    _tagsText = tagsText
    self.suggestions = suggestions
    _selectedTags = State(initialValue: ResourceTags.parse(tagsText.wrappedValue))
  }

  var body: some View {
    NavigationStack {
      List {
        selectedSection
        availableSection
        createSection
      }
      .environment(\.editMode, $editMode)
      .scrollDismissesKeyboard(.interactively)
      .searchable(text: $searchText, prompt: "搜索已有标签")
      .navigationTitle("选择标签")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("完成") { applySelection() }
            .fontWeight(.semibold)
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
      .safeAreaInset(edge: .bottom, spacing: 0) {
        HStack {
          Button {
            applySelection()
          } label: {
            Label("应用 \(selectedTags.count) 个标签", systemImage: "checkmark")
          }
          .buttonStyle(.primary(.large, fill: true))
          .accessibilityIdentifier("应用标签")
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
    }
    .tint(SubStorePalette.control)
    .presentationDetents([.large])
    .subStoreSheet(desk: true)
  }

  private var selectedSection: some View {
    Section {
      if selectedTags.isEmpty {
        Text("尚未选择标签")
          .foregroundStyle(.secondary)
      } else {
        ForEach(selectedTags, id: \.self) { tag in
          HStack {
            Image(systemName: "line.3.horizontal")
              .foregroundStyle(.tertiary)
            Text(tag)
            Spacer()
            Button("移除 \(tag)", systemImage: "xmark.circle.fill") {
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
      Text("已选择 · 拖动可排序")
    }
  }

  private var availableSection: some View {
    Section("可用标签") {
      if filteredAvailableTags.isEmpty {
        Text(searchText.isEmpty ? "没有其他可用标签" : "没有匹配的标签")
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

  private var createSection: some View {
    Section {
      HStack {
        TextField("新建标签", text: $newTag)
          .textInputAutocapitalization(.never)
          .submitLabel(.done)
          .onSubmit(addNewTag)
          .accessibilityIdentifier("新建标签")
        Button("添加", action: addNewTag)
          .disabled(normalizedNewTag == nil)
      }
    } header: {
      Text("新建标签")
    } footer: {
      Text("标签最多 30 个字符，不能包含逗号。")
    }
  }

  private var filteredAvailableTags: [String] {
    ResourceTags.merged(suggestions, selected: selectedTags)
      .filter { !selectedTags.contains($0) }
      .filter {
        searchText.isEmpty || $0.localizedCaseInsensitiveContains(searchText)
      }
      .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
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
