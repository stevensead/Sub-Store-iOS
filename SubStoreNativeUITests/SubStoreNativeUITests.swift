import XCTest

final class SubStoreNativeUITests: XCTestCase {
  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  @MainActor
  func test首次启动显示后端连接配置且不提供跳过入口() throws {
    let app = XCUIApplication()
    app.launchArguments = ["--ui-testing-connection"]
    app.launch()

    XCTAssertTrue(app.staticTexts["后端连接配置"].waitForExistence(timeout: 5))
    let address = app.textFields["请输入后端路径或地址"]
    XCTAssertTrue(address.exists)
    address.tap()
    address.typeText("/private/path")
    XCTAssertTrue(app.staticTexts["实时预览"].waitForExistence(timeout: 3))
    XCTAssertEqual(
      app.staticTexts["Magic Path 预览地址"].label,
      "https://sub.store/private/path"
    )
    XCTAssertEqual(app.staticTexts["Magic Path 输入类型"].label, "路径前缀")
    XCTAssertTrue(app.buttons["连接"].exists)
    XCTAssertFalse(app.buttons["跳过"].exists)
    XCTAssertTrue(app.buttons["Magic Path 排查说明"].exists)
  }

  @MainActor
  func test连接页语言切换立即生效并支持英文与俄文() throws {
    let app = XCUIApplication()
    app.launchArguments = [
      "--ui-testing-connection",
      "-app.language",
      "simplifiedChinese",
    ]
    app.launch()

    let languageButton = app.buttons["语言切换"]
    XCTAssertTrue(languageButton.waitForExistence(timeout: 5))
    languageButton.tap()

    XCTAssertTrue(app.navigationBars["选择语言"].waitForExistence(timeout: 3))
    app.buttons["语言选项-english"].tap()
    XCTAssertTrue(app.buttons["语言切换"].waitForExistence(timeout: 3))

    app.buttons["语言切换"].tap()
    XCTAssertTrue(app.navigationBars["Choose Language"].waitForExistence(timeout: 3))
    app.buttons["语言选项-russian"].tap()
    XCTAssertTrue(app.buttons["语言切换"].waitForExistence(timeout: 3))

    app.buttons["语言切换"].tap()
    XCTAssertTrue(app.navigationBars["Выбор языка"].waitForExistence(timeout: 3))
    app.buttons["语言选项-simplifiedChinese"].tap()
    XCTAssertTrue(app.staticTexts["后端连接配置"].waitForExistence(timeout: 3))
  }

  @MainActor
  func test无效深链在启动时弹出明确错误提示() throws {
    let app = XCUIApplication()
    app.launchArguments = [
      "--ui-testing-connection",
      "--ui-testing-deep-link",
      "substore://missing",
    ]
    app.launch()

    XCTAssertTrue(app.alerts["无法打开链接"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["找不到链接指定的页面或资源"].exists)
  }

  @MainActor
  func test超大动态字体与深浅色在连接配置页启动正常() throws {
    let app = XCUIApplication()
    app.launchArguments = [
      "--ui-testing-connection",
      "-UIPreferredContentSizeCategoryName",
      "UICTContentSizeCategoryAccessibilityExtraExtraExtraLarge",
    ]
    app.launch()

    XCTAssertTrue(app.staticTexts["后端连接配置"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.textFields["请输入后端路径或地址"].exists)
    app.terminate()

    for appearance in ["Light", "Dark"] {
      app.launchArguments = [
        "--ui-testing-connection",
        "-AppleInterfaceStyle",
        appearance,
      ]
      app.launch()
      XCTAssertTrue(app.staticTexts["后端连接配置"].waitForExistence(timeout: 5))
      app.terminate()
    }
  }
}
