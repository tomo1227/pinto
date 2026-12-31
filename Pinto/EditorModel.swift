import SwiftUI
import UIKit

enum EditorTool: String, CaseIterable {
  case pan, hold, stamp, text, eraser

  static var allCases: [EditorTool] { [.pan, .hold, .stamp, .text, .eraser] }

  var title: String {
    switch self {
    case .pan: return String(localized: "画像を移動")
    case .hold: return String(localized: "ホールド")
    case .stamp: return String(localized: "スタンプ")
    case .text: return String(localized: "文字")
    case .eraser: return String(localized: "消去")
    }
  }

  var icon: String {
    switch self {
    case .pan: return "hand.draw"
    case .hold: return "circle"
    case .stamp: return "seal.fill"
    case .text: return "textformat"
    case .eraser: return "eraser"
    }
  }
}

enum EditorSelection: Equatable {
  case hold(UUID)
  case stamp(UUID)
  case text(UUID)
}

enum CanvasInputMode: String, Equatable {
  case tap, drag

  var title: String { self == .tap ? String(localized: "タップ") : String(localized: "ドラッグ") }
  var icon: String { self == .tap ? "hand.tap" : "hand.draw" }
}

@MainActor
final class EditorModel: ObservableObject {
  private enum SliderEdit {
    case idle, started, recorded
  }

  @Published var content: WallContent
  @Published var tool: EditorTool = .hold
  @Published var inputMode: CanvasInputMode = .tap
  @Published var isDoodling = false
  @Published var selectedStampKind: WallStampKind = .japaneseStart
  @Published var selection: EditorSelection?
  @Published var errorMessage: String?
  @Published private(set) var detectingHold = false
  @Published var textPrompt = false
  @Published private(set) var history = EditHistory<WallContent>()
  @Published private(set) var savedContent: WallContent
  @Published private(set) var viewportRevision = 0
  private(set) var activeDoodle: WallDoodle?
  let image: UIImage
  private var preview: UIImage
  private var decodedOriginal: UIImage?
  private var originalDecoding: Task<Void, Never>?
  private(set) var document: WallDocument
  private(set) var initialTextDraft = ""
  private var gestureStart: WallContent?
  private var gestureSelection: EditorSelection?
  private var gesturePreview: WallContent?
  private(set) var textPosition = WallPoint(x: 0.5, y: 0.5)
  private var editingTextID: UUID?
  @Published private var pendingTextFontSize: Double?
  private var sliderEdit = SliderEdit.idle
  private var saveTask: Task<Void, Error>?

  init(document: WallDocument, preview: UIImage? = nil) throws {
    guard let image = UIImage(data: document.imageData) else { throw PintoError.invalidImage }
    self.document = document
    self.image = image
    self.preview = preview ?? image
    self.content = document.content
    self.savedContent = document.content
  }

  func displayImage(forPixelSize size: CGSize) -> UIImage {
    let previewPixels = max(preview.size.width, preview.size.height) * preview.scale
    let originalPixels = max(image.size.width, image.size.height) * image.scale
    guard originalPixels > previewPixels, max(size.width, size.height) > previewPixels else {
      decodedOriginal = nil
      return preview
    }
    if let decodedOriginal { return decodedOriginal }
    decodeOriginal()
    return preview
  }

  /// Drawing the undecoded original would decode the whole photo on the main thread.
  private func decodeOriginal() {
    guard originalDecoding == nil else { return }
    originalDecoding = Task { [weak self, image] in
      let decoded = await image.byPreparingForDisplay()
      guard let self else { return }
      originalDecoding = nil
      objectWillChange.send()
      decodedOriginal = decoded ?? image
    }
  }

  var dirty: Bool { content != savedContent }
  var canUndo: Bool { !history.past.isEmpty }
  var canRedo: Bool { !history.future.isEmpty }

  func change(_ update: (inout WallContent) -> Void) {
    separateSliderEdit()
    apply(update)
  }

  @discardableResult
  private func apply(recordsHistory: Bool = true, _ update: (inout WallContent) -> Void) -> Bool {
    cancelGesture()
    let before = content
    var next = before
    update(&next)
    guard next != before else { return false }
    content = next
    if recordsHistory { history.record(before, replacing: next) }
    return true
  }

  /// Style changes until `endSliderEdit()` become one undo step.
  func beginSliderEdit() { sliderEdit = .started }

  func endSliderEdit() {
    if sliderEdit == .recorded { history.discardUnchangedStep(content) }
    sliderEdit = .idle
  }

  /// Keeps an edit made during a slider drag, such as a detected hold, in its own undo step.
  private func separateSliderEdit() {
    if sliderEdit == .recorded { sliderEdit = .started }
  }

  var canvasContent: WallContent {
    guard gestureSelection == selection else { return content }
    return gesturePreview ?? content
  }

  var isSelectionGestureActive: Bool {
    gestureSelection == selection && gesturePreview != nil
  }

  func beginGesture() {
    gestureStart = content
    gestureSelection = selection
    gesturePreview = content
  }

  func endGesture() {
    defer { cancelGesture() }
    guard gestureStart == content, gestureSelection == selection,
      let preview = gesturePreview, preview != content
    else { return }
    change { $0 = preview }
  }

  func cancelGesture() {
    gestureStart = nil
    gestureSelection = nil
    gesturePreview = nil
  }

  func undo() {
    separateSliderEdit()
    cancelGesture()
    if let previous = history.undo(content) {
      content = previous
      selection = nil
    }
  }

  func redo() {
    separateSliderEdit()
    cancelGesture()
    if let next = history.redo(content) {
      content = next
      selection = nil
    }
  }

  func save(to store: WallStore) async throws {
    while let saveTask { try await saveTask.value }
    guard dirty else { return }
    let task = Task {
      defer { saveTask = nil }
      var next = document
      next.content = content
      next.updatedAt = Date()
      try await store.save(next)
      document = next
      savedContent = next.content
    }
    saveTask = task
    try await task.value
  }

  func autosave(to store: WallStore) async throws {
    guard dirty else { return }
    try await Task.sleep(for: .milliseconds(500))
    try Task.checkCancellation()
    if dirty { try await save(to: store) }
  }

  func saveImageToPhotos(
    authorize: () async throws -> Void = PhotoLibrary.requestAddAuthorization,
    using saveImage: (URL) async throws -> Void = PhotoLibrary.saveImageFile
  ) async throws {
    try await authorize()
    try Task.checkCancellation()
    let image = try await exportImage()
    defer { image.removeFile() }
    try await saveImage(image.url)
  }

  func exportImage() async throws -> ExportedImage {
    let content = content
    let originalPixels = max(image.size.width, image.size.height) * image.scale
    let requiredPixels = min(originalPixels, CGFloat(WallImageWorker.editorPreviewMaxPixels))
    let previewPixels = max(preview.size.width, preview.size.height) * preview.scale
    if previewPixels != requiredPixels {
      let prepared = try await WallImageWorker.shared.editorPreview(data: document.imageData)
      try Task.checkCancellation()
      preview = prepared
    }
    let exported = ExportedImage()
    try await WallImageWorker.writeHEIC(image: preview, content: content, to: exported.url)
    try Task.checkCancellation()
    return exported
  }

  func resetViewport() { viewportRevision += 1 }

  /// `reach` is how far a tap may miss a hold, as a fraction of the image width.
  func addHold(at position: WallPoint, reach: Double = 0) async {
    let style = content.holdStyle
    let shape = content.newHoldShape
    do {
      try Task.checkCancellation()
      let detected: Hold?
      if content.autoDetectHolds {
        detectingHold = true
        defer { detectingHold = false }
        detected = try await WallImageWorker.shared.detectHold(
          in: image, at: position, reach: reach, style: style, shape: shape)
      } else {
        detected = nil
      }
      try Task.checkCancellation()
      guard tool == .hold else { return }
      let radius = min(image.size.width, image.size.height) * 0.035
      let hold =
        detected
        ?? Hold(
          position: position, radiusX: radius / image.size.width,
          radiusY: radius / image.size.height, style: style, shape: shape)
      change { $0.holds.append(hold) }
      selection = .hold(hold.id)
    } catch is CancellationError {
    } catch {
      errorMessage = String(localized: "ホールドの輪郭を検出できませんでした。\n\(error.localizedDescription)")
    }
  }

  func selectObject(_ selection: EditorSelection) {
    self.selection = selection
    switch selection {
    case .hold: tool = .hold
    case .stamp: tool = .stamp
    case .text: tool = .text
    }
  }

  func addDrawnHold(_ hold: Hold) {
    guard tool == .hold else { return }
    change { $0.holds.append(hold) }
    selection = .hold(hold.id)
  }

  func addDrawnStamp(_ stamp: WallStamp) {
    guard tool == .stamp else { return }
    change { $0.stamps = ($0.stamps ?? []) + [stamp] }
    selection = .stamp(stamp.id)
  }

  func addStamp(at position: WallPoint) {
    let stamp = WallStamp(
      position: position.clamped(), kind: selectedStampKind, size: WallContent.defaultStampSize)
    change { $0.stamps = ($0.stamps ?? []) + [stamp] }
    selection = .stamp(stamp.id)
  }

  func beginDoodle(at position: WallPoint) {
    let style = activeStyle
    activeDoodle = WallDoodle(
      points: [position.clamped()], color: style.color, width: style.width)
  }

  func appendDoodlePoint(_ position: WallPoint) {
    let point = position.clamped()
    guard activeDoodle?.points.last != point else { return }
    activeDoodle?.points.append(point)
  }

  func finishDoodle() {
    guard let doodle = activeDoodle else { return }
    activeDoodle = nil
    change { $0.doodles = ($0.doodles ?? []) + [doodle] }
  }

  func cancelDoodle() {
    activeDoodle = nil
  }

  func removeDoodle(_ id: UUID) {
    guard content.doodles?.contains(where: { $0.id == id }) == true else { return }
    change { $0.doodles?.removeAll { $0.id == id } }
  }

  func removeSelection() {
    guard let selection else { return }
    change { content in
      switch selection {
      case .hold(let id): content.removeHold(id)
      case .stamp(let id): content.removeStamp(id)
      case .text(let id): content.texts.removeAll { $0.id == id }
      }
    }
    self.selection = nil
  }

  func promptText(
    at position: WallPoint, id: UUID? = nil, fontSize: Double? = nil
  ) {
    editingTextID = id
    pendingTextFontSize = id == nil ? fontSize : nil
    textPosition = position
    initialTextDraft = id.flatMap { id in content.texts.first { $0.id == id }?.text } ?? ""
    textPrompt = true
  }

  func commitText(_ draft: String) {
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    let style = activeStyle
    if text.isEmpty {
      if let id = editingTextID {
        change { $0.texts.removeAll { $0.id == id } }
        if selection == .text(id) { selection = nil }
      }
    } else if let id = editingTextID, let index = content.texts.firstIndex(where: { $0.id == id }) {
      change { $0.texts[index].text = text }
      selection = .text(id)
    } else {
      let annotation = WallText(position: textPosition, text: text, style: style)
      change { $0.texts.append(annotation) }
      selection = .text(annotation.id)
    }
    editingTextID = nil
    pendingTextFontSize = nil
  }

  func cancelTextPrompt() {
    editingTextID = nil
    pendingTextFontSize = nil
    textPrompt = false
  }

  var selectedHold: Hold? {
    guard case .hold(let id) = selection else { return nil }
    return content.holds.first { $0.id == id }
  }

  var selectedStamp: WallStamp? {
    guard case .stamp(let id) = selection else { return nil }
    return content.stamps?.first { $0.id == id }
  }

  var activeHoldShape: HoldShape {
    selectedHold?.effectiveShape ?? content.newHoldShape ?? .oval
  }

  func updateHoldShape(_ shape: HoldShape) {
    let storedShape: HoldShape? = shape == .oval ? nil : shape
    change { content in
      if case .hold(let id) = selection,
        let index = content.holds.firstIndex(where: { $0.id == id })
      {
        content.holds[index].shape = storedShape
      }
      content.newHoldShape = storedShape
    }
  }

  var activeStyle: MarkStyle {
    if case .text(let id) = selection, let text = content.texts.first(where: { $0.id == id }) {
      return text.style
    }
    if let hold = selectedHold {
      return hold.style
    }
    if tool == .text {
      var style = content.textStyle
      if textPrompt, selection == nil, let pendingTextFontSize {
        style.fontSize = pendingTextFontSize
      }
      return style
    }
    return content.holdStyle
  }

  var editingText: Bool {
    if case .text = selection { return true }
    return tool == .text && selection == nil
  }

  func resetStyleValue(_ keyPath: WritableKeyPath<MarkStyle, Double>) {
    let defaults = MarkStyle()
    let value = defaults[keyPath: keyPath]
    guard activeStyle[keyPath: keyPath] != value else { return }
    updateStyle { $0[keyPath: keyPath] = value }
  }

  func updateStyle(_ update: (inout MarkStyle) -> Void) {
    var style = activeStyle
    update(&style)
    if textPrompt, selection == nil, pendingTextFontSize != nil {
      pendingTextFontSize = style.fontSize
    }
    let changed = apply(recordsHistory: sliderEdit != .recorded) { content in
      if case .text(let id) = selection,
        let index = content.texts.firstIndex(where: { $0.id == id })
      {
        content.texts[index].style = style
        content.textStyle = style
      } else if case .hold(let id) = selection,
        let index = content.holds.firstIndex(where: { $0.id == id })
      {
        content.holds[index].style = style
        content.holdStyle = style
      } else if tool == .text {
        content.textStyle = style
      } else {
        content.holdStyle = style
      }
    }
    if changed, sliderEdit == .started { sliderEdit = .recorded }
  }

  func moveSelection(to point: WallPoint) {
    guard gesturePreview != nil, gestureSelection == selection else { return }
    switch selection {
    case .hold(let id):
      if let index = gesturePreview?.holds.firstIndex(where: { $0.id == id }) {
        gesturePreview?.holds[index].position = point.clamped()
      }
    case .text(let id):
      if let index = gesturePreview?.texts.firstIndex(where: { $0.id == id }) {
        gesturePreview?.texts[index].position = point.clamped()
      }
    case .stamp(let id):
      if let index = gesturePreview?.stamps?.firstIndex(where: { $0.id == id }) {
        gesturePreview?.stamps?[index].position = point.clamped()
      }
    case nil: break
    }
  }

  func resizeSelection(x: Double, y: Double, from original: WallContent) {
    guard gesturePreview != nil, gestureSelection == selection else { return }
    switch selection {
    case .hold(let id):
      if let old = original.holds.first(where: { $0.id == id }),
        let index = gesturePreview?.holds.firstIndex(where: { $0.id == id })
      {
        gesturePreview?.holds[index].radiusX = min(
          0.5, max(1 / (image.size.width * image.scale), old.radiusX * x))
        gesturePreview?.holds[index].radiusY = min(
          0.5, max(1 / (image.size.height * image.scale), old.radiusY * y))
      }
    case .text(let id):
      if let old = original.texts.first(where: { $0.id == id }),
        let index = gesturePreview?.texts.firstIndex(where: { $0.id == id })
      {
        gesturePreview?.texts[index].style.fontSize = min(
          MarkStyle.fontSizeRange.upperBound,
          max(MarkStyle.fontSizeRange.lowerBound, old.style.fontSize * max(x, y)))
      }
    case .stamp(let id):
      if let old = original.stamps?.first(where: { $0.id == id }),
        let index = gesturePreview?.stamps?.firstIndex(where: { $0.id == id })
      {
        gesturePreview?.stamps?[index].size = min(
          WallStamp.sizeRange.upperBound,
          max(WallStamp.sizeRange.lowerBound, old.size * max(x, y)))
      }
    case nil: break
    }
  }

  func rotateSelection(by degrees: Double, from original: WallContent) {
    guard gesturePreview != nil, gestureSelection == selection else { return }
    switch selection {
    case .hold(let id):
      if let old = original.holds.first(where: { $0.id == id }),
        let index = gesturePreview?.holds.firstIndex(where: { $0.id == id })
      {
        gesturePreview?.holds[index].rotation = normalizedRotation(old.effectiveRotation + degrees)
      }
    case .text(let id):
      if let old = original.texts.first(where: { $0.id == id }),
        let index = gesturePreview?.texts.firstIndex(where: { $0.id == id })
      {
        gesturePreview?.texts[index].rotation = normalizedRotation(old.effectiveRotation + degrees)
      }
    case .stamp(let id):
      if let old = original.stamps?.first(where: { $0.id == id }),
        let index = gesturePreview?.stamps?.firstIndex(where: { $0.id == id })
      {
        gesturePreview?.stamps?[index].rotation = normalizedRotation(
          old.effectiveRotation + degrees)
      }
    case nil: break
    }
  }

  var selectedRotation: Double? {
    switch selection {
    case .hold(let id): content.holds.first { $0.id == id }?.effectiveRotation
    case .text(let id): content.texts.first { $0.id == id }?.effectiveRotation
    case .stamp(let id): content.stamps?.first { $0.id == id }?.effectiveRotation
    case nil: nil
    }
  }

  private func normalizedRotation(_ degrees: Double) -> Double? {
    let normalized = degrees.truncatingRemainder(dividingBy: 360)
    return normalized == 0 ? nil : normalized
  }
}
