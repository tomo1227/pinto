import XCTest

@MainActor
final class ImageExportUITests: XCTestCase {
  func testModelDownloadShowsProgressAndCanContinue() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PINTO_MODEL_DOWNLOAD_UI_TEST"] = "progress"
    app.launchEnvironment["PINTO_IMAGE_EXPORT_UI_TEST"] = "1"
    app.launch()
    defer { app.terminate() }

    let progress = app.descendants(matching: .any)["model-download-progress"]
    XCTAssertTrue(app.buttons["課題の設定"].waitForExistence(timeout: 10))
    XCTAssertFalse(progress.exists)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    XCTAssertTrue(progress.waitForExistence(timeout: 10))
    XCTAssertEqual(progress.value as? String, "42%")
    XCTAssertTrue(app.staticTexts["アプリの準備中"].exists)
    XCTAssertTrue(app.staticTexts["必要なデータをダウンロードしています。"].exists)
    XCTAssertTrue(app.staticTexts["「あとで」を押しても、ダウンロードは続きます。"].exists)
    XCTAssertFalse(app.staticTexts["自動検出の準備中"].exists)
    app.buttons["あとで"].tap()
    XCTAssertTrue(app.buttons["課題の設定"].waitForExistence(timeout: 10))
    XCTAssertFalse(progress.exists)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    XCTAssertTrue(progress.waitForExistence(timeout: 10))
  }

  func testModelDownloadFailureCanBeRetried() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PINTO_MODEL_DOWNLOAD_UI_TEST"] = "failure"
    app.launchEnvironment["PINTO_IMAGE_EXPORT_UI_TEST"] = "1"
    app.launch()
    defer { app.terminate() }

    let retry = app.buttons["再試行"]
    XCTAssertTrue(app.buttons["課題の設定"].waitForExistence(timeout: 10))
    XCTAssertFalse(retry.exists)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    XCTAssertTrue(retry.waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["テスト用の接続エラー"].exists)
    XCTAssertFalse(app.staticTexts["「あとで」を押しても、ダウンロードは続きます。"].exists)
    retry.tap()
    let progress = app.descendants(matching: .any)["model-download-progress"]
    XCTAssertTrue(progress.waitForExistence(timeout: 10))
    XCTAssertEqual(progress.value as? String, "42%")
  }

  func testModelReadyDoesNotShowDownloadOnDetection() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PINTO_MODEL_DOWNLOAD_UI_TEST"] = "ready"
    app.launchEnvironment["PINTO_IMAGE_EXPORT_UI_TEST"] = "1"
    app.launch()
    defer { app.terminate() }

    XCTAssertTrue(app.buttons["課題の設定"].waitForExistence(timeout: 10))
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    let undo = app.buttons["元に戻す"]
    let enabled = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == true"), object: undo)
    XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed)
    XCTAssertFalse(app.descendants(matching: .any)["model-download-progress"].exists)
  }

  func testEditorUsesFluorescentPaletteWithoutLibrarySettings() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments += ["-editorColorPaletteSet", "standard"]
    app.launch()
    defer { app.terminate() }

    XCTAssertTrue(app.buttons["ユーザーマニュアル"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["設定"].exists)
    app.terminate()
    app.launchEnvironment["PINTO_IMAGE_EXPORT_UI_TEST"] = "1"
    app.launch()
    XCTAssertTrue(app.buttons["palette-color-#FF1744"].firstMatch.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["palette-color-#F24040"].firstMatch.exists)
  }

  func testShareDismissAndShareAgainReleasesTemporaryFiles() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PINTO_IMAGE_EXPORT_UI_TEST"] = "1"
    app.launch()
    defer { app.terminate() }

    let share = app.buttons["画像を共有"]
    let fileCount = app.staticTexts["temporary-export-count"]
    XCTAssertTrue(share.waitForExistence(timeout: 10))
    XCTAssertTrue(fileCount.waitForExistence(timeout: 5))
    XCTAssertEqual(fileCount.label, "0")

    for _ in 0..<2 {
      share.tap()
      let close = app.buttons["header.closeButton"].firstMatch
      XCTAssertTrue(close.waitForExistence(timeout: 10), app.debugDescription)
      let retained = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "label == '1'"), object: fileCount)
      XCTAssertEqual(XCTWaiter.wait(for: [retained], timeout: 5), .completed)
      close.tap()
      let released = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "label == '0'"), object: fileCount)
      XCTAssertEqual(XCTWaiter.wait(for: [released], timeout: 5), .completed)
      XCTAssertTrue(share.isEnabled)
    }
  }
}
