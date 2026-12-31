import OSLog
import UIKit

extension UIColor {
  convenience init(hex: String) {
    let value = UInt32(hex.dropFirst(), radix: 16) ?? 0x202522
    self.init(
      red: CGFloat((value >> 16) & 255) / 255,
      green: CGFloat((value >> 8) & 255) / 255,
      blue: CGFloat(value & 255) / 255, alpha: 1)
  }
}

enum SceneRenderer {
  private static let logger = Logger(subsystem: "com.tomokiota.pinto", category: "SceneRenderer")

  static func markUnit(for size: CGSize) -> CGFloat {
    min(size.width, size.height) / 600
  }

  static func point(_ position: WallPoint, in size: CGSize) -> CGPoint {
    CGPoint(x: position.x * size.width, y: position.y * size.height)
  }

  static func holdRect(_ hold: Hold, content: WallContent, size: CGSize) -> CGRect {
    let center = point(hold.position, in: size)
    let x = hold.radiusX * size.width
    let y = hold.radiusY * size.height
    let locked = content.locksHoldAspectRatio(hold)
    let radiusX = locked ? max(x, y) : x
    let radiusY = locked ? max(x, y) : y
    return CGRect(
      x: center.x - radiusX, y: center.y - radiusY,
      width: radiusX * 2, height: radiusY * 2)
  }

  static func holdPath(_ hold: Hold, content: WallContent, size: CGSize, padding: CGFloat = 0)
    -> UIBezierPath
  {
    let rect = holdRect(hold, content: content, size: size).insetBy(dx: -padding, dy: -padding)
    let path: UIBezierPath
    switch hold.effectiveShape {
    case .oval: path = UIBezierPath(ovalIn: rect)
    case .rectangle: path = UIBezierPath(rect: rect)
    }
    if hold.effectiveRotation != 0 {
      path.apply(rotationTransform(around: rect, degrees: hold.effectiveRotation))
    }
    return path
  }

  static func rotatedRect(_ rect: CGRect, degrees: Double) -> CGRect {
    guard degrees != 0 else { return rect }
    let radians = CGFloat(degrees) * .pi / 180
    let width = abs(cos(radians)) * rect.width + abs(sin(radians)) * rect.height
    let height = abs(sin(radians)) * rect.width + abs(cos(radians)) * rect.height
    return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
  }

  static func contains(_ point: CGPoint, in rect: CGRect, rotation degrees: Double) -> Bool {
    guard degrees != 0 else { return rect.contains(point) }
    let radians = CGFloat(degrees) * .pi / 180
    let dx = point.x - rect.midX
    let dy = point.y - rect.midY
    let localPoint = CGPoint(
      x: rect.midX + cos(radians) * dx + sin(radians) * dy,
      y: rect.midY - sin(radians) * dx + cos(radians) * dy)
    return rect.contains(localPoint)
  }

  static func rotationTransform(around rect: CGRect, degrees: Double) -> CGAffineTransform {
    CGAffineTransform(translationX: rect.midX, y: rect.midY)
      .rotated(by: CGFloat(degrees) * .pi / 180)
      .translatedBy(x: -rect.midX, y: -rect.midY)
  }

  static func font(_ style: MarkStyle, unit: CGFloat) -> UIFont {
    let size = style.fontSize * unit
    let systemFont = UIFont.systemFont(ofSize: size, weight: systemFontWeight(style.fontWeight))
    let descriptor = fontDescriptor(for: style, systemFont: systemFont)
    guard style.isItalic else { return UIFont(descriptor: descriptor, size: size) }
    let italicDescriptor =
      descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitItalic))
      ?? descriptor.withMatrix(CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0))
    return UIFont(descriptor: italicDescriptor, size: size)
  }

  private static func systemFontWeight(_ weight: Int) -> UIFont.Weight {
    switch weight {
    case ...300: return .light
    case ...400: return .regular
    case ...600: return .semibold
    case ...700: return .bold
    default: return .black
    }
  }

  private static func fontDescriptor(for style: MarkStyle, systemFont: UIFont) -> UIFontDescriptor {
    switch style.fontFamily {
    case .sans:
      return systemFont.fontDescriptor
    case .serif:
      return systemFont.fontDescriptor.withDesign(.serif) ?? systemFont.fontDescriptor
    case .monospace:
      return systemFont.fontDescriptor.withDesign(.monospaced) ?? systemFont.fontDescriptor
    case .roundedGothic:
      return namedFont("HiraMaruProN-W4", fallback: systemFont).fontDescriptor
    case .condensed:
      return namedFont(condensedFontName(style.fontWeight), fallback: systemFont).fontDescriptor
    case .handwritten:
      let face = style.isBold ? "MarkerFelt-Wide" : "MarkerFelt-Thin"
      return namedFont(face, fallback: systemFont).fontDescriptor
    }
  }

  private static func condensedFontName(_ weight: Int) -> String {
    switch weight {
    case ...400: return "AvenirNextCondensed-Regular"
    case ...600: return "AvenirNextCondensed-DemiBold"
    case ...700: return "AvenirNextCondensed-Bold"
    default: return "AvenirNextCondensed-Heavy"
    }
  }

  private static func namedFont(_ name: String, fallback: UIFont) -> UIFont {
    if let font = UIFont(name: name, size: fallback.pointSize) { return font }
    logger.error("Built-in font \(name, privacy: .public) is unavailable. Using the system font.")
    return fallback
  }

  static func textDrawingRect(_ text: WallText, size: CGSize) -> CGRect {
    let textFont = font(text.style, unit: markUnit(for: size))
    let dimensions = (text.text as NSString).size(withAttributes: [.font: textFont])
    let center = point(text.position, in: size)
    // Keep edge annotations entirely in the exported image.
    return CGRect(
      x: max(0, min(size.width - dimensions.width, center.x)),
      y: max(0, min(size.height - dimensions.height, center.y - dimensions.height / 2)),
      width: dimensions.width, height: dimensions.height)
  }

  static func textRect(_ text: WallText, size: CGSize) -> CGRect {
    rotatedRect(textDrawingRect(text, size: size), degrees: text.effectiveRotation)
  }

  static func stampDrawingRect(_ stamp: WallStamp, size: CGSize) -> CGRect {
    let height = CGFloat(stamp.size) * markUnit(for: size)
    let isUnframed = stamp.kind.design == .none
    let font = stampFont(for: stamp.kind, height: height)
    let attributes: [NSAttributedString.Key: Any] = [.font: font]
    let dimensions = stampTextSize(stamp.kind.title, attributes: attributes)
    let width =
      isUnframed
      ? max(height * 0.9, dimensions.width + height * 0.12)
      : stamp.kind.design == .flameFrame
        ? max(height * 1.8, dimensions.width + height * 0.85)
        : max(height * 1.35, dimensions.width + height * 0.56)
    let center = point(stamp.position, in: size)
    return CGRect(
      x: max(0, min(size.width - width, center.x - width / 2)),
      y: max(0, min(size.height - height, center.y - height / 2)),
      width: width,
      height: height)
  }

  static func stampFont(for kind: WallStampKind, height: CGFloat) -> UIFont {
    let isUnframed = kind.design == .none
    let isMultiline = kind.title.contains("\n")
    let size =
      height
      * (isUnframed ? 0.72 : kind.design == .flameFrame ? 0.32 : isMultiline ? 0.29 : 0.36)
    let fallback = UIFont.systemFont(ofSize: size, weight: isUnframed ? .bold : .black)
    switch kind {
    case .englishStart, .englishGoal, .englishAnyFeet, .englishSeparateStart:
      return namedFont(
        "AvenirNext-DemiBold", fallback: UIFont.systemFont(ofSize: size, weight: .bold))
    default:
      return fallback
    }
  }

  static func stampRect(_ stamp: WallStamp, size: CGSize) -> CGRect {
    rotatedRect(stampDrawingRect(stamp, size: size), degrees: stamp.effectiveRotation)
  }

  private static func stampPath(in rect: CGRect, design: WallStampDesign) -> UIBezierPath {
    let height = rect.height
    switch design {
    case .none:
      return UIBezierPath()
    case .pill:
      return UIBezierPath(
        roundedRect: rect.insetBy(dx: height * 0.04, dy: height * 0.08),
        cornerRadius: height * 0.42)
    case .tag:
      let cut = min(rect.height * 0.32, rect.width * 0.14)
      let path = UIBezierPath()
      path.move(to: CGPoint(x: rect.minX + cut, y: rect.minY + height * 0.04))
      path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.minY + height * 0.04))
      path.addLine(to: CGPoint(x: rect.maxX - height * 0.04, y: rect.midY))
      path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY - height * 0.04))
      path.addLine(to: CGPoint(x: rect.minX + cut, y: rect.maxY - height * 0.04))
      path.addLine(to: CGPoint(x: rect.minX + height * 0.04, y: rect.midY))
      path.close()
      return path
    case .speech:
      let body = CGRect(
        x: rect.minX + height * 0.04, y: rect.minY + height * 0.04,
        width: rect.width - height * 0.08, height: height * 0.92)
      return UIBezierPath(roundedRect: body, cornerRadius: height * 0.23)
    case .comicBubble:
      let body = CGRect(
        x: rect.minX + height * 0.04, y: rect.minY + height * 0.04,
        width: rect.width - height * 0.08, height: height * 0.92)
      let cut = height * 0.12
      let path = UIBezierPath()
      path.move(to: CGPoint(x: body.minX + cut, y: body.minY))
      path.addLine(to: CGPoint(x: body.maxX - cut, y: body.minY))
      path.addLine(to: CGPoint(x: body.maxX, y: body.minY + cut))
      path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - cut))
      path.addLine(to: CGPoint(x: body.maxX - cut, y: body.maxY))
      path.addLine(to: CGPoint(x: body.minX + cut, y: body.maxY))
      path.addLine(to: CGPoint(x: body.minX, y: body.maxY - cut))
      path.addLine(to: CGPoint(x: body.minX, y: body.minY + cut))
      path.close()
      return path
    case .ovalBubble:
      let body = CGRect(
        x: rect.minX + height * 0.04, y: rect.minY + height * 0.02,
        width: rect.width - height * 0.08, height: height * 0.96)
      return UIBezierPath(ovalIn: body)
    case .flameFrame:
      let x: (CGFloat) -> CGFloat = { rect.minX + rect.width * $0 }
      let y: (CGFloat) -> CGFloat = { rect.minY + rect.height * $0 }
      let path = UIBezierPath()
      path.move(to: CGPoint(x: x(0.14), y: y(0.91)))
      path.addCurve(
        to: CGPoint(x: x(0.09), y: y(0.68)),
        controlPoint1: CGPoint(x: x(0.08), y: y(0.88)),
        controlPoint2: CGPoint(x: x(0.07), y: y(0.76)))
      path.addCurve(
        to: CGPoint(x: x(0.22), y: y(0.43)),
        controlPoint1: CGPoint(x: x(0.07), y: y(0.56)),
        controlPoint2: CGPoint(x: x(0.18), y: y(0.52)))
      path.addLine(to: CGPoint(x: x(0.27), y: y(0.16)))
      path.addCurve(
        to: CGPoint(x: x(0.41), y: y(0.44)),
        controlPoint1: CGPoint(x: x(0.31), y: y(0.26)),
        controlPoint2: CGPoint(x: x(0.38), y: y(0.32)))
      path.addLine(to: CGPoint(x: x(0.5), y: y(0.04)))
      path.addCurve(
        to: CGPoint(x: x(0.64), y: y(0.44)),
        controlPoint1: CGPoint(x: x(0.57), y: y(0.2)),
        controlPoint2: CGPoint(x: x(0.62), y: y(0.32)))
      path.addLine(to: CGPoint(x: x(0.73), y: y(0.19)))
      path.addCurve(
        to: CGPoint(x: x(0.82), y: y(0.47)),
        controlPoint1: CGPoint(x: x(0.77), y: y(0.29)),
        controlPoint2: CGPoint(x: x(0.81), y: y(0.39)))
      path.addLine(to: CGPoint(x: x(0.92), y: y(0.38)))
      path.addCurve(
        to: CGPoint(x: x(0.85), y: y(0.8)),
        controlPoint1: CGPoint(x: x(0.96), y: y(0.55)),
        controlPoint2: CGPoint(x: x(0.92), y: y(0.72)))
      path.addCurve(
        to: CGPoint(x: x(0.76), y: y(0.91)),
        controlPoint1: CGPoint(x: x(0.83), y: y(0.89)),
        controlPoint2: CGPoint(x: x(0.8), y: y(0.91)))
      path.close()
      return path
    case .burst:
      let path = UIBezierPath()
      let pointCount = 32
      for index in 0..<pointCount {
        let angle = CGFloat(index) * .pi * 2 / CGFloat(pointCount) - .pi / 2
        let radius = index.isMultiple(of: 2) ? 1.0 : 0.94
        let point = CGPoint(
          x: rect.midX + cos(angle) * rect.width * 0.5 * radius,
          y: rect.midY + sin(angle) * rect.height * 0.5 * radius)
        if index == 0 {
          path.move(to: point)
        } else {
          path.addLine(to: point)
        }
      }
      path.close()
      return path
    }
  }

  private static func stampTextCenter(in rect: CGRect, design: WallStampDesign) -> CGPoint {
    let verticalOffset = design == .flameFrame ? rect.height * 0.14 : 0
    return CGPoint(x: rect.midX, y: rect.midY + verticalOffset)
  }

  private static func stampTextSize(
    _ title: String, attributes: [NSAttributedString.Key: Any]
  ) -> CGSize {
    let lineSizes = title.components(separatedBy: "\n").map {
      ($0 as NSString).size(withAttributes: attributes)
    }
    return CGSize(
      width: lineSizes.map(\.width).max() ?? 0,
      height: lineSizes.reduce(0) { $0 + $1.height })
  }

  private static func drawStampTitle(
    _ title: String, centeredAt center: CGPoint, attributes: [NSAttributedString.Key: Any]
  ) {
    let lines = title.components(separatedBy: "\n")
    let lineSizes = lines.map { ($0 as NSString).size(withAttributes: attributes) }
    var y = center.y - lineSizes.reduce(0) { $0 + $1.height } / 2
    for (line, dimensions) in zip(lines, lineSizes) {
      (line as NSString).draw(
        at: CGPoint(x: center.x - dimensions.width / 2, y: y),
        withAttributes: attributes)
      y += dimensions.height
    }
  }

  static func drawStamp(_ stamp: WallStamp, size: CGSize, context: CGContext) {
    let rect = stampDrawingRect(stamp, size: size)
    context.saveGState()
    context.translateBy(x: rect.midX, y: rect.midY)
    context.rotate(by: CGFloat(stamp.effectiveRotation) * .pi / 180)
    context.translateBy(x: -rect.midX, y: -rect.midY)
    let height = rect.height
    let isUnframed = stamp.kind.design == .none
    let font = stampFont(for: stamp.kind, height: height)
    let title = stamp.kind.title
    if isUnframed {
      let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: UIColor(hex: stamp.kind.color),
      ]
      let center = stampTextCenter(in: rect, design: stamp.kind.design)
      drawStampTitle(title, centeredAt: center, attributes: attributes)
      context.restoreGState()
      return
    }

    let path = stampPath(in: rect, design: stamp.kind.design)
    let outline = stamp.kind.outlineColor
    UIColor(hex: stamp.kind.color).setFill()
    path.fill()
    UIColor(hex: outline).setStroke()
    path.lineWidth = max(1, height * 0.09)
    path.stroke()
    UIColor(hex: "#FFFEFA").setStroke()
    path.lineWidth = max(1, height * 0.035)
    path.stroke()
    let foreground = UIColor(hex: stamp.kind.usesDarkText ? "#1C2732" : "#FFFEFA")
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: foreground,
      .strokeColor: UIColor(hex: outline),
      .strokeWidth: stamp.kind.outlinesText ? -7.0 : 0.0,
    ]
    let center = stampTextCenter(in: rect, design: stamp.kind.design)
    drawStampTitle(title, centeredAt: center, attributes: attributes)
    context.restoreGState()
  }

  static func stampPreviewImage(for kind: WallStampKind) -> UIImage {
    let drawingSize = CGSize(width: 600, height: 600)
    let stamp = WallStamp(
      position: WallPoint(x: 0.5, y: 0.5), kind: kind, size: 52)
    let stampFrame = stampRect(stamp, size: drawingSize)
    let padding: CGFloat = 6
    let previewSize = CGSize(
      width: stampFrame.width + padding * 2, height: stampFrame.height + padding * 2)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 2
    return UIGraphicsImageRenderer(size: previewSize, format: format).image { renderer in
      renderer.cgContext.saveGState()
      renderer.cgContext.translateBy(
        x: padding - stampFrame.minX, y: padding - stampFrame.minY)
      drawStamp(stamp, size: drawingSize, context: renderer.cgContext)
      renderer.cgContext.restoreGState()
    }
  }

  static func textAttributes(_ style: MarkStyle, unit: CGFloat) -> [NSAttributedString.Key: Any] {
    var attributes: [NSAttributedString.Key: Any] = [
      .font: font(style, unit: unit),
      .foregroundColor: UIColor(hex: style.color),
    ]
    if style.outlineWidth > 0 {
      attributes[.strokeColor] = UIColor(hex: style.outlineColor)
      // A negative width paints both the fill and the stroke.
      attributes[.strokeWidth] = -style.outlineWidth / style.fontSize * 200
    }
    return attributes
  }

  static func drawHold(
    _ hold: Hold, content: WallContent, size: CGSize, routeNumber: Int? = nil
  ) {
    let path = holdPath(hold, content: content, size: size)
    stroke(path, style: hold.style, unit: markUnit(for: size))
    guard let routeNumber else { return }
    let label = "\(routeNumber)" as NSString
    let numberFont = UIFont.boldSystemFont(
      ofSize: CGFloat(content.effectiveRouteNumberSize) * markUnit(for: size))
    let attributes: [NSAttributedString.Key: Any] = [
      .font: numberFont,
      .foregroundColor: UIColor(hex: content.routeNumberColor ?? hold.style.color),
    ]
    let dimensions = label.size(withAttributes: attributes)
    let center = point(hold.position, in: size)
    label.draw(
      at: CGPoint(
        x: center.x - dimensions.width / 2,
        y: center.y - dimensions.height / 2),
      withAttributes: attributes)
  }

  static func drawText(_ text: WallText, size: CGSize, context: CGContext) {
    let rect = textDrawingRect(text, size: size)
    context.saveGState()
    context.translateBy(x: rect.midX, y: rect.midY)
    context.rotate(by: CGFloat(text.effectiveRotation) * .pi / 180)
    context.translateBy(x: -rect.midX, y: -rect.midY)
    var attributes = textAttributes(text.style, unit: markUnit(for: size))
    let label = text.text as NSString
    if let strokeWidth = attributes[.strokeWidth] as? Double {
      attributes[.strokeWidth] = -strokeWidth
      label.draw(at: rect.origin, withAttributes: attributes)
      attributes.removeValue(forKey: .strokeWidth)
      attributes.removeValue(forKey: .strokeColor)
    }
    label.draw(at: rect.origin, withAttributes: attributes)
    context.restoreGState()
  }

  static func doodleLineWidth(_ doodle: WallDoodle, size: CGSize) -> CGFloat {
    max(1, CGFloat(doodle.width) * markUnit(for: size))
  }

  static func drawDoodle(_ doodle: WallDoodle, size: CGSize, context: CGContext) {
    guard let first = doodle.points.first else { return }
    let path = UIBezierPath()
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.lineWidth = doodleLineWidth(doodle, size: size)
    // Stroking is the slow part, so skip the segments outside the area being redrawn.
    let visible = context.boundingBoxOfClipPath.insetBy(
      dx: -path.lineWidth / 2 - 1, dy: -path.lineWidth / 2 - 1)
    var start = point(first, in: size)
    var connected = false
    for position in doodle.points.dropFirst() {
      let end = point(position, in: size)
      let isVisible =
        max(start.x, end.x) >= visible.minX && min(start.x, end.x) <= visible.maxX
        && max(start.y, end.y) >= visible.minY && min(start.y, end.y) <= visible.maxY
      if isVisible {
        if !connected { path.move(to: start) }
        path.addLine(to: end)
      }
      connected = isVisible
      start = end
    }
    UIColor(hex: doodle.color).setStroke()
    path.stroke()
    if doodle.points.count == 1 {
      UIColor(hex: doodle.color).setFill()
      let center = point(first, in: size)
      let radius = path.lineWidth / 2
      context.fillEllipse(
        in: CGRect(
          x: center.x - radius, y: center.y - radius,
          width: radius * 2, height: radius * 2))
    }
  }

  static func draw(image: UIImage, content: WallContent, size: CGSize, context: CGContext) {
    image.draw(in: CGRect(origin: .zero, size: size))
    drawAnnotations(content: content, size: size, context: context)
  }

  static func routeNumbers(for route: [UUID]) -> [UUID: Int] {
    Dictionary(
      route.enumerated().map { ($0.element, $0.offset + 1) },
      uniquingKeysWith: { first, _ in first })
  }

  static func drawAnnotations(
    content: WallContent, size: CGSize, context: CGContext, routeNumbers: [UUID: Int]? = nil,
    excludingStampID: UUID? = nil, excludingHoldID: UUID? = nil, excludingTextID: UUID? = nil
  ) {
    context.saveGState()
    context.clip(to: CGRect(origin: .zero, size: size))
    let unit = markUnit(for: size)
    if content.showLines {
      let holds = Dictionary(uniqueKeysWithValues: content.holds.map { ($0.id, $0) })
      let points = content.route.compactMap { holds[$0] }.map { point($0.position, in: size) }
      if let first = points.first, points.count > 1 {
        let path = UIBezierPath()
        path.move(to: first)
        for position in points.dropFirst() { path.addLine(to: position) }
        stroke(path, style: content.lineStyle, unit: unit)
      }
    }
    let numbers =
      content.effectiveShowRouteNumbers
      ? routeNumbers ?? Self.routeNumbers(for: content.route) : [:]
    for hold in content.holds {
      guard hold.id != excludingHoldID else { continue }
      drawHold(hold, content: content, size: size, routeNumber: numbers[hold.id])
    }
    for text in content.texts where text.id != excludingTextID {
      drawText(text, size: size, context: context)
    }
    for stamp in content.stamps ?? [] where stamp.id != excludingStampID {
      drawStamp(stamp, size: size, context: context)
    }
    for doodle in content.doodles ?? [] {
      drawDoodle(doodle, size: size, context: context)
    }
    context.restoreGState()
  }

  private static func stroke(_ path: UIBezierPath, style: MarkStyle, unit: CGFloat) {
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    if style.outlineWidth > 0 {
      UIColor(hex: style.outlineColor).setStroke()
      path.lineWidth = style.outlinedWidth * unit
      path.stroke()
    }
    UIColor(hex: style.color).setStroke()
    path.lineWidth = style.width * unit
    path.stroke()
  }

  static func render(image: UIImage, content: WallContent, maxDimension: CGFloat? = nil) -> UIImage
  {
    let original = CGSize(
      width: image.size.width * image.scale, height: image.size.height * image.scale)
    let ratio = maxDimension.map { min(1, $0 / max(original.width, original.height)) } ?? 1
    let size = CGSize(width: original.width * ratio, height: original.height * ratio)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
      draw(image: image, content: content, size: size, context: renderer.cgContext)
    }
  }
}
