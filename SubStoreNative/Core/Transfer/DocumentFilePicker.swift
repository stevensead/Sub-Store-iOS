import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 从文档选择器或外部打开读取出的内存文件快照。
struct ImportedDocument: Sendable, Equatable {
  let data: Data
  let filename: String
}

/// 读取导入文件时的显式错误类型。
enum DocumentFileReadError: LocalizedError, Equatable, Sendable {
  case fileTooLarge(limitBytes: Int)
  case unreadableFile

  var errorDescription: String? {
    switch self {
    case .fileTooLarge(let limitBytes):
      if limitBytes == DocumentFileReader.defaultMaxBytes {
        return L10n.tr("文件超过 20 MB 安全上限")
      }
      return L10n.tr("文件超过 %@ 安全上限", SubStoreByteFormatter.string(fromByteCount: Int64(limitBytes)))
    case .unreadableFile:
      return L10n.tr("无法读取所选文件内容")
    }
  }
}

/// 统一处理安全作用域访问、大小上限预检与临时副本清理的文件读取器。
nonisolated enum DocumentFileReader {
  static let defaultMaxBytes = 20 * 1_024 * 1_024

  static func read(
    url: URL,
    maxBytes: Int? = defaultMaxBytes,
    removeTemporaryCopy: Bool = false
  ) throws -> ImportedDocument {
    let hasAccess = url.startAccessingSecurityScopedResource()
    defer {
      if hasAccess {
        url.stopAccessingSecurityScopedResource()
      }
      if removeTemporaryCopy {
        removeIfInsideTemporaryDirectory(url)
      }
    }

    let resourceValues = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
    if resourceValues?.isDirectory == true {
      throw DocumentFileReadError.unreadableFile
    }
    if let maxBytes, let fileSize = resourceValues?.fileSize, fileSize > maxBytes {
      throw DocumentFileReadError.fileTooLarge(limitBytes: maxBytes)
    }

    let data = try Data(contentsOf: url)
    if let maxBytes, data.count > maxBytes {
      throw DocumentFileReadError.fileTooLarge(limitBytes: maxBytes)
    }
    return ImportedDocument(data: data, filename: url.lastPathComponent)
  }

  static func isUserCancelled(_ error: Error) -> Bool {
    if error is CancellationError {
      return true
    }
    let nsError = error as NSError
    return nsError.domain == NSCocoaErrorDomain
      && nsError.code == CocoaError.userCancelled.rawValue
  }

  private static func removeIfInsideTemporaryDirectory(_ url: URL) {
    let fileManager = FileManager.default
    let tempPath = fileManager.temporaryDirectory.standardizedFileURL.resolvingSymlinksInPath().path
    let filePath = url.standardizedFileURL.resolvingSymlinksInPath().path
    let prefix = tempPath.hasSuffix("/") ? tempPath : tempPath + "/"
    guard filePath.hasPrefix(prefix) else { return }
    try? fileManager.removeItem(at: url)
  }
}

/// 管理原生 `UIDocumentPickerViewController` 弹出、防重入、取消与退场后回调的协调器。
@MainActor
final class DocumentPickerCoordinator: NSObject,
  UIDocumentPickerDelegate,
  UIAdaptivePresentationControllerDelegate
{
  var maxBytes: Int?
  var setPresented: @MainActor (Bool) -> Void
  var onImport: @MainActor (Result<ImportedDocument, Error>) -> Void

  weak var activePicker: UIDocumentPickerViewController?
  private(set) var isPresenting = false
  private(set) var hasHandledResult = false

  init(
    maxBytes: Int?,
    setPresented: @escaping @MainActor (Bool) -> Void,
    onImport: @escaping @MainActor (Result<ImportedDocument, Error>) -> Void
  ) {
    self.maxBytes = maxBytes
    self.setPresented = setPresented
    self.onImport = onImport
  }

  func presentIfNeeded(
    from hostController: UIViewController,
    contentTypes: [UTType]
  ) {
    guard activePicker == nil, !isPresenting else { return }
    guard hostController.view.window != nil else { return }
    isPresenting = true

    DispatchQueue.main.async { [weak self, weak hostController] in
      MainActor.assumeIsolated {
        guard let self, let hostController else { return }
        self.performPresentation(from: hostController, contentTypes: contentTypes)
      }
    }
  }

  func dismissIfNeeded() {
    isPresenting = false
    guard let picker = activePicker else { return }
    activePicker = nil
    if picker.presentingViewController != nil, !picker.isBeingDismissed {
      picker.dismiss(animated: true)
    }
  }

  func resetForNewPresentation(picker: UIDocumentPickerViewController) {
    activePicker = picker
    isPresenting = false
    hasHandledResult = false
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    guard !hasHandledResult else { return }
    hasHandledResult = true
    activePicker = nil
    isPresenting = false
    setPresented(false)

    guard let url = urls.first else { return }
    let result = Result {
      try DocumentFileReader.read(
        url: url,
        maxBytes: maxBytes,
        removeTemporaryCopy: true
      )
    }
    let callback = onImport
    Self.deliverAfterDismiss(of: controller) {
      callback(result)
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    guard !hasHandledResult else { return }
    hasHandledResult = true
    activePicker = nil
    isPresenting = false
    setPresented(false)
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    activePicker = nil
    isPresenting = false
    setPresented(false)
  }

  private func performPresentation(
    from hostController: UIViewController,
    contentTypes: [UTType]
  ) {
    guard isPresenting, activePicker == nil else { return }
    guard let presenter = Self.topMostPresenter(from: hostController) else {
      isPresenting = false
      setPresented(false)
      return
    }

    if let transitionCoordinator = presenter.transitionCoordinator {
      transitionCoordinator.animate(alongsideTransition: nil) {
        [weak self, weak hostController] _ in
        DispatchQueue.main.async {
          MainActor.assumeIsolated {
            guard let self, let hostController else { return }
            self.performPresentation(from: hostController, contentTypes: contentTypes)
          }
        }
      }
      return
    }

    let picker = UIDocumentPickerViewController(
      forOpeningContentTypes: contentTypes,
      asCopy: true
    )
    picker.allowsMultipleSelection = false
    picker.delegate = self
    picker.presentationController?.delegate = self
    resetForNewPresentation(picker: picker)
    presenter.present(picker, animated: true)
  }

  private static func topMostPresenter(
    from hostController: UIViewController
  ) -> UIViewController? {
    guard
      var current = hostController.view.window?.rootViewController ?? hostController.parent
    else {
      return hostController.view.window != nil ? hostController : nil
    }
    while let presented = current.presentedViewController, !presented.isBeingDismissed {
      current = presented
    }
    return current
  }

  private static func deliverAfterDismiss(
    of controller: UIViewController,
    completion: @escaping @MainActor () -> Void
  ) {
    if let transitionCoordinator = controller.transitionCoordinator {
      transitionCoordinator.animate(alongsideTransition: nil) { _ in
        DispatchQueue.main.async {
          MainActor.assumeIsolated {
            completion()
          }
        }
      }
      return
    }

    if controller.presentingViewController != nil, !controller.isBeingDismissed {
      controller.dismiss(animated: true) {
        DispatchQueue.main.async {
          MainActor.assumeIsolated {
            completion()
          }
        }
      }
      return
    }

    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        completion()
      }
    }
  }
}

/// 挂在 `.background` 上的不可见 UIKit 宿主，直接通过 `UIViewController.present` 弹出文档选择器，
/// 彻底规避 SwiftUI `.sheet` 与 `UIDocumentPickerViewController` 自关闭之间的竞态问题。
private struct DocumentPickerPresenterHost: UIViewControllerRepresentable {
  @Binding var isPresented: Bool
  let contentTypes: [UTType]
  let maxBytes: Int?
  let onImport: @MainActor (Result<ImportedDocument, Error>) -> Void

  func makeCoordinator() -> DocumentPickerCoordinator {
    let binding = $isPresented
    return DocumentPickerCoordinator(
      maxBytes: maxBytes,
      setPresented: { binding.wrappedValue = $0 },
      onImport: onImport
    )
  }

  func makeUIViewController(context: Context) -> UIViewController {
    let controller = UIViewController()
    controller.view.backgroundColor = .clear
    controller.view.isUserInteractionEnabled = false
    return controller
  }

  func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
    let binding = $isPresented
    let coordinator = context.coordinator
    coordinator.maxBytes = maxBytes
    coordinator.setPresented = { binding.wrappedValue = $0 }
    coordinator.onImport = onImport

    if isPresented {
      coordinator.presentIfNeeded(from: uiViewController, contentTypes: contentTypes)
    } else {
      coordinator.dismissIfNeeded()
    }
  }
}

private struct SubStoreDocumentPickerModifier: ViewModifier {
  @Binding var isPresented: Bool
  let contentTypes: [UTType]
  let maxBytes: Int?
  let onImport: @MainActor (Result<ImportedDocument, Error>) -> Void

  func body(content: Content) -> some View {
    content
      .background {
        DocumentPickerPresenterHost(
          isPresented: $isPresented,
          contentTypes: contentTypes,
          maxBytes: maxBytes,
          onImport: onImport
        )
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
  }
}

extension View {
  /// 以 `asCopy: true` 与通用 `[.item]` 类型通过原生 UIKit 弹出系统文档选择器，
  /// 并在选择器退场完成后在主线程回调结果。
  func subStoreDocumentPicker(
    isPresented: Binding<Bool>,
    contentTypes: [UTType] = [.item],
    maxBytes: Int? = DocumentFileReader.defaultMaxBytes,
    onImport: @escaping @MainActor (Result<ImportedDocument, Error>) -> Void
  ) -> some View {
    modifier(
      SubStoreDocumentPickerModifier(
        isPresented: isPresented,
        contentTypes: contentTypes,
        maxBytes: maxBytes,
        onImport: onImport
      )
    )
  }
}
