import SwiftUI

struct ShareExpirationDatePickerSheet: View {
  @Environment(\.dismiss) private var dismiss

  let onApply: (Date) -> Void

  @State private var selectedDate: Date

  init(
    selection: Date,
    onApply: @escaping (Date) -> Void
  ) {
    _selectedDate = State(initialValue: selection)
    self.onApply = onApply
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          DatePicker(
            "失效日期与时间",
            selection: $selectedDate,
            displayedComponents: [.date, .hourAndMinute]
          )
          .datePickerStyle(.graphical)
          .labelsHidden()
          .accessibilityIdentifier("分享 日期时间控件")
        } footer: {
          FormFootnoteMark {
            Text("后端按毫秒 Unix 时间戳保存。选择过去时间会使分享立即失效。")
          }
        }

        Section("当前选择") {
          LabeledContent(
            "本地时间",
            value: ShareExpirationDateContract.formatted(selectedDate)
          )
        }
      }
      .deskForm()
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle("选择失效时间")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("应用") {
            onApply(selectedDate)
            dismiss()
          }
          .disabled(ShareExpirationDateContract.milliseconds(for: selectedDate) == nil)
          .accessibilityIdentifier("应用失效时间")
        }
      }
    }
    .tint(SubStorePalette.control)
    .presentationDetents([.large])
    .subStoreSheet(desk: true)
  }
}
