import Observation
import SwiftUI
import UIKit

protocol AgeKeyOperating: Sendable {
  func generateKeyPair(type: AgeKeyType, baseURL: URL) async throws -> AgeKeyPair
  func derivePublicKey(secretKey: String, baseURL: URL) async throws -> AgePublicKey
}

extension AgeService: AgeKeyOperating {}

enum AgeKeyApplyMode: Equatable, Sendable {
  case publicKey
  case secretKey
}

@MainActor
@Observable
final class AgeKeyHelperStore {
  var secretKey = ""
  var publicKey = ""
  private(set) var isBusy = false
  private(set) var errorMessage: String?
  var keyType = AgeKeyType.x25519

  @ObservationIgnored private let service: any AgeKeyOperating
  @ObservationIgnored private var baseURL: URL?

  init(service: any AgeKeyOperating = AgeService(client: URLSessionAPIClient())) {
    self.service = service
  }

  func configure(baseURL: URL?, initialValue: String, mode: AgeKeyApplyMode) {
    self.baseURL = baseURL
    if mode == .secretKey {
      secretKey = initialValue
    } else {
      publicKey = initialValue
    }
    errorMessage = nil
  }

  func generate() async {
    isBusy = true
    errorMessage = nil
    defer { isBusy = false }
    do {
      guard let baseURL else { throw AgeKeyHelperError.missingConnection }
      let pair = try await service.generateKeyPair(type: keyType, baseURL: baseURL)
      try Task.checkCancellation()
      secretKey = pair.secretKey
      publicKey = pair.publicKey
    } catch is CancellationError {
      return
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func derive() async {
    let normalizedSecret = secretKey.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalizedSecret.isEmpty else {
      errorMessage = L10n.tr("请先输入 age 解密私钥")
      return
    }
    isBusy = true
    errorMessage = nil
    defer { isBusy = false }
    do {
      guard let baseURL else { throw AgeKeyHelperError.missingConnection }
      let result = try await service.derivePublicKey(
        secretKey: normalizedSecret,
        baseURL: baseURL
      )
      try Task.checkCancellation()
      publicKey = result.publicKey
    } catch is CancellationError {
      return
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func appliedValue(for mode: AgeKeyApplyMode) -> String {
    let value = mode == .secretKey ? secretKey : publicKey
    return value.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// Age 密钥助手弹窗（`FittedSheet(desk: true)` + `FormCardSlice` + `SubStoreSegmented` + 安全保管提醒 `SubStoreBanner`）。
struct AgeKeyHelperSheet: View {
  enum ActionTab: String, CaseIterable, Identifiable {
    case generate
    case derive

    var id: Self { self }
    var title: String {
      self == .generate ? L10n.tr("生成新密钥对") : L10n.tr("由私钥推导公钥")
    }
  }

  @Environment(\.dismiss) private var dismiss
  @Environment(AppState.self) private var appState
  @Environment(AppNotificationCenter.self) private var notifications

  private let valueBinding: Binding<String>?
  let mode: AgeKeyApplyMode

  @State private var store = AgeKeyHelperStore()
  @State private var activeTab = ActionTab.generate
  @State private var copyFeedbackTrigger = 0

  /// 从表单编辑器打开，支持将公钥/私钥回填到绑定字段。
  init(value: Binding<String>, mode: AgeKeyApplyMode) {
    self.valueBinding = value
    self.mode = mode
  }

  /// 从设置中心工具箱独立打开（仅生成/推导/复制，不回填表单）。
  init(standaloneMode: AgeKeyApplyMode = .publicKey) {
    self.valueBinding = nil
    self.mode = standaloneMode
  }

  var body: some View {
    FittedSheet(desk: true) {
      SheetHeader(
        title: Text(L10n.tr("age 密钥助手")),
        note: Text(L10n.tr("支持原生 X25519 与后量子 ML-KEM-768 + X25519"))
      )
    } content: {
      VStack(alignment: .leading, spacing: 14) {
        SubStoreSegmented(
          selection: $activeTab,
          options: ActionTab.allCases
        ) { tab in
          Text(verbatim: tab.title)
        }
        .accessibilityIdentifier("age密钥助手分段")

        if activeTab == .generate {
          generateCard
        } else {
          deriveCard
        }

        if let errorMessage = store.errorMessage {
          SubStoreBanner(tone: .bad, systemImage: "exclamationmark.triangle.fill") {
            Text(verbatim: errorMessage)
          }
        }

        SubStoreBanner(tone: .warn, systemImage: "lock.shield.fill") {
          Text(
            mode == .secretKey
              ? L10n.tr("私钥仅在此页面展示，回填后需保存 GitHub / Gist 配置，请务必立即妥善备份私钥。")
              : L10n.tr("请妥善离线保管生成的 age 私钥；回填资源定义时仅写入公钥，不会泄露私钥。")
          )
        }

        if let valueBinding {
          SheetFooter(showsTopDivider: true) {
            Button {
              valueBinding.wrappedValue = store.appliedValue(for: mode)
              dismiss()
            } label: {
              Label(
                mode == .secretKey ? L10n.tr("回填私钥到表单") : L10n.tr("回填公钥到表单"),
                systemImage: "checkmark"
              )
            }
            .buttonStyle(.primary(.large, fill: true))
            .disabled(store.appliedValue(for: mode).isEmpty || store.isBusy)
            .accessibilityIdentifier("应用 age 密钥")
          }
          .padding(.horizontal, -SubStoreMetrics.Spacing.formHorizontalMargin)
        }
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.bottom, 16)
    }
    .scrollDismissesKeyboard(.interactively)
    .sensoryFeedback(.selection, trigger: copyFeedbackTrigger)
    .overlay(alignment: .bottom) {
      SubStoreToastHost(bottomPadding: 18)
    }
    .toolbar {
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button(L10n.tr("完成")) {
          dismissKeyboard()
        }
        .fontWeight(.medium)
      }
    }
    .onAppear {
      store.configure(
        baseURL: appState.currentProfile?.baseURL,
        initialValue: valueBinding?.wrappedValue ?? "",
        mode: mode
      )
    }
  }

  private var generateCard: some View {
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 10) {
        Text(L10n.tr("密钥算法"))
          .font(SubStoreTypography.section)
          .foregroundStyle(SubStorePalette.ink2)

        SubStoreSegmented(
          selection: $store.keyType,
          options: AgeKeyType.allCases
        ) { type in
          Text(verbatim: type.title)
        }

        Button {
          dismissKeyboard()
          Task { await store.generate() }
        } label: {
          if store.isBusy {
            ProgressView()
              .tint(SubStorePalette.primaryInk)
          } else {
            Label(L10n.tr("生成新密钥对"), systemImage: "key.horizontal")
          }
        }
        .buttonStyle(.primary(.regular, fill: true))
        .disabled(store.isBusy)
        .accessibilityIdentifier("生成age密钥对")
      }
      .padding(SubStoreMetrics.Spacing.formCardInnerHorizontal)
      .background(FormCardSlice(first: true, last: false))
      .overlay(alignment: .bottom) {
        Rectangle()
          .fill(SubStorePalette.line)
          .frame(height: SubStoreMetrics.Size.hairline)
      }

      keyFieldSlice(
        title: L10n.tr("age 解密私钥"),
        placeholder: "AGE-SECRET-KEY-1…",
        text: $store.secretKey,
        identifier: "age 解密私钥",
        copyLabel: L10n.tr("私钥"),
        first: false,
        last: false
      )

      keyFieldSlice(
        title: L10n.tr("age 加密公钥"),
        placeholder: "age1…",
        text: $store.publicKey,
        identifier: "age 加密公钥",
        copyLabel: L10n.tr("公钥"),
        first: false,
        last: true
      )
    }
  }

  private var deriveCard: some View {
    VStack(spacing: 0) {
      keyFieldSlice(
        title: L10n.tr("输入 age 解密私钥"),
        placeholder: "AGE-SECRET-KEY-1…",
        text: $store.secretKey,
        identifier: "age 解密私钥",
        copyLabel: L10n.tr("私钥"),
        first: true,
        last: false
      )

      VStack(alignment: .leading, spacing: 10) {
        Button {
          dismissKeyboard()
          Task { await store.derive() }
        } label: {
          if store.isBusy {
            ProgressView()
              .tint(SubStorePalette.primaryInk)
          } else {
            Label(L10n.tr("推导对应公钥"), systemImage: "arrow.triangle.branch")
          }
        }
        .buttonStyle(.primary(.regular, fill: true))
        .disabled(store.isBusy || store.secretKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .accessibilityIdentifier("推导age公钥")
      }
      .padding(SubStoreMetrics.Spacing.formCardInnerHorizontal)
      .background(FormCardSlice(first: false, last: false))
      .overlay(alignment: .bottom) {
        Rectangle()
          .fill(SubStorePalette.line)
          .frame(height: SubStoreMetrics.Size.hairline)
      }

      keyFieldSlice(
        title: L10n.tr("推导得到的加密公钥"),
        placeholder: "age1…",
        text: $store.publicKey,
        identifier: "age 加密公钥",
        copyLabel: L10n.tr("公钥"),
        first: false,
        last: true
      )
    }
  }

  private func keyFieldSlice(
    title: String,
    placeholder: String,
    text: Binding<String>,
    identifier: String,
    copyLabel: String,
    first: Bool,
    last: Bool
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(verbatim: title)
          .font(SubStoreTypography.section)
          .foregroundStyle(SubStorePalette.ink2)
        Spacer()
        Button {
          UIPasteboard.general.string = text.wrappedValue
          copyFeedbackTrigger += 1
          notifications.show(
            title: L10n.tr("已复制 %@", copyLabel),
            kind: .success,
            channel: "age.copy"
          )
        } label: {
          Label(L10n.tr("复制%@", copyLabel), systemImage: "doc.on.doc")
        }
        .buttonStyle(.quiet(.small))
        .disabled(text.wrappedValue.isEmpty)
      }

      TextField(placeholder, text: text, axis: .vertical)
        .lineLimit(2...4)
        .font(SubStoreTypography.code)
        .foregroundStyle(SubStorePalette.ink)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .padding(10)
        .background(
          SubStorePalette.subtle,
          in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .accessibilityIdentifier(identifier)
    }
    .padding(SubStoreMetrics.Spacing.formCardInnerHorizontal)
    .background(FormCardSlice(first: first, last: last))
    .overlay(alignment: .bottom) {
      if !last {
        Rectangle()
          .fill(SubStorePalette.line)
          .frame(height: SubStoreMetrics.Size.hairline)
      }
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

private enum AgeKeyHelperError: LocalizedError {
  case missingConnection

  var errorDescription: String? {
    L10n.tr("尚未连接后端，无法执行 age 密钥操作")
  }
}
