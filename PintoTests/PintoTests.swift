import CoreVideo
import ImageIO
import Metal
import SwiftUI
import Testing
import UIKit
import UniformTypeIdentifiers
import XCTest

@testable import Pinto

struct UpdateNoticeTests {
  private let releases = ["2.10.0": ["変更点"]]

  @Test(
    arguments: [
      // 前回のバージョン, 既存データの有無, 現在のバージョン, 通知するか
      ("2.9.0", true, "2.10.0", true),
      (nil, true, "2.10.0", true),
      (nil, false, "2.10.0", false),
      ("2.10.0", true, "2.10.0", false),
      ("2.11.0", true, "2.10.0", false),
      ("2.10.0", true, "2.10.1", false),
    ] as [(String?, Bool, String, Bool)])
  func notifiesOnlyAfterUpdate(
    lastSeen: String?, hasExistingData: Bool, current: String, notifies: Bool
  ) throws {
    let suite = "UpdateNoticeTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(lastSeen, forKey: UpdateNoticeStore.versionKey)
    let store = UpdateNoticeStore(
      defaults: defaults, currentVersion: current, releases: releases)

    let notice = store.pendingNotice(hasExistingData: hasExistingData)
    #expect((notice != nil) == notifies)
    if notifies {
      // 閉じる前に終了した場合は、次の起動でもう一度表示する。
      #expect(store.pendingNotice(hasExistingData: true) == notice)
      store.markSeen()
    }
    #expect(defaults.string(forKey: UpdateNoticeStore.versionKey) == current)
    #expect(store.pendingNotice(hasExistingData: true) == nil)
  }
}

struct AppUpdateCheckTests {
  @Test(
    arguments: [
      // 現在のバージョン, 最低バージョン, アップデートが必要か
      ("2.3.1", "2.3.2", true),
      ("2.9.0", "2.10.0", true),
      ("2.3.1", "2.3.1", false),
      ("2.10.0", "2.9.0", false),
    ])
  func comparesWithMinimumVersion(current: String, minimum: String, expected: Bool) async throws {
    let check = AppUpdateCheck(currentVersion: current) { url in
      #expect(url == AppUpdateCheck.requirementURL)
      return Data(#"{"minimumVersion": "\#(minimum)"}"#.utf8)
    }
    #expect(try await check.needsUpdate() == expected)
  }

  @Test
  func reportsUnreadableResponse() async {
    let check = AppUpdateCheck(currentVersion: "2.3.1") { _ in Data("<html>".utf8) }
    await #expect(throws: DecodingError.self) { try await check.needsUpdate() }
  }
}

struct LocalizationTests {
  private func strings(_ language: String, table: String = "Localizable") throws -> [String: String]
  {
    let url = try #require(
      Bundle.main.url(
        forResource: table, withExtension: "strings", subdirectory: nil, localization: language))
    let data = try Data(contentsOf: url)
    return try #require(
      PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
  }

  @Test(arguments: ["Localizable", "InfoPlist"])
  func englishCoversEveryJapaneseString(table: String) throws {
    var english = Set(try strings("en", table: table).keys)
    if table == "Localizable" {
      // 単数形・複数形で分かれる文字列は .stringsdict に入る。
      let url = try #require(
        Bundle.main.url(
          forResource: table, withExtension: "stringsdict", subdirectory: nil, localization: "en"))
      let plurals = try #require(
        PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
          as? [String: Any])
      english.formUnion(plurals.keys)
    }
    let japanese = Set(try strings("ja", table: table).keys)
    #expect(!japanese.isEmpty)
    #expect(japanese.subtracting(english).isEmpty)
  }

  @Test
  func catalogValuesHaveEnglishNames() throws {
    let english = try strings("en")
    let values =
      WallCatalog.japaneseGrades + WallCatalog.tagGroups.flatMap { [$0.0] + $0.1 }
    #expect(values.filter { english[$0] == nil } == [])
  }

  @Test
  func releaseNotesFollowTheLanguage() {
    let base = "https://tomo1227.github.io/pinto-support/"
    #expect(
      UpdateNotice.releaseNotesURL(localization: "ja").absoluteString == base + "releases.html")
    for language in ["en", nil] {
      #expect(
        UpdateNotice.releaseNotesURL(localization: language).absoluteString
          == base + "en/releases.html")
    }
  }

  @Test
  func englishManualMatchesJapaneseStructure() throws {
    let japanese = try UserManual.load(localization: "ja")
    let english = try UserManual.load(localization: "en")
    #expect(String(try #require(english.first).text.characters) == "Pinto User Guide")
    #expect(english.map(\.headingLevel) == japanese.map(\.headingLevel))
    #expect(english.map(\.listMarker) == japanese.map(\.listMarker))
  }
}

struct LegacyHoldDetectionTests {
  @Test
  func detectsOffCenterHoldAndRejectsFlatWall() async throws {
    let size = CGSize(width: 600, height: 800)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
      UIColor.white.setFill()
      renderer.fill(CGRect(origin: .zero, size: size))
      UIColor.red.setFill()
      UIBezierPath(ovalIn: CGRect(x: 100, y: 120, width: 70, height: 40)).fill()
    }
    let position = WallPoint(x: 135.0 / 600, y: 140.0 / 800)
    let style = MarkStyle()
    let result: Hold?
    if #available(iOS 27, *) {
      result = try LegacyHoldDetection.detect(
        image: image, position: position, style: style, shape: .rectangle)
    } else {
      result = try await WallImageWorker.shared.detectHold(
        in: image, at: position, style: style, shape: .rectangle)
    }
    let hold = try #require(result)
    #expect(abs(hold.position.x - position.x) < 0.01)
    #expect(abs(hold.position.y - position.y) < 0.01)
    #expect(hold.radiusX * size.width > hold.radiusY * size.height)
    #expect(hold.effectiveShape == .rectangle)

    let wall = try LegacyHoldDetection.detect(
      image: image, position: WallPoint(x: 0.8, y: 0.8), reach: 0.05, style: style)
    #expect(wall == nil)

    let outside = WallPoint(x: 178.0 / 600, y: 140.0 / 800)
    #expect(try LegacyHoldDetection.detect(image: image, position: outside, style: style) == nil)
    let nearby = try #require(
      try LegacyHoldDetection.detect(
        image: image, position: outside, reach: 0.05, style: style, shape: .rectangle))
    #expect(abs(nearby.position.x - position.x) < 0.01)
    #expect(abs(nearby.position.y - position.y) < 0.01)
  }
}

struct HoldDetectionMetalTests {
  @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
  func metalInputPreservesCropPixelsAndOrientation() throws {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    format.preferredRange = .standard
    let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 6), format: format).image {
      renderer in
      UIColor.blue.setFill()
      renderer.fill(CGRect(x: 0, y: 0, width: 8, height: 6))
      UIColor.red.setFill()
      renderer.fill(CGRect(x: 3, y: 1, width: 4, height: 2))
      UIColor.green.setFill()
      renderer.fill(CGRect(x: 3, y: 3, width: 4, height: 1))
    }
    let source = try #require(image.cgImage)
    let patch = try #require(source.cropping(to: CGRect(x: 3, y: 1, width: 4, height: 3)))
    let buffer = try #require(HoldDetection.metalInput(for: patch))
    #expect(CVPixelBufferGetWidth(buffer) == 4)
    #expect(CVPixelBufferGetHeight(buffer) == 3)
    try #require(CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let pixels = try #require(CVPixelBufferGetBaseAddress(buffer))
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    #expect(Array(UnsafeRawBufferPointer(start: pixels, count: 4)) == [0, 0, 255, 255])
    #expect(
      Array(UnsafeRawBufferPointer(start: pixels + 2 * stride + 3 * 4, count: 4))
        == [0, 255, 0, 255])
  }
}

private final class DrawingTrackedImage: UIImage, @unchecked Sendable {
  private let lock = NSLock()
  private var drawings = 0

  var drawCount: Int { lock.withLock { drawings } }

  override func draw(in rect: CGRect) {
    lock.withLock { drawings += 1 }
    super.draw(in: rect)
  }
}

private final class SimulatedLongPress: UILongPressGestureRecognizer {
  var testState: UIGestureRecognizer.State = .possible
  var testLocation = CGPoint.zero

  override var state: UIGestureRecognizer.State {
    get { testState }
    set { testState = newValue }
  }

  override func location(in view: UIView?) -> CGPoint { testLocation }
}

private final class SimulatedTap: UITapGestureRecognizer {
  var testLocation = CGPoint.zero

  override func location(in view: UIView?) -> CGPoint { testLocation }
}

private final class SimulatedTouch: UITouch {
  var testLocation = CGPoint.zero

  override func location(in view: UIView?) -> CGPoint { testLocation }
}

private final class SimulatedPan: UIPanGestureRecognizer {
  var testState: UIGestureRecognizer.State = .possible
  var testLocation = CGPoint.zero
  var testTranslation = CGPoint.zero

  override var state: UIGestureRecognizer.State {
    get { testState }
    set { testState = newValue }
  }

  override func location(in view: UIView?) -> CGPoint { testLocation }
  override func translation(in view: UIView?) -> CGPoint { testTranslation }
}

private final class SimulatedPinch: UIPinchGestureRecognizer {
  var testState: UIGestureRecognizer.State = .possible
  var testLocation = CGPoint.zero
  var testScale: CGFloat = 1

  override var state: UIGestureRecognizer.State {
    get { testState }
    set { testState = newValue }
  }

  override var scale: CGFloat {
    get { testScale }
    set { testScale = newValue }
  }

  override func location(in view: UIView?) -> CGPoint { testLocation }
}

private final class SimulatedRotation: UIRotationGestureRecognizer {
  var testState: UIGestureRecognizer.State = .possible
  var testLocation = CGPoint.zero
  var testRotation: CGFloat = 0

  override var state: UIGestureRecognizer.State {
    get { testState }
    set { testState = newValue }
  }

  override var rotation: CGFloat {
    get { testRotation }
    set { testRotation = newValue }
  }

  override func location(in view: UIView?) -> CGPoint { testLocation }
}

@MainActor
final class PintoTests: XCTestCase {
  #if DEBUG
    func testDebugMemoryBudgetUsesPeakEvenAfterCurrentUsageDrops() {
      XCTAssertFalse(DebugMemorySample(current: 100_000_000, peak: 300_000_000).exceedsBudget)
      XCTAssertTrue(DebugMemorySample(current: 100_000_000, peak: 300_000_001).exceedsBudget)
      XCTAssertTrue(DebugMemorySample(current: 100_000_000, peak: 500_000_000).exceedsBudget)
    }

    func testDebugMemoryReadsProcessFootprintAndPeak() throws {
      let sample = try XCTUnwrap(DebugMemorySample.read())
      XCTAssertGreaterThan(sample.current, 0)
      XCTAssertGreaterThanOrEqual(sample.peak, sample.current)
    }
  #endif

  private func image(size: CGSize = CGSize(width: 600, height: 800)) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
      UIColor.white.setFill()
      renderer.fill(CGRect(origin: .zero, size: size))
    }
  }

  private func makeDocument() throws -> WallDocument {
    WallDocument(imageData: try image().normalizedPNG(), content: WallContent(name: "テスト壁"))
  }

  private func dragCanvas(_ canvas: CanvasView, from start: CGPoint, to end: CGPoint) {
    let gesture = SimulatedPan()
    gesture.testLocation = start
    gesture.testState = .began
    canvas.perform(NSSelectorFromString("panned:"), with: gesture)
    gesture.testLocation = end
    gesture.testTranslation = CGPoint(x: end.x - start.x, y: end.y - start.y)
    gesture.testState = .changed
    canvas.perform(NSSelectorFromString("panned:"), with: gesture)
    gesture.testState = .ended
    canvas.perform(NSSelectorFromString("panned:"), with: gesture)
  }

  func testSystemLaunchScreenShowsOnlyTheSharedBackground() throws {
    let bundle = Bundle.main
    XCTAssertNil(bundle.object(forInfoDictionaryKey: "UILaunchStoryboardName"))
    let launchScreen = try XCTUnwrap(
      bundle.object(forInfoDictionaryKey: "UILaunchScreen") as? [String: String])
    XCTAssertEqual(launchScreen, ["UIColorName": "LaunchBackground"])
    let color = try XCTUnwrap(UIColor(named: "LaunchBackground", in: bundle, compatibleWith: nil))
    let light = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
    let dark = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
    XCTAssertNotEqual(light, dark)
  }

  func testAnimatedLaunchWordmarkIsBundledAsTemplate() throws {
    let wordmark = try XCTUnwrap(UIImage(named: "PintoWordmark", in: .main, with: nil))
    XCTAssertEqual(wordmark.renderingMode, .alwaysTemplate)
    XCTAssertEqual(wordmark.size, CGSize(width: 99, height: 33))
  }

  func testUserManualIsBundledAndIncludesCurrentInstructions() throws {
    let blocks = try UserManual.load()
    XCTAssertEqual(String(try XCTUnwrap(blocks.first).text.characters), "Pinto ユーザーマニュアル")
    XCTAssertEqual(blocks.first?.headingLevel, 1)
    let content = blocks.map { String($0.text.characters) }.joined(separator: "\n")
    XCTAssertTrue(content.contains("ピンチ"))
    XCTAssertTrue(content.contains("一覧は3列"))
    XCTAssertTrue(content.contains("左にスワイプ"))
    XCTAssertTrue(content.contains("長押しして選択"))
    XCTAssertTrue(content.contains("絞り込み"))
    XCTAssertTrue(content.contains("自動保存"))
    XCTAssertTrue(content.contains("色選択の左側で丸（○）または四角（□）のアイコン"))
  }

  func testLibraryFiltersMatchAnyTagInEachSelectedCategory() {
    let filters = LibraryFilters(tags: ["カチ", "ガバ", "キョン"])
    var content = WallContent(name: "テスト壁")
    XCTAssertTrue(filters.isActive)
    XCTAssertFalse(filters.matches(content, search: ""))
    content.tags = ["ガバ"]
    XCTAssertFalse(filters.matches(content, search: ""))
    content.tags.insert("キョン")
    XCTAssertTrue(filters.matches(content, search: ""))
    content.tags = ["カチ", "キョン", "垂壁"]
    XCTAssertTrue(filters.matches(content, search: ""))
    content.tags = ["スローパー", "キョン"]
    XCTAssertFalse(filters.matches(content, search: ""))
  }

  func testLibraryFiltersCombineExactGradesWithTextSearch() {
    let filters = LibraryFilters(japaneseGrade: "1級", vGrade: "V1", tags: ["垂壁"])
    var content = WallContent(name: "テスト壁", japaneseGrade: "1級", vGrade: "V1")
    content.gymName = "Pinto Gym"
    content.tags = ["垂壁"]

    XCTAssertTrue(filters.matches(content, search: "pinto"))
    XCTAssertFalse(filters.matches(content, search: "カチ"))
    content.vGrade = "V10"
    XCTAssertFalse(filters.matches(content, search: "pinto"))
    content.vGrade = "V1"
    content.japaneseGrade = "10級"
    XCTAssertFalse(filters.matches(content, search: "pinto"))

    let cleared = LibraryFilters()
    XCTAssertFalse(cleared.isActive)
    XCTAssertTrue(cleared.matches(content, search: "垂壁"))
    XCTAssertTrue(cleared.matches(content, search: ""))
  }

  func testLibrarySortUsesCreatedDateUpdatedDateAndNaturalNameOrder() {
    let first = WallDocument(
      createdAt: Date(timeIntervalSince1970: 1), updatedAt: Date(timeIntervalSince1970: 3),
      imageData: Data(), content: WallContent(name: "課題10"))
    let second = WallDocument(
      createdAt: Date(timeIntervalSince1970: 3), updatedAt: Date(timeIntervalSince1970: 1),
      imageData: Data(), content: WallContent(name: "課題2"))
    let third = WallDocument(
      createdAt: Date(timeIntervalSince1970: 2), updatedAt: Date(timeIntervalSince1970: 2),
      imageData: Data(), content: WallContent(name: "課題1"))
    let walls = [first.metadata, second.metadata, third.metadata]

    XCTAssertEqual(LibrarySort.createdAt.sorted(walls).map(\.id), [second.id, third.id, first.id])
    XCTAssertEqual(LibrarySort.updatedAt.sorted(walls).map(\.id), [first.id, third.id, second.id])
    XCTAssertEqual(LibrarySort.name.sorted(walls).map(\.id), [third.id, second.id, first.id])
  }

  func testLibrarySortKeepsEqualKeysInDeterministicOrder() {
    let first = WallDocument(imageData: Data(), content: WallContent(name: "同じ名前"))
    var second = first
    second.id = UUID()
    let walls = [first.metadata, second.metadata]
    let expected = walls.map(\.id).sorted { $0.uuidString < $1.uuidString }

    for sort in LibrarySort.allCases {
      XCTAssertEqual(sort.sorted(walls).map(\.id), expected)
      XCTAssertEqual(sort.sorted(walls.reversed()).map(\.id), expected)
    }
  }

  func testUserManualPreservesHeadingsListsAndInlineFormatting() throws {
    let blocks = try UserManual.blocks(
      markdown: """
        # 見出し

        本文の**太字**です。

        1. 最初
        2. 次

        - 箇条書き
        """)
    XCTAssertEqual(blocks.count, 5)
    XCTAssertEqual(blocks[0].headingLevel, 1)
    XCTAssertEqual(String(blocks[1].text.characters), "本文の太字です。")
    XCTAssertTrue(
      blocks[1].text.runs.contains {
        $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
      })
    XCTAssertEqual(blocks[2].listMarker, "1.")
    XCTAssertEqual(blocks[3].listMarker, "2.")
    XCTAssertEqual(blocks[4].listMarker, "\u{2022}")
    XCTAssertThrowsError(try UserManual.blocks(markdown: ""))
  }

  func testUserManualIncludesAnnouncementAndDiscordLinks() throws {
    let blocks = try UserManual.load()
    let links = blocks.flatMap { block in
      block.text.runs.compactMap(\.link)
    }

    XCTAssertTrue(
      links.contains {
        $0.absoluteString == "https://tomo1227.github.io/pinto-support/releases.html"
      })
    XCTAssertTrue(links.contains { $0.absoluteString == "https://discord.gg/bq7ZQwmXsU" })
  }

  func testUserManualOutlineKeepsIntroVisibleAndNestsSubheadings() throws {
    let blocks = try UserManual.blocks(
      markdown: """
        # タイトル

        導入文

        ## 編集

        編集の説明

        ### 操作

        - 項目

        ## 保存

        ### 操作

        保存の説明
        """)
    let outline = UserManual.outline(from: blocks)
    func titles(_ entries: [UserManual.Entry]) -> [String] {
      entries.map { String($0.block.text.characters) }
    }

    XCTAssertEqual(titles(outline), ["タイトル", "導入文", "編集", "保存"])
    let editing = try XCTUnwrap(outline.first { $0.block.headingLevel == 2 })
    let saving = try XCTUnwrap(outline.last)
    XCTAssertEqual(titles(editing.children), ["編集の説明", "操作"])
    XCTAssertEqual(titles(saving.children), ["操作"])
    let editingSteps = try XCTUnwrap(editing.children.last)
    let savingSteps = try XCTUnwrap(saving.children.first)
    XCTAssertNotEqual(editingSteps.id, savingSteps.id)
    XCTAssertEqual(titles(editingSteps.children), ["項目"])
    XCTAssertEqual(editingSteps.children.first?.block.listMarker, "\u{2022}")
    XCTAssertEqual(titles(savingSteps.children), ["保存の説明"])
  }

  func testDocumentRoundTripPreservesAllEditorProperties() throws {
    var document = try makeDocument()
    var style = MarkStyle(color: "#7654A6", width: 7, outlineColor: "#FFFEFA", outlineWidth: 3)
    style.fontFamily = .serif
    style.fontWeight = 900
    style.isItalic = true
    style.fontSize = 42
    let hold = Hold(
      position: WallPoint(x: 0.3, y: 0.4),
      radiusX: 0.06, radiusY: 0.03, style: style, shape: .rectangle)
    document.content.holds = [hold]
    document.content.newHoldShape = .rectangle
    document.content.route = [hold.id]
    document.content.texts = [
      WallText(position: WallPoint(x: 0.1, y: 0.9), text: "核心", style: style)
    ]
    document.content.tags = ["カチ", "キョン", "垂壁"]
    document.content.japaneseGrade = "3級"
    document.content.vGrade = "V3"
    document.content.gymName = "ローカルジム"
    document.content.author = "作成者"
    document.content.notes = "説明"
    document.content.showLines = false
    document.content.showRouteNumbers = false
    document.content.autoDetectHolds = false
    document.content.allowEllipses = false
    document.content.lineStyle = style
    document.content.routeNumberSize = 32
    let data = try JSONEncoder().encode(document)
    XCTAssertEqual(try JSONDecoder().decode(WallDocument.self, from: data), document)
  }

  func testLegacyDocumentWithoutHoldShapeUsesOval() throws {
    var document = try makeDocument()
    document.content.holds = [Hold(position: WallPoint(x: 0.5, y: 0.5))]
    let data = try JSONEncoder().encode(document)
    let json = String(decoding: data, as: UTF8.self)
    XCTAssertFalse(json.contains("\"shape\""))
    XCTAssertFalse(json.contains("\"newHoldShape\""))
    let decoded = try JSONDecoder().decode(WallDocument.self, from: data)
    let model = try EditorModel(document: decoded)
    model.selection = .hold(document.content.holds[0].id)
    XCTAssertEqual(model.activeHoldShape, .oval)
    model.selection = nil
    XCTAssertEqual(model.activeHoldShape, .oval)
  }

  func testLegacyTextStyleAndBoldItalicToggles() throws {
    var style = MarkStyle()
    let legacy = try JSONEncoder().encode(style)
    let restored = try JSONDecoder().decode(MarkStyle.self, from: legacy)
    XCTAssertNil(restored.fontItalic)
    XCTAssertFalse(restored.isItalic)
    style.isBold = true
    XCTAssertEqual(style.fontWeight, 700)
    XCTAssertTrue(style.isBold)
    style.isItalic = true
    XCTAssertTrue(style.isBold)
    XCTAssertTrue(style.isItalic)
    XCTAssertEqual(
      try JSONDecoder().decode(MarkStyle.self, from: JSONEncoder().encode(style)), style)
    style.isBold = false
    XCTAssertEqual(style.fontWeight, 400)
    XCTAssertTrue(style.isItalic)
    style.isItalic = false
    XCTAssertFalse(style.isItalic)
  }

  func testItalicRenderingAcrossFontFamilies() throws {
    for family in TextFamily.allCases {
      var style = MarkStyle()
      style.fontFamily = family
      let regularFont = SceneRenderer.font(style, unit: 1)
      style.isItalic = true
      let italicFont = SceneRenderer.font(style, unit: 1)
      XCTAssertEqual(italicFont.pointSize, regularFont.pointSize)
      XCTAssertTrue(
        italicFont.fontDescriptor.symbolicTraits.contains(.traitItalic)
          || italicFont.fontDescriptor.matrix != .identity)
      var content = WallContent(name: "斜体")
      content.texts = [WallText(position: WallPoint(x: 0.2, y: 0.5), text: "Pinto", style: style)]
      let italicImage = try XCTUnwrap(
        SceneRenderer.render(image: image(), content: content).pngData())
      content.texts[0].style.isItalic = false
      let regularImage = try XCTUnwrap(
        SceneRenderer.render(image: image(), content: content).pngData())
      XCTAssertNotEqual(italicImage, regularImage)
    }
  }

  func testAddedFontFamiliesUseDistinctFacesAndSurviveSaving() throws {
    XCTAssertEqual(
      TextFamily.allCases,
      [
        .sans, .serif, .monospace, .roundedGothic, .condensed, .handwritten,
      ])
    let source = image()
    var renderedImages = Set<Data>()
    for (family, face, boldFace) in [
      (TextFamily.roundedGothic, "HiraMaruProN-W4", "HiraMaruProN-W4"),
      (.condensed, "AvenirNextCondensed-DemiBold", "AvenirNextCondensed-Bold"),
      (.handwritten, "MarkerFelt-Thin", "MarkerFelt-Wide"),
    ] {
      var style = MarkStyle(fontFamily: family)
      XCTAssertEqual(SceneRenderer.font(style, unit: 1).fontName, face)
      var content = WallContent(name: "書体")
      content.textStyle = style
      content.texts = [
        WallText(position: WallPoint(x: 0.1, y: 0.5), text: "Pinto 岩 123", style: style)
      ]
      let saved = try JSONEncoder().encode(content)
      let restored = try JSONDecoder().decode(WallContent.self, from: saved)
      XCTAssertEqual(restored.textStyle.fontFamily, family)
      XCTAssertEqual(restored.texts.first?.style.fontFamily, family)
      let rendered = try XCTUnwrap(SceneRenderer.render(image: source, content: restored).pngData())
      XCTAssertTrue(renderedImages.insert(rendered).inserted)
      style.isBold = true
      XCTAssertEqual(SceneRenderer.font(style, unit: 1).fontName, boldFace)
    }
  }

  func testAutosavePersistsEditsAndUndoRedoWithoutChangingHistory() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { removeTestDirectory(directory) }
    let store = WallStore()
    await store.load(directory: directory)
    let document = try makeDocument()
    try await store.save(document)
    let files = try WallFiles(directory: directory)
    let model = try EditorModel(document: document)
    model.change {
      $0.name = "自動保存した壁"
      $0.routeNumberSize = 40
    }
    let edited = model.content

    try await model.autosave(to: store)

    XCTAssertFalse(model.dirty)
    XCTAssertTrue(model.canUndo)
    XCTAssertEqual(store.walls.first?.content, edited)
    XCTAssertEqual(try files.read(files.url(for: document.id)).content, edited)
    model.undo()
    try await model.autosave(to: store)
    XCTAssertEqual(try files.read(files.url(for: document.id)).content, document.content)
    XCTAssertTrue(model.canRedo)
    model.redo()
    try await model.autosave(to: store)
    XCTAssertEqual(try files.read(files.url(for: document.id)).content, edited)
    XCTAssertFalse(model.dirty)
  }

  func testCancelledAutosaveLeavesDiskUntouchedAndNextSaveUsesLatestEdits() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { removeTestDirectory(directory) }
    let store = WallStore()
    await store.load(directory: directory)
    let document = try makeDocument()
    try await store.save(document)
    let files = try WallFiles(directory: directory)
    let model = try EditorModel(document: document)
    model.change { $0.name = "途中の編集" }
    let pending = Task { try await model.autosave(to: store) }
    await Task.yield()
    model.change { $0.name = "最新の編集" }
    pending.cancel()
    do {
      try await pending.value
      XCTFail("Cancelled autosave must not write")
    } catch is CancellationError {
    }
    XCTAssertEqual(try files.read(files.url(for: document.id)), document)
    XCTAssertTrue(model.dirty)
    try await model.autosave(to: store)
    XCTAssertEqual(try files.read(files.url(for: document.id)).content.name, "最新の編集")
    XCTAssertFalse(model.dirty)
  }

  func testAutosaveSkipsUnchangedContentAndReportsWriteFailure() async throws {
    let model = try EditorModel(document: makeDocument())
    let unavailableStore = WallStore()
    let original = model.document
    try await model.autosave(to: unavailableStore)
    XCTAssertEqual(model.document, original)
    model.change { $0.name = "保存に失敗する編集" }
    do {
      try await model.autosave(to: unavailableStore)
      XCTFail("Autosave must report write failures")
    } catch {
      XCTAssertEqual((error as NSError).domain, NSCocoaErrorDomain)
    }
    XCTAssertTrue(model.dirty)
    XCTAssertEqual(model.document, original)
    XCTAssertEqual(model.savedContent, original.content)
    XCTAssertTrue(model.canUndo)
  }

  func testImmediateSaveFlushesPendingAutosaveWithoutWritingTwice() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { removeTestDirectory(directory) }
    let store = WallStore()
    await store.load(directory: directory)
    let model = try EditorModel(document: makeDocument())
    model.change { $0.name = "戻る直前の編集" }
    let pending = Task { try await model.autosave(to: store) }
    await Task.yield()
    try await model.save(to: store)
    let saved = model.document
    try await pending.value
    XCTAssertEqual(model.document, saved)
    XCTAssertFalse(model.dirty)
    let files = try WallFiles(directory: directory)
    XCTAssertEqual(try files.read(files.url(for: saved.id)), saved)
  }

  func testRouteNumberIndexFollowsRouteOrderNotHoldOrder() {
    let first = UUID()
    let second = UUID()
    XCTAssertEqual(SceneRenderer.routeNumbers(for: [second, first]), [second: 1, first: 2])
    XCTAssertEqual(SceneRenderer.routeNumbers(for: [first]), [first: 1])
    XCTAssertTrue(SceneRenderer.routeNumbers(for: []).isEmpty)
  }

  func testRouteNumberSizeDefaultsAndAffectsRendering() throws {
    var document = try makeDocument()
    XCTAssertEqual(document.content.effectiveRouteNumberSize, 13)
    let legacyData = try JSONEncoder().encode(document)
    let restored = try JSONDecoder().decode(WallDocument.self, from: legacyData)
    XCTAssertEqual(restored.content.effectiveRouteNumberSize, 13)

    let hold = Hold(position: WallPoint(x: 0.5, y: 0.5))
    document.content.holds = [hold]
    document.content.route = [hold.id]
    let small = try XCTUnwrap(
      SceneRenderer.render(image: image(), content: document.content).pngData())
    document.content.routeNumberSize = 40
    let large = try XCTUnwrap(
      SceneRenderer.render(image: image(), content: document.content).pngData())
    XCTAssertNotEqual(small, large)
  }

  func testEditorToolListContainsOnlyAvailableTools() {
    XCTAssertEqual(EditorTool.allCases, [.pan, .hold, .stamp, .text, .eraser])
    XCTAssertEqual(
      WallStampKind.allCases.map(\.title),
      [
        "二段", "初段", "1級", "2級", "3級", "4級", "5級", "6級",
        "Any\nFeet", "カンテ\nあり", "SS", "🍄", "→",
        "スタート", "ゴール", "核心", "Start", "Goal", "Crux", "がんば！", "Fight!",
        "一撃!?", "オンサイト!!", "ナイス!",
      ])
    XCTAssertGreaterThan(Set(WallStampKind.allCases.map(\.design)).count, 4)
    XCTAssertEqual(WallStampKind.japaneseCrux.design, .flameFrame)
    XCTAssertEqual(WallStampKind.englishCrux.design, .flameFrame)
    XCTAssertTrue(WallStampKind.englishAnyFeet.title.contains("\n"))
    XCTAssertTrue(WallStampKind.japaneseKante.title.contains("\n"))
    XCTAssertEqual(WallStampKind.englishSeparateStart.accessibilityLabel, "セパレートスタート")
  }

  func testTwoLineStampPreviewsRender() {
    let anyFeet = SceneRenderer.stampPreviewImage(for: .englishAnyFeet)
    let kante = SceneRenderer.stampPreviewImage(for: .japaneseKante)

    XCTAssertGreaterThan(anyFeet.size.width, 0)
    XCTAssertGreaterThan(anyFeet.size.height, 0)
    XCTAssertGreaterThan(kante.size.width, 0)
    XCTAssertGreaterThan(kante.size.height, 0)
  }

  func testFramedStampsUseHeavySystemFont() {
    for kind in WallStampKind.allCases where kind.design != .none {
      let font = SceneRenderer.stampFont(for: kind, height: 56)
      XCTAssertEqual(font, UIFont.systemFont(ofSize: font.pointSize, weight: .heavy))
    }
  }

  func testArrowStampPreviewIsUnenclosed() {
    let arrow = SceneRenderer.stampPreviewImage(for: .arrow)
    let start = SceneRenderer.stampPreviewImage(for: .japaneseStart)
    XCTAssertLessThan(arrow.size.width, arrow.size.height)
    XCTAssertGreaterThan(start.size.width, start.size.height)
  }

  func testCruxStampPreviewUsesFlameSilhouette() {
    let crux = SceneRenderer.stampPreviewImage(for: .japaneseCrux)
    XCTAssertGreaterThan(crux.size.width, crux.size.height)
  }

  func testStampToolPlacesSelectsAndErasesStamps() throws {
    let model = try EditorModel(document: makeDocument())
    model.tool = .stamp
    model.selectedStampKind = .englishCrux
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    let tap = SimulatedTap()
    tap.testLocation = CGPoint(x: 260, y: 320)

    canvas.perform(NSSelectorFromString("tapped:"), with: tap)
    let stamp = try XCTUnwrap(model.content.stamps?.first)
    XCTAssertEqual(stamp.kind, .englishCrux)
    XCTAssertEqual(stamp.position, WallPoint(x: 260.0 / 600, y: 320.0 / 800))
    XCTAssertEqual(model.selection, .stamp(stamp.id))

    canvas.perform(NSSelectorFromString("tapped:"), with: tap)
    XCTAssertEqual(model.content.stamps?.count, 1)
    XCTAssertEqual(model.selection, .stamp(stamp.id))

    model.tool = .eraser
    canvas.perform(NSSelectorFromString("tapped:"), with: tap)
    XCTAssertTrue(model.content.stamps?.isEmpty == true)
    model.undo()
    XCTAssertEqual(model.content.stamps, [stamp])
  }

  func testHoldToolSwitchesToTextAndStampsOnDragButNotTap() throws {
    let textPosition = WallPoint(x: 0.25, y: 0.25)
    let holdPosition = WallPoint(x: 0.5, y: 0.5)
    let stampPosition = WallPoint(x: 0.75, y: 0.75)
    var document = try makeDocument()
    let text = WallText(position: textPosition, text: "選択")
    let hold = Hold(position: holdPosition, radiusX: 0.05, radiusY: 0.05)
    let stamp = WallStamp(position: stampPosition, kind: .japaneseStart)
    document.content.texts = [text]
    document.content.holds = [hold]
    document.content.stamps = [stamp]

    let model = try EditorModel(document: document)
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.layoutIfNeeded()
    let imageFrame = CanvasViewport().imageRect(in: canvas.bounds, imageSize: model.image.size)
    let targets: [(WallPoint, EditorSelection, EditorTool)] = [
      (textPosition, .text(text.id), .text),
      (stampPosition, .stamp(stamp.id), .stamp),
    ]
    for inputMode: CanvasInputMode in [.tap, .drag] {
      model.inputMode = inputMode
      for (position, selection, tool) in targets {
        model.tool = .hold
        let tap = SimulatedTap()
        tap.testLocation = CanvasViewport.canvasPoint(holdPosition, in: imageFrame)
        canvas.perform(NSSelectorFromString("tapped:"), with: tap)
        XCTAssertEqual(model.selection, .hold(hold.id))

        let point = CanvasViewport.canvasPoint(position, in: imageFrame)
        tap.testLocation = point
        canvas.perform(NSSelectorFromString("tapped:"), with: tap)
        XCTAssertEqual(model.selection, .hold(hold.id))
        XCTAssertEqual(model.tool, .hold)

        let pan = SimulatedPan()
        pan.testLocation = point
        pan.testState = .began
        canvas.perform(NSSelectorFromString("panned:"), with: pan)
        pan.testTranslation = CGPoint(x: 24, y: 16)
        pan.testState = .changed
        canvas.perform(NSSelectorFromString("panned:"), with: pan)
        pan.testState = .ended
        canvas.perform(NSSelectorFromString("panned:"), with: pan)
        XCTAssertEqual(model.selection, selection)
        XCTAssertEqual(model.tool, tool)
        XCTAssertFalse(model.textPrompt)
        let movedPosition =
          if tool == .text {
            model.content.texts.first?.position
          } else {
            model.content.stamps?.first?.position
          }
        XCTAssertEqual(
          movedPosition,
          WallPoint(x: position.x + 24 / imageFrame.width, y: position.y + 16 / imageFrame.height))
        model.undo()
        XCTAssertEqual(model.content, document.content)
      }
    }
  }

  func testDoodleGestureRendersPersistsAndSupportsUndoRedo() throws {
    let model = try EditorModel(document: makeDocument())
    model.tool = .text
    model.isDoodling = true
    model.content.textStyle.color = "#E55050"
    model.content.textStyle.width = 6
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    let gesture = SimulatedPan()

    gesture.testState = .began
    gesture.testLocation = CGPoint(x: 100, y: 200)
    canvas.perform(NSSelectorFromString("panned:"), with: gesture)
    gesture.testState = .changed
    gesture.testLocation = CGPoint(x: 100.5, y: 200.5)
    gesture.testTranslation = CGPoint(x: 0.5, y: 0.5)
    canvas.perform(NSSelectorFromString("panned:"), with: gesture)
    XCTAssertEqual(model.activeDoodle?.points.count, 1)

    gesture.testLocation = CGPoint(x: 200, y: 300)
    gesture.testTranslation = CGPoint(x: 100, y: 100)
    canvas.perform(NSSelectorFromString("panned:"), with: gesture)
    XCTAssertEqual(model.activeDoodle?.points.count, 2)
    XCTAssertNil(model.content.doodles)

    gesture.testState = .ended
    gesture.testLocation = CGPoint(x: 240, y: 320)
    canvas.perform(NSSelectorFromString("panned:"), with: gesture)

    let doodle = try XCTUnwrap(model.content.doodles?.first)
    XCTAssertEqual(doodle.color, "#E55050")
    XCTAssertEqual(
      doodle.points,
      [
        WallPoint(x: 100.0 / 600, y: 200.0 / 800),
        WallPoint(x: 200.0 / 600, y: 300.0 / 800),
        WallPoint(x: 240.0 / 600, y: 320.0 / 800),
      ])
    XCTAssertEqual(
      try JSONDecoder().decode(WallContent.self, from: JSONEncoder().encode(model.content)),
      model.content)
    var legacyContent = try XCTUnwrap(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(model.content)) as? [String: Any])
    legacyContent.removeValue(forKey: "doodles")
    let restoredLegacyContent = try JSONDecoder().decode(
      WallContent.self, from: JSONSerialization.data(withJSONObject: legacyContent))
    XCTAssertNil(restoredLegacyContent.doodles)
    XCTAssertNotEqual(
      SceneRenderer.render(image: image(), content: model.content).pngData(),
      image().pngData())
    XCTAssertEqual(model.history.past.count, 1)

    model.undo()
    XCTAssertNil(model.content.doodles)
    model.redo()
    XCTAssertEqual(model.content.doodles, [doodle])

    model.tool = .eraser
    let tap = SimulatedTap()
    tap.testLocation = CGPoint(x: 500, y: 700)
    canvas.perform(NSSelectorFromString("tapped:"), with: tap)
    XCTAssertEqual(model.content.doodles, [doodle])

    tap.testLocation = CGPoint(x: 200, y: 300)
    canvas.perform(NSSelectorFromString("tapped:"), with: tap)
    XCTAssertTrue(model.content.doodles?.isEmpty == true)
    model.undo()
    XCTAssertEqual(model.content.doodles, [doodle])
  }

  func testDrawingDoodleSegmentsMatchesRedrawingTheWholeDoodle() throws {
    let model = try EditorModel(document: makeDocument())
    model.tool = .text
    model.isDoodling = true
    model.content.textStyle.color = "#E55050"
    model.content.textStyle.width = 12
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.layoutIfNeeded()
    let overlay = try XCTUnwrap(
      canvas.subviews.last { !($0 is UIControl) && $0.bounds.size == canvas.bounds.size })
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    func snapshot() -> UIImage {
      UIGraphicsImageRenderer(size: canvas.bounds.size, format: format).image {
        overlay.layer.render(in: $0.cgContext)
      }
    }

    let gesture = SimulatedPan()
    gesture.testState = .began
    gesture.testLocation = CGPoint(x: 500, y: 400)
    canvas.perform(NSSelectorFromString("panned:"), with: gesture)
    overlay.layer.displayIfNeeded()
    gesture.testState = .changed
    // The loops cross themselves, so earlier segments run through later redrawn areas.
    for step in 1...120 {
      let angle = Double(step) * .pi / 20
      let radius = 200 - Double(step)
      gesture.testLocation = CGPoint(
        x: 300 + cos(angle) * radius, y: 400 + sin(angle * 2) * radius)
      canvas.perform(NSSelectorFromString("panned:"), with: gesture)
      overlay.layer.displayIfNeeded()
    }
    let incremental = snapshot()
    overlay.setNeedsDisplay()
    overlay.layer.displayIfNeeded()
    let whole = snapshot()
    XCTAssertNotEqual(
      whole.pngData(),
      UIGraphicsImageRenderer(
        size: canvas.bounds.size, format: format
      ).image { _ in }.pngData())
    let differences = zip(try rgba(incremental), try rgba(whole)).map { abs(Int($0) - Int($1)) }
    // Antialiasing can round differently, but no part of the line may be missing.
    XCTAssertLessThanOrEqual(try XCTUnwrap(differences.max()), 4)
  }

  func testStampPinchSizePersistsRendersAndSupportsUndoRedo() throws {
    let document = try makeDocument()
    let model = try EditorModel(document: document)
    model.selectedStampKind = .japaneseFight
    model.addStamp(at: WallPoint(x: 0.5, y: 0.5))
    let stamp = try XCTUnwrap(model.selectedStamp)
    XCTAssertEqual(stamp.size, WallContent.defaultStampSize)

    let small = try XCTUnwrap(
      SceneRenderer.render(image: image(), content: model.content).pngData())
    let original = model.content
    model.beginGesture()
    model.resizeSelection(x: 5, y: 5, from: original)
    model.endGesture()
    XCTAssertEqual(model.content.stamps?.first?.size, 240)
    let large = try XCTUnwrap(
      SceneRenderer.render(image: image(), content: model.content).pngData())
    XCTAssertNotEqual(small, large)

    model.undo()
    XCTAssertEqual(model.content.stamps?.first?.size, WallContent.defaultStampSize)
    model.redo()
    XCTAssertEqual(model.content.stamps?.first?.size, 240)

    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = try WallFiles(directory: directory)
    defer { removeTestDirectory(directory) }
    var saved = document
    saved.content = model.content
    try files.save(saved)
    XCTAssertEqual(try files.read(files.url(for: saved.id)).content, model.content)
  }

  func testSelectedStampOffersVoiceOverRotationActions() throws {
    let model = try EditorModel(document: makeDocument())
    model.tool = .stamp
    model.addStamp(at: WallPoint(x: 0.5, y: 0.5))
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.refresh()
    XCTAssertEqual(
      canvas.accessibilityCustomActions?.map(\.name),
      ["90度時計回りに回転", "90度反時計回りに回転"])
  }

  func testTwoFingerRotationSnapsHorizontallyAndCombinesWithPinch() throws {
    let model = try EditorModel(document: makeDocument())
    model.tool = .stamp
    model.addStamp(at: WallPoint(x: 0.5, y: 0.5))
    let stamp = try XCTUnwrap(model.selectedStamp)
    let historyCount = model.history.past.count
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.refresh()
    let frame = SceneRenderer.stampDrawingRect(stamp, size: canvas.bounds.size)
    let center = CGPoint(x: frame.midX, y: frame.midY)

    let pinch = SimulatedPinch()
    pinch.testLocation = center
    let rotation = SimulatedRotation()
    rotation.testLocation = center
    XCTAssertTrue(canvas.gestureRecognizer(pinch, shouldRecognizeSimultaneouslyWith: rotation))

    pinch.testState = .began
    canvas.perform(NSSelectorFromString("pinched:"), with: pinch)
    rotation.testState = .began
    canvas.perform(NSSelectorFromString("rotated:"), with: rotation)
    rotation.testRotation = 176 * .pi / 180
    rotation.testState = .changed
    canvas.perform(NSSelectorFromString("rotated:"), with: rotation)
    XCTAssertEqual(model.canvasContent.stamps?.first?.effectiveRotation ?? 0, 180, accuracy: 0.01)

    rotation.testState = .ended
    canvas.perform(NSSelectorFromString("rotated:"), with: rotation)
    XCTAssertEqual(model.content.stamps?.first?.effectiveRotation, 0)
    pinch.testScale = 1.5
    pinch.testState = .changed
    canvas.perform(NSSelectorFromString("pinched:"), with: pinch)
    XCTAssertEqual(model.canvasContent.stamps?.first?.size ?? 0, 84, accuracy: 0.01)
    pinch.testState = .ended
    canvas.perform(NSSelectorFromString("pinched:"), with: pinch)
    XCTAssertEqual(model.content.stamps?.first?.effectiveRotation ?? 0, 180, accuracy: 0.01)
    XCTAssertEqual(model.content.stamps?.first?.size ?? 0, 84, accuracy: 0.01)
    XCTAssertEqual(model.history.past.count, historyCount + 1)
    model.undo()
    XCTAssertEqual(model.content.stamps?.first?.effectiveRotation, 0)
    XCTAssertEqual(model.content.stamps?.first?.size, WallContent.defaultStampSize)
  }

  func testHoldsTextsAndStampsRotateRenderAndRoundTrip() throws {
    var document = try makeDocument()
    let hold = Hold(
      position: WallPoint(x: 0.2, y: 0.3), radiusX: 0.1, radiusY: 0.04, shape: .rectangle)
    let text = WallText(position: WallPoint(x: 0.5, y: 0.5), text: "Pinto")
    let stamp = WallStamp(
      position: WallPoint(x: 0.8, y: 0.7), kind: .arrow, size: 72)
    document.content.holds = [hold]
    document.content.texts = [text]
    document.content.stamps = [stamp]
    let model = try EditorModel(document: document)

    let originalImage = SceneRenderer.render(image: image(), content: model.content)
    let selections: [(EditorSelection, Double)] = [
      (.hold(hold.id), 35),
      (.text(text.id), -25),
      (.stamp(stamp.id), 90),
    ]
    for (selection, degrees) in selections {
      model.selection = selection
      let original = model.content
      model.beginGesture()
      model.rotateSelection(by: degrees, from: original)
      XCTAssertNotEqual(model.canvasContent, original)
      model.endGesture()
      XCTAssertNotEqual(
        SceneRenderer.render(image: image(), content: model.content).pngData(),
        originalImage.pngData())
      model.undo()
      XCTAssertEqual(model.content, original)
      model.redo()
    }

    let encoded = try JSONEncoder().encode(model.content)
    XCTAssertEqual(try JSONDecoder().decode(WallContent.self, from: encoded), model.content)
  }

  func testLegacyAnnotationsDecodeWithoutRotationFields() throws {
    var document = try makeDocument()
    document.content.holds = [Hold(position: WallPoint(x: 0.2, y: 0.3))]
    document.content.texts = [
      WallText(position: WallPoint(x: 0.5, y: 0.5), text: "Old")
    ]
    document.content.stamps = [
      WallStamp(position: WallPoint(x: 0.8, y: 0.7), kind: .japaneseStart)
    ]
    let encoded = try JSONEncoder().encode(document)
    var root = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    var content = try XCTUnwrap(root["content"] as? [String: Any])
    for key in ["holds", "texts", "stamps"] {
      let annotations = try XCTUnwrap(content[key] as? [[String: Any]])
      content[key] = annotations.map { annotation in
        var annotation = annotation
        annotation.removeValue(forKey: "rotation")
        return annotation
      }
    }
    root["content"] = content

    let legacyData = try JSONSerialization.data(withJSONObject: root)
    let restored = try JSONDecoder().decode(WallDocument.self, from: legacyData)
    XCTAssertEqual(restored.content.holds.first?.effectiveRotation, 0)
    XCTAssertEqual(restored.content.texts.first?.effectiveRotation, 0)
    XCTAssertEqual(restored.content.stamps?.first?.effectiveRotation, 0)
  }

  func testExcludedSelectedStampDoesNotChangeStaticAnnotationRendering() throws {
    let selected = WallStamp(
      position: WallPoint(x: 0.3, y: 0.4), kind: .japaneseStart, size: 56)
    let other = WallStamp(
      position: WallPoint(x: 0.7, y: 0.6), kind: .englishGoal, size: 72)
    var content = WallContent(name: "テスト壁")
    content.stamps = [selected, other]
    let changedContent = {
      var changed = content
      changed.stamps?[0].position = WallPoint(x: 0.5, y: 0.5)
      changed.stamps?[0].size = 180
      return changed
    }()

    func renderAnnotations(_ content: WallContent) throws -> Data {
      let size = CGSize(width: 600, height: 800)
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      let renderedImage = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
        SceneRenderer.drawAnnotations(
          content: content, size: size, context: renderer.cgContext,
          excludingStampID: selected.id)
      }
      return try XCTUnwrap(renderedImage.pngData())
    }

    XCTAssertEqual(try renderAnnotations(content), try renderAnnotations(changedContent))
    var withoutStamps = content
    withoutStamps.stamps = nil
    XCTAssertNotEqual(try renderAnnotations(content), try renderAnnotations(withoutStamps))
  }

  func testStampGestureMovesAndResizesInOneUndoStep() throws {
    let model = try EditorModel(document: makeDocument())
    model.addStamp(at: WallPoint(x: 0.5, y: 0.5))
    let original = model.content
    let historyCount = model.history.past.count

    XCTAssertFalse(model.isSelectionGestureActive)
    model.beginGesture()
    XCTAssertTrue(model.isSelectionGestureActive)
    model.moveSelection(to: WallPoint(x: 0.6, y: 0.6))
    XCTAssertTrue(model.isSelectionGestureActive)
    model.resizeSelection(x: 1.5, y: 1.5, from: original)
    XCTAssertEqual(model.content, original)
    XCTAssertEqual(model.canvasContent.stamps?.first?.position, WallPoint(x: 0.6, y: 0.6))
    XCTAssertEqual(model.canvasContent.stamps?.first?.size, 84)
    model.endGesture()

    XCTAssertEqual(model.history.past.count, historyCount + 1)
    XCTAssertEqual(model.content.stamps?.first?.position, WallPoint(x: 0.6, y: 0.6))
    XCTAssertEqual(model.content.stamps?.first?.size, 84)
    XCTAssertFalse(model.isSelectionGestureActive)
    model.undo()
    XCTAssertEqual(model.content, original)
  }

  func testTextGestureCanResizeToExpandedFontSizeLimit() throws {
    let model = try EditorModel(document: makeDocument())
    model.tool = .text
    model.promptText(at: WallPoint(x: 0.5, y: 0.5))
    model.commitText("サイズ変更")
    model.updateStyle { $0.fontSize = 100 }
    let original = model.content

    model.beginGesture()
    model.resizeSelection(x: 3, y: 3, from: original)

    XCTAssertEqual(
      model.canvasContent.texts.first?.style.fontSize,
      MarkStyle.fontSizeRange.upperBound)
    model.endGesture()
    XCTAssertEqual(model.content.texts.first?.style.fontSize, MarkStyle.fontSizeRange.upperBound)
  }

  func testOlderWallDocumentsDecodeWithoutStampFields() throws {
    var document = try makeDocument()
    document.content.stamps = [
      WallStamp(position: WallPoint(x: 0.5, y: 0.5), kind: .englishStart, size: 72)
    ]
    let encoded = try JSONEncoder().encode(document)
    var root = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    var content = try XCTUnwrap(root["content"] as? [String: Any])
    content.removeValue(forKey: "stamps")
    root["content"] = content

    let legacyData = try JSONSerialization.data(withJSONObject: root)
    let restored = try JSONDecoder().decode(WallDocument.self, from: legacyData)
    XCTAssertNil(restored.content.stamps)
  }

  func testRouteNumberColorDefaultsToHoldColorAndRendersIndependently() throws {
    var document = try makeDocument()
    let restored = try JSONDecoder().decode(WallDocument.self, from: JSONEncoder().encode(document))
    XCTAssertNil(restored.content.routeNumberColor)
    let hold = Hold(
      position: WallPoint(x: 0.5, y: 0.5),
      style: MarkStyle(color: "#2589C7"))
    document.content.holds = [hold]
    document.content.route = [hold.id]
    document.content.routeNumberSize = 40
    let legacy = SceneRenderer.render(image: image(), content: document.content)
    document.content.routeNumberColor = hold.style.color
    XCTAssertEqual(
      SceneRenderer.render(image: image(), content: document.content).pngData(), legacy.pngData())
    document.content.routeNumberColor = "#E55050"
    let colored = SceneRenderer.render(image: image(), content: document.content)
    XCTAssertNotEqual(colored.pngData(), legacy.pngData())
    var hasRedNumber = false
    for positionY in 380..<420 {
      for positionX in 290..<310 {
        let color = pixel(colored, x: positionX, y: positionY)
        if color.count == 4 && color[0] > 200 && color[1] < 120 && color[2] < 120 {
          hasRedNumber = true
        }
      }
    }
    XCTAssertTrue(hasRedNumber)
    XCTAssertEqual(document.content.holds, [hold])
  }

  func testPreviousColorIsPreservedUntilChanged() throws {
    var document = try makeDocument()
    document.content.holdStyle.color = "#F24040"
    let restored = try JSONDecoder().decode(WallDocument.self, from: JSONEncoder().encode(document))
    let model = try EditorModel(document: restored)

    XCTAssertEqual(model.activeStyle.color, "#F24040")
    model.updateStyle { $0.color = WallCatalog.colors[2] }
    XCTAssertEqual(model.activeStyle.color, "#FF1744")
    model.undo()
    XCTAssertEqual(model.activeStyle.color, "#F24040")
  }

  func testRouteNumberColorPersistsAndSupportsUndoRedo() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = try WallFiles(directory: directory)
    defer { removeTestDirectory(directory) }
    let document = try makeDocument()
    let model = try EditorModel(document: document)
    for color in WallCatalog.colors {
      model.change { $0.routeNumberColor = color }
      XCTAssertTrue(model.dirty)
      var saved = document
      saved.content = model.content
      try files.save(saved)
      XCTAssertEqual(try files.read(files.url(for: saved.id)).content.routeNumberColor, color)
      model.undo()
      XCTAssertEqual(model.content, document.content)
      model.redo()
      XCTAssertEqual(model.content.routeNumberColor, color)
      model.change { $0.routeNumberColor = nil }
      saved.content = model.content
      try files.save(saved)
      XCTAssertNil(try files.read(files.url(for: saved.id)).content.routeNumberColor)
    }
  }

  func testRouteNumberColorRejectsInvalidSavedColors() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = try WallFiles(directory: directory)
    defer { removeTestDirectory(directory) }
    var document = try makeDocument()
    for color in ["", "red", "#123", "#GGGGGG", "#12345678"] {
      document.content.routeNumberColor = color
      try files.save(document)
      XCTAssertThrowsError(try files.read(files.url(for: document.id)))
    }
  }

  func testRouteNumberSizeChangesPersistAndSupportUndoRedo() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = try WallFiles(directory: directory)
    defer { removeTestDirectory(directory) }
    for size in [6.0, 13.0, 60.0] {
      let document = try makeDocument()
      let model = try EditorModel(document: document)
      model.change { $0.routeNumberSize = size }
      var expected = document.content
      expected.routeNumberSize = size
      XCTAssertEqual(model.content, expected)
      XCTAssertEqual(model.content.effectiveRouteNumberSize, size)
      XCTAssertTrue(model.dirty)

      var saved = document
      saved.content = model.content
      try files.save(saved)
      XCTAssertEqual(try files.read(files.url(for: saved.id)).content, expected)

      model.undo()
      XCTAssertEqual(model.content, document.content)
      XCTAssertEqual(model.content.effectiveRouteNumberSize, 13)
      XCTAssertFalse(model.dirty)
      model.redo()
      XCTAssertEqual(model.content, expected)
    }
  }

  func testSliderResetsOnlyTheEditedValueToItsToolDefault() throws {
    let model = try EditorModel(document: makeDocument())
    model.updateStyle {
      $0.width = 12
      $0.outlineWidth = 6
    }
    let holdBeforeReset = model.content
    model.resetStyleValue(\.width)
    XCTAssertEqual(model.activeStyle.width, 8)
    XCTAssertEqual(model.activeStyle.outlineWidth, 6)
    model.undo()
    XCTAssertEqual(model.content, holdBeforeReset)

    model.tool = .text
    model.updateStyle {
      $0.fontSize = 100
      $0.outlineWidth = 6
      $0.isBold = true
    }
    model.resetStyleValue(\.fontSize)
    model.resetStyleValue(\.outlineWidth)
    XCTAssertEqual(model.activeStyle.fontSize, 40)
    XCTAssertEqual(model.activeStyle.outlineWidth, 0)
    XCTAssertTrue(model.activeStyle.isBold)
  }

  func testSliderDragIsOneUndoStepSeparateFromOtherEdits() throws {
    let model = try EditorModel(document: makeDocument())
    let slider = ResettableSliderControl(frame: CGRect(x: 0, y: 0, width: 240, height: 32))
    slider.maximumValue = 20
    slider.onValueChange = { value in model.updateStyle { $0.width = value } }
    slider.onEditingChanged = { $0 ? model.beginSliderEdit() : model.endSliderEdit() }
    func drag(_ values: [Float], during action: () -> Void = {}) {
      slider.sendActions(for: .touchDown)
      for (index, value) in values.enumerated() {
        if index == values.count - 1 { action() }
        slider.value = value
        slider.sendActions(for: .valueChanged)
      }
      slider.sendActions(for: .touchUpInside)
    }
    let original = model.content

    drag([9, 12, 16])
    XCTAssertEqual(model.activeStyle.width, 16)
    XCTAssertEqual(model.history.past, [original])
    drag([10, 5])
    XCTAssertEqual(model.history.past.count, 2)
    model.undo()
    XCTAssertEqual(model.activeStyle.width, 16)
    model.undo()
    XCTAssertEqual(model.content, original)

    drag([9, 8])
    XCTAssertFalse(model.canUndo, "Returning to the first value leaves nothing to undo")

    drag([9, 12]) { model.change { $0.name = "途中の編集" } }
    XCTAssertEqual(model.history.past.count, 3)
    model.undo()
    XCTAssertEqual(model.activeStyle.width, 9)
    XCTAssertEqual(model.content.name, "途中の編集")
  }

  func testUnchangedStyleDoesNotRefreshTheEditor() throws {
    let model = try EditorModel(document: makeDocument())
    var refreshes = 0
    let observation = model.objectWillChange.sink { refreshes += 1 }
    defer { observation.cancel() }
    model.updateStyle { $0.width = MarkStyle().width }
    XCTAssertEqual(refreshes, 0)

    // The draft's size can change while the saved text style stays the same.
    model.tool = .text
    model.promptText(at: WallPoint(x: 0.5, y: 0.5), fontSize: 60)
    refreshes = 0
    model.updateStyle { $0.fontSize = MarkStyle().fontSize }
    XCTAssertEqual(model.activeStyle.fontSize, MarkStyle().fontSize)
    XCTAssertGreaterThan(refreshes, 0)
  }

  func testSliderDoubleTapTargetsCurrentThumbAndNormalChangesDoNotReset() async throws {
    let view = ResettableSliderView(frame: CGRect(x: 0, y: 0, width: 240, height: 32))
    let slider = view.slider
    slider.maximumValue = 20
    let tap = try XCTUnwrap(
      view.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer }
        .first { $0.delegate === view })
    XCTAssertEqual(tap.numberOfTapsRequired, 2)
    XCTAssertTrue(tap.cancelsTouchesInView)

    func thumbCenter() -> CGPoint {
      let thumb = slider.thumbRect(
        forBounds: slider.bounds, trackRect: slider.trackRect(forBounds: slider.bounds),
        value: slider.value)
      return CGPoint(x: thumb.midX, y: thumb.midY)
    }

    slider.value = 3
    let initialPosition = thumbCenter()
    XCTAssertTrue(slider.thumbContains(initialPosition))
    var changedValue: Double?
    slider.onValueChange = { changedValue = $0 }
    var resets = 0
    let reset = expectation(description: "Double tap resets the slider")
    slider.onReset = {
      resets += 1
      slider.value = 3
      reset.fulfill()
    }
    slider.value = 16.4
    slider.sendActions(for: .valueChanged)
    XCTAssertEqual(changedValue, 16)
    XCTAssertEqual(resets, 0)
    XCTAssertTrue(slider.thumbContains(thumbCenter()))
    XCTAssertFalse(slider.thumbContains(initialPosition))
    view.perform(NSSelectorFromString("resetFromDoubleTap"))
    await fulfillment(of: [reset], timeout: 1)
    XCTAssertEqual(resets, 1)
    XCTAssertEqual(slider.value, 3)
    XCTAssertTrue(slider.thumbContains(initialPosition))
    slider.onReset = nil
  }

  func testRouteNumberVisibilityDefaultsAndPersists() throws {
    var document = try makeDocument()
    let legacy = try JSONEncoder().encode(document)
    let restored = try JSONDecoder().decode(WallDocument.self, from: legacy)
    XCTAssertNil(restored.content.showRouteNumbers)
    XCTAssertTrue(restored.content.effectiveShowRouteNumbers)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = try WallFiles(directory: directory)
    defer { removeTestDirectory(directory) }
    for visible in [false, true] {
      document.content.showRouteNumbers = visible
      try files.save(document)
      XCTAssertEqual(
        try files.read(files.url(for: document.id)).content.effectiveShowRouteNumbers, visible)
    }
  }

  func testRouteLinesAndNumbersRenderIndependently() {
    var content = WallContent(name: "ルート表示")
    let first = Hold(position: WallPoint(x: 0.25, y: 0.5))
    let second = Hold(position: WallPoint(x: 0.75, y: 0.5))
    content.holds = [first, second]
    content.route = [first.id, second.id]
    content.lineStyle = MarkStyle(color: "#E55050", width: 2, outlineWidth: 0)
    for lines in [false, true] {
      for numbers in [false, true] {
        content.showLines = lines
        content.showRouteNumbers = numbers
        let output = SceneRenderer.render(image: image(), content: content)
        XCTAssertEqual(pixel(output, x: 300, y: 400) == [255, 255, 255, 255], !lines)
        var hasNumberInk = false
        for y in 390..<398 {
          for x in 145..<155 {
            let rgba = pixel(output, x: x, y: y)
            if rgba.count == 4 && rgba[0] < 128 { hasNumberInk = true }
          }
        }
        XCTAssertEqual(hasNumberInk, numbers)
        XCTAssertEqual(content.route, [first.id, second.id])
      }
    }
  }

  func testRouteNumberVisibilityIsUndoable() throws {
    let model = try EditorModel(document: makeDocument())
    let original = model.content
    model.change { $0.showRouteNumbers = !$0.effectiveShowRouteNumbers }
    XCTAssertFalse(model.content.effectiveShowRouteNumbers)
    XCTAssertTrue(model.content.showLines)
    model.undo()
    XCTAssertEqual(model.content, original)
    model.redo()
    XCTAssertFalse(model.content.effectiveShowRouteNumbers)
  }

  func testRemovingHoldAlsoRemovesItFromSavedRoute() {
    let first = Hold(position: WallPoint(x: 0.2, y: 0.3))
    let second = Hold(position: WallPoint(x: 0.6, y: 0.7))
    var content = WallContent(name: "壁")
    content.holds = [first, second]
    content.route = [first.id, second.id]
    content.removeHold(first.id)
    XCTAssertEqual(content.holds.map(\.id), [second.id])
    XCTAssertEqual(content.route, [second.id])
  }

  func testHistorySupportsRedoBranchingAndBoundedMemory() {
    var history = EditHistory<Int>()
    history.record(0, replacing: 1)
    history.record(1, replacing: 1)
    XCTAssertEqual(history.past, [0])
    XCTAssertEqual(history.undo(1), 0)
    XCTAssertEqual(history.redo(0), 1)
    XCTAssertEqual(history.undo(1), 0)
    history.record(0, replacing: 2)
    XCTAssertNil(history.redo(2))
    for value in 2..<150 { history.record(value, replacing: value + 1) }
    XCTAssertEqual(history.past.count, 100)
  }

  func testFileSaveReloadUpdateAndDelete() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = try WallFiles(directory: directory)
    defer { removeTestDirectory(directory) }
    var wall = try makeDocument()
    try files.save(wall)
    XCTAssertEqual(try files.list().count, 1)
    XCTAssertEqual(try files.read(files.url(for: wall.id)), wall)
    let photoURL = files.photoURL(for: wall.id)
    let sentinel = Date(timeIntervalSince1970: 1000)
    try FileManager.default.setAttributes(
      [.modificationDate: sentinel], ofItemAtPath: photoURL.path)
    wall.content.name = "更新済み"
    try files.save(wall)
    XCTAssertEqual(try files.list().count, 1)
    XCTAssertEqual(try files.read(files.url(for: wall.id)).content.name, "更新済み")
    XCTAssertEqual(
      try photoURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
      sentinel)
    try files.delete(wall.id)
    XCTAssertTrue(try files.list().isEmpty)
    XCTAssertFalse(FileManager.default.fileExists(atPath: photoURL.path))
  }

  func testHEIFImportCanBeEditedSavedAndReopened() async throws {
    let original = image(size: CGSize(width: 1200, height: 900))
    for orientation in [1, 6, 8] {
      let encoded = NSMutableData()
      let destination = try XCTUnwrap(
        CGImageDestinationCreateWithData(encoded, UTType.heic.identifier as CFString, 1, nil))
      CGImageDestinationAddImage(
        destination, try XCTUnwrap(original.cgImage),
        [kCGImagePropertyOrientation: orientation] as CFDictionary)
      XCTAssertTrue(CGImageDestinationFinalize(destination))
      let imported = try await WallImageWorker.shared.registrationImages(data: encoded as Data)
      let normalized = try await WallImageWorker.shared.normalize(imported.original)
      let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
        UUID().uuidString)
      defer { removeTestDirectory(directory) }
      let store = WallStore()
      await store.load(directory: directory)
      let document = WallDocument(imageData: normalized, content: WallContent(name: "HEIF"))
      try await store.save(document)
      let reopened = try await store.document(for: document.id)
      let model = try EditorModel(document: reopened)
      await model.addHold(at: WallPoint(x: 0.4, y: 0.4))
      model.tool = .stamp
      model.addStamp(at: WallPoint(x: 0.5, y: 0.6))
      model.inputMode = .drag
      model.selectedStampKind = .arrow
      let canvas = CanvasView(model: model)
      let canvasSize = CGSize(
        width: model.image.size.width / 2, height: model.image.size.height / 2)
      canvas.frame = CGRect(origin: .zero, size: canvasSize)
      canvas.layoutIfNeeded()
      dragCanvas(
        canvas, from: CGPoint(x: canvasSize.width * 0.05, y: canvasSize.height * 0.05),
        to: CGPoint(x: canvasSize.width * 0.95, y: canvasSize.height * 0.95))
      XCTAssertEqual(model.content.stamps?.count, 2)
      XCTAssertLessThanOrEqual(try XCTUnwrap(model.content.stamps?.last).size, 240)
      model.tool = .text
      model.selection = nil
      model.promptText(at: WallPoint(x: 0.2, y: 0.8))
      model.commitText("HEIF の課題")
      try await model.save(to: store)
      let restored = try await store.document(for: document.id)
      XCTAssertEqual(restored.content, model.content)
      XCTAssertEqual(restored.imageData, normalized)
      let reloadedStore = WallStore()
      await reloadedStore.load(directory: directory)
      XCTAssertNil(reloadedStore.errorMessage)
      let restoredAfterReload = try await reloadedStore.document(for: document.id)
      XCTAssertEqual(restoredAfterReload, restored)
    }
  }

  func testLegacyWallMigratesWithoutChangingImageOrEdits() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { removeTestDirectory(directory) }
    let files = try WallFiles(directory: directory)
    var wall = try makeDocument()
    wall.content.name = "旧形式の課題"
    let url = files.url(for: wall.id)
    try JSONEncoder().encode(wall).write(to: url)
    let store = WallStore()

    await store.load(directory: directory)

    XCTAssertEqual(store.walls, [wall.metadata])
    let restored = try await store.document(for: wall.id)
    XCTAssertEqual(restored, wall)
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
    XCTAssertNil(json?["imageData"])
  }

  func testPreviouslyDrawnStampSizesReloadWithoutChangingSavedData() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = try WallFiles(directory: directory)
    defer { removeTestDirectory(directory) }
    var wall = try makeDocument()
    wall.content.stamps = [
      WallStamp(position: WallPoint(x: 0.5, y: 0.5), kind: .arrow, size: 540),
      WallStamp(position: WallPoint(x: 0.2, y: 0.3), kind: .englishStart, size: 12),
    ]
    try files.save(wall)
    let url = files.url(for: wall.id)
    let savedData = try Data(contentsOf: url)
    XCTAssertEqual(try files.read(url), wall)
    XCTAssertEqual(try Data(contentsOf: url), savedData)
  }

  func testStoreDeletesOnlySelectedWalls() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { removeTestDirectory(directory) }
    let store = WallStore()
    await store.load(directory: directory)
    let first = try makeDocument()
    let second = try makeDocument()
    let unselected = try makeDocument()
    for wall in [first, second, unselected] { try await store.save(wall) }

    await store.delete([first.id, second.id])

    XCTAssertEqual(store.walls, [unselected.metadata])
    XCTAssertNil(store.errorMessage)
    await store.load(directory: directory)
    XCTAssertEqual(store.walls, [unselected.metadata])
  }

  func testStoreReportsFailedDeletionWithoutBlockingOtherSelectedWalls() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { removeTestDirectory(directory) }
    let store = WallStore()
    await store.load(directory: directory)
    let saved = try makeDocument()
    var missingFile = try makeDocument()
    missingFile.content.name = "削除できなかった壁"
    try await store.save(saved)
    try await store.save(missingFile)
    let files = try WallFiles(directory: directory)
    try files.delete(missingFile.id)

    await store.delete([saved.id, missingFile.id])

    XCTAssertEqual(store.walls, [missingFile.metadata])
    XCTAssertTrue(try files.list().isEmpty)
    XCTAssertTrue(try XCTUnwrap(store.errorMessage).contains(missingFile.content.name))
  }

  func testCorruptAndUnsupportedDocumentsAreNotOverwritten() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = try WallFiles(directory: directory)
    defer { removeTestDirectory(directory) }
    var wall = try makeDocument()
    wall.version = 2
    try files.save(wall)
    XCTAssertThrowsError(try files.read(files.url(for: wall.id)))
    let corrupt = Data("invalid json".utf8)
    try corrupt.write(to: files.url(for: wall.id))
    XCTAssertThrowsError(try files.read(files.url(for: wall.id)))
    XCTAssertEqual(try Data(contentsOf: files.url(for: wall.id)), corrupt)
  }

  func testInvalidRouteAndStyleAreRejected() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = try WallFiles(directory: directory)
    defer { removeTestDirectory(directory) }
    var wall = try makeDocument()
    wall.content.route = [UUID()]
    try files.save(wall)
    XCTAssertThrowsError(try files.read(files.url(for: wall.id)))
    wall.content.route = []
    wall.content.routeNumberSize = 61
    try files.save(wall)
    XCTAssertThrowsError(try files.read(files.url(for: wall.id)))
    wall.content.routeNumberSize = nil
    wall.content.stamps = [
      WallStamp(position: WallPoint(x: 0.5, y: 0.5), kind: .arrow, size: 0)
    ]
    try files.save(wall)
    XCTAssertThrowsError(try files.read(files.url(for: wall.id)))
    wall.content.stamps?[0].size = -1
    try files.save(wall)
    XCTAssertThrowsError(try files.read(files.url(for: wall.id)))
    wall.content.stamps = nil
    wall.content.textStyle.fontSize = -1
    try files.save(wall)
    XCTAssertThrowsError(try files.read(files.url(for: wall.id)))
    wall.content.textStyle.fontSize = MarkStyle.fontSizeRange.upperBound
    try files.save(wall)
    XCTAssertNoThrow(try files.read(files.url(for: wall.id)))
    wall.content.textStyle.fontSize = MarkStyle.fontSizeRange.upperBound + 1
    try files.save(wall)
    XCTAssertThrowsError(try files.read(files.url(for: wall.id)))
  }

  func testEditorGestureIsOneUndoStepAndStyleIsUndoable() async throws {
    let model = try EditorModel(document: makeDocument())
    model.content.autoDetectHolds = false
    await model.addHold(at: WallPoint(x: 0.2, y: 0.3))
    let start = model.content
    let count = model.history.past.count
    model.beginGesture()
    for step in 1...10 {
      model.moveSelection(to: WallPoint(x: Double(step) / 10, y: 0.5))
    }
    XCTAssertEqual(model.content, start)
    XCTAssertEqual(model.history.past.count, count)
    XCTAssertEqual(model.canvasContent.holds[0].position.x, 1)
    model.endGesture()
    XCTAssertEqual(model.history.past.count, count + 1)
    model.undo()
    XCTAssertEqual(model.content, start)
    model.redo()
    XCTAssertEqual(model.content.holds[0].position.x, 1)
    let moved = model.content
    model.updateStyle {
      $0.color = "#E55050"
      $0.outlineWidth = 3
    }
    model.undo()
    XCTAssertEqual(model.content, moved)
  }

  func testCancelledGestureRestoresContent() async throws {
    let model = try EditorModel(document: makeDocument())
    model.content.autoDetectHolds = false
    await model.addHold(at: WallPoint(x: 0.3, y: 0.3))
    let start = model.content
    model.beginGesture()
    model.moveSelection(to: WallPoint(x: -1, y: 2))
    XCTAssertEqual(model.canvasContent.holds[0].position, WallPoint(x: 0, y: 1))
    XCTAssertEqual(model.content, start)
    model.cancelGesture()
    XCTAssertEqual(model.content, start)
    XCTAssertEqual(model.canvasContent, start)
  }

  func testHoldHandlesResizeFromFourCornersWithUndoAndRedo() throws {
    for handle in [CanvasView.ResizeHandle.nw, .ne, .se, .sw] {
      for delta in [-10.0, 10.0] {
        var document = try makeDocument()
        let hold = Hold(position: WallPoint(x: 0.5, y: 0.5), radiusX: 0.1, radiusY: 0.1)
        document.content.holds = [hold]
        document.content.allowEllipses = true
        let model = try EditorModel(document: document)
        model.selection = .hold(hold.id)
        let canvas = CanvasView(model: model)
        canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
        let frame = SceneRenderer.holdRect(hold, content: model.content, size: canvas.bounds.size)
        let start = handle.position(in: frame.insetBy(dx: -5, dy: -5))
        XCTAssertEqual(canvas.resizeHandle(at: start), handle)
        XCTAssertNil(canvas.resizeHandle(at: CGPoint(x: frame.midX, y: frame.midY)))
        let gesture = SimulatedPan()
        gesture.testLocation = start
        gesture.testState = .began
        canvas.perform(NSSelectorFromString("panned:"), with: gesture)
        gesture.testState = .changed
        gesture.testTranslation = CGPoint(
          x: handle.direction.x * delta, y: handle.direction.y * delta)
        canvas.perform(NSSelectorFromString("panned:"), with: gesture)
        gesture.testTranslation = CGPoint(
          x: handle.direction.x * delta * 2, y: handle.direction.y * delta * 2)
        canvas.perform(NSSelectorFromString("panned:"), with: gesture)
        gesture.testState = .ended
        canvas.perform(NSSelectorFromString("panned:"), with: gesture)
        let resized = model.content
        XCTAssertEqual(resized.holds[0].position, hold.position)
        XCTAssertEqual(
          resized.holds[0].radiusX,
          hold.radiusX + abs(handle.direction.x) * delta * 2 / 600, accuracy: 0.0001)
        XCTAssertEqual(
          resized.holds[0].radiusY,
          hold.radiusY + abs(handle.direction.y) * delta * 2 / 800, accuracy: 0.0001)
        XCTAssertEqual(model.history.past.count, 1)
        model.undo()
        XCTAssertEqual(model.content, document.content)
        model.redo()
        XCTAssertEqual(model.content, resized)
      }
    }
  }

  func testCanvasTapDrawsOnlyCommittedHoldsInOrder() async throws {
    let model = try EditorModel(document: makeDocument())
    model.content.autoDetectHolds = false
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.layoutIfNeeded()
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let renderer = UIGraphicsImageRenderer(size: canvas.bounds.size, format: format)
    func snapshot() -> UIImage {
      renderer.image { canvas.layer.render(in: $0.cgContext) }
    }

    let before = snapshot()
    let tap = SimulatedTap()
    for location in [CGPoint(x: 150, y: 200), CGPoint(x: 300, y: 400)] {
      tap.testLocation = location
      canvas.perform(NSSelectorFromString("tapped:"), with: tap)
    }

    let pending = snapshot()
    XCTAssertEqual(pixel(pending, x: 171, y: 200), pixel(before, x: 171, y: 200))
    XCTAssertEqual(pixel(pending, x: 321, y: 400), pixel(before, x: 321, y: 400))
    XCTAssertTrue(model.content.holds.isEmpty)
    XCTAssertFalse(model.canUndo)

    let committed = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in MainActor.assumeIsolated { model.content.holds.count == 2 }
      },
      object: nil)
    await fulfillment(of: [committed], timeout: 2)
    XCTAssertEqual(
      model.content.holds.map(\.position),
      [
        WallPoint(x: 0.25, y: 0.25), WallPoint(x: 0.5, y: 0.5),
      ])
    XCTAssertEqual(model.history.past.count, 2)
    XCTAssertNotEqual(pixel(snapshot(), x: 171, y: 200), pixel(before, x: 171, y: 200))
  }

  func testCanvasInputModeCanDrawHoldsByDraggingInsteadOfTapping() throws {
    let model = try EditorModel(document: makeDocument())
    model.content.autoDetectHolds = false
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.layoutIfNeeded()
    let start = CGPoint(x: 100, y: 160)
    let end = CGPoint(x: 160, y: 200)

    dragCanvas(canvas, from: start, to: end)
    XCTAssertTrue(model.content.holds.isEmpty)

    model.inputMode = .drag
    canvas.refresh()
    dragCanvas(canvas, from: start, to: end)

    let hold = try XCTUnwrap(model.content.holds.first)
    XCTAssertEqual(model.content.holds.count, 1)
    XCTAssertEqual(hold.position.x, 130.0 / 600, accuracy: 0.001)
    XCTAssertEqual(hold.position.y, 180.0 / 800, accuracy: 0.001)
    XCTAssertEqual(hold.radiusX, 0.05, accuracy: 0.001)
    XCTAssertEqual(hold.radiusY, 0.025, accuracy: 0.001)
    XCTAssertEqual(model.selection, .hold(hold.id))
    XCTAssertEqual(model.history.past.count, 1)

    model.undo()
    XCTAssertTrue(model.content.holds.isEmpty)
  }

  func testDragModeBackgroundTapClearsHoldAndStampSelectionWithoutChangingContent() throws {
    for tool in [EditorTool.hold, .stamp] {
      let model = try EditorModel(document: makeDocument())
      model.tool = tool
      model.inputMode = .drag
      let canvas = CanvasView(model: model)
      canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
      canvas.layoutIfNeeded()
      dragCanvas(canvas, from: CGPoint(x: 100, y: 160), to: CGPoint(x: 220, y: 240))
      let selection = try XCTUnwrap(model.selection)
      let content = model.content
      let historyCount = model.history.past.count
      let tap = SimulatedTap()

      tap.testLocation = CGPoint(x: 450, y: 600)
      canvas.perform(NSSelectorFromString("tapped:"), with: tap)
      XCTAssertNil(model.selection, "Tool: \(tool)")
      XCTAssertEqual(model.content, content)
      XCTAssertEqual(model.history.past.count, historyCount)

      tap.testLocation = CGPoint(x: 160, y: 200)
      canvas.perform(NSSelectorFromString("tapped:"), with: tap)
      XCTAssertEqual(model.selection, selection)
    }
  }

  func testCanvasInputModeButtonTogglesOppositeResetButtonWithoutTitle() throws {
    let model = try EditorModel(document: makeDocument())
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.layoutIfNeeded()
    let button = try XCTUnwrap(
      canvas.subviews.first { $0.accessibilityIdentifier == "canvasInputMode" } as? UIButton)
    let resetButton = try XCTUnwrap(
      canvas.subviews.first { $0.accessibilityIdentifier == "canvasResetViewport" } as? UIButton)

    XCTAssertEqual(resetButton.frame, CGRect(x: 548, y: 748, width: 44, height: 44))
    XCTAssertEqual(button.frame, CGRect(x: 8, y: 748, width: 44, height: 44))
    XCTAssertNil(button.configuration?.title)
    XCTAssertNotNil(button.configuration?.image)
    XCTAssertEqual(button.accessibilityValue, "タップ")
    button.sendActions(for: .touchUpInside)
    XCTAssertEqual(model.inputMode, .drag)
    XCTAssertNotNil(button.configuration?.image)
    XCTAssertEqual(button.accessibilityValue, "ドラッグ")
    button.sendActions(for: .touchUpInside)
    XCTAssertEqual(model.inputMode, .tap)
  }

  func testCanvasInputModeDrawsStampWithinDraggedBounds() throws {
    let model = try EditorModel(document: makeDocument())
    model.tool = .stamp
    model.inputMode = .drag
    model.selectedStampKind = .englishStart
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.layoutIfNeeded()

    dragCanvas(canvas, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 220, y: 180))

    let stamp = try XCTUnwrap(model.content.stamps?.first)
    let frame = SceneRenderer.stampDrawingRect(
      stamp, size: CGSize(width: 600, height: 800))
    XCTAssertEqual(frame.midX, 160, accuracy: 0.001)
    XCTAssertEqual(frame.midY, 140, accuracy: 0.001)
    // システムフォントの字間は大きさで変わり、幅が高さに厳密には比例しない。
    XCTAssertLessThanOrEqual(frame.width, 120 + 0.01)
    XCTAssertLessThanOrEqual(frame.height, 80)
    XCTAssertEqual(model.selection, .stamp(stamp.id))
    XCTAssertEqual(model.history.past.count, 1)
  }

  func testCanvasInputModeUsesDragHeightForNewTextSize() throws {
    let model = try EditorModel(document: makeDocument())
    model.tool = .text
    model.inputMode = .drag
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.layoutIfNeeded()

    dragCanvas(canvas, from: CGPoint(x: 100, y: 200), to: CGPoint(x: 250, y: 260))

    XCTAssertTrue(model.textPrompt)
    XCTAssertEqual(model.activeStyle.fontSize, 60, accuracy: 0.001)
    model.commitText("ドラッグ文字")
    let text = try XCTUnwrap(model.content.texts.first)
    XCTAssertEqual(text.position.x, 100.0 / 600, accuracy: 0.001)
    XCTAssertEqual(text.position.y, 230.0 / 800, accuracy: 0.001)
    XCTAssertEqual(text.style.fontSize, 60, accuracy: 0.001)
  }

  func testCancelingDraggedTextPromptClearsTemporaryFontSize() throws {
    let model = try EditorModel(document: makeDocument())
    model.tool = .text
    model.inputMode = .drag
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.layoutIfNeeded()

    dragCanvas(canvas, from: CGPoint(x: 100, y: 200), to: CGPoint(x: 250, y: 260))
    XCTAssertTrue(model.textPrompt)
    XCTAssertEqual(model.activeStyle.fontSize, 60, accuracy: 0.001)

    model.cancelTextPrompt()

    XCTAssertFalse(model.textPrompt)
    XCTAssertEqual(model.activeStyle.fontSize, model.content.textStyle.fontSize)
    XCTAssertTrue(model.content.texts.isEmpty)
  }

  func testDraggedTextFontSizeCanBeAdjustedBeforeCommitting() throws {
    let model = try EditorModel(document: makeDocument())
    model.tool = .text
    model.promptText(at: WallPoint(x: 0.3, y: 0.4), fontSize: 60)
    model.updateStyle { $0.fontSize = 32 }

    XCTAssertEqual(model.activeStyle.fontSize, 32)
    model.commitText("文字")
    XCTAssertEqual(model.content.texts.first?.style.fontSize, 32)
  }

  func testCircleHandleResizePreservesCircleAndCancellation() throws {
    for cancelled in [false, true] {
      var document = try makeDocument()
      let hold = Hold(position: WallPoint(x: 0.5, y: 0.5), radiusX: 0.1, radiusY: 0.075)
      document.content.holds = [hold]
      document.content.allowEllipses = false
      let model = try EditorModel(document: document)
      model.selection = .hold(hold.id)
      let canvas = CanvasView(model: model)
      canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
      let frame = SceneRenderer.holdRect(hold, content: model.content, size: canvas.bounds.size)
      let gesture = SimulatedPan()
      gesture.testLocation = CanvasView.ResizeHandle.sw.position(in: frame.insetBy(dx: -5, dy: -5))
      gesture.testState = .began
      canvas.perform(NSSelectorFromString("panned:"), with: gesture)
      gesture.testTranslation = CGPoint(x: 20, y: -20)
      gesture.testState = .changed
      canvas.perform(NSSelectorFromString("panned:"), with: gesture)
      XCTAssertEqual(model.canvasContent.holds[0].radiusX * 600, 40, accuracy: 0.0001)
      XCTAssertEqual(model.canvasContent.holds[0].radiusY * 800, 40, accuracy: 0.0001)
      XCTAssertEqual(model.content, document.content)
      gesture.testState = cancelled ? .cancelled : .ended
      canvas.perform(NSSelectorFromString("panned:"), with: gesture)
      if cancelled {
        XCTAssertEqual(model.content, document.content)
        XCTAssertFalse(model.canUndo)
      } else {
        XCTAssertEqual(model.history.past.count, 1)
      }
    }
  }

  func testSmallCircleResizeUsesTouchDownWhenPanBeginsOutsideHandle() throws {
    var document = try makeDocument()
    let hold = Hold(position: WallPoint(x: 0.5, y: 0.5), radiusX: 0.005, radiusY: 0.00375)
    document.content.holds = [hold]
    document.content.allowEllipses = false
    let model = try EditorModel(document: document)
    model.selection = .hold(hold.id)
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    let frame = SceneRenderer.holdRect(hold, content: model.content, size: canvas.bounds.size)
    let corner = CanvasView.ResizeHandle.se.position(in: frame.insetBy(dx: -5, dy: -5))
    let start = CGPoint(x: corner.x + 7, y: corner.y + 7)
    XCTAssertNil(canvas.resizeHandle(at: CGPoint(x: corner.x + 8, y: corner.y + 8)))
    XCTAssertNil(canvas.resizeHandle(at: CGPoint(x: corner.x - 5, y: corner.y - 5)))
    let touch = SimulatedTouch()
    touch.testLocation = start
    let pan = SimulatedPan()
    XCTAssertEqual(canvas.resizeHandle(at: start), .se)
    XCTAssertTrue(canvas.gestureRecognizer(pan, shouldReceive: touch))

    pan.testLocation = CGPoint(x: start.x + 10, y: start.y + 10)
    XCTAssertNil(canvas.resizeHandle(at: pan.testLocation))
    pan.testState = .began
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    pan.testState = .changed
    pan.testTranslation = CGPoint(x: 12, y: 12)
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    pan.testState = .ended
    canvas.perform(NSSelectorFromString("panned:"), with: pan)

    XCTAssertEqual(model.content.holds[0].position, hold.position)
    XCTAssertEqual(model.content.holds[0].radiusX * 600, 15, accuracy: 0.001)
    XCTAssertEqual(model.content.holds[0].radiusY * 800, 15, accuracy: 0.001)
    XCTAssertEqual(model.history.past.count, 1)
  }

  func testDragModeResizesRectangleFromOutsideHoldInsteadOfDrawing() throws {
    var document = try makeDocument()
    let hold = Hold(
      position: WallPoint(x: 0.5, y: 0.5), radiusX: 0.1, radiusY: 0.06, shape: .rectangle)
    document.content.holds = [hold]
    document.content.allowEllipses = false
    let model = try EditorModel(document: document)
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    let frame = SceneRenderer.holdRect(hold, content: model.content, size: canvas.bounds.size)
    XCTAssertEqual(frame.width, 120, accuracy: 0.001)
    XCTAssertEqual(frame.height, 96, accuracy: 0.001)

    model.tool = .hold
    model.inputMode = .drag
    let tap = SimulatedTap()
    tap.testLocation = CGPoint(x: frame.maxX - 1, y: frame.maxY - 1)
    canvas.perform(NSSelectorFromString("tapped:"), with: tap)
    XCTAssertEqual(model.selection, .hold(hold.id))

    let pan = SimulatedPan()
    pan.testLocation = CGPoint(x: frame.maxX + 12, y: frame.maxY + 12)
    pan.testState = .began
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    pan.testTranslation = CGPoint(x: 20, y: 0)
    pan.testState = .changed
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    pan.testState = .ended
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    XCTAssertEqual(model.content.holds.count, 1)
    XCTAssertEqual(model.selection, .hold(hold.id))
    XCTAssertEqual(model.content.holds[0].radiusX * 600, 80, accuracy: 0.001)
    XCTAssertEqual(model.content.holds[0].radiusY, hold.radiusY, accuracy: 0.001)
  }

  func testChangingHoldShapeUpdatesSelectionAndNextHoldWithUndoAndRedo() async throws {
    let model = try EditorModel(document: makeDocument())
    model.change { $0.autoDetectHolds = false }
    let position = WallPoint(x: 0.3, y: 0.4)
    await model.addHold(at: position)
    let original = model.content.holds[0]
    XCTAssertEqual(original.effectiveShape, .oval)
    model.updateHoldShape(.rectangle)
    var expected = original
    expected.shape = .rectangle
    XCTAssertEqual(model.content.holds, [expected])
    XCTAssertEqual(model.activeHoldShape, .rectangle)
    model.undo()
    XCTAssertEqual(model.content.holds, [original])
    XCTAssertEqual(model.activeHoldShape, .oval)
    model.redo()
    await model.addHold(at: WallPoint(x: 0.7, y: 0.8))
    XCTAssertEqual(model.content.holds.map(\.effectiveShape), [.rectangle, .rectangle])
    model.updateHoldShape(.oval)
    XCTAssertEqual(model.content.holds.map(\.effectiveShape), [.rectangle, .oval])
  }

  func testCanvasViewportPreservesPinchAnchorAndConvertsCoordinates() {
    let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
    let imageSize = CGSize(width: 600, height: 800)
    var viewport = CanvasViewport()
    let original = viewport.imageRect(in: bounds, imageSize: imageSize)
    XCTAssertEqual(original, CGRect(x: 175, y: 0, width: 450, height: 600))

    viewport.pan(by: CGPoint(x: 20, y: -30))
    let panned = viewport.imageRect(in: bounds, imageSize: imageSize)
    XCTAssertEqual(panned, original.offsetBy(dx: 20, dy: -30))
    let position = WallPoint(x: 0.25, y: 0.75)
    let anchor = CanvasViewport.canvasPoint(position, in: panned)
    XCTAssertEqual(CanvasViewport.normalized(anchor, in: panned), position)

    for (scale, expectedZoom) in [(CGFloat(100), CGFloat(8)), (0.001, 0.5)] {
      viewport.magnify(by: scale, at: anchor, in: bounds, imageSize: imageSize)
      XCTAssertEqual(viewport.zoom, expectedZoom)
      let rect = viewport.imageRect(in: bounds, imageSize: imageSize)
      let point = CanvasViewport.canvasPoint(position, in: rect)
      XCTAssertEqual(point.x, anchor.x, accuracy: 0.001)
      XCTAssertEqual(point.y, anchor.y, accuracy: 0.001)
    }
  }

  func testCanvasPanReusesAnnotationsUntilDrawingMarginIsExhausted() throws {
    let model = try EditorModel(document: makeDocument())
    model.change {
      $0.holds = [Hold(position: WallPoint(x: 0.5, y: 0.5), radiusX: 0.1, radiusY: 0.1)]
    }
    model.tool = .pan
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.layoutIfNeeded()
    let overlay = try XCTUnwrap(canvas.subviews.first { $0.bounds.width > canvas.bounds.width })
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    func snapshot() -> UIImage {
      UIGraphicsImageRenderer(size: canvas.bounds.size, format: format).image {
        canvas.layer.render(in: $0.cgContext)
      }
    }
    let reference = pixel(snapshot(), x: 360, y: 400)
    XCTAssertNotEqual(reference, [255, 255, 255, 255])

    let pan = SimulatedPan()
    pan.testState = .began
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    pan.testState = .changed
    pan.testTranslation = CGPoint(x: 20, y: 0)
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    XCTAssertEqual(overlay.transform, CGAffineTransform(translationX: 20, y: 0))
    XCTAssertEqual(pixel(snapshot(), x: 380, y: 400), reference)

    pan.testTranslation = CGPoint(x: 80, y: 0)
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    XCTAssertEqual(overlay.transform, .identity)
    XCTAssertEqual(pixel(snapshot(), x: 440, y: 400), reference)
  }

  func testCanvasPinchScalesDrawnAnnotationsAndRedrawsAtTheEnd() throws {
    let model = try EditorModel(document: makeDocument())
    model.change {
      $0.holds = [Hold(position: WallPoint(x: 0.5, y: 0.5), radiusX: 0.1, radiusY: 0.1)]
    }
    model.tool = .pan
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.layoutIfNeeded()
    let overlay = try XCTUnwrap(canvas.subviews.first { $0.bounds.width > canvas.bounds.width })
    let photo = try XCTUnwrap(canvas.subviews.first { $0 is UIImageView })

    let pinch = SimulatedPinch()
    func perform(_ state: UIGestureRecognizer.State, scale: CGFloat = 1) {
      pinch.testState = state
      pinch.testScale = scale
      canvas.perform(NSSelectorFromString("pinched:"), with: pinch)
    }
    pinch.testLocation = CGPoint(x: 150, y: 300)
    perform(.began)
    perform(.changed, scale: 1.5)
    XCTAssertEqual(overlay.transform.a, 1.5, accuracy: 0.001)
    // The hold drawn at the center must stay on the same spot of the photo.
    let hold = overlay.convert(CGPoint(x: 332, y: 432), to: canvas)
    XCTAssertEqual(hold.x, photo.frame.midX, accuracy: 0.001)
    XCTAssertEqual(hold.y, photo.frame.midY, accuracy: 0.001)

    // Past twice the drawn size, the annotations are redrawn instead of getting blurrier.
    perform(.changed, scale: 1.5)
    XCTAssertEqual(overlay.transform, .identity)
    // Zooming out reveals annotations outside the drawn area, so they are redrawn too.
    perform(.changed, scale: 0.6)
    XCTAssertEqual(overlay.transform, .identity)

    perform(.changed, scale: 1.2)
    XCTAssertEqual(overlay.transform.a, 1.2, accuracy: 0.001)
    perform(.ended)
    XCTAssertEqual(overlay.transform, .identity)
  }

  func testResetViewportButtonStaysAtCanvasEdgeAndRestoresPanAndZoomWithoutEditing() async throws {
    let model = try EditorModel(document: makeDocument())
    model.content.autoDetectHolds = false
    await model.addHold(at: WallPoint(x: 0.5, y: 0.5))
    model.change { $0.holds[0].radiusX = 0.15 }
    let content = model.content
    let selection = model.selection
    let history = model.history.past
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 800)
    canvas.layoutIfNeeded()
    let button = try XCTUnwrap(
      canvas.subviews.first { $0.accessibilityIdentifier == "canvasResetViewport" } as? UIButton)
    let buttonFrame = CGRect(x: 748, y: 748, width: 44, height: 44)
    XCTAssertEqual(button.frame, buttonFrame)
    let imageSize = CGSize(width: 600, height: 800)
    let holdFrame = SceneRenderer.holdRect(content.holds[0], content: content, size: imageSize)
      .offsetBy(dx: 100, dy: 0)
    let handle = CanvasView.ResizeHandle.se.position(in: holdFrame.insetBy(dx: -5, dy: -5))
    XCTAssertEqual(canvas.resizeHandle(at: handle), .se)

    model.tool = .pan
    let pinch = SimulatedPinch()
    pinch.testLocation = CGPoint(x: 400, y: 400)
    pinch.state = .began
    canvas.perform(NSSelectorFromString("pinched:"), with: pinch)
    pinch.state = .changed
    pinch.scale = 0.5
    canvas.perform(NSSelectorFromString("pinched:"), with: pinch)
    pinch.state = .ended
    canvas.perform(NSSelectorFromString("pinched:"), with: pinch)
    canvas.layoutIfNeeded()
    XCTAssertEqual(button.frame, buttonFrame)

    let pan = SimulatedPan()
    pan.testState = .began
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    pan.testState = .changed
    pan.testTranslation = CGPoint(x: 100, y: -50)
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    canvas.layoutIfNeeded()
    XCTAssertEqual(button.frame, buttonFrame)

    pan.testTranslation = CGPoint(x: 1000, y: -1000)
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    pan.testState = .ended
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    canvas.layoutIfNeeded()
    XCTAssertEqual(button.frame, buttonFrame)
    XCTAssertTrue(canvas.hitTest(button.center, with: nil)?.isDescendant(of: button) == true)

    model.tool = .hold
    XCTAssertNil(canvas.resizeHandle(at: handle))
    button.sendActions(for: .touchUpInside)
    canvas.layoutIfNeeded()
    XCTAssertEqual(button.frame, buttonFrame)
    XCTAssertEqual(canvas.resizeHandle(at: handle), .se)
    XCTAssertEqual(model.content, content)
    XCTAssertEqual(model.selection, selection)
    XCTAssertEqual(model.history.past, history)
  }

  func testDeleteSelectionButtonSitsAboveViewportResetAndRemovesSelection() throws {
    var document = try makeDocument()
    let hold = Hold(position: WallPoint(x: 0.5, y: 0.5))
    document.content.holds = [hold]
    let model = try EditorModel(document: document)
    model.selection = .hold(hold.id)
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 800)
    canvas.layoutIfNeeded()

    let deleteButton = try XCTUnwrap(
      canvas.subviews.first { $0.accessibilityIdentifier == "canvasDeleteSelection" } as? UIButton)
    let resetButton = try XCTUnwrap(
      canvas.subviews.first { $0.accessibilityIdentifier == "canvasResetViewport" } as? UIButton)
    XCTAssertEqual(deleteButton.frame, CGRect(x: 748, y: 696, width: 44, height: 44))
    XCTAssertEqual(deleteButton.frame.maxY, resetButton.frame.minY - 8)
    XCTAssertTrue(deleteButton.isEnabled)

    deleteButton.sendActions(for: .touchUpInside)

    XCTAssertTrue(model.content.holds.isEmpty)
    XCTAssertNil(model.selection)
    XCTAssertFalse(deleteButton.isEnabled)
  }

  func testResizeHandlesDoNotStartTrashDrag() async throws {
    let model = try EditorModel(document: makeDocument())
    model.content.autoDetectHolds = false
    await model.addHold(at: WallPoint(x: 0.5, y: 0.5))
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.layoutIfNeeded()
    let hold = try XCTUnwrap(model.content.holds.first)
    let frame = SceneRenderer.holdRect(hold, content: model.content, size: canvas.bounds.size)
    let start = CanvasView.ResizeHandle.se.position(in: frame.insetBy(dx: -5, dy: -5))
    let gesture = SimulatedLongPress()
    gesture.testLocation = start
    gesture.testState = .began
    canvas.perform(NSSelectorFromString("trashDragged:"), with: gesture)
    let trash = try XCTUnwrap(
      canvas.subviews.first { $0.accessibilityIdentifier == "canvasTrashTarget" })
    XCTAssertTrue(trash.isHidden)
  }

  func testLongPressTrashDeletesHoldsAndTextInOneUndoStep() throws {
    for isText in [false, true] {
      var document = try makeDocument()
      if !isText {
        let hold = Hold(position: WallPoint(x: 0.5, y: 0.5))
        document.content.holds = [hold]
        document.content.route = [hold.id]
      }
      let model = try EditorModel(document: document)
      if isText {
        model.tool = .text
        model.promptText(at: WallPoint(x: 0.4, y: 0.5))
        model.commitText("削除")
        model.textPrompt = false
      } else {
        model.selection = .hold(try XCTUnwrap(model.content.holds.first).id)
      }
      let original = model.content
      let count = model.history.past.count
      let canvas = CanvasView(model: model)
      canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
      canvas.layoutIfNeeded()
      let trash = try XCTUnwrap(
        canvas.subviews.first { $0.accessibilityIdentifier == "canvasTrashTarget" })
      let gesture = SimulatedLongPress()
      if isText {
        let frame = SceneRenderer.textRect(
          try XCTUnwrap(model.content.texts.first), size: canvas.bounds.size)
        gesture.testLocation = CGPoint(x: frame.midX, y: frame.midY)
      } else {
        gesture.testLocation = CGPoint(x: 300, y: 400)
      }
      gesture.testState = .began
      canvas.perform(NSSelectorFromString("trashDragged:"), with: gesture)
      XCTAssertFalse(trash.isHidden)
      gesture.testState = .changed
      gesture.testLocation = CGPoint(x: trash.center.x, y: trash.center.y)
      canvas.perform(NSSelectorFromString("trashDragged:"), with: gesture)
      XCTAssertEqual(trash.backgroundColor, .systemRed)
      gesture.testState = .ended
      canvas.perform(NSSelectorFromString("trashDragged:"), with: gesture)
      XCTAssertTrue(trash.isHidden)
      XCTAssertTrue(model.content.holds.isEmpty)
      XCTAssertTrue(model.content.texts.isEmpty)
      XCTAssertTrue(model.content.route.isEmpty)
      XCTAssertNil(model.selection)
      XCTAssertEqual(model.history.past.count, count + 1)
      model.undo()
      XCTAssertEqual(model.content, original)
      model.redo()
      XCTAssertTrue(model.content.holds.isEmpty)
      XCTAssertTrue(model.content.texts.isEmpty)
    }
  }

  func testLongPressTrashCancelsOrMovesWhenDroppedOutside() async throws {
    for cancelled in [false, true] {
      let model = try EditorModel(document: makeDocument())
      model.content.autoDetectHolds = false
      await model.addHold(at: WallPoint(x: 0.5, y: 0.5))
      let original = model.content
      let count = model.history.past.count
      let canvas = CanvasView(model: model)
      canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
      canvas.layoutIfNeeded()
      let trash = try XCTUnwrap(
        canvas.subviews.first { $0.accessibilityIdentifier == "canvasTrashTarget" })
      let gesture = SimulatedLongPress()
      gesture.testLocation = CGPoint(x: 300, y: 400)
      gesture.testState = .began
      canvas.perform(NSSelectorFromString("trashDragged:"), with: gesture)
      gesture.testLocation = trash.center
      gesture.testState = .changed
      canvas.perform(NSSelectorFromString("trashDragged:"), with: gesture)
      gesture.testLocation = CGPoint(x: 360, y: 440)
      canvas.perform(NSSelectorFromString("trashDragged:"), with: gesture)
      XCTAssertNotEqual(trash.backgroundColor, .systemRed)
      gesture.testState = cancelled ? .cancelled : .ended
      canvas.perform(NSSelectorFromString("trashDragged:"), with: gesture)
      XCTAssertTrue(trash.isHidden)
      XCTAssertEqual(model.content.holds.count, 1)
      if cancelled {
        XCTAssertEqual(model.content, original)
        XCTAssertEqual(model.history.past.count, count)
      } else {
        XCTAssertEqual(model.content.holds[0].position.x, 0.6, accuracy: 0.0001)
        XCTAssertEqual(model.content.holds[0].position.y, 0.55, accuracy: 0.0001)
        XCTAssertEqual(model.history.past.count, count + 1)
        model.undo()
        XCTAssertEqual(model.content, original)
      }
    }
  }

  func testStationaryLongPressOverTrashDoesNotDelete() async throws {
    let model = try EditorModel(document: makeDocument())
    model.content.autoDetectHolds = false
    await model.addHold(at: WallPoint(x: 0.5, y: 744.0 / 800))
    let original = model.content
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.layoutIfNeeded()
    let gesture = SimulatedLongPress()
    gesture.testLocation = CGPoint(x: 300, y: 744)
    gesture.testState = .began
    canvas.perform(NSSelectorFromString("trashDragged:"), with: gesture)
    gesture.testState = .ended
    canvas.perform(NSSelectorFromString("trashDragged:"), with: gesture)
    XCTAssertEqual(model.content, original)
  }

  func testNewWallTextEntryDefaultsToWhite() throws {
    let model = try EditorModel(document: makeDocument())
    model.tool = .text
    model.promptText(at: WallPoint(x: 0.5, y: 0.5))

    XCTAssertEqual(model.activeStyle.color, "#FFFEFA")
    model.commitText("テキスト")
    XCTAssertEqual(model.content.texts.first?.style.color, "#FFFEFA")
    XCTAssertEqual(model.content.holdStyle.color, "#202522")
  }

  func testTextEntryBackgroundIsTransparentInDragModeAndDimmedInTapMode() throws {
    let cancel: () -> Void = {}
    let finish: (String) -> Void = { _ in }
    for mode in [CanvasInputMode.tap, .drag] {
      let overlay = EditorTextEntryOverlay(
        style: MarkStyle(), cancelTextEntry: cancel, finishTextEntry: finish,
        initialText: "", dimsBackground: mode != .drag
      ) {
        Color.clear.frame(height: 1)
      }
      let renderer = ImageRenderer(
        content: ZStack {
          Color.white
          overlay
        }.frame(width: 320, height: 480))
      renderer.scale = 1
      let snapshot = try XCTUnwrap(renderer.uiImage)
      let background = pixel(snapshot, x: 5, y: 240)
      if mode == .drag {
        XCTAssertEqual(background, [255, 255, 255, 255])
      } else {
        XCTAssertLessThan(background[0], 100)
      }
    }
  }

  func testInlineTextEntryUsesCanvasPositionAndScale() async throws {
    func entry(in view: UIView) -> StyledTextEntryView? {
      if let entry = view as? StyledTextEntryView { return entry }
      return view.subviews.lazy.compactMap { entry(in: $0) }.first
    }

    let position = WallPoint(x: 0.25, y: 0.4)
    let imageFrame = CGRect(x: 120, y: 80, width: 300, height: 400)
    let style = MarkStyle()
    let cancel: () -> Void = {}
    let finish: (String) -> Void = { _ in }
    let overlay = EditorTextEntryOverlay(
      style: style, cancelTextEntry: cancel, finishTextEntry: finish, initialText: "文字",
      dimsBackground: false, inlinePosition: position, inlineImageFrame: imageFrame
    ) {
      Color.clear.frame(height: 1)
    }
    let controller = UIHostingController(rootView: overlay)
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 800))
    window.rootViewController = controller
    window.isHidden = false
    defer { window.isHidden = true }
    controller.view.layoutIfNeeded()
    await Task.yield()
    controller.view.layoutIfNeeded()
    let textView = try XCTUnwrap(entry(in: controller.view))
    let frame = textView.convert(textView.bounds, to: controller.view)
    let drawingRect = SceneRenderer.textDrawingRect(
      WallText(position: position, text: "文字", style: style), size: imageFrame.size)
    XCTAssertEqual(frame.minX, imageFrame.minX + drawingRect.minX, accuracy: 1)
    XCTAssertEqual(
      frame.minY, controller.view.safeAreaInsets.top + imageFrame.minY + drawingRect.minY,
      accuracy: 1)
    let font = try XCTUnwrap(textView.typingAttributes[.font] as? UIFont)
    XCTAssertEqual(font.pointSize, style.fontSize * 0.5, accuracy: 0.01)
    XCTAssertEqual(textView.textContainerInset, .zero)
    let paragraph = try XCTUnwrap(
      textView.typingAttributes[.paragraphStyle] as? NSParagraphStyle)
    XCTAssertEqual(paragraph.alignment, .left)
  }

  func testTextEntryStylesApplyToNewAndExistingText() throws {
    let model = try EditorModel(document: makeDocument())
    model.tool = .text
    model.promptText(at: WallPoint(x: 0.5, y: 0.5))
    model.updateStyle {
      $0.color = "#E55050"
      $0.fontFamily = .serif
      $0.fontWeight = 600
      $0.fontSize = 42
      $0.outlineColor = "#FFFFFF"
      $0.outlineWidth = 3
    }

    let newStyle = model.activeStyle
    XCTAssertTrue(model.textPrompt)
    XCTAssertTrue(model.editingText)
    model.commitText("文字装飾")
    let text = try XCTUnwrap(model.content.texts.first)
    XCTAssertEqual(text.style, newStyle)
    XCTAssertEqual(model.content.textStyle, newStyle)

    model.promptText(at: text.position, id: text.id)
    XCTAssertEqual(model.initialTextDraft, "文字装飾")
    model.updateStyle {
      $0.fontFamily = .monospace
      $0.fontWeight = 900
      $0.outlineWidth = 6
    }
    let editedStyle = model.activeStyle
    model.commitText("再編集")
    XCTAssertEqual(model.content.texts.count, 1)
    XCTAssertEqual(model.content.texts[0].id, text.id)
    XCTAssertEqual(model.content.texts[0].text, "再編集")
    XCTAssertEqual(model.content.texts[0].style.color, "#E55050")
    XCTAssertEqual(model.content.texts[0].style, editedStyle)
    XCTAssertEqual(model.content.textStyle, editedStyle)
  }

  func testTextToolOpensDraftsOverHolds() throws {
    let existingPosition = WallPoint(x: 0.3, y: 0.4)
    let newPosition = WallPoint(x: 0.7, y: 0.6)
    let text = WallText(position: existingPosition, text: "元の文字")
    var document = try makeDocument()
    document.content.texts = [
      text,
      WallText(position: WallPoint(x: 0.8, y: 0.2), text: "別の文字"),
    ]
    document.content.holds = [existingPosition, newPosition].map {
      Hold(position: $0, radiusX: 0.1, radiusY: 0.1)
    }
    let model = try EditorModel(document: document)
    model.tool = .text
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    canvas.layoutIfNeeded()
    let frame = CanvasViewport().imageRect(in: canvas.bounds, imageSize: model.image.size)
    let tap = SimulatedTap()

    tap.testLocation = CanvasViewport.canvasPoint(existingPosition, in: frame)
    canvas.perform(NSSelectorFromString("tapped:"), with: tap)
    XCTAssertTrue(model.textPrompt)
    XCTAssertEqual(model.selection, .text(text.id))
    XCTAssertEqual(model.initialTextDraft, text.text)

    model.textPrompt = false
    tap.testLocation = CanvasViewport.canvasPoint(newPosition, in: frame)
    canvas.perform(NSSelectorFromString("tapped:"), with: tap)
    XCTAssertTrue(model.textPrompt)
    XCTAssertNil(model.selection)
    XCTAssertTrue(model.initialTextDraft.isEmpty)
    model.commitText("新しい文字")
    let placed = try XCTUnwrap(model.content.texts.last)
    XCTAssertEqual(placed.position.x, newPosition.x, accuracy: 0.001)
    XCTAssertEqual(placed.position.y, newPosition.y, accuracy: 0.001)
  }

  func testEditorControlsPanelMatchesHoldHeightForShortAndTallContent() {
    for contentHeight: CGFloat in [60, 160, 400] {
      let panel = EditorControlsPanel {
        Color.clear.frame(height: 160)
      } content: {
        Color.clear.frame(height: contentHeight)
      }
      let controller = UIHostingController(rootView: panel)
      XCTAssertEqual(controller.sizeThatFits(in: CGSize(width: 320, height: 500)).height, 176)
      XCTAssertEqual(controller.sizeThatFits(in: CGSize(width: 320, height: 150)).height, 150)
    }
  }

  func testEditorControlsPanelCapsTallHoldControls() {
    let panel = EditorControlsPanel {
      Color.clear.frame(height: 400)
    } content: {
      Color.clear.frame(height: 60)
    }
    let controller = UIHostingController(rootView: panel)
    XCTAssertEqual(controller.sizeThatFits(in: CGSize(width: 320, height: 500)).height, 240)
  }

  func testEditorControlsPanelPlacesShortContentAtBottomAndTallContentAtTop() async {
    for (contentHeight, expectedTop): (CGFloat, CGFloat) in [(60, 108), (400, 8)] {
      let laidOut = expectation(description: "Lay out panel content of height \(contentHeight)")
      var measured = false
      let panel = EditorControlsPanel {
        Color.clear.frame(height: 160)
      } content: {
        Color.clear.frame(height: contentHeight)
          .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.frame(in: .named("panel")).minY
          } action: { top in
            guard !measured else { return }
            measured = true
            XCTAssertEqual(top, expectedTop, accuracy: 0.5)
            laidOut.fulfill()
          }
      }
      .coordinateSpace(name: "panel")
      .frame(width: 320, height: 176)
      let controller = UIHostingController(rootView: panel)
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
      window.rootViewController = controller
      window.isHidden = false
      defer { window.isHidden = true }
      controller.view.layoutIfNeeded()
      await fulfillment(of: [laidOut], timeout: 1)
    }
  }

  func testEmptyTextEntryRendersNoBackgroundOrPlaceholder() throws {
    let entry = StyledTextEntryView(frame: CGRect(x: 0, y: 0, width: 240, height: 144))
    entry.update(text: "", style: MarkStyle())
    entry.layoutIfNeeded()
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = false
    let renderer = UIGraphicsImageRenderer(size: entry.bounds.size, format: format)
    let rendered = renderer.image { entry.layer.render(in: $0.cgContext) }
    let transparent = renderer.image { _ in }
    XCTAssertEqual(try XCTUnwrap(rendered.pngData()), try XCTUnwrap(transparent.pngData()))
    XCTAssertEqual(entry.accessibilityLabel, "文字を入力")
  }

  func testInlineTextEntryDefersScaleChangesDuringJapaneseComposition() throws {
    let entry = StyledTextEntryView(frame: CGRect(x: 0, y: 0, width: 240, height: 100))
    let style = MarkStyle()
    entry.update(text: "", style: style, unit: 1, inline: true)
    entry.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0))
    entry.update(text: "かな", style: style, unit: 0.5, inline: true)

    XCTAssertNotNil(entry.markedTextRange)
    entry.unmarkText()
    XCTAssertEqual(entry.text, "かな")
    let font = try XCTUnwrap(
      entry.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
    XCTAssertEqual(font.pointSize, style.fontSize * 0.5, accuracy: 0.01)
  }

  func testTextEntryRendersOutlineColorAndFullFontSizeRange() throws {
    func ink(for style: MarkStyle, editing: Bool = true) throws
      -> (height: Int, red: Int, blue: Int)
    {
      let rendered: UIImage
      if editing {
        let entry = StyledTextEntryView(frame: CGRect(x: 0, y: 0, width: 240, height: 220))
        entry.update(text: "H", style: style)
        entry.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        rendered = UIGraphicsImageRenderer(size: entry.bounds.size, format: format).image {
          entry.layer.render(in: $0.cgContext)
        }
      } else {
        var content = WallContent(name: "文字の枠線")
        content.texts = [WallText(position: WallPoint(x: 0.3, y: 0.5), text: "H", style: style)]
        rendered = SceneRenderer.render(
          image: image(size: CGSize(width: 600, height: 600)), content: content)
      }
      let image = try XCTUnwrap(rendered.cgImage)
      var rgba = [UInt8](repeating: 0, count: image.width * image.height * 4)
      try rgba.withUnsafeMutableBytes { bytes in
        let context = try XCTUnwrap(
          CGContext(
            data: bytes.baseAddress, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
      }
      var rows = Set<Int>()
      var red = 0
      var blue = 0
      for i in stride(from: 0, to: rgba.count, by: 4) where rgba[i + 3] > 128 {
        if rgba[i] > 128 && rgba[i + 2] < 128 {
          red += 1
          rows.insert(i / 4 / image.width)
        }
        if rgba[i + 2] > 128 && rgba[i] < 128 {
          blue += 1
          rows.insert(i / 4 / image.width)
        }
      }
      return (rows.count, red, blue)
    }

    var style = MarkStyle(color: "#FF0000", outlineColor: "#0000FF")
    var previousHeight = 0
    for size in [6.0, 18, 56, 90, 120] {
      style.fontSize = size
      let result = try ink(for: style)
      XCTAssertGreaterThan(result.height, previousHeight, "Font size \(size) must grow")
      XCTAssertGreaterThan(result.red, 0)
      XCTAssertEqual(result.blue, 0)
      previousHeight = result.height
    }
    style.outlineWidth = 3
    let thin = try ink(for: style)
    XCTAssertGreaterThan(thin.blue, 0)
    XCTAssertGreaterThan(thin.red, 0)
    style.outlineWidth = 8
    XCTAssertGreaterThan(try ink(for: style).blue, thin.blue)
    for size in [24.0, 60, 120] {
      style.fontSize = size
      for width in [3.0, 8, 12] {
        style.outlineWidth = width
        let entry = try ink(for: style)
        let committed = try ink(for: style, editing: false)
        XCTAssertEqual(
          Double(entry.red) / Double(committed.red), 1, accuracy: 0.12,
          "Fill coverage at font size \(size), outline \(width)")
        XCTAssertEqual(
          Double(entry.blue) / Double(committed.blue), 1, accuracy: 0.18,
          "Outline coverage at font size \(size), outline \(width)")
      }
    }
  }

  func testTextEntryRestylesWithoutReplacingDraftOrSelection() throws {
    let entry = StyledTextEntryView(frame: CGRect(x: 0, y: 0, width: 240, height: 144))
    var style = MarkStyle()
    entry.update(text: "入力", style: style)
    entry.selectedRange = NSRange(location: 1, length: 1)

    style.fontSize = 120
    style.outlineWidth = 6
    entry.update(text: "入力", style: style)
    XCTAssertEqual(entry.text, "入力")
    XCTAssertEqual(entry.selectedRange, NSRange(location: 1, length: 1))
    let font = try XCTUnwrap(
      entry.textStorage.attribute(.font, at: 1, effectiveRange: nil) as? UIFont)
    XCTAssertEqual(font.pointSize, 120)

    var draft = ""
    entry.onTextChange = { draft = $0 }
    entry.insertText("力テスト")
    XCTAssertEqual(draft, "入力テスト")
    let strokeWidth = entry.textStorage.attribute(.strokeWidth, at: 4, effectiveRange: nil)
    XCTAssertEqual(strokeWidth as? Double, -10)
  }

  func testTextEntryDefersRestylingUntilJapaneseCompositionEnds() throws {
    let entry = StyledTextEntryView(frame: CGRect(x: 0, y: 0, width: 240, height: 144))
    var style = MarkStyle()
    entry.update(text: "", style: style)
    entry.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0))
    XCTAssertNotNil(entry.markedTextRange)

    style.outlineWidth = 6
    entry.update(text: "かな", style: style)
    XCTAssertNotNil(entry.markedTextRange)
    XCTAssertNil(entry.textStorage.attribute(.strokeWidth, at: 0, effectiveRange: nil))

    entry.unmarkText()
    XCTAssertNil(entry.markedTextRange)
    XCTAssertEqual(entry.text, "かな")
    let width = entry.textStorage.attribute(.strokeWidth, at: 0, effectiveRange: nil)
    let expectedWidth = try XCTUnwrap(
      SceneRenderer.textAttributes(style, unit: 1)[.strokeWidth] as? Double)
    XCTAssertEqual(width as? Double, expectedWidth)
    XCTAssertEqual(entry.typingAttributes[.strokeWidth] as? Double, expectedWidth)
  }

  func testEmptyTextCompletionDeletesExistingTextWithUndoAndRedo() throws {
    for draft in ["", "   ", "\t\n ", "　"] {
      var document = try makeDocument()
      let text = WallText(position: WallPoint(x: 0.3, y: 0.4), text: "削除する文字")
      let other = WallText(position: WallPoint(x: 0.6, y: 0.7), text: "残す文字")
      document.content.texts = [text, other]
      let model = try EditorModel(document: document)
      model.selection = .text(text.id)
      model.promptText(at: text.position, id: text.id)
      model.commitText(draft)

      XCTAssertEqual(model.content.texts, [other])
      XCTAssertNil(model.selection)
      XCTAssertTrue(model.dirty)
      model.undo()
      XCTAssertEqual(model.content, document.content)
      XCTAssertFalse(model.dirty)
      model.redo()
      XCTAssertEqual(model.content.texts, [other])
    }
  }

  func testEmptyNewTextCompletionDoesNotAddTextOrHistory() throws {
    for draft in ["", "   ", "\t\n ", "　"] {
      let model = try EditorModel(document: makeDocument())
      let original = model.content
      model.promptText(at: WallPoint(x: 0.5, y: 0.5))
      model.commitText(draft)

      XCTAssertEqual(model.content, original)
      XCTAssertNil(model.selection)
      XCTAssertFalse(model.dirty)
      XCTAssertFalse(model.canUndo)
    }
  }

  func testTextCompletionTrimsWhitespaceWithoutDeletingNonemptyText() throws {
    let model = try EditorModel(document: makeDocument())
    model.promptText(at: WallPoint(x: 0.5, y: 0.5))
    model.commitText(" \n文字　")
    let text = try XCTUnwrap(model.content.texts.first)
    XCTAssertEqual(text.text, "文字")

    model.promptText(at: text.position, id: text.id)
    model.commitText("　更新 \n")
    XCTAssertEqual(model.content.texts.count, 1)
    XCTAssertEqual(model.content.texts[0].id, text.id)
    XCTAssertEqual(model.content.texts[0].text, "更新")
  }

  func testResizeCornerHitTestingFindsNearestHandle() {
    let frame = CGRect(x: 100, y: 150, width: 80, height: 60)
    let points: [(CanvasView.ResizeHandle, CGPoint)] = [
      (.nw, CGPoint(x: 100, y: 150)),
      (.ne, CGPoint(x: 180, y: 150)),
      (.sw, CGPoint(x: 100, y: 210)),
      (.se, CGPoint(x: 180, y: 210)),
    ]
    for (corner, point) in points {
      XCTAssertEqual(corner.position(in: frame), point)
      XCTAssertEqual(CanvasView.ResizeHandle.hit(at: point, in: frame), corner)
      XCTAssertEqual(
        CanvasView.ResizeHandle.hit(at: CGPoint(x: point.x + 3, y: point.y - 3), in: frame), corner)
    }
    XCTAssertNil(CanvasView.ResizeHandle.hit(at: CGPoint(x: frame.midX, y: frame.midY), in: frame))
    XCTAssertNil(CanvasView.ResizeHandle.hit(at: CGPoint(x: 0, y: 0), in: frame))
    let smallFrame = CGRect(x: 0, y: 0, width: 10, height: 10)
    XCTAssertEqual(CanvasView.ResizeHandle.hit(at: CGPoint(x: 9, y: 9), in: smallFrame), .se)
    // 本番は四隅のみを渡すため、中央はリサイズ対象外
    XCTAssertNil(
      CanvasView.ResizeHandle.hit(
        at: CGPoint(x: 5, y: 5), in: smallFrame, handles: [.nw, .ne, .se, .sw]))
  }

  func testSmallHoldPanMovesInsteadOfResizes() throws {
    var document = try makeDocument()
    let hold = Hold(
      position: WallPoint(x: 0.5, y: 0.5), radiusX: 0.02, radiusY: 0.02, shape: .oval)
    document.content.holds = [hold]
    let model = try EditorModel(document: document)
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    let frame = SceneRenderer.holdRect(hold, content: model.content, size: canvas.bounds.size)
    XCTAssertEqual(frame.width, 24, accuracy: 0.001)
    XCTAssertEqual(frame.height, 32, accuracy: 0.001)

    let tap = SimulatedTap()
    tap.testLocation = CGPoint(x: frame.midX, y: frame.midY)
    canvas.perform(NSSelectorFromString("tapped:"), with: tap)
    XCTAssertEqual(model.selection, .hold(hold.id))

    model.tool = .hold
    let pan = SimulatedPan()
    pan.testLocation = CGPoint(x: frame.midX, y: frame.midY)
    pan.testState = .began
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    pan.testTranslation = CGPoint(x: 40, y: 20)
    pan.testState = .changed
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    pan.testState = .ended
    canvas.perform(NSSelectorFromString("panned:"), with: pan)
    XCTAssertEqual(model.content.holds[0].position.x * 600, 340, accuracy: 0.001)
    XCTAssertEqual(model.content.holds[0].position.y * 800, 420, accuracy: 0.001)
    XCTAssertEqual(model.content.holds[0].radiusX, 0.02, accuracy: 0.001)
    XCTAssertEqual(model.content.holds[0].radiusY, 0.02, accuracy: 0.001)
    XCTAssertEqual(model.history.past.count, 1)
  }

  func testAllResizeCornersExpandAndShrinkHoldsAndTextWithUndo() async throws {
    let frame = CGRect(x: 0, y: 0, width: 100, height: 80)
    let corners: [CanvasView.ResizeHandle] = [.nw, .ne, .se, .sw]
    for corner in corners {
      let point = corner.position(in: frame)
      let outward = CGPoint(x: point.x == 0 ? -10 : 10, y: point.y == 0 ? -8 : 8)
      let inward = CGPoint(x: -outward.x, y: -outward.y)
      for isText in [false, true] {
        let model = try EditorModel(document: makeDocument())
        if isText {
          model.tool = .text
          model.promptText(at: WallPoint(x: 0.5, y: 0.5))
          model.commitText("サイズ変更")
        } else {
          model.content.autoDetectHolds = false
          await model.addHold(at: WallPoint(x: 0.5, y: 0.5))
        }
        let original = model.content
        let historyCount = model.history.past.count
        let expectedGrowth = isText ? 1.1 : 1.2
        let expectedShrink = isText ? 0.9 : 0.8
        model.beginGesture()
        for (translation, expected) in [(outward, expectedGrowth), (inward, expectedShrink)] {
          let scale = corner.scale(translation: translation, size: frame.size, isText: isText)
          XCTAssertEqual(scale.width, expected, accuracy: 0.0001)
          XCTAssertEqual(scale.height, expected, accuracy: 0.0001)
          model.resizeSelection(x: scale.width, y: scale.height, from: original)
          XCTAssertEqual(model.content, original)
          let preview = model.canvasContent
          if isText {
            XCTAssertEqual(
              preview.texts[0].style.fontSize,
              original.texts[0].style.fontSize * expected, accuracy: 0.0001)
            XCTAssertEqual(preview.texts[0].position, original.texts[0].position)
          } else {
            XCTAssertEqual(
              preview.holds[0].radiusX,
              original.holds[0].radiusX * expected, accuracy: 0.0001)
            XCTAssertEqual(
              preview.holds[0].radiusY,
              original.holds[0].radiusY * expected, accuracy: 0.0001)
            XCTAssertEqual(preview.holds[0].position, original.holds[0].position)
          }
        }
        model.endGesture()
        XCTAssertEqual(model.history.past.count, historyCount + 1)
        let resized = model.content
        model.undo()
        XCTAssertEqual(model.content, original)
        model.redo()
        XCTAssertEqual(model.content, resized)
      }
      let limited = corner.scale(
        translation: CGPoint(x: -outward.x * 100, y: -outward.y * 100),
        size: frame.size, isText: false
      )
      XCTAssertEqual(limited.width, 0.1)
      XCTAssertEqual(limited.height, 0.1)
    }
  }

  func testThumbnailsAreDownsampledAndCachedByRevisionAndSize() async throws {
    let document = try makeDocument()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { removeTestDirectory(directory) }
    let files = try WallFiles(directory: directory)
    try files.save(document)
    let photoURL = files.photoURL(for: document.id)
    let cache = WallThumbnailCache(directory: directory.appending(path: "thumbnails"))
    let key = WallThumbnailCache.Key(id: document.id, updatedAt: document.updatedAt, maxPixels: 80)
    let first = try await cache.image(for: key, content: document.content, photoURL: photoURL)
    let cached = try await cache.image(for: key, content: document.content, photoURL: photoURL)
    XCTAssertEqual(first.cgImage?.height, 80)
    XCTAssertTrue(first === cached)

    let largerKey = WallThumbnailCache.Key(
      id: document.id, updatedAt: document.updatedAt, maxPixels: 160)
    let larger = try await cache.image(
      for: largerKey, content: document.content, photoURL: photoURL)
    XCTAssertEqual(larger.cgImage?.height, 160)

    var updated = document
    updated.updatedAt = document.updatedAt.addingTimeInterval(1)
    let updatedKey = WallThumbnailCache.Key(
      id: updated.id, updatedAt: updated.updatedAt, maxPixels: 80)
    let newImage = try await cache.image(
      for: updatedKey, content: updated.content, photoURL: photoURL)
    XCTAssertFalse(first === newImage)
  }

  func testThumbnailPhotosSurviveRelaunchAndRedrawEditsUntilRemoved() async throws {
    let document = try makeDocument()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { removeTestDirectory(directory) }
    let files = try WallFiles(directory: directory)
    try files.save(document)
    let photoURL = files.photoURL(for: document.id)
    let cacheDirectory = directory.appending(path: "thumbnails")
    let key = WallThumbnailCache.Key(id: document.id, updatedAt: document.updatedAt, maxPixels: 80)
    _ = try await WallThumbnailCache(directory: cacheDirectory)
      .image(for: key, content: document.content, photoURL: photoURL)

    // Without the original photo, only the saved copy can produce a thumbnail.
    try FileManager.default.removeItem(at: photoURL)
    let relaunched = WallThumbnailCache(directory: cacheDirectory)
    var content = document.content
    content.holds = [
      Hold(
        position: WallPoint(x: 0.5, y: 0.5), radiusX: 0.3, radiusY: 0.3,
        style: MarkStyle(color: "#E55050", width: 20))
    ]
    let editedKey = WallThumbnailCache.Key(
      id: document.id, updatedAt: document.updatedAt.addingTimeInterval(1), maxPixels: 80)
    let edited = try await relaunched.image(for: editedKey, content: content, photoURL: photoURL)
    XCTAssertEqual(edited.cgImage?.height, 80)
    XCTAssertLessThan(pixel(edited, x: 12, y: 40)[1], 200)
    XCTAssertGreaterThan(pixel(edited, x: 30, y: 40)[1], 245)

    await relaunched.removePhotos(for: document.id)
    do {
      _ = try await WallThumbnailCache(directory: cacheDirectory)
        .image(for: key, content: document.content, photoURL: photoURL)
      XCTFail("Removed photos must not be reused")
    } catch PintoError.invalidImage {
    }
  }

  func testSelectionDrawsOutlinedSquareHandlesAtFourCorners() async throws {
    let model = try EditorModel(document: makeDocument())
    model.content.autoDetectHolds = false
    await model.addHold(at: WallPoint(x: 0.5, y: 0.5))
    let canvas = CanvasView(model: model)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let snapshot = UIGraphicsImageRenderer(size: canvas.bounds.size, format: format).image {
      renderer in
      canvas.layoutIfNeeded()
      canvas.layer.render(in: renderer.cgContext)
    }
    let hold = try XCTUnwrap(model.content.holds.first)
    let frame = SceneRenderer.holdRect(hold, content: model.content, size: canvas.bounds.size)
      .insetBy(dx: -5, dy: -5)
    for handle in [CanvasView.ResizeHandle.nw, .ne, .se, .sw] {
      let point = handle.position(in: frame)
      let color = pixel(snapshot, x: Int(point.x), y: Int(point.y))
      XCTAssertEqual(color, [255, 255, 255, 255])
      let hasBlueBorder = (-5...5).contains { offsetX in
        (-5...5).contains { offsetY in
          let border = pixel(snapshot, x: Int(point.x) + offsetX, y: Int(point.y) + offsetY)
          return border.count == 4 && border[2] > 200 && border[0] < 100
        }
      }
      XCTAssertTrue(hasBlueBorder)
    }
  }

  func testPhotoSaveExportsCurrentEditsAsHEICWithoutUpscaling() async throws {
    let model = try EditorModel(document: makeDocument())
    let first = Hold(position: WallPoint(x: 0.25, y: 0.5))
    let second = Hold(position: WallPoint(x: 0.75, y: 0.5))
    model.change {
      $0.holds = [first, second]
      $0.route = [first.id, second.id]
      $0.lineStyle = MarkStyle(color: "#E55050", width: 12, outlineWidth: 0)
      $0.texts = [WallText(position: WallPoint(x: 0.1, y: 0.8), text: "核心")]
    }
    model.selection = .hold(first.id)
    let content = model.content
    var savedData: Data?
    var exportedURL: URL?
    try await model.saveImageToPhotos(
      authorize: {},
      using: { url in
        exportedURL = url
        XCTAssertEqual(url.pathExtension, "heic")
        savedData = try Data(contentsOf: url)
      })
    let url = try XCTUnwrap(exportedURL)
    XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    let data = try XCTUnwrap(savedData)
    let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
    XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.heic.identifier)
    let savedImage = try XCTUnwrap(UIImage(data: data))
    XCTAssertEqual(savedImage.cgImage?.width, 600)
    XCTAssertEqual(savedImage.cgImage?.height, 800)
    let expected = SceneRenderer.render(image: model.image, content: content)
    for (x, y) in [(10, 10), (300, 400)] {
      let actualColor = pixel(savedImage, x: x, y: y)
      let expectedColor = pixel(expected, x: x, y: y)
      XCTAssertEqual(actualColor.count, 4)
      for (actual, expected) in zip(actualColor.prefix(3), expectedColor.prefix(3)) {
        XCTAssertEqual(Double(actual), Double(expected), accuracy: 18)
      }
    }
    XCTAssertNotEqual(pixel(savedImage, x: 300, y: 400), [255, 255, 255, 255])
    XCTAssertEqual(model.content, content)
    XCTAssertEqual(model.selection, .hold(first.id))
    XCTAssertTrue(model.dirty)
    XCTAssertTrue(model.canUndo)
  }

  func testPhotoSaveDownsamplesLargeOriginalBeforeRenderingAnnotations() async throws {
    for size in [CGSize(width: 3000, height: 4000), CGSize(width: 4000, height: 3000)] {
      let imageData = try image(size: size).normalizedPNG()
      var content = WallContent(name: "大きな画像")
      let first = Hold(position: WallPoint(x: 0.25, y: 0.5))
      let second = Hold(position: WallPoint(x: 0.75, y: 0.5))
      content.holds = [first, second]
      content.route = [first.id, second.id]
      content.lineStyle = MarkStyle(color: "#E55050", width: 12, outlineWidth: 0)
      let model = try EditorModel(document: WallDocument(imageData: imageData, content: content))
      try await model.saveImageToPhotos(
        authorize: {},
        using: { url in
          let savedImage = try XCTUnwrap(UIImage(contentsOfFile: url.path))
          let expectedSize =
            size.width > size.height
            ? CGSize(width: 2560, height: 1920) : CGSize(width: 1920, height: 2560)
          XCTAssertEqual(savedImage.size, expectedSize)
          let center = pixel(
            savedImage, x: Int(expectedSize.width / 2), y: Int(expectedSize.height / 2))
          XCTAssertEqual(center.count, 4)
          XCTAssertGreaterThan(center[0], 180)
          XCTAssertLessThan(center[1], 120)
          XCTAssertLessThan(center[2], 120)
        })
      XCTAssertEqual(model.image.size, size)
      XCTAssertEqual(model.document.imageData, imageData)
      XCTAssertEqual(model.content, content)
    }
  }

  func testPhotoSavePropagatesPermissionAndWriteErrorsWithoutChangingEdits() async throws {
    let model = try EditorModel(document: makeDocument())
    model.change { $0.name = "変更した壁" }
    let content = model.content
    let savedContent = model.savedContent
    let errors: [Error] = [PintoError.photoLibraryAccessDenied, CocoaError(.fileWriteUnknown)]
    for expected in errors {
      var exportedURL: URL?
      do {
        try await model.saveImageToPhotos(
          authorize: {},
          using: { url in
            exportedURL = url
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            throw expected
          })
        XCTFail("Photo saving must report failures")
      } catch {
        XCTAssertEqual(error.localizedDescription, expected.localizedDescription)
      }
      let url = try XCTUnwrap(exportedURL)
      XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
      XCTAssertEqual(model.content, content)
      XCTAssertEqual(model.savedContent, savedContent)
      XCTAssertTrue(model.dirty)
    }
  }

  func testShareExportUsesBoundedHEICAndCleansUpWhenReleased() async throws {
    let originalData = try image(size: CGSize(width: 3000, height: 4000)).normalizedPNG()
    let model = try EditorModel(
      document: WallDocument(imageData: originalData, content: WallContent(name: "共有")))
    let first = Hold(position: WallPoint(x: 0.25, y: 0.5))
    let second = Hold(position: WallPoint(x: 0.75, y: 0.5))
    model.change {
      $0.holds = [first, second]
      $0.route = [first.id, second.id]
      $0.lineStyle = MarkStyle(color: "#E55050", width: 12, outlineWidth: 0)
    }
    let content = model.content
    var exported: ExportedImage? = try await model.exportImage()
    let url = try XCTUnwrap(exported?.url)
    XCTAssertEqual(url.pathExtension, "heic")
    let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
    XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.heic.identifier)
    let shared = try XCTUnwrap(UIImage(contentsOfFile: url.path))
    XCTAssertEqual(shared.size, CGSize(width: 1920, height: 2560))
    let center = pixel(shared, x: 960, y: 1280)
    XCTAssertEqual(center.count, 4)
    XCTAssertGreaterThan(center[0], 180)
    XCTAssertLessThan(center[1], 120)
    XCTAssertLessThan(center[2], 120)
    XCTAssertEqual(model.document.imageData, originalData)
    XCTAssertEqual(model.content, content)
    XCTAssertTrue(model.dirty)
    XCTAssertTrue(model.canUndo)
    XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    exported = nil
    XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
  }

  func testExportReusesPreparedPreviewAcrossShares() async throws {
    let document = WallDocument(
      imageData: try image(size: CGSize(width: 1400, height: 2800)).normalizedPNG(),
      content: WallContent(name: "Preview"))
    let prepared = try await WallImageWorker.shared.editorPreview(data: document.imageData)
    let preview = DrawingTrackedImage(cgImage: try XCTUnwrap(prepared.cgImage))
    let model = try EditorModel(document: document, preview: preview)
    for pass in 0..<2 {
      if pass == 1 {
        let first = Hold(position: WallPoint(x: 0.25, y: 0.5))
        let second = Hold(position: WallPoint(x: 0.75, y: 0.5))
        model.change {
          $0.holds = [first, second]
          $0.route = [first.id, second.id]
          $0.lineStyle = MarkStyle(color: "#E55050", width: 12, outlineWidth: 0)
        }
      }
      let exported = try await model.exportImage()
      let saved = try XCTUnwrap(UIImage(contentsOfFile: exported.url.path))
      XCTAssertEqual(saved.size, CGSize(width: 1280, height: 2560))
      let center = pixel(saved, x: 640, y: 1280)
      XCTAssertEqual(center.count, 4)
      if pass == 0 {
        XCTAssertGreaterThan(center[1], 245)
      } else {
        XCTAssertLessThan(center[1], 120)
      }
      exported.removeFile()
    }
    XCTAssertEqual(preview.drawCount, 2)
    XCTAssertTrue(model.displayImage(forPixelSize: CGSize(width: 600, height: 1200)) === preview)
  }

  func testDeniedPhotoPermissionSkipsRenderingAndKeepsEdits() async throws {
    let document = try makeDocument()
    let preview = DrawingTrackedImage(cgImage: try XCTUnwrap(image().cgImage))
    let model = try EditorModel(document: document, preview: preview)
    model.change { $0.name = "保存前の編集" }
    let content = model.content
    var didSave = false
    do {
      try await model.saveImageToPhotos(
        authorize: { throw PintoError.photoLibraryAccessDenied },
        using: { _ in didSave = true })
      XCTFail("Denied authorization must fail before rendering")
    } catch PintoError.photoLibraryAccessDenied {
    }
    XCTAssertFalse(didSave)
    XCTAssertEqual(preview.drawCount, 0)
    XCTAssertEqual(model.content, content)
    XCTAssertTrue(model.dirty)
  }

  func testFileImportPreparesSmallPreviewAndPreservesOriginalPixels() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      "\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: url) }
    let originalSize = CGSize(width: 800, height: 1600)
    try image(size: originalSize).normalizedPNG().write(to: url)
    let imported = try await WallImageWorker.shared.importFile(url)
    XCTAssertEqual(imported.original.size, originalSize)
    XCTAssertEqual(imported.preview.size, CGSize(width: 512, height: 1024))
    let normalized = try await WallImageWorker.shared.normalize(imported.original)
    XCTAssertEqual(UIImage(data: normalized)?.size, originalSize)

    try Data("invalid image".utf8).write(to: url)
    do {
      _ = try await WallImageWorker.shared.importFile(url)
      XCTFail("Invalid images must fail before preview")
    } catch PintoError.invalidImage {
    }
  }

  func testCameraPreviewIsDownsampledAndUpright() async throws {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let sensor = UIGraphicsImageRenderer(
      size: CGSize(width: 4000, height: 3000), format: format
    ).image { renderer in
      UIColor.white.setFill()
      renderer.fill(CGRect(x: 0, y: 0, width: 4000, height: 3000))
      UIColor.red.setFill()
      renderer.fill(CGRect(x: 0, y: 0, width: 2000, height: 3000))
    }
    // A portrait photo stores landscape pixels, whose left half is the top of the photo.
    let photo = UIImage(cgImage: try XCTUnwrap(sensor.cgImage), scale: 1, orientation: .right)
    let preview = try await WallImageWorker.registrationPreview(of: photo)
    XCTAssertEqual(preview.size, CGSize(width: 768, height: 1024))
    XCTAssertEqual(preview.cgImage?.height, 1024)
    XCTAssertLessThan(pixel(preview, x: 384, y: 200)[1], 100)
    XCTAssertGreaterThan(pixel(preview, x: 384, y: 800)[1], 245)

    let small = try await WallImageWorker.registrationPreview(of: image())
    XCTAssertEqual(small.size, CGSize(width: 600, height: 800))
  }

  func testRegisteredPhotosAreDownsampledOnlyAboveTheStoredLimit() throws {
    for (size, expected) in [
      (CGSize(width: 3024, height: 4032), CGSize(width: 3024, height: 4032)),
      (CGSize(width: 6144, height: 8192), CGSize(width: 3072, height: 4096)),
    ] {
      let stored = try XCTUnwrap(UIImage(data: image(size: size).normalizedPNG()))
      XCTAssertEqual(stored.size, expected)
      XCTAssertEqual(stored.scale, 1)
    }
  }

  func testEditorUsesDownsampledPreviewUntilOriginalPixelsAreNeeded() async throws {
    let originalSize = CGSize(width: 1400, height: 2800)
    let document = WallDocument(
      imageData: try image(size: originalSize).normalizedPNG(),
      content: WallContent(name: "Preview"))
    let preview = try await WallImageWorker.shared.editorPreview(data: document.imageData)
    XCTAssertEqual(preview.size, CGSize(width: 1280, height: 2560))
    let model = try EditorModel(document: document, preview: preview)
    XCTAssertTrue(model.displayImage(forPixelSize: CGSize(width: 600, height: 1200)) === preview)
    let decoded = expectation(description: "The original is decoded in the background")
    let observation = model.objectWillChange.sink { decoded.fulfill() }
    defer { observation.cancel() }
    XCTAssertTrue(model.displayImage(forPixelSize: originalSize) === preview)
    await fulfillment(of: [decoded], timeout: 10)
    let original = model.displayImage(forPixelSize: originalSize)
    XCTAssertFalse(original === preview)
    XCTAssertEqual(original.size, originalSize)
    XCTAssertTrue(model.displayImage(forPixelSize: originalSize) === original)
    XCTAssertTrue(model.displayImage(forPixelSize: CGSize(width: 600, height: 1200)) === preview)
  }

  func testPNGRetainsOriginalPixelSizeAndOmitsSelectionAndTitle() throws {
    let source = image(size: CGSize(width: 2400, height: 3200))
    let content = WallContent(name: "このタイトルは画像には追加されない")
    let output = SceneRenderer.render(image: source, content: content)
    XCTAssertEqual(output.cgImage?.width, 2400)
    XCTAssertEqual(output.cgImage?.height, 3200)
    XCTAssertEqual(output.scale, 1)
    XCTAssertEqual(pixel(output, x: 10, y: 10), [255, 255, 255, 255])
    XCTAssertEqual(pixel(output, x: 1200, y: 1600), [255, 255, 255, 255])
    XCTAssertNotNil(output.pngData())
  }

  func testPreviewAndExportUseIdenticalScaledStrokes() {
    let source = image(size: CGSize(width: 1200, height: 1600))
    var content = WallContent(name: "線")
    let first = Hold(position: WallPoint(x: 0.25, y: 0.5))
    let second = Hold(position: WallPoint(x: 0.75, y: 0.5))
    content.holds = [first, second]
    content.route = [first.id, second.id]
    content.lineStyle = MarkStyle(color: "#E55050", width: 12, outlineWidth: 0)
    let full = SceneRenderer.render(image: source, content: content)
    let small = SceneRenderer.render(image: source, content: content, maxDimension: 800)
    XCTAssertEqual(pixel(full, x: 600, y: 800), pixel(small, x: 300, y: 400))
    XCTAssertEqual(pixel(full, x: 600, y: 808), pixel(small, x: 300, y: 404))
    content.showLines = false
    let hidden = SceneRenderer.render(image: source, content: content)
    XCTAssertEqual(pixel(hidden, x: 600, y: 800), [255, 255, 255, 255])
  }

  func testBottomTextAndEllipseToggleGeometry() {
    let size = CGSize(width: 600, height: 800)
    let text = WallText(position: WallPoint(x: 0.9, y: 1), text: "下端の文字")
    let textRect = SceneRenderer.textRect(text, size: size)
    XCTAssertLessThanOrEqual(textRect.maxY, size.height)
    XCTAssertLessThanOrEqual(textRect.maxX, size.width)
    var content = WallContent(name: "楕円")
    content.texts = [text]
    let output = SceneRenderer.render(image: image(size: size), content: content)
    var foundTextInk = false
    for y in stride(from: Int(textRect.minY), to: Int(textRect.maxY), by: 2) {
      for x in stride(from: Int(textRect.minX), to: Int(textRect.maxX), by: 2) {
        let rgba = pixel(output, x: x, y: y)
        if rgba.count == 4 && rgba[0] < 128 {
          foundTextInk = true
          break
        }
      }
      if foundTextInk { break }
    }
    XCTAssertTrue(foundTextInk, "Bottom text must be drawn inside the PNG, not clipped away")
    let hold = Hold(position: WallPoint(x: 0.5, y: 0.5), radiusX: 0.1, radiusY: 0.02)
    let ellipse = SceneRenderer.holdRect(hold, content: content, size: size)
    XCTAssertNotEqual(ellipse.width, ellipse.height)
    content.allowEllipses = false
    let circle = SceneRenderer.holdRect(hold, content: content, size: size)
    XCTAssertEqual(circle.width, circle.height)
  }

  func testRectangleEdgesAppearInBothPreviewAndFullSizeRender() {
    let source = image(size: CGSize(width: 600, height: 800))
    let style = MarkStyle(color: "#202522", width: 12)
    let position = WallPoint(x: 0.5, y: 0.5)
    var content = WallContent(name: "形")
    content.holds = [
      Hold(position: position, radiusX: 0.1, radiusY: 0.05, style: style, shape: .rectangle)
    ]
    let full = SceneRenderer.render(image: source, content: content)
    let preview = SceneRenderer.render(image: source, content: content, maxDimension: 400)
    let white: [UInt8] = [255, 255, 255, 255]
    XCTAssertLessThan(pixel(full, x: 350, y: 360)[0], 128)
    XCTAssertEqual(pixel(full, x: 350, y: 360), pixel(preview, x: 175, y: 180))
    XCTAssertEqual(pixel(full, x: 300, y: 400), white)
    content.holds[0].shape = nil
    let oval = SceneRenderer.render(image: source, content: content)
    XCTAssertEqual(pixel(oval, x: 350, y: 360), white)
  }

  func testWaitEndsOnStallWhenOperationIgnoresCancellation() async throws {
    let (stalled, release) = AsyncStream<Void>.makeStream()
    defer { release.finish() }
    let work = Task { for await _ in stalled {} }
    let finished = try await WallImageWorker.finishes(
      stallLimit: .milliseconds(50), progress: HoldModelProgress(), pollInterval: .milliseconds(10)
    ) { await work.value }
    XCTAssertFalse(finished)
  }

  func testWaitContinuesWhileDownloadAdvances() async throws {
    let progress = HoldModelProgress()
    let start = ContinuousClock.now
    progress.beginDownload { min(1, (ContinuousClock.now - start) / .seconds(2)) }
    let finished = try await WallImageWorker.finishes(
      stallLimit: .milliseconds(200), progress: progress, pollInterval: .milliseconds(20)
    ) { try await Task.sleep(for: .seconds(1)) }
    XCTAssertTrue(finished)
  }

  func testWaitEndsWhenSkipped() async throws {
    let progress = HoldModelProgress()
    let finished = try await WallImageWorker.finishes(
      stallLimit: .seconds(60), progress: progress, pollInterval: .milliseconds(10)
    ) {
      progress.skipWaiting()
      try await Task.sleep(for: .seconds(5))
    }
    XCTAssertFalse(finished)
  }

  func testWaitReportsCompletionAndPropagatesFailure() async throws {
    let progress = HoldModelProgress()
    let finished = try await WallImageWorker.finishes(
      stallLimit: .seconds(5), progress: progress
    ) {}
    XCTAssertTrue(finished)
    do {
      _ = try await WallImageWorker.finishes(stallLimit: .seconds(5), progress: progress) {
        throw PintoError.invalidImage
      }
      XCTFail("Expected the operation's error")
    } catch PintoError.invalidImage {}
  }

  func testCancelledHoldPlacementDoesNotChangeDocument() async throws {
    let model = try EditorModel(document: makeDocument())
    let original = model.content
    let placement = Task { await model.addHold(at: WallPoint(x: 0.5, y: 0.5)) }
    placement.cancel()
    await placement.value
    XCTAssertEqual(model.content, original)
    XCTAssertFalse(model.canUndo)
    XCTAssertNil(model.errorMessage)
  }

  func testSegmentationMapsTinyHoldFromCropAndAddsClearance() throws {
    let size = CGSize(width: 60, height: 80)
    let imageSize = CGSize(width: 600, height: 800)
    let crop = CGRect(x: 100, y: 200, width: 384, height: 384)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let mask = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
      UIColor.black.setFill()
      renderer.fill(CGRect(origin: .zero, size: size))
      UIColor.white.setFill()
      renderer.fill(CGRect(x: 10, y: 12, width: 1, height: 1))
    }
    let rectangle = try XCTUnwrap(
      HoldDetection.hold(
        mask: try XCTUnwrap(mask.cgImage), crop: crop, imageSize: imageSize,
        style: MarkStyle(width: 0), shape: .rectangle))
    XCTAssertEqual(rectangle.effectiveShape, .rectangle)
    XCTAssertEqual(rectangle.position.x, (100 + 10.5 * 6.4) / 600, accuracy: 0.001)
    XCTAssertEqual(rectangle.position.y, (200 + 12.5 * 4.8) / 800, accuracy: 0.001)
    XCTAssertEqual(rectangle.radiusX * 600, 3.2 + 3, accuracy: 0.001)
    XCTAssertEqual(rectangle.radiusY * 800, 2.4 + 3, accuracy: 0.001)
  }

  func testSegmentationRejectsEmptyClippedAndWallSizedMasks() throws {
    let size = CGSize(width: 60, height: 60)
    let bounds = CGRect(origin: .zero, size: size)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    for foreground in [
      CGRect.zero, CGRect(x: 0, y: 20, width: 10, height: 10),
      bounds, bounds.insetBy(dx: 4, dy: 4),
    ] {
      let mask = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
        UIColor.black.setFill()
        renderer.fill(bounds)
        UIColor.white.setFill()
        renderer.fill(foreground)
      }
      XCTAssertNil(
        try HoldDetection.hold(
          mask: XCTUnwrap(mask.cgImage), crop: bounds, imageSize: size, style: MarkStyle(),
          shape: .rectangle),
        "\(foreground)")
    }
  }

  func testTapNearHoldFindsSeedInsideGapInWallMask() throws {
    let size = CGSize(width: 200, height: 200)
    let hold = CGRect(x: 80, y: 90, width: 40, height: 24)
    let faintHold = CGRect(x: 160, y: 50, width: 24, height: 20)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let mask = try XCTUnwrap(
      UIGraphicsImageRenderer(size: size, format: format).image { renderer in
        UIColor.white.setFill()
        renderer.fill(CGRect(origin: .zero, size: size))
        UIColor.black.setFill()
        renderer.fill(hold)
        // A bolt hole closer to the tap than the hold, and a gap that the crop cuts off.
        renderer.fill(CGRect(x: 126, y: 100, width: 2, height: 2))
        renderer.fill(CGRect(x: 0, y: 20, width: 20, height: 20))
        UIColor(white: 0.85, alpha: 1).setFill()
        renderer.fill(faintHold)
      }.cgImage)
    func seed(_ x: Double, _ y: Double, reach: Double) throws -> CGPoint? {
      try HoldDetection.nearbySeed(
        in: mask, around: WallPoint(x: x / 200, y: y / 200), reach: reach
      ).map { CGPoint(x: $0.x * 200, y: $0.y * 200) }
    }
    let right = try XCTUnwrap(seed(125, 101, reach: 0.06))
    XCTAssertTrue(hold.insetBy(dx: 2, dy: 2).contains(right), "\(right)")
    let above = try XCTUnwrap(seed(100, 85, reach: 0.06))
    XCTAssertTrue(hold.insetBy(dx: 2, dy: 2).contains(above), "\(above)")
    XCTAssertNil(try seed(125, 101, reach: 0))
    let faint = try XCTUnwrap(seed(155, 60, reach: 0.06))
    XCTAssertTrue(faintHold.contains(faint), "\(faint)")
    XCTAssertNil(try seed(160, 160, reach: 0.06))
    XCTAssertNil(try seed(24, 30, reach: 0.06))
  }

  func testSegmentationLimitsNativeResolutionCropAtPhotoEdges() {
    let imageSize = CGSize(width: 4032, height: 3024)
    let crop = HoldDetection.cropRect(for: WallPoint(x: 0.98, y: 0.02), in: imageSize)
    XCTAssertEqual(crop, CGRect(x: 3008, y: 0, width: 1024, height: 1024))
    let seed = HoldDetection.seedPoint(for: WallPoint(x: 0.2, y: 0.3))
    XCTAssertEqual(seed.x, 0.2, accuracy: 0.001)
    XCTAssertEqual(seed.y, 0.7, accuracy: 0.001)
  }

  func testAutomaticHoldSizingKeepsPhotoClearOfThickLineAndOutline() throws {
    let size = CGSize(width: 1200, height: 900)
    let silhouette = CGRect(x: 144, y: 210, width: 96, height: 36)
    let position = WallPoint(x: silhouette.midX / size.width, y: silhouette.midY / size.height)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let source = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
      UIColor.white.setFill()
      renderer.fill(CGRect(origin: .zero, size: size))
      UIColor.red.setFill()
      UIBezierPath(ovalIn: silhouette).fill()
    }
    let mask = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
      UIColor.black.setFill()
      renderer.fill(CGRect(origin: .zero, size: size))
      UIColor.white.setFill()
      UIBezierPath(ovalIn: silhouette).fill()
    }
    for (shape, allowEllipses) in [
      (HoldShape.oval, true), (.oval, false), (.rectangle, false),
    ] {
      for outlineWidth in [0.0, 12.0] {
        var content = WallContent(name: "自動検出")
        content.newHoldShape = shape
        content.allowEllipses = allowEllipses
        content.holdStyle = MarkStyle(
          color: "#000000", width: 20, outlineColor: "#0000FF", outlineWidth: outlineWidth)
        let hold = try XCTUnwrap(
          HoldDetection.hold(
            mask: XCTUnwrap(mask.cgImage), crop: CGRect(origin: .zero, size: size),
            imageSize: size, style: content.holdStyle, shape: shape))
        XCTAssertEqual(hold.effectiveShape, shape)
        XCTAssertEqual(hold.position.x, position.x, accuracy: 0.002)
        XCTAssertEqual(hold.position.y, position.y, accuracy: 0.002)
        content.holds = [hold]
        let rect = SceneRenderer.holdRect(hold, content: content, size: size)
        let rendered = SceneRenderer.render(image: source, content: content)
        XCTAssertEqual(pixel(rendered, x: Int(rect.midX), y: Int(rect.minY)), [0, 0, 0, 255])
        for angle in stride(from: 0.0, to: 2 * Double.pi, by: Double.pi / 16) {
          let x = Int(silhouette.midX + cos(angle) * (silhouette.width / 2 - 2))
          let y = Int(silhouette.midY + sin(angle) * (silhouette.height / 2 - 2))
          XCTAssertEqual(
            pixel(rendered, x: x, y: y), pixel(source, x: x, y: y),
            "\(shape), ellipses: \(allowEllipses), outline: \(outlineWidth), pixel: \(x), \(y)")
        }
      }
    }
  }

  private func rgba(_ image: UIImage) throws -> [UInt8] {
    let source = try XCTUnwrap(image.cgImage)
    var bytes = [UInt8](repeating: 0, count: source.width * source.height * 4)
    try bytes.withUnsafeMutableBytes { buffer in
      let context = try XCTUnwrap(
        CGContext(
          data: buffer.baseAddress, width: source.width, height: source.height,
          bitsPerComponent: 8, bytesPerRow: source.width * 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
    }
    return bytes
  }

  private func pixel(_ image: UIImage, x: Int, y: Int) -> [UInt8] {
    guard let source = image.cgImage,
      let crop = source.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))
    else {
      XCTFail("Missing image pixels")
      return []
    }
    var bytes = [UInt8](repeating: 0, count: 4)
    bytes.withUnsafeMutableBytes { buffer in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
          bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else {
        XCTFail("Missing bitmap context")
        return
      }
      context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }
    return bytes
  }

  private func removeTestDirectory(_ directory: URL) {
    do { try FileManager.default.removeItem(at: directory) } catch {
      XCTFail("Failed to clean test data: \(error)")
    }
  }
}
