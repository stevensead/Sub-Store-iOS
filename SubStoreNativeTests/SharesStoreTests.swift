import Foundation
import Testing

@testable import SubStoreNative

struct SharesStoreTests {
  @Test
  @MainActor
  func 独立分享地址优先于接口地址() throws {
    let apiURL = try #require(URL(string: "https://api.example.com/secret-token-path"))
    let shareURL = try #require(URL(string: "https://share.example.com"))
    let store = SharesStore()
    store.configure(
      client: URLSessionAPIClient(),
      baseURL: apiURL,
      shareBaseURL: shareURL,
      secretPath: nil
    )
    let share = ShareRecord(
      type: .subscription,
      name: "Flower Cloud",
      token: "secret"
    )

    let result = try #require(store.publicURL(for: share))

    #expect(result.host == "share.example.com")
    #expect(result.path == "/share/sub/Flower Cloud")
    #expect(result.query == "token=secret")
    #expect(store.sharePublicURLIssue == nil)
  }

  @Test
  @MainActor
  func 未设置独立分享地址时严格按secretPath剥离中间路径() throws {
    let apiURL = try #require(URL(string: "https://sub.example.com/MySecretToken"))
    let store = SharesStore()
    store.configure(
      client: URLSessionAPIClient(),
      baseURL: apiURL,
      shareBaseURL: nil,
      secretPath: "/MySecretToken"
    )
    let share = ShareRecord(
      type: .subscription,
      name: "Demo",
      token: "share-tok-1"
    )

    let result = try #require(store.publicURL(for: share))
    #expect(result.absoluteString == "https://sub.example.com/share/sub/Demo?token=share-tok-1")
    #expect(!result.absoluteString.contains("MySecretToken"))
    #expect(store.sharePublicURLIssue == nil)

    // 导出目标参数与编辑页预览同样剥离中间路径
    let clashURL = try #require(store.exportURL(for: share, target: .clashMeta))
    #expect(clashURL.absoluteString == "https://sub.example.com/share/sub/Demo?token=share-tok-1&target=ClashMeta")

    var draft = ShareDraft(share: share)
    draft.token = "preview-tok"
    let previewURL = try #require(store.previewPublicURL(for: draft))
    #expect(previewURL.absoluteString == "https://sub.example.com/share/sub/Demo?token=preview-tok")
  }

  @Test
  @MainActor
  func 未设置独立分享地址且缺少合法secretPath时拒绝生成公开链接() throws {
    let apiURL = try #require(URL(string: "https://sub.example.com/MySecretToken"))
    let share = ShareRecord(
      type: .collection,
      name: "Daily",
      token: "share-tok-2"
    )

    // secretPath 为 nil
    let storeMissing = SharesStore()
    storeMissing.configure(
      client: URLSessionAPIClient(),
      baseURL: apiURL,
      shareBaseURL: nil,
      secretPath: nil
    )
    #expect(storeMissing.publicURL(for: share) == nil)
    #expect(storeMissing.sharePublicURLIssue?.contains("SUB_STORE_FRONTEND_BACKEND_PATH") == true)

    // secretPath 不以 "/" 开头
    let storeInvalid = SharesStore()
    storeInvalid.configure(
      client: URLSessionAPIClient(),
      baseURL: apiURL,
      shareBaseURL: nil,
      secretPath: "MySecretToken"
    )
    #expect(storeInvalid.publicURL(for: share) == nil)
    #expect(storeInvalid.sharePublicURLIssue?.contains("SUB_STORE_FRONTEND_BACKEND_PATH") == true)
  }

  @Test
  func BackendEnvironment正确提取SUB_STORE_FRONTEND_BACKEND_PATH() throws {
    let json = Data(
      """
      {
        "backend": "Node",
        "version": "2.21.0",
        "feature": { "share": true, "archive": true },
        "meta": {
          "node": {
            "env": {
              "SUB_STORE_FRONTEND_BACKEND_PATH": "/AbCd1234"
            }
          }
        }
      }
      """.utf8
    )
    let env = try JSONDecoder().decode(BackendEnvironment.self, from: json)
    #expect(env.secretPath == "/AbCd1234")
  }

  @Test
  @MainActor
  func 从资源创建分享会预选类型和名称() throws {
    let store = SharesStore()
    let draft = try store.draft(
      for: .createSource(type: .collection, name: "日常使用")
    )

    #expect(draft.type == .collection)
    #expect(draft.sourceName == "日常使用")
  }
}
