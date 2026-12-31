import SwiftUI
import UIKit

@MainActor
struct WallCanvas: UIViewRepresentable {
  @ObservedObject var model: EditorModel
  @Binding var imageFrame: CGRect

  func makeUIView(context: Context) -> CanvasView {
    let view = CanvasView(model: model)
    view.imageFrameChanged = { frame in
      DispatchQueue.main.async {
        if imageFrame != frame { imageFrame = frame }
      }
    }
    return view
  }

  func updateUIView(_ view: CanvasView, context: Context) {
    view.refresh()
  }

  static func dismantleUIView(_ view: CanvasView, coordinator: ()) {
    view.cancelHoldPlacements()
  }
}

@MainActor
final class CanvasView: UIView, UIGestureRecognizerDelegate {
  private static let doodlePointSpacing: CGFloat = 1.5
  var imageFrameChanged: ((CGRect) -> Void)?

  enum ResizeHandle: CaseIterable {
    case nw, n, ne, e, se, s, sw, w

    var direction: CGPoint {
      switch self {
      case .nw: return CGPoint(x: -1, y: -1)
      case .n: return CGPoint(x: 0, y: -1)
      case .ne: return CGPoint(x: 1, y: -1)
      case .e: return CGPoint(x: 1, y: 0)
      case .se: return CGPoint(x: 1, y: 1)
      case .s: return CGPoint(x: 0, y: 1)
      case .sw: return CGPoint(x: -1, y: 1)
      case .w: return CGPoint(x: -1, y: 0)
      }
    }

    func position(in frame: CGRect) -> CGPoint {
      CGPoint(
        x: frame.midX + direction.x * frame.width / 2,
        y: frame.midY + direction.y * frame.height / 2)
    }

    static func hit(
      at point: CGPoint, in frame: CGRect,
      handles: [ResizeHandle] = allCases, outerSlop: CGFloat = 0
    ) -> ResizeHandle? {
      let nearest = handles.min {
        let first = $0.position(in: frame)
        let second = $1.position(in: frame)
        return hypot(point.x - first.x, point.y - first.y)
          < hypot(point.x - second.x, point.y - second.y)
      }
      guard let nearest else { return nil }
      let position = nearest.position(in: frame)
      // 小さい選択枠では判定半径を縮め、中央に移動用の領域を残す
      let radius = max(6, hypot(frame.width, frame.height) / 2 - 12)
      let slop = frame.contains(point) ? 0 : outerSlop
      return hypot(point.x - position.x, point.y - position.y) <= min(22, radius + slop)
        ? nearest : nil
    }

    func scale(translation: CGPoint, size: CGSize, isText: Bool) -> CGSize {
      let factor = isText ? 1.0 : 2.0
      return CGSize(
        width: max(0.1, 1 + translation.x * direction.x * factor / max(1, size.width)),
        height: max(0.1, 1 + translation.y * direction.y * factor / max(1, size.height)))
    }
  }

  /// How far, in points, a tap may land from a hold and still detect it.
  private static let holdTapReach: CGFloat = 16

  private let model: EditorModel
  private var viewport = CanvasViewport()
  private var lastRevision = 0
  private var gestureOriginal: WallContent?
  private var dragOrigin = CGPoint.zero
  private var positionOrigin = WallPoint(x: 0, y: 0)
  private var resizeHandle: ResizeHandle?
  private var rotationChangesSelection = false
  private var rotationStartDegrees = 0.0
  private var transformCancelled = false
  private var rotationSnapTarget: Double?
  private var movingViewport = false
  private var resizeBase = CGSize.zero
  private var panTouchStart: CGPoint?
  private var pinchResizes = false
  private var viewportMagnifying = false
  private var lastDoodleSample: CGPoint?
  private var viewportPan: UIPanGestureRecognizer?
  private var trashDrag: UILongPressGestureRecognizer?
  private let wallPhoto = UIImageView()
  private let annotations = CanvasOverlay()
  private let selectionOverlay = CanvasOverlay()
  private let annotationPanMargin: CGFloat = 32
  private var annotationViewport = CGRect.null
  private var annotationImageFrame = CGRect.null
  private var displayedContent: WallContent?
  private var displayedAnnotationContent: WallContent?
  private var doodleBounds: [UUID: CGRect] = [:]
  private var displayedAnnotationStampID: UUID?
  private var displayedAnnotationHoldID: UUID?
  private var displayedAnnotationTextID: UUID?
  private var annotationExcludedStampID: UUID?
  private var annotationExcludedHoldID: UUID?
  private var annotationExcludedTextID: UUID?
  private var displayedSelection: EditorSelection?
  private var displayedTool: EditorTool?
  private var displayedInlineTextEditing = false
  private var indexedRoute: [UUID] = []
  private var routeNumbers: [UUID: Int] = [:]
  private let resetViewportButton = UIButton(type: .system)
  private let inputModeButton = UIButton(type: .system)
  private let deleteSelectionButton = UIButton(type: .system)
  private let trashTarget = UIImageView(image: UIImage(systemName: "trash.fill"))
  private var trashDragStart: CGPoint?
  private var trashHovered = false
  private var pendingHoldPositions: [(position: WallPoint, reach: Double)] = []
  private var holdPlacementTask: Task<Void, Never>?
  private var placementDrawingStart: CGPoint?
  private var holdDraft: Hold?
  private var stampDraft: WallStamp?
  private var textDraftRect: CGRect?
  private var textDraftPosition: WallPoint?
  private var textDraftFontSize: Double?

  init(model: EditorModel) {
    self.model = model
    super.init(frame: .zero)
    backgroundColor = UIColor(hex: "#E9E8E1")
    clipsToBounds = true
    isMultipleTouchEnabled = true
    wallPhoto.contentMode = .scaleToFill
    wallPhoto.isUserInteractionEnabled = false
    addSubview(wallPhoto)
    addSubview(annotations)
    addSubview(selectionOverlay)
    annotations.paint = { [weak self] context in self?.drawAnnotations(in: context) }
    selectionOverlay.paint = { [weak self] context in self?.drawSelection(in: context) }
    accessibilityLabel = String(localized: "課題の編集キャンバス")
    updateAccessibilityHint()
    var resetConfiguration: UIButton.Configuration
    if #available(iOS 26, *) {
      resetConfiguration = .glass()
    } else {
      resetConfiguration = .filled()
      resetConfiguration.baseBackgroundColor = .secondarySystemBackground
    }
    resetConfiguration.image = UIImage(systemName: "arrow.counterclockwise")
    resetConfiguration.cornerStyle = .capsule
    resetConfiguration.baseForegroundColor = .label
    resetViewportButton.configuration = resetConfiguration
    resetViewportButton.accessibilityLabel = String(localized: "画像を元の位置に戻す")
    resetViewportButton.accessibilityHint = String(localized: "表示位置と拡大率を初期状態に戻します")
    resetViewportButton.accessibilityIdentifier = "canvasResetViewport"
    resetViewportButton.addTarget(self, action: #selector(resetViewport), for: .touchUpInside)
    addSubview(resetViewportButton)
    var inputModeConfiguration: UIButton.Configuration
    if #available(iOS 26, *) {
      inputModeConfiguration = .glass()
    } else {
      inputModeConfiguration = .filled()
      inputModeConfiguration.baseBackgroundColor = .secondarySystemBackground
    }
    inputModeConfiguration.cornerStyle = .capsule
    inputModeConfiguration.imagePadding = 0
    inputModeConfiguration.contentInsets = NSDirectionalEdgeInsets(
      top: 6, leading: 6, bottom: 6, trailing: 6)
    inputModeButton.configuration = inputModeConfiguration
    inputModeButton.accessibilityIdentifier = "canvasInputMode"
    inputModeButton.addTarget(self, action: #selector(toggleInputMode), for: .touchUpInside)
    updateInputModeButton()
    addSubview(inputModeButton)
    var deleteConfiguration: UIButton.Configuration
    if #available(iOS 26, *) {
      deleteConfiguration = .glass()
    } else {
      deleteConfiguration = .filled()
      deleteConfiguration.baseBackgroundColor = .secondarySystemBackground
    }
    deleteConfiguration.image = UIImage(systemName: "trash")?.withTintColor(
      .systemRed, renderingMode: .alwaysOriginal)
    deleteConfiguration.cornerStyle = .capsule
    deleteConfiguration.baseForegroundColor = .systemRed
    deleteSelectionButton.configuration = deleteConfiguration
    deleteSelectionButton.accessibilityLabel = String(localized: "削除")
    deleteSelectionButton.accessibilityHint = String(localized: "選択中の編集項目を削除します")
    deleteSelectionButton.accessibilityIdentifier = "canvasDeleteSelection"
    deleteSelectionButton.isEnabled = model.selection != nil
    deleteSelectionButton.addTarget(
      self, action: #selector(deleteSelection), for: .touchUpInside)
    addSubview(deleteSelectionButton)
    trashTarget.contentMode = .center
    trashTarget.preferredSymbolConfiguration = UIImage.SymbolConfiguration(
      pointSize: 28, weight: .semibold)
    trashTarget.tintColor = .systemRed
    trashTarget.backgroundColor = .secondarySystemBackground
    trashTarget.layer.cornerRadius = 32
    trashTarget.layer.borderColor = UIColor.systemRed.cgColor
    trashTarget.layer.borderWidth = 2
    trashTarget.isHidden = true
    trashTarget.isAccessibilityElement = true
    trashTarget.accessibilityLabel = String(localized: "ここにドラッグして離すと削除")
    trashTarget.accessibilityIdentifier = "canvasTrashTarget"
    addSubview(trashTarget)
    let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
    let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
    pan.maximumNumberOfTouches = 1
    let longPress = UILongPressGestureRecognizer(target: self, action: #selector(trashDragged(_:)))
    longPress.minimumPressDuration = 0.5
    trashDrag = longPress
    tap.require(toFail: longPress)
    pan.require(toFail: longPress)
    let twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(viewportPanned(_:)))
    twoFingerPan.minimumNumberOfTouches = 2
    twoFingerPan.maximumNumberOfTouches = 2
    viewportPan = twoFingerPan
    let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
    let rotation = UIRotationGestureRecognizer(target: self, action: #selector(rotated(_:)))
    let gestures: [UIGestureRecognizer] = [tap, pan, twoFingerPan, pinch, rotation, longPress]
    for gesture in gestures {
      gesture.delegate = self
      addGestureRecognizer(gesture)
    }
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  override func layoutSubviews() {
    super.layoutSubviews()
    selectionOverlay.frame = bounds
    updateLayers()
    let buttonSize: CGFloat = 44
    let inset: CGFloat = 8
    resetViewportButton.frame = CGRect(
      x: max(bounds.minX, bounds.maxX - buttonSize - inset),
      y: max(bounds.minY, bounds.maxY - buttonSize - inset),
      width: buttonSize, height: buttonSize)
    inputModeButton.frame = CGRect(
      x: bounds.minX + inset,
      y: max(bounds.minY, bounds.maxY - buttonSize - inset),
      width: buttonSize, height: buttonSize)
    deleteSelectionButton.frame = CGRect(
      x: resetViewportButton.frame.minX,
      y: max(bounds.minY, resetViewportButton.frame.minY - buttonSize - inset),
      width: buttonSize, height: buttonSize)
    trashTarget.bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
    trashTarget.center = CGPoint(x: bounds.midX, y: max(32, bounds.maxY - 56))
  }

  func refresh() {
    if model.tool != .hold { cancelHoldPlacements() }
    updateInputModeButton()
    updateAccessibilityHint()
    deleteSelectionButton.isEnabled = model.selection != nil
    if lastRevision != model.viewportRevision {
      viewport = CanvasViewport()
      lastRevision = model.viewportRevision
    }
    updateLayers()
  }

  private func updateAccessibilityHint() {
    let placementHint: String
    if model.inputMode == .drag {
      switch model.tool {
      case .hold:
        placementHint = String(localized: "空白をドラッグしてホールドを描画。")
      case .stamp:
        placementHint = String(localized: "空白をドラッグしてスタンプの位置と大きさを決めます。")
      case .text where !model.isDoodling:
        placementHint = String(localized: "空白をドラッグして文字の位置と大きさを決めます。")
      default:
        placementHint = String(localized: "タップして配置。ドラッグして移動。")
      }
    } else {
      placementHint = String(localized: "タップして配置。ドラッグして移動。")
    }
    accessibilityHint = [
      placementHint,
      String(localized: "ラクガキモードではドラッグして線を描画。"),
      String(localized: "選択枠の四角い点をドラッグしてサイズ変更。"),
      String(localized: "選択中は2本指のピンチでサイズ変更、指を回して角度変更。"),
      String(localized: "選択物を長押ししてゴミ箱へドラッグすると削除。"),
      String(localized: "キャンバスを2本指で移動・拡大。"),
    ].joined(separator: " ")
  }

  @objc private func resetViewport() {
    model.resetViewport()
    refresh()
  }

  @objc private func toggleInputMode() {
    model.inputMode = model.inputMode == .tap ? .drag : .tap
    refresh()
  }

  private func updateInputModeButton() {
    guard var configuration = inputModeButton.configuration else { return }
    configuration.title = nil
    configuration.image = UIImage(systemName: model.inputMode.icon)
    inputModeButton.configuration = configuration
    inputModeButton.accessibilityLabel = String(localized: "入力方法")
    inputModeButton.accessibilityValue = model.inputMode.title
    inputModeButton.accessibilityHint = String(localized: "タップして入力方法を切り替えます")
  }

  @objc private func deleteSelection() {
    model.removeSelection()
    refresh()
  }

  private var imageRect: CGRect {
    viewport.imageRect(in: bounds, imageSize: model.image.size)
  }

  private func updateLayers() {
    let frame = imageRect
    let content = model.canvasContent
    let inlineTextEditing = model.textPrompt && model.inputMode == .drag
    let selectionToExclude =
      model.isSelectionGestureActive || model.textPrompt ? model.selection : nil
    let viewportChanged = wallPhoto.frame != frame
    if viewportChanged { imageFrameChanged?(frame) }
    let contentChanged = displayedContent != content
    let selectedStampID: UUID?
    if case .stamp(let id) = selectionToExclude {
      selectedStampID = id
    } else {
      selectedStampID = nil
    }
    let selectedHoldID: UUID?
    if case .hold(let id) = selectionToExclude {
      selectedHoldID = id
    } else {
      selectedHoldID = nil
    }
    let selectedTextID: UUID?
    if case .text(let id) = selectionToExclude {
      selectedTextID = id
    } else {
      selectedTextID = nil
    }
    let annotationContentChanged =
      displayedAnnotationContent != model.content
      || displayedAnnotationStampID != selectedStampID
      || displayedAnnotationHoldID != selectedHoldID
      || displayedAnnotationTextID != selectedTextID
    if displayedAnnotationContent != model.content {
      let doodleIDs = Set((model.content.doodles ?? []).map(\.id))
      doodleBounds = doodleBounds.filter { doodleIDs.contains($0.key) }
    }
    let scale = max(1, traitCollection.displayScale)
    let displayImage = model.displayImage(
      forPixelSize: CGSize(width: frame.width * scale, height: frame.height * scale))
    if wallPhoto.image !== displayImage { wallPhoto.image = displayImage }
    if viewportChanged { wallPhoto.frame = frame }
    annotationExcludedStampID = selectedStampID
    annotationExcludedHoldID = selectedHoldID
    annotationExcludedTextID = selectedTextID
    updateAnnotationLayer(frame: frame, contentChanged: annotationContentChanged)
    if annotationContentChanged {
      displayedAnnotationContent = model.content
      displayedAnnotationStampID = selectedStampID
      displayedAnnotationHoldID = selectedHoldID
      displayedAnnotationTextID = selectedTextID
    }
    if contentChanged { displayedContent = content }
    if displayedSelection != model.selection || displayedTool != model.tool {
      updateAccessibilityActions()
    }
    if viewportChanged || contentChanged || displayedSelection != model.selection
      || displayedInlineTextEditing != inlineTextEditing
      || displayedTool != model.tool
    {
      displayedSelection = model.selection
      displayedTool = model.tool
      displayedInlineTextEditing = inlineTextEditing
      selectionOverlay.setNeedsDisplay()
    }
  }

  private func updateAccessibilityActions() {
    guard model.selection != nil,
      model.tool == .hold || model.tool == .stamp || model.tool == .text
    else {
      accessibilityCustomActions = nil
      return
    }
    accessibilityCustomActions = [
      UIAccessibilityCustomAction(
        name: String(localized: "90度時計回りに回転"), target: self,
        selector: #selector(rotateSelectedClockwise)),
      UIAccessibilityCustomAction(
        name: String(localized: "90度反時計回りに回転"), target: self,
        selector: #selector(rotateSelectedCounterclockwise)),
    ]
  }

  @objc private func rotateSelectedClockwise() -> Bool {
    rotateSelected(by: 90)
  }

  @objc private func rotateSelectedCounterclockwise() -> Bool {
    rotateSelected(by: -90)
  }

  private func rotateSelected(by degrees: Double) -> Bool {
    guard model.selection != nil,
      model.tool == .hold || model.tool == .stamp || model.tool == .text
    else { return false }
    let original = model.content
    model.beginGesture()
    model.rotateSelection(by: degrees, from: original)
    model.endGesture()
    updateLayers()
    return true
  }

  private func beginSelectionTransform() {
    guard gestureOriginal == nil else { return }
    gestureOriginal = model.content
    transformCancelled = false
    model.beginGesture()
  }

  private func finishSelectionTransform(cancelled: Bool = false) {
    if cancelled { transformCancelled = true }
    guard !pinchResizes, !rotationChangesSelection else { return }
    if gestureOriginal != nil {
      if transformCancelled {
        model.cancelGesture()
      } else {
        model.endGesture()
      }
    }
    gestureOriginal = nil
    transformCancelled = false
    setRotationSnapTarget(nil)
  }

  private func applyRotationDelta(_ delta: Double, from original: WallContent) {
    guard !transformCancelled else { return }
    let requested = rotationStartDegrees + delta
    let nearestHorizontal = (requested / 180).rounded() * 180
    let snapTarget = abs(requested - nearestHorizontal) <= 5 ? nearestHorizontal : nil
    setRotationSnapTarget(snapTarget)
    let target = snapTarget ?? requested
    model.rotateSelection(by: target - rotationStartDegrees, from: original)
  }

  private func setRotationSnapTarget(_ target: Double?) {
    guard rotationSnapTarget != target else { return }
    rotationSnapTarget = target
    selectionOverlay.setNeedsDisplay()
    if target != nil { UISelectionFeedbackGenerator().selectionChanged() }
  }

  private func updateAnnotationLayer(frame: CGRect, contentChanged: Bool) {
    let viewport = bounds.insetBy(dx: -annotationPanMargin, dy: -annotationPanMargin)
    let dx = frame.minX - annotationImageFrame.minX
    let dy = frame.minY - annotationImageFrame.minY
    // Reuse the backing store until panning would reveal pixels outside its margin.
    if annotationViewport == viewport, annotationImageFrame.size == frame.size,
      !contentChanged, abs(dx) <= annotationPanMargin, abs(dy) <= annotationPanMargin
    {
      annotations.transform = CGAffineTransform(translationX: dx, y: dy)
    } else if !contentChanged, annotationViewport == viewport,
      let transform = magnifiedAnnotationTransform(for: frame)
    {
      annotations.transform = transform
    } else {
      if annotationViewport != viewport {
        annotationViewport = viewport
        annotations.bounds = CGRect(origin: .zero, size: viewport.size)
        annotations.center = CGPoint(x: viewport.midX, y: viewport.midY)
      }
      annotationImageFrame = frame
      annotations.transform = .identity
      annotations.setNeedsDisplay()
    }
  }

  /// Returns nil when the drawn annotations can't stand in for a redraw during a pinch.
  private func magnifiedAnnotationTransform(for frame: CGRect) -> CGAffineTransform? {
    guard viewportMagnifying, annotationImageFrame.width > 0 else { return nil }
    let scale = frame.width / annotationImageFrame.width
    // Redraw before scaling makes the annotations noticeably blurry.
    guard (0.5...2).contains(scale) else { return nil }
    // The transform is applied around the layer's center.
    let center = CGPoint(x: annotationViewport.midX, y: annotationViewport.midY)
    let transform = CGAffineTransform(
      a: scale, b: 0, c: 0, d: scale,
      tx: frame.minX - center.x + (center.x - annotationImageFrame.minX) * scale,
      ty: frame.minY - center.y + (center.y - annotationImageFrame.minY) * scale)
    let covered = CGRect(
      x: center.x + transform.tx - annotationViewport.width * scale / 2,
      y: center.y + transform.ty - annotationViewport.height * scale / 2,
      width: annotationViewport.width * scale, height: annotationViewport.height * scale)
    let visible = bounds.intersection(frame)
    return visible.isEmpty || covered.contains(visible) ? transform : nil
  }

  private func drawAnnotations(in context: CGContext) {
    let imageFrame = annotationImageFrame
    guard imageFrame.width > 0 else { return }
    // Keep the active annotation out of this layer so its gesture preview can be drawn above it.
    let content = model.content
    if indexedRoute != content.route {
      indexedRoute = content.route
      routeNumbers = SceneRenderer.routeNumbers(for: indexedRoute)
    }
    context.saveGState()
    context.translateBy(
      x: imageFrame.minX - annotationViewport.minX,
      y: imageFrame.minY - annotationViewport.minY)
    SceneRenderer.drawAnnotations(
      content: content, size: imageFrame.size, context: context, routeNumbers: routeNumbers,
      excludingStampID: annotationExcludedStampID, excludingHoldID: annotationExcludedHoldID,
      excludingTextID: annotationExcludedTextID)
    context.restoreGState()
  }

  private func drawSelection(in context: CGContext) {
    guard imageRect.width > 0 else { return }
    let content = model.canvasContent
    if rotationSnapTarget != nil, let frame = selectionRect() {
      let guide = UIBezierPath()
      guide.move(to: CGPoint(x: imageRect.minX, y: frame.midY))
      guide.addLine(to: CGPoint(x: imageRect.maxX, y: frame.midY))
      guide.lineWidth = 1
      UIColor.systemBlue.withAlphaComponent(0.7).setStroke()
      guide.stroke()
    }
    context.saveGState()
    context.clip(to: imageRect)
    context.translateBy(x: imageRect.minX, y: imageRect.minY)
    if model.isSelectionGestureActive || model.textPrompt {
      switch model.selection {
      case .hold(let id):
        if let hold = content.holds.first(where: { $0.id == id }) {
          SceneRenderer.drawHold(
            hold, content: content, size: imageRect.size,
            routeNumber: content.effectiveShowRouteNumbers
              ? content.route.firstIndex(of: id).map { $0 + 1 } : nil)
        }
      case .text(let id):
        if !(model.textPrompt && model.inputMode == .drag),
          let text = content.texts.first(where: { $0.id == id })
        {
          SceneRenderer.drawText(text, size: imageRect.size, context: context)
        }
      case .stamp(let id):
        if let stamp = content.stamps?.first(where: { $0.id == id }) {
          SceneRenderer.drawStamp(stamp, size: imageRect.size, context: context)
        }
      case nil: break
      }
    }
    if let holdDraft {
      SceneRenderer.drawHold(holdDraft, content: model.content, size: imageRect.size)
    }
    if let stampDraft {
      SceneRenderer.drawStamp(stampDraft, size: imageRect.size, context: context)
    }
    if let doodle = model.activeDoodle {
      SceneRenderer.drawDoodle(doodle, size: imageRect.size, context: context)
    }
    context.restoreGState()
    if let textDraftRect {
      let path = UIBezierPath(rect: textDraftRect)
      path.lineWidth = 1
      UIColor.systemBlue.withAlphaComponent(0.7).setStroke()
      path.stroke()
    }
    if !(model.textPrompt && model.inputMode == .drag),
      let frame = selectionUnrotatedRect()
    {
      let selectionFrame = frame.insetBy(dx: -5, dy: -5)
      let transform = SceneRenderer.rotationTransform(around: frame, degrees: selectedRotation)
      let path = UIBezierPath(rect: selectionFrame)
      path.apply(transform)
      UIColor.systemBlue.setStroke()
      path.lineWidth = 1
      path.stroke()
      for handle in resizeHandles {
        let point = handle.position(in: selectionFrame).applying(transform)
        let handlePath = UIBezierPath(
          rect: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8))
        UIColor.white.setFill()
        handlePath.fill()
        handlePath.lineWidth = 1
        handlePath.stroke()
      }
    }
  }

  private var selectedRotation: Double {
    switch model.selection {
    case .hold(let id):
      model.canvasContent.holds.first { $0.id == id }?.effectiveRotation ?? 0
    case .text(let id):
      model.canvasContent.texts.first { $0.id == id }?.effectiveRotation ?? 0
    case .stamp(let id):
      model.canvasContent.stamps?.first { $0.id == id }?.effectiveRotation ?? 0
    case nil: 0
    }
  }

  private func selectionUnrotatedRect() -> CGRect? {
    let content = model.canvasContent
    let rect: CGRect?
    switch model.selection {
    case .hold(let id):
      rect = content.holds.first(where: { $0.id == id }).map {
        SceneRenderer.holdRect($0, content: content, size: imageRect.size)
      }
    case .text(let id):
      rect = content.texts.first(where: { $0.id == id }).map {
        SceneRenderer.textDrawingRect($0, size: imageRect.size)
      }
    case .stamp(let id):
      rect = content.stamps?.first(where: { $0.id == id }).map {
        SceneRenderer.stampDrawingRect($0, size: imageRect.size)
      }
    case nil: rect = nil
    }
    return rect?.offsetBy(dx: imageRect.minX, dy: imageRect.minY)
  }

  private var resizeHandles: [ResizeHandle] {
    guard model.tool == .hold || model.tool == .stamp || model.tool == .text else { return [] }
    switch model.selection {
    case .hold, .stamp, .text: return [.nw, .ne, .se, .sw]
    case nil: return []
    }
  }

  func resizeHandle(at point: CGPoint) -> ResizeHandle? {
    guard let frame = selectionUnrotatedRect()?.insetBy(dx: -5, dy: -5) else { return nil }
    let localPoint = point.applying(
      SceneRenderer.rotationTransform(around: frame, degrees: -selectedRotation))
    let outerSlop: CGFloat = if case .hold = model.selection { 4 } else { 0 }
    return ResizeHandle.hit(
      at: localPoint, in: frame, handles: resizeHandles, outerSlop: outerSlop)
  }

  private func local(_ point: CGPoint) -> CGPoint {
    CanvasViewport.local(point, in: imageRect)
  }

  private func normalized(_ point: CGPoint) -> WallPoint {
    CanvasViewport.normalized(point, in: imageRect)
  }

  private func selectionRect() -> CGRect? {
    selectionUnrotatedRect().map {
      SceneRenderer.rotatedRect($0, degrees: selectedRotation)
    }
  }

  private func hit(_ point: CGPoint, includingHolds: Bool = true) -> EditorSelection? {
    let p = local(point)
    let size = imageRect.size
    let content = model.canvasContent
    for stamp in (content.stamps ?? []).reversed() {
      let rect = SceneRenderer.stampDrawingRect(stamp, size: size).insetBy(dx: -8, dy: -8)
      if SceneRenderer.contains(p, in: rect, rotation: stamp.effectiveRotation) {
        return .stamp(stamp.id)
      }
    }
    for text in content.texts.reversed() {
      let rect = SceneRenderer.textDrawingRect(text, size: size).insetBy(dx: -8, dy: -8)
      if SceneRenderer.contains(p, in: rect, rotation: text.effectiveRotation) {
        return .text(text.id)
      }
    }
    guard includingHolds else { return nil }
    for hold in content.holds.reversed() {
      if SceneRenderer.holdPath(hold, content: content, size: size, padding: 8).contains(p) {
        return .hold(hold.id)
      }
    }
    return nil
  }

  @objc private func tapped(_ gesture: UITapGestureRecognizer) {
    let point = gesture.location(in: self)
    guard imageRect.contains(point) else {
      model.selection = nil
      return
    }
    let target = hit(point, includingHolds: model.tool != .text)
    switch model.tool {
    case .pan: model.selection = nil
    case .eraser:
      if let doodle = doodle(at: point) {
        model.removeDoodle(doodle.id)
      } else {
        model.selection = target
        model.removeSelection()
      }
    case .stamp:
      if case .stamp(let id) = target {
        model.selectObject(.stamp(id))
      } else if model.inputMode == .tap {
        model.addStamp(at: normalized(point))
      } else {
        model.selection = nil
      }
    case .hold:
      if let target {
        if case .hold = target { model.selection = target }
      } else if model.inputMode == .tap {
        enqueueHold(at: normalized(point))
      } else {
        model.selection = nil
      }
    case .text:
      guard !model.isDoodling else { return }
      if case .text(let id) = target,
        let text = model.content.texts.first(where: { $0.id == id })
      {
        model.selectObject(.text(id))
        model.promptText(at: text.position, id: id)
      } else {
        model.selection = nil
        if model.inputMode == .tap {
          model.promptText(at: normalized(point))
        }
      }
    }
    updateLayers()
  }

  private func doodle(at point: CGPoint) -> WallDoodle? {
    let target = local(point)
    let unit = SceneRenderer.markUnit(for: imageRect.size)
    for doodle in (model.content.doodles ?? []).reversed() {
      guard let first = doodle.points.first else { continue }
      guard let bounds = doodleBounds[doodle.id] ?? normalizedBounds(of: doodle) else {
        continue
      }
      doodleBounds[doodle.id] = bounds
      let hitWidth = max(16, CGFloat(doodle.width) * unit + 12)
      let hitBounds = CGRect(
        x: bounds.minX * imageRect.width, y: bounds.minY * imageRect.height,
        width: bounds.width * imageRect.width, height: bounds.height * imageRect.height
      ).insetBy(dx: -hitWidth / 2, dy: -hitWidth / 2)
      guard hitBounds.contains(target) else { continue }
      let path = UIBezierPath()
      path.move(to: SceneRenderer.point(first, in: imageRect.size))
      for position in doodle.points.dropFirst() {
        path.addLine(to: SceneRenderer.point(position, in: imageRect.size))
      }
      if doodle.points.count == 1 {
        path.addLine(to: SceneRenderer.point(first, in: imageRect.size))
      }
      let hitPath = path.cgPath.copy(
        strokingWithWidth: hitWidth, lineCap: .round, lineJoin: .round, miterLimit: 0)
      if UIBezierPath(cgPath: hitPath).contains(target) { return doodle }
    }
    return nil
  }

  private func normalizedBounds(of doodle: WallDoodle) -> CGRect? {
    guard let first = doodle.points.first else { return nil }
    var minX = first.x
    var maxX = first.x
    var minY = first.y
    var maxY = first.y
    for point in doodle.points.dropFirst() {
      minX = min(minX, point.x)
      maxX = max(maxX, point.x)
      minY = min(minY, point.y)
      maxY = max(maxY, point.y)
    }
    return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
  }

  func cancelHoldPlacements() {
    holdPlacementTask?.cancel()
    holdPlacementTask = nil
    pendingHoldPositions.removeAll()
  }

  private func enqueueHold(at position: WallPoint) {
    // The zoom can change while a placement waits, so keep the reach the tap had.
    pendingHoldPositions.append((position, Self.holdTapReach / imageRect.width))
    guard holdPlacementTask == nil else { return }
    holdPlacementTask = Task { [weak self, model] in
      while !Task.isCancelled, let (position, reach) = self?.nextHoldPosition(),
        model.tool == .hold
      {
        if let target = self?.targetForHoldPlacement(at: position) {
          if case .hold = target { model.selection = target }
        } else {
          await model.addHold(at: position, reach: reach)
        }
        guard !Task.isCancelled else { return }
        self?.updateLayers()
      }
      if !Task.isCancelled { self?.cancelHoldPlacements() }
    }
  }

  private func nextHoldPosition() -> (position: WallPoint, reach: Double)? {
    pendingHoldPositions.isEmpty ? nil : pendingHoldPositions.removeFirst()
  }

  private func targetForHoldPlacement(at position: WallPoint) -> EditorSelection? {
    hit(CanvasViewport.canvasPoint(position, in: imageRect))
  }

  @objc private func trashDragged(_ gesture: UILongPressGestureRecognizer) {
    let point = gesture.location(in: self)
    switch gesture.state {
    case .began:
      guard beginTrashDrag(at: point) else { return }
    case .changed:
      updateTrashDrag(at: point)
    case .ended:
      guard trashDragStart != nil else { return }
      updateTrashDrag(at: point)
      if trashHovered {
        model.cancelGesture()
        model.removeSelection()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
      } else {
        model.endGesture()
      }
      hideTrashTarget()
    case .cancelled, .failed:
      guard trashDragStart != nil else { return }
      model.cancelGesture()
      hideTrashTarget()
    default: break
    }
    updateLayers()
  }

  private func beginTrashDrag(at point: CGPoint) -> Bool {
    guard model.tool == .hold || model.tool == .stamp || model.tool == .text,
      model.selection != nil,
      resizeHandle(at: point) == nil,
      hit(point) == model.selection, let frame = selectionRect(),
      let position = selectionPosition()
    else { return false }
    positionOrigin = position
    guard frame.width > 0, imageRect.width > 0, imageRect.height > 0 else { return false }
    model.beginGesture()
    trashDragStart = point
    trashTarget.isHidden = false
    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    updateTrashDrag(at: point)
    return true
  }

  private func selectionPosition() -> WallPoint? {
    switch model.selection {
    case .hold(let id):
      return model.content.holds.first(where: { $0.id == id })?.position
    case .text(let id):
      return model.content.texts.first(where: { $0.id == id })?.position
    case .stamp(let id):
      return model.content.stamps?.first(where: { $0.id == id })?.position
    case nil:
      return nil
    }
  }

  private func updateTrashDrag(at point: CGPoint) {
    guard let start = trashDragStart else { return }
    model.moveSelection(
      to: WallPoint(
        x: positionOrigin.x + (point.x - start.x) / imageRect.width,
        y: positionOrigin.y + (point.y - start.y) / imageRect.height
      ))
    let dropArea = CGRect(
      x: trashTarget.center.x - 44, y: trashTarget.center.y - 44, width: 88, height: 88)
    let hovered = hypot(point.x - start.x, point.y - start.y) > 12 && dropArea.contains(point)
    if hovered != trashHovered {
      trashHovered = hovered
      trashTarget.backgroundColor = hovered ? .systemRed : .secondarySystemBackground
      trashTarget.tintColor = hovered ? .white : .systemRed
      trashTarget.transform = hovered ? CGAffineTransform(scaleX: 1.15, y: 1.15) : .identity
      if hovered { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }
  }

  private func hideTrashTarget() {
    trashDragStart = nil
    trashHovered = false
    trashTarget.isHidden = true
    trashTarget.transform = .identity
    trashTarget.backgroundColor = .secondarySystemBackground
    trashTarget.tintColor = .systemRed
  }

  @objc private func panned(_ gesture: UIPanGestureRecognizer) {
    let translation = gesture.translation(in: self)
    switch gesture.state {
    case .began:
      let location = gesture.location(in: self)
      let start =
        panTouchStart
        ?? CGPoint(x: location.x - translation.x, y: location.y - translation.y)
      panTouchStart = nil
      guard beginPan(at: start) else { return }
    case .changed:
      updatePan(translation: translation, location: gesture.location(in: self))
    case .ended:
      if let start = placementDrawingStart {
        updatePlacementDraft(from: start, to: gesture.location(in: self))
        switch model.tool {
        case .hold:
          if let holdDraft { model.addDrawnHold(holdDraft) }
        case .stamp:
          if let stampDraft { model.addDrawnStamp(stampDraft) }
        case .text:
          if let textDraftPosition, let textDraftFontSize {
            model.promptText(at: textDraftPosition, fontSize: textDraftFontSize)
          }
        case .pan, .eraser:
          break
        }
        clearPlacementDraft()
      } else if model.activeDoodle != nil {
        appendDoodlePoint(at: gesture.location(in: self))
        model.finishDoodle()
        lastDoodleSample = nil
      }
      if gestureOriginal != nil { model.endGesture() }
      gestureOriginal = nil
      resizeHandle = nil
    case .cancelled, .failed:
      if gestureOriginal != nil { model.cancelGesture() }
      gestureOriginal = nil
      if placementDrawingStart != nil { clearPlacementDraft() }
      if model.activeDoodle != nil {
        model.cancelDoodle()
        lastDoodleSample = nil
        selectionOverlay.setNeedsDisplay()
      }
      resizeHandle = nil
    default: break
    }
    updateLayers()
  }

  private func beginPan(at start: CGPoint) -> Bool {
    movingViewport = model.tool == .pan
    dragOrigin = viewport.offset
    guard !movingViewport else { return false }
    if model.tool == .text, model.isDoodling {
      guard imageRect.contains(start) else { return false }
      model.selection = nil
      model.beginDoodle(at: normalized(start))
      lastDoodleSample = start
      return true
    }

    let supportsObjectEditing =
      model.tool == .hold || model.tool == .stamp || model.tool == .text
    resizeHandle = resizeHandle(at: start)
    if resizeHandle == nil {
      let target = hit(start)
      if model.inputMode == .drag, supportsObjectEditing, imageRect.contains(start), target == nil {
        model.selection = nil
        placementDrawingStart = start
        updatePlacementDraft(from: start, to: start)
        return true
      }
      if supportsObjectEditing, let target {
        model.selectObject(target)
      } else {
        model.selection = target
      }
    }
    guard model.selection != nil, supportsObjectEditing else { return false }
    gestureOriginal = model.content
    model.beginGesture()
    if let frame = selectionUnrotatedRect() { resizeBase = frame.size }
    guard let position = selectionPosition() else { return false }
    positionOrigin = position
    return true
  }

  private func updatePan(translation: CGPoint, location: CGPoint) {
    if movingViewport {
      viewport.pan(by: translation, from: dragOrigin)
      return
    }
    if let start = placementDrawingStart {
      updatePlacementDraft(from: start, to: location)
      return
    }
    if model.activeDoodle != nil {
      if appendDoodlePoint(at: location) { redrawLastDoodleSegment() }
      return
    }
    guard let original = gestureOriginal else { return }
    if let handle = resizeHandle {
      let scale = selectionResizeScale(for: handle, translation: translation)
      model.resizeSelection(x: scale.width, y: scale.height, from: original)
    } else {
      model.moveSelection(
        to: WallPoint(
          x: positionOrigin.x + translation.x / imageRect.width,
          y: positionOrigin.y + translation.y / imageRect.height))
    }
  }

  private func updatePlacementDraft(from start: CGPoint, to end: CGPoint) {
    switch model.tool {
    case .hold:
      updateHoldDraft(from: start, to: end)
    case .stamp:
      updateStampDraft(from: start, to: end)
    case .text:
      updateTextDraft(from: start, to: end)
    case .pan, .eraser:
      break
    }
  }

  private func drawingRect(from start: CGPoint, to end: CGPoint) -> CGRect? {
    guard imageRect.width > 0, imageRect.height > 0 else { return nil }
    let boundedStart = CGPoint(
      x: min(max(start.x, imageRect.minX), imageRect.maxX),
      y: min(max(start.y, imageRect.minY), imageRect.maxY))
    let boundedEnd = CGPoint(
      x: min(max(end.x, imageRect.minX), imageRect.maxX),
      y: min(max(end.y, imageRect.minY), imageRect.maxY))
    return CGRect(
      x: min(boundedStart.x, boundedEnd.x),
      y: min(boundedStart.y, boundedEnd.y),
      width: abs(boundedEnd.x - boundedStart.x),
      height: abs(boundedEnd.y - boundedStart.y))
  }

  private func updateHoldDraft(from start: CGPoint, to end: CGPoint) {
    guard let rect = drawingRect(from: start, to: end) else { return }
    var radiusX = max(3, rect.width / 2)
    var radiusY = max(3, rect.height / 2)
    let shape = model.content.newHoldShape ?? .oval
    if shape == .oval && !model.content.allowEllipses {
      let radius = max(radiusX, radiusY)
      radiusX = radius
      radiusY = radius
    }
    holdDraft = Hold(
      position: normalized(CGPoint(x: rect.midX, y: rect.midY)),
      radiusX: Double(radiusX / imageRect.width),
      radiusY: Double(radiusY / imageRect.height),
      style: model.content.holdStyle,
      shape: model.content.newHoldShape)
    selectionOverlay.setNeedsDisplay()
  }

  private func updateStampDraft(from start: CGPoint, to end: CGPoint) {
    guard let rect = drawingRect(from: start, to: end) else { return }
    let probe = WallStamp(
      position: WallPoint(x: 0.5, y: 0.5), kind: model.selectedStampKind)
    let probeRect = SceneRenderer.stampDrawingRect(probe, size: imageRect.size)
    let aspectRatio = probeRect.width / max(probeRect.height, 1)
    let height = max(12, min(rect.height, rect.width / aspectRatio))
    let size = Double(height / SceneRenderer.markUnit(for: imageRect.size))
    stampDraft = WallStamp(
      position: normalized(CGPoint(x: rect.midX, y: rect.midY)),
      kind: model.selectedStampKind,
      size: min(WallStamp.sizeRange.upperBound, max(WallStamp.sizeRange.lowerBound, size)))
    selectionOverlay.setNeedsDisplay()
  }

  private func updateTextDraft(from start: CGPoint, to end: CGPoint) {
    guard let rect = drawingRect(from: start, to: end) else { return }
    let previewWidth = min(imageRect.width, max(6, rect.width))
    let previewHeight = min(imageRect.height, max(6, rect.height))
    let previewRect = CGRect(
      x: min(max(rect.midX - previewWidth / 2, imageRect.minX), imageRect.maxX - previewWidth),
      y: min(max(rect.midY - previewHeight / 2, imageRect.minY), imageRect.maxY - previewHeight),
      width: previewWidth, height: previewHeight)
    let unit = SceneRenderer.markUnit(for: imageRect.size)
    textDraftRect = previewRect
    textDraftPosition = normalized(CGPoint(x: rect.minX, y: rect.midY))
    textDraftFontSize = min(120, max(6, Double(rect.height / unit)))
    selectionOverlay.setNeedsDisplay()
  }

  private func clearPlacementDraft() {
    placementDrawingStart = nil
    holdDraft = nil
    stampDraft = nil
    textDraftRect = nil
    textDraftPosition = nil
    textDraftFontSize = nil
    selectionOverlay.setNeedsDisplay()
  }

  @discardableResult
  private func appendDoodlePoint(at location: CGPoint) -> Bool {
    if let previous = lastDoodleSample,
      hypot(location.x - previous.x, location.y - previous.y) < Self.doodlePointSpacing
    {
      return false
    }
    lastDoodleSample = location
    let point = normalized(location)
    guard model.activeDoodle?.points.last != point else { return false }
    model.appendDoodlePoint(point)
    return true
  }

  /// Redrawing the whole overlay for each point would slow down as the doodle grows.
  private func redrawLastDoodleSegment() {
    guard let doodle = model.activeDoodle else { return }
    let points = doodle.points.suffix(2).map { CanvasViewport.canvasPoint($0, in: imageRect) }
    guard let start = points.first, let end = points.last else { return }
    let margin = SceneRenderer.doodleLineWidth(doodle, size: imageRect.size) / 2 + 2
    let segment = CGRect(
      x: min(start.x, end.x), y: min(start.y, end.y),
      width: abs(end.x - start.x), height: abs(end.y - start.y))
    selectionOverlay.setNeedsDisplay(segment.insetBy(dx: -margin, dy: -margin).integral)
  }

  private func selectionResizeScale(for handle: ResizeHandle, translation: CGPoint) -> CGSize {
    let radians = CGFloat(-selectedRotation) * .pi / 180
    let localTranslation = CGPoint(
      x: cos(radians) * translation.x - sin(radians) * translation.y,
      y: sin(radians) * translation.x + cos(radians) * translation.y)
    let scale = handle.scale(
      translation: localTranslation, size: resizeBase, isText: model.editingText)
    guard let hold = model.selectedHold, model.content.locksHoldAspectRatio(hold) else {
      return scale
    }
    let uniformScale = max(scale.width, scale.height)
    return CGSize(width: uniformScale, height: uniformScale)
  }

  @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
    switch gesture.state {
    case .began:
      pinchResizes = shouldResize(with: gesture)
      if pinchResizes {
        beginSelectionTransform()
      }
    case .changed:
      if pinchResizes, let original = gestureOriginal {
        if !transformCancelled {
          model.resizeSelection(x: gesture.scale, y: gesture.scale, from: original)
        }
      } else {
        viewportMagnifying = true
        viewport.magnify(
          by: gesture.scale, at: gesture.location(in: self), in: bounds, imageSize: model.image.size
        )
        gesture.scale = 1
      }
    case .ended:
      pinchResizes = false
      viewportMagnifying = false
      finishSelectionTransform()
    case .cancelled, .failed:
      pinchResizes = false
      viewportMagnifying = false
      finishSelectionTransform(cancelled: true)
    default: break
    }
    if gesture.state == .changed, pinchResizes {
      selectionOverlay.setNeedsDisplay()
    } else {
      updateLayers()
    }
  }

  @objc private func rotated(_ gesture: UIRotationGestureRecognizer) {
    switch gesture.state {
    case .began:
      rotationChangesSelection = shouldRotate(with: gesture)
      if rotationChangesSelection {
        beginSelectionTransform()
        rotationStartDegrees = model.selectedRotation ?? 0
        gesture.rotation = 0
      }
    case .changed:
      if rotationChangesSelection, let original = gestureOriginal {
        applyRotationDelta(Double(gesture.rotation * 180 / .pi), from: original)
      }
    case .ended:
      rotationChangesSelection = false
      finishSelectionTransform()
    case .cancelled, .failed:
      rotationChangesSelection = false
      finishSelectionTransform(cancelled: true)
    default: break
    }
    if gesture.state == .changed, rotationChangesSelection {
      selectionOverlay.setNeedsDisplay()
    } else {
      updateLayers()
    }
  }

  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool {
    let pinch =
      (gestureRecognizer as? UIPinchGestureRecognizer)
      ?? (otherGestureRecognizer as? UIPinchGestureRecognizer)
    let rotation =
      (gestureRecognizer as? UIRotationGestureRecognizer)
      ?? (otherGestureRecognizer as? UIRotationGestureRecognizer)
    if let pinch, let rotation {
      return shouldResize(with: pinch) && shouldRotate(with: rotation)
    }
    guard let pinch else { return false }
    let viewportPair =
      (gestureRecognizer === viewportPan && otherGestureRecognizer === pinch)
      || (otherGestureRecognizer === viewportPan && gestureRecognizer === pinch)
    return viewportPair && !shouldResize(with: pinch)
  }

  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch)
    -> Bool
  {
    if touch.view?.isDescendant(of: inputModeButton) == true { return false }
    if touch.view?.isDescendant(of: resetViewportButton) == true { return false }
    if touch.view?.isDescendant(of: deleteSelectionButton) == true { return false }
    if gestureRecognizer is UIPanGestureRecognizer, gestureRecognizer !== viewportPan {
      // Recognition can begin after the finger has already left a small resize handle.
      panTouchStart = touch.location(in: self)
    }
    guard gestureRecognizer === trashDrag else { return true }
    let point = touch.location(in: self)
    return (model.tool == .hold || model.tool == .stamp || model.tool == .text)
      && model.selection != nil
      && resizeHandle(at: point) == nil && hit(point) == model.selection
  }

  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    if gestureRecognizer === viewportPan {
      return !shouldResize(at: gestureRecognizer.location(in: self))
    }
    if let rotation = gestureRecognizer as? UIRotationGestureRecognizer {
      return shouldRotate(with: rotation)
    }
    return true
  }

  private func shouldResize(at point: CGPoint) -> Bool {
    (model.tool == .hold || model.tool == .stamp || model.tool == .text)
      && model.selection != nil
      && selectionRect()?.insetBy(dx: -20, dy: -20).contains(point) == true
  }

  private func shouldResize(with pinch: UIPinchGestureRecognizer) -> Bool {
    guard model.tool == .hold || model.tool == .stamp || model.tool == .text,
      model.selection != nil,
      let frame = selectionRect()?.insetBy(dx: -20, dy: -20)
    else { return false }
    if (0..<pinch.numberOfTouches).contains(where: {
      frame.contains(pinch.location(ofTouch: $0, in: self))
    }) {
      return true
    }
    return frame.contains(pinch.location(in: self))
  }

  private func shouldRotate(with rotation: UIRotationGestureRecognizer) -> Bool {
    guard model.tool == .hold || model.tool == .stamp || model.tool == .text,
      model.selection != nil,
      let frame = selectionRect()?.insetBy(dx: -20, dy: -20)
    else { return false }
    if (0..<rotation.numberOfTouches).contains(where: {
      frame.contains(rotation.location(ofTouch: $0, in: self))
    }) {
      return true
    }
    return frame.contains(rotation.location(in: self))
  }

  @objc private func viewportPanned(_ gesture: UIPanGestureRecognizer) {
    guard gesture.state == .changed else { return }
    let translation = gesture.translation(in: self)
    viewport.pan(by: translation)
    gesture.setTranslation(.zero, in: self)
    updateLayers()
  }
}

@MainActor
private final class CanvasOverlay: UIView {
  var paint: ((CGContext) -> Void)?

  init() {
    super.init(frame: .zero)
    isOpaque = false
    isUserInteractionEnabled = false
    contentMode = .redraw
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  override func draw(_ rect: CGRect) {
    if let context = UIGraphicsGetCurrentContext() { paint?(context) }
  }
}
