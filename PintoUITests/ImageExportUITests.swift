import XCTest

@MainActor
final class ImageExportUITests: XCTestCase {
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
