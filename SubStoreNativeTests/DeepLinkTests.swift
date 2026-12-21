import Foundation
import Testing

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
