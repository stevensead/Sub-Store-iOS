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
        return "文件超过 20 MB 安全上限"
      }
      return "文件超过 \(SubStoreByteFormatter.string(fromByteCount: Int64(limitBytes))) 安全上限"
    case .unreadableFile:
      return "无法读取所选文件内容"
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

/// 封装原生 `UIDocumentPickerViewController`：默认使用 `[.item]` 与 `asCopy: true`，
/// 避免第三方 `.json` UTI 冲突或特殊 File Provider 导致文件置灰无法选中。
struct DocumentFilePicker: UIViewControllerRepresentable {
  let contentTypes: [UTType]
  let maxBytes: Int?
  let onComplete: (Result<ImportedDocument, Error>?) -> Void

  init(
    contentTypes: [UTType] = [.item],
    maxBytes: Int? = DocumentFileReader.defaultMaxBytes,
    onComplete: @escaping (Result<ImportedDocument, Error>?) -> Void
  ) {
    self.contentTypes = contentTypes
    self.maxBytes = maxBytes
    self.onComplete = onComplete
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(maxBytes: maxBytes, onComplete: onComplete)
  }

  func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
    let controller = UIDocumentPickerViewController(
      forOpeningContentTypes: contentTypes,
      asCopy: true
    )
    controller.allowsMultipleSelection = false
    controller.delegate = context.coordinator
    return controller
  }

  func updateUIViewController(
    _ uiViewController: UIDocumentPickerViewController,
    context: Context
  ) {
    context.coordinator.maxBytes = maxBytes
    context.coordinator.onComplete = onComplete
  }

  final class Coordinator: NSObject, UIDocumentPickerDelegate {
    var maxBytes: Int?
    var onComplete: (Result<ImportedDocument, Error>?) -> Void

    init(
      maxBytes: Int?,
      onComplete: @escaping (Result<ImportedDocument, Error>?) -> Void
    ) {
      self.maxBytes = maxBytes
      self.onComplete = onComplete
    }

    func documentPicker(
      _ controller: UIDocumentPickerViewController,
      didPickDocumentsAt urls: [URL]
    ) {
      guard let url = urls.first else {
        onComplete(nil)
        return
      }
      let result = Result {
        try DocumentFileReader.read(
          url: url,
          maxBytes: maxBytes,
          removeTemporaryCopy: true
        )
      }
      onComplete(result)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
      onComplete(nil)
    }
  }
}

private struct SubStoreDocumentPickerModifier: ViewModifier {
  @Binding var isPresented: Bool
  let contentTypes: [UTType]
  let maxBytes: Int?
  let onImport: (Result<ImportedDocument, Error>) -> Void

  @State private var pendingResult: Result<ImportedDocument, Error>?

  func body(content: Content) -> some View {
    content
      .sheet(
        isPresented: $isPresented,
        onDismiss: {
          guard let result = pendingResult else { return }
          pendingResult = nil
          onImport(result)
        },
        content: {
          DocumentFilePicker(contentTypes: contentTypes, maxBytes: maxBytes) { result in
            pendingResult = result
            isPresented = false
          }
          .ignoresSafeArea()
        }
      )
  }
}

extension View {
  /// 以 `asCopy: true` 与通用 `[.item]` 类型打开系统文档选择器，并在 sheet 完全关闭后回调结果。
  func subStoreDocumentPicker(
    isPresented: Binding<Bool>,
    contentTypes: [UTType] = [.item],
    maxBytes: Int? = DocumentFileReader.defaultMaxBytes,
    onImport: @escaping (Result<ImportedDocument, Error>) -> Void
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
