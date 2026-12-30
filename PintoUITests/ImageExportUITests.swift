import XCTest

@MainActor
final class ImageExportUITests: XCTestCase {
  func testSlowDetectionShowsProgressUntilComplete() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PINTO_MODEL_DOWNLOAD_UI_TEST"] = "slow-ready"
    app.launchEnvironment["PINTO_IMAGE_EXPORT_UI_TEST"] = "1"
    app.launch()
    defer { app.terminate() }

    XCTAssertTrue(app.buttons["課題の設定"].waitForExistence(timeout: 10))
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    let progress = app.descendants(matching: .any)["hold-detection-progress"]
    XCTAssertTrue(progress.waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["処理中…"].exists)
    XCTAssertTrue(app.staticTexts["初回は時間がかかる場合があります"].exists)
    XCTAssertFalse(app.staticTexts["必要なデータをダウンロードしています。"].exists)
    XCTAssertTrue(progress.waitForNonExistence(timeout: 10))
    let undo = app.buttons["元に戻す"]
    let enabled = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == true"), object: undo)
    XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed)
  }

  func testUpdatePromptWaitsForLibraryAndStaysClosedAfterLater() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PINTO_MODEL_DOWNLOAD_UI_TEST"] = "slow-ready"
    app.launchEnvironment["PINTO_MINIMUM_VERSION_UI_TEST"] = "999.0.0"
    // Keep the notice about the installed version from appearing first.
    app.launchArguments = ["-lastSeenVersion", "999.0.0"]
    app.launch()
    defer { app.terminate() }

    let prompt = app.alerts["アップデートしてください"]
    XCTAssertTrue(prompt.waitForExistence(timeout: 15))
    XCTAssertTrue(prompt.buttons["App Storeを開く"].exists)
    let screenshot = XCTAttachment(screenshot: app.screenshot())
    screenshot.lifetime = .keepAlways
    add(screenshot)
    prompt.buttons["あとで"].tap()
    XCTAssertTrue(prompt.waitForNonExistence(timeout: 5))

    XCUIDevice.shared.press(.home)
    app.activate()
    XCTAssertTrue(app.buttons["ユーザーマニュアル"].waitForExistence(timeout: 10))
    XCTAssertFalse(prompt.waitForExistence(timeout: 3))
  }

  func testSliderDragIsUndoneInOneStep() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PINTO_MODEL_DOWNLOAD_UI_TEST"] = "slow-ready"
    app.launchEnvironment["PINTO_IMAGE_EXPORT_UI_TEST"] = "1"
    app.launch()
    defer { app.terminate() }

    let slider = app.sliders["線の太さ"]
    XCTAssertTrue(slider.waitForExistence(timeout: 10))
    let undo = app.buttons["元に戻す"]
    XCTAssertFalse(undo.isEnabled)
    let initialValue = slider.value as? String
    let position = slider.normalizedSliderPosition
    let start = slider.coordinate(withNormalizedOffset: CGVector(dx: position, dy: 0.5))
    let end = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
    start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
    XCTAssertNotEqual(slider.value as? String, initialValue)
    XCTAssertTrue(undo.isEnabled)
    undo.tap()
    XCTAssertEqual(slider.value as? String, initialValue)
    XCTAssertFalse(undo.isEnabled)
  }

  func testDetectionWaitsForStartupPreparation() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PINTO_MODEL_DOWNLOAD_UI_TEST"] = "progress"
    app.launchEnvironment["PINTO_IMAGE_EXPORT_UI_TEST"] = "1"
    app.terminate()
    app.launch()
    defer { app.terminate() }

    XCTAssertTrue(app.buttons["課題の設定"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.staticTexts["処理中…"].exists)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    let progress = app.descendants(matching: .any)["hold-detection-progress"]
    XCTAssertTrue(progress.waitForExistence(timeout: 10))
    XCTAssertFalse(app.staticTexts["アプリの準備中"].exists)
    let download = app.descendants(matching: .any)["model-download-progress"].firstMatch
    XCTAssertTrue(download.waitForExistence(timeout: 5))
    XCTAssertTrue(progress.waitForNonExistence(timeout: 15))
    let undo = app.buttons["元に戻す"]
    let enabled = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == true"), object: undo)
    XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed)
  }

  func testDetectionWaitsForStartupWarmup() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PINTO_MODEL_DOWNLOAD_UI_TEST"] = "warmup"
    app.launchEnvironment["PINTO_IMAGE_EXPORT_UI_TEST"] = "1"
    app.terminate()
    app.launch()
    defer { app.terminate() }

    XCTAssertTrue(app.buttons["課題の設定"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.staticTexts["処理中…"].exists)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    let progress = app.descendants(matching: .any)["hold-detection-progress"]
    XCTAssertTrue(progress.waitForExistence(timeout: 10))
    XCTAssertTrue(progress.waitForNonExistence(timeout: 15))
    let undo = app.buttons["元に戻す"]
    let enabled = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == true"), object: undo)
    XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed)
  }

  func testStalledPreparationFallsBackAndStopsShowingProgress() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PINTO_MODEL_DOWNLOAD_UI_TEST"] = "stalled"
    app.launchEnvironment["PINTO_IMAGE_EXPORT_UI_TEST"] = "1"
    app.launch()
    defer { app.terminate() }

    XCTAssertTrue(app.buttons["課題の設定"].waitForExistence(timeout: 10))
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    let progress = app.descendants(matching: .any)["hold-detection-progress"]
    XCTAssertTrue(progress.waitForExistence(timeout: 10))
    XCTAssertTrue(progress.waitForNonExistence(timeout: 35))
    XCTAssertFalse(app.alerts["処理できませんでした"].exists)
    let undo = app.buttons["元に戻す"]
    XCTAssertTrue(undo.isEnabled)

    undo.tap()
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    let enabled = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == true"), object: undo)
    XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
  }

  func testStalledDetectionFallsBackAndDoesNotWaitAgain() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PINTO_MODEL_DOWNLOAD_UI_TEST"] = "detection-stalled"
    app.launchEnvironment["PINTO_IMAGE_EXPORT_UI_TEST"] = "1"
    app.launch()
    defer { app.terminate() }

    XCTAssertTrue(app.buttons["課題の設定"].waitForExistence(timeout: 10))
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    let progress = app.descendants(matching: .any)["hold-detection-progress"]
    XCTAssertTrue(progress.waitForExistence(timeout: 10))
    XCTAssertTrue(progress.waitForNonExistence(timeout: 20))
    XCTAssertFalse(app.alerts["処理できませんでした"].exists)
    let undo = app.buttons["元に戻す"]
    XCTAssertTrue(undo.isEnabled)

    undo.tap()
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    let enabled = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == true"), object: undo)
    XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
  }

  func testUserCanSkipStalledPreparation() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PINTO_MODEL_DOWNLOAD_UI_TEST"] = "stalled"
    app.launchEnvironment["PINTO_IMAGE_EXPORT_UI_TEST"] = "1"
    app.launch()
    defer { app.terminate() }

    XCTAssertTrue(app.buttons["課題の設定"].waitForExistence(timeout: 10))
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    let skip = app.buttons["簡易検出で続ける"]
    XCTAssertTrue(skip.waitForExistence(timeout: 10))
    let screenshot = XCTAttachment(screenshot: app.screenshot())
    screenshot.lifetime = .keepAlways
    add(screenshot)
    skip.tap()
    let progress = app.descendants(matching: .any)["hold-detection-progress"]
    XCTAssertTrue(progress.waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.buttons["元に戻す"].isEnabled)
  }

  func testPreparationFailureShowsErrorAndAllowsRetry() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PINTO_MODEL_DOWNLOAD_UI_TEST"] = "failure"
    app.launchEnvironment["PINTO_IMAGE_EXPORT_UI_TEST"] = "1"
    app.launch()
    defer { app.terminate() }

    XCTAssertTrue(app.buttons["課題の設定"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.alerts["処理できませんでした"].exists)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    let alert = app.alerts["処理できませんでした"]
    XCTAssertTrue(alert.waitForExistence(timeout: 10))
    let message = alert.staticTexts.containing(
      NSPredicate(format: "label CONTAINS %@", "テスト用の接続エラー"))
    XCTAssertTrue(message.firstMatch.exists)
    alert.buttons["閉じる"].tap()
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    XCTAssertTrue(alert.waitForExistence(timeout: 10))
  }

  func testModelReadyDoesNotShowDownloadOnDetection() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PINTO_MODEL_DOWNLOAD_UI_TEST"] = "ready-stale-status"
    app.launchEnvironment["PINTO_IMAGE_EXPORT_UI_TEST"] = "1"
    app.launch()
    defer { app.terminate() }

    XCTAssertTrue(app.buttons["課題の設定"].waitForExistence(timeout: 10))
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    let undo = app.buttons["元に戻す"]
    let enabled = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == true"), object: undo)
    XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed)
    XCTAssertFalse(app.staticTexts["アプリの準備中"].exists)
    undo.tap()
    let disabled = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == false"), object: undo)
    XCTAssertEqual(XCTWaiter.wait(for: [disabled], timeout: 10), .completed)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.4)).tap()
    let enabledAgain = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == true"), object: undo)
    XCTAssertEqual(XCTWaiter.wait(for: [enabledAgain], timeout: 10), .completed)
    XCTAssertFalse(app.staticTexts["アプリの準備中"].exists)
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
