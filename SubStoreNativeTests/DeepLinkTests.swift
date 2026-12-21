import Foundation
import Testing
import UIKit
import UniformTypeIdentifiers

@testable import SubStoreNative

struct DeepLinkTests {
  @Test
  func 自定义协议可以定位指定资源() throws {
    let subscriptionURL = try #require(
      URL(string: "substore://subscriptions/Flower%20Cloud")
    )
    let fileURL = try #require(URL(string: "substore://files/config.yaml"))

    #expect(try DeepLinkParser.parse(subscriptionURL) == .subscription("Flower Cloud"))
    #expect(try DeepLinkParser.parse(fileURL) == .file("config.yaml"))
  }

  @Test
  func 分享链接保留类型名称和Token() throws {
    let url = try #require(URL(string: "substore://share/sub/Flower?token=secret"))

    #expect(
      try DeepLinkParser.parse(url)
        == .share(type: .subscription, name: "Flower", token: "secret")
    )
  }

  @Test
  func 应用链接可以导入魔术路径和分享地址() throws {
    let url = try #require(
      URL(
        string:
          "https://app.example/connect?magicpath=private/path&shareBaseUrl=https%3A%2F%2Fshare.example"
      )
    )
    let origin = try #require(URL(string: "https://app.example"))

    #expect(
      try DeepLinkParser.parse(url)
        == .connect(
          api: nil,
          magicPath: "private/path",
          shareBaseURL: "https://share.example",
          sourceOrigin: origin
        )
    )
  }

  @Test
  func 未知页面返回明确错误() throws {
    let url = try #require(URL(string: "substore://missing"))

    #expect(throws: DeepLinkError.unsupportedPath) {
      try DeepLinkParser.parse(url)
    }
  }

  @Test
  func 文件导入可以区分订阅文件和完整备份() {
    let subscription = Data(#"[{"name":"demo","source":"remote"}]"#.utf8)
    let collection = Data(#"{"name":"all","subscriptions":["demo"]}"#.utf8)
    let file = Data(#"[{"name":"config","type":"file"}]"#.utf8)
    let backup = Data(#"{"subscriptions":[],"collections":[],"files":[]}"#.utf8)
    let settingsOnlyBackup = Data(#"{"settings":{"isSimpleMode":true}}"#.utf8)
    let subsBackup = Data(#"{"subs":[{"name":"demo"}],"artifacts":[]}"#.utf8)
    let bomBackup = Data([0xEF, 0xBB, 0xBF]) + settingsOnlyBackup
    let base64Backup = Data(settingsOnlyBackup.base64EncodedString().utf8)

    #expect(
      ResourceImportClassifier.classify(data: subscription, filename: "sub.json")
        == .subscriptions
    )
    #expect(
      ResourceImportClassifier.classify(data: collection, filename: "col.json")
        == .subscriptions
    )
    #expect(
      ResourceImportClassifier.classify(data: file, filename: "file.json") == .files
    )
    #expect(
      ResourceImportClassifier.classify(data: backup, filename: "backup.json") == .backup
    )
    #expect(
      ResourceImportClassifier.classify(
        data: Data("{}".utf8),
        filename: "sub-store_data_2026-12-21.json"
      ) == .backup
    )
    #expect(
      ResourceImportClassifier.classify(
        data: Data("{}".utf8),
        filename: "sub-store_data_2026-12-21"
      ) == .backup
    )
    #expect(
      ResourceImportClassifier.classify(data: settingsOnlyBackup, filename: "export.json")
        == .backup
    )
    #expect(
      ResourceImportClassifier.classify(data: subsBackup, filename: "snapshot.json")
        == .backup
    )
    #expect(
      ResourceImportClassifier.classify(data: bomBackup, filename: "snapshot.json")
        == .backup
    )
    #expect(
      ResourceImportClassifier.classify(data: base64Backup, filename: "export.txt")
        == .backup
    )
  }

  @Test
  func 文档读取器校验大小上限识别取消错误并清理临时副本() throws {
    let tempURL = FileManager.default.temporaryDirectory
      .appending(path: "substore-reader-test-\(UUID().uuidString).json")
    let payload = Data(#"{"settings":{}}"#.utf8)
    try payload.write(to: tempURL, options: .atomic)

    #expect(throws: DocumentFileReadError.fileTooLarge(limitBytes: 4)) {
      _ = try DocumentFileReader.read(url: tempURL, maxBytes: 4)
    }

    let document = try DocumentFileReader.read(
      url: tempURL,
      maxBytes: 1_024,
      removeTemporaryCopy: true
    )
    #expect(document.data == payload)
    #expect(document.filename == tempURL.lastPathComponent)
    #expect(!FileManager.default.fileExists(atPath: tempURL.path))

    #expect(DocumentFileReader.isUserCancelled(CancellationError()))
    #expect(
      DocumentFileReader.isUserCancelled(
        NSError(domain: NSCocoaErrorDomain, code: CocoaError.userCancelled.rawValue)
      )
    )
    #expect(!DocumentFileReader.isUserCancelled(DocumentFileReadError.unreadableFile))
  }

  @Test
  @MainActor
  func 文档选择器协调器在选中文件后单次异步回调并清理临时副本() async throws {
    let tempURL = FileManager.default.temporaryDirectory
      .appending(path: "substore-picker-pick-\(UUID().uuidString).json")
    let payload = Data(#"{"settings":{"isSimpleMode":true}}"#.utf8)
    try payload.write(to: tempURL, options: .atomic)

    var presented = true
    var results: [Result<ImportedDocument, Error>] = []
    let coordinator = DocumentPickerCoordinator(
      maxBytes: 1_024,
      setPresented: { presented = $0 },
      onImport: { results.append($0) }
    )
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
    coordinator.resetForNewPresentation(picker: picker)

    coordinator.documentPicker(picker, didPickDocumentsAt: [tempURL])
    // 重复回调必须被 hasHandledResult 拦截
    coordinator.documentPicker(picker, didPickDocumentsAt: [tempURL])

    #expect(!presented)
    #expect(coordinator.activePicker == nil)
    #expect(coordinator.hasHandledResult)
    #expect(!FileManager.default.fileExists(atPath: tempURL.path))

    try await Task.sleep(for: .milliseconds(50))
    #expect(results.count == 1)
    let imported = try #require(try results.first?.get())
    #expect(imported.data == payload)
    #expect(imported.filename == tempURL.lastPathComponent)
  }

  @Test
  @MainActor
  func 文档选择器协调器在取消与下拉关闭时静默复位且不触发错误回调() async throws {
    var presented = true
    var callbackCount = 0
    let coordinator = DocumentPickerCoordinator(
      maxBytes: 1_024,
      setPresented: { presented = $0 },
      onImport: { _ in callbackCount += 1 }
    )
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
    coordinator.resetForNewPresentation(picker: picker)

    coordinator.documentPickerWasCancelled(picker)
    #expect(!presented)
    #expect(coordinator.activePicker == nil)
    #expect(coordinator.hasHandledResult)

    // 取消后若再误触发 didPickDocumentsAt 不得回调
    let ignoredURL = FileManager.default.temporaryDirectory
      .appending(path: "substore-picker-cancel-\(UUID().uuidString).json")
    try Data("{}".utf8).write(to: ignoredURL, options: .atomic)
    defer { try? FileManager.default.removeItem(at: ignoredURL) }
    coordinator.documentPicker(picker, didPickDocumentsAt: [ignoredURL])

    try await Task.sleep(for: .milliseconds(50))
    #expect(callbackCount == 0)

    // 手势下拉关闭时复位状态且保持静默
    presented = true
    let secondPicker = UIDocumentPickerViewController(
      forOpeningContentTypes: [.item],
      asCopy: true
    )
    coordinator.resetForNewPresentation(picker: secondPicker)
    if let presentationController = secondPicker.presentationController {
      coordinator.presentationControllerDidDismiss(presentationController)
    }
    #expect(!presented)
    #expect(coordinator.activePicker == nil)
    try await Task.sleep(for: .milliseconds(50))
    #expect(callbackCount == 0)
  }

  @Test
  @MainActor
  func 文档选择器协调器读取超大文件时异步回调失败结果() async throws {
    let tempURL = FileManager.default.temporaryDirectory
      .appending(path: "substore-picker-large-\(UUID().uuidString).json")
    try Data(repeating: 0x41, count: 64).write(to: tempURL, options: .atomic)
    defer { try? FileManager.default.removeItem(at: tempURL) }

    var presented = true
    var capturedError: Error?
    let coordinator = DocumentPickerCoordinator(
      maxBytes: 16,
      setPresented: { presented = $0 },
      onImport: { result in
        if case .failure(let error) = result {
          capturedError = error
        }
      }
    )
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
    coordinator.resetForNewPresentation(picker: picker)

    coordinator.documentPicker(picker, didPickDocumentsAt: [tempURL])
    #expect(!presented)

    try await Task.sleep(for: .milliseconds(50))
    #expect(capturedError as? DocumentFileReadError == .fileTooLarge(limitBytes: 16))
  }

  @Test
  @MainActor
  func 导航协调器会同步选择资源所属栏目() throws {
    let coordinator = NavigationCoordinator()
    let url = try #require(URL(string: "substore://artifacts/Stash"))

    coordinator.handle(url, isRegular: false)
    #expect(coordinator.selectedSection == .distribution)
    #expect(coordinator.distributionSubTab == .sync)
    #expect(coordinator.target == .artifact("Stash"))

    coordinator.handle(url, isRegular: true)
    #expect(coordinator.selectedSection == .sync)
    #expect(coordinator.target == .artifact("Stash"))
  }
}
