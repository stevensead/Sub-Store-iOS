import Foundation
import Testing

@testable import SubStoreNative

struct AppUpdateServiceTests {
  @Test func semanticVersionComparatorHandlesMajorMinorPatchAndPrerelease() {
    #expect(SemanticVersionComparator.isNewer("v1.0.2", than: "1.0.1"))
    #expect(SemanticVersionComparator.isNewer("1.0.10", than: "1.0.2"))
    #expect(SemanticVersionComparator.isNewer("1.1.0", than: "1.0.99"))
    #expect(SemanticVersionComparator.isNewer("1.0.2", than: "1.0.2-beta.1"))
    #expect(!SemanticVersionComparator.isNewer("v1.0.1", than: "1.0.1"))
    #expect(!SemanticVersionComparator.isNewer("1.0.0", than: "1.0.1"))
    #expect(!SemanticVersionComparator.isNewer("1.0.1-beta.1", than: "1.0.1"))
  }

  @Test func parseGitHubReleaseSelectsIPAAssetAndSkipsDraft() throws {
    let validJSON = """
      {
        "tag_name": "v1.0.2",
        "name": "Sub-Store Native iOS v1.0.2",
        "body": "- 新增自动更新\\n- 修复卡片样式",
        "html_url": "https://github.com/stevensead/Sub-Store-iOS/releases/tag/v1.0.2",
        "draft": false,
        "prerelease": false,
        "published_at": "2026-12-03T01:00:00Z",
        "assets": [
          {
            "name": "checksums.txt",
            "size": 128,
            "browser_download_url": "https://github.com/stevensead/Sub-Store-iOS/releases/download/v1.0.2/checksums.txt"
          },
          {
            "name": "SubStoreNative-v1.0.2-unsigned.ipa",
            "size": 3565158,
            "browser_download_url": "https://github.com/stevensead/Sub-Store-iOS/releases/download/v1.0.2/SubStoreNative-v1.0.2-unsigned.ipa"
          }
        ]
      }
      """

    let release = try #require(try AppUpdateService.parseRelease(from: Data(validJSON.utf8)))
    #expect(release.version == "1.0.2")
    #expect(release.ipaFileName == "SubStoreNative-v1.0.2-unsigned.ipa")
    #expect(release.ipaByteSize == 3_565_158)
    #expect(
      release.ipaDownloadURL?.absoluteString
        == "https://github.com/stevensead/Sub-Store-iOS/releases/download/v1.0.2/SubStoreNative-v1.0.2-unsigned.ipa"
    )

    let draftJSON = """
      {
        "tag_name": "v1.0.3",
        "html_url": "https://github.com/stevensead/Sub-Store-iOS/releases/tag/v1.0.3",
        "draft": true,
        "prerelease": false,
        "assets": []
      }
      """
    #expect(try AppUpdateService.parseRelease(from: Data(draftJSON.utf8)) == nil)
  }

  @Test func sideloadInstallToolsBuildExpectedInstallDeepLinks() throws {
    let ipaURL = try #require(
      URL(
        string:
          "https://github.com/stevensead/Sub-Store-iOS/releases/download/v1.0.2/SubStoreNative-v1.0.2-unsigned.ipa"
      )
    )

    let trollURL = try #require(SideloadInstallTool.trollStore.installURL(for: ipaURL))
    #expect(trollURL.scheme == "apple-magnifier")
    #expect(trollURL.host == "install")
    #expect(trollURL.absoluteString.contains("url=https://github.com"))

    let sideStoreURL = try #require(SideloadInstallTool.sideStore.installURL(for: ipaURL))
    #expect(sideStoreURL.scheme == "sidestore")

    let altStoreURL = try #require(SideloadInstallTool.altStore.installURL(for: ipaURL))
    #expect(altStoreURL.scheme == "altstore")
  }
}
