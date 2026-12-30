import CoreImage
import CoreVideo
import Metal
import UIKit
import Vision
import os

enum HoldDetection {
  private static let logger = Logger(subsystem: "com.tomokiota.pinto", category: "HoldDetection")
  private static let metalContext = MTLCreateSystemDefaultDevice().map {
    CIContext(mtlDevice: $0, options: [.cacheIntermediates: false])
  }

  private static let minimumGap = 0.02

  static func cropRect(for position: WallPoint, in imageSize: CGSize) -> CGRect {
    let shortSide = min(imageSize.width, imageSize.height)
    let side = min(shortSide, max(384, min(1024, (shortSide * 0.4).rounded(.down))))
    let tap = SceneRenderer.point(position, in: imageSize)
    let x = min(imageSize.width - side, max(0, (tap.x - side / 2).rounded()))
    let y = min(imageSize.height - side, max(0, (tap.y - side / 2).rounded()))
    return CGRect(x: x, y: y, width: side, height: side)
  }

  static func seedPoint(for position: WallPoint) -> NormalizedPoint {
    NormalizedPoint(
      x: min(1, max(0, position.x)), y: 1 - min(1, max(0, position.y)))
  }

  @available(iOS 27, *)
  static func assetRequest(
    seedPoint: NormalizedPoint = NormalizedPoint(x: 0.5, y: 0.5)
  ) -> GenerateIterativeSegmentationRequest {
    let request = GenerateIterativeSegmentationRequest(
      seedPoint: seedPoint)
    request.qualityLevel = .fast
    return request
  }

  @available(iOS 27, *)
  static func warmUp() async throws {
    #if DEBUG
      if let testMode = ProcessInfo.processInfo.environment["PINTO_MODEL_DOWNLOAD_UI_TEST"] {
        if testMode == "warmup" {
          try await Task.sleep(for: .seconds(8))
        }
        return
      }
    #endif
    let size = 384
    guard
      let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw PintoError.invalidImage }
    context.setFillColor(UIColor.white.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: size, height: size))
    context.setFillColor(UIColor.black.cgColor)
    context.fillEllipse(in: CGRect(x: 96, y: 96, width: 192, height: 192))
    guard let image = context.makeImage() else { throw PintoError.invalidImage }
    _ = try await perform(assetRequest(), on: image)
  }

  @available(iOS 27, *)
  private static func perform(
    _ request: GenerateIterativeSegmentationRequest, on image: CGImage
  ) async throws -> PixelBufferObservation? {
    try Task.checkCancellation()
    let input = metalInput(for: image)
    try Task.checkCancellation()
    if let input {
      return try await request.perform(on: input)
    }
    return try await request.perform(on: image)
  }

  static func detect(
    image: UIImage, position: WallPoint, reach: Double = 0, style: MarkStyle,
    shape: HoldShape? = nil
  ) async throws -> Hold? {
    guard #available(iOS 27, *) else {
      return try LegacyHoldDetection.detect(
        image: image, position: position, reach: reach, style: style, shape: shape)
    }
    #if DEBUG
      if let testMode = ProcessInfo.processInfo.environment["PINTO_MODEL_DOWNLOAD_UI_TEST"] {
        if testMode == "slow-ready" {
          try await Task.sleep(for: .seconds(3))
          return nil
        }
        if testMode == "detection-stalled" {
          // Ignore cancellation, as a stuck Vision request would.
          await Task { try? await Task.sleep(for: .seconds(3600)) }.value
        }
        return nil
      }
    #endif
    guard let source = image.cgImage else { throw PintoError.invalidImage }
    let imageSize = CGSize(width: source.width, height: source.height)
    let crop = cropRect(for: position, in: imageSize)
    guard let patch = source.cropping(to: crop) else { throw PintoError.invalidImage }
    let localPosition = WallPoint(
      x: (position.x * imageSize.width - crop.minX) / crop.width,
      y: (position.y * imageSize.height - crop.minY) / crop.height)
    let request = assetRequest(seedPoint: seedPoint(for: localPosition))
    let observation = try await perform(request, on: patch)
    guard let observation else { return nil }
    try Task.checkCancellation()
    let mask = try observation.cgImage
    if let hold = try hold(
      mask: mask, crop: crop, imageSize: imageSize, style: style, shape: shape)
    {
      return hold
    }
    // A tap just outside a hold segments the wall, which leaves the hold as a gap in the mask.
    guard
      let seed = try nearbySeed(
        in: mask, around: localPosition, reach: reach * imageSize.width / crop.width),
      let retried = try await perform(assetRequest(seedPoint: seedPoint(for: seed)), on: patch)
    else { return nil }
    try Task.checkCancellation()
    return try hold(
      mask: retried.cgImage, crop: crop, imageSize: imageSize, style: style, shape: shape)
  }

  /// Finds a point inside the closest hold-sized gap in a wall mask.
  /// `position` and `reach` are fractions of the mask's size.
  static func nearbySeed(
    in mask: CGImage, around position: WallPoint, reach: Double
  ) throws -> WallPoint? {
    let width = mask.width
    let height = mask.height
    guard reach > 0, width > 0, height > 0 else { return nil }
    var pixels = [UInt8](repeating: 0, count: width * height)
    try pixels.withUnsafeMutableBytes { bytes in
      guard
        let context = CGContext(
          data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
          bitmapInfo: CGImageAlphaInfo.none.rawValue)
      else { throw PintoError.invalidImage }
      context.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    // Right at a hold's edge the wall mask covers the hold too, but with less confidence.
    for threshold: UInt8 in [128, 230] {
      if let seed = try nearbySeed(
        in: pixels, width: width, height: height, below: threshold, around: position, reach: reach)
      {
        return seed
      }
    }
    return nil
  }

  private static func nearbySeed(
    in mask: [UInt8], width: Int, height: Int, below threshold: UInt8,
    around position: WallPoint, reach: Double
  ) throws -> WallPoint? {
    var pixels = mask
    func offset(_ index: Int) -> SIMD2<Double> {
      SIMD2(
        (Double(index % width) + 0.5) / Double(width) - position.x,
        (Double(index / width) + 0.5) / Double(height) - position.y)
    }
    func squaredLength(_ vector: SIMD2<Double>) -> Double { (vector * vector).sum() }

    func range(_ center: Double, _ count: Int) -> Range<Int> {
      let lower = max(0, Int((center - reach) * Double(count)))
      let upper = min(count, Int((center + reach) * Double(count)) + 1)
      return lower..<max(lower, upper)
    }
    var candidates: [(index: Int, distance: Double)] = []
    for y in range(position.y, height) {
      for x in range(position.x, width) where pixels[y * width + x] < threshold {
        let distance = squaredLength(offset(y * width + x))
        if distance <= reach * reach { candidates.append((y * width + x, distance)) }
      }
    }
    candidates.sort { $0.distance < $1.distance }

    for (start, _) in candidates where pixels[start] < threshold {
      try Task.checkCancellation()
      // Visited pixels are marked as wall so that each gap is examined once.
      pixels[start] = 255
      var gap = [start]
      var head = 0
      var minX = width
      var maxX = 0
      var minY = height
      var maxY = 0
      while head < gap.count {
        let index = gap[head]
        head += 1
        let x = index % width
        let y = index / width
        minX = min(minX, x)
        maxX = max(maxX, x)
        minY = min(minY, y)
        maxY = max(maxY, y)
        for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
        where nx >= 0 && nx < width && ny >= 0 && ny < height
          && pixels[ny * width + nx] < threshold
        {
          pixels[ny * width + nx] = 255
          gap.append(ny * width + nx)
        }
      }
      // Skip bolt holes, and anything that the crop cuts off.
      guard minX > 0, minY > 0, maxX < width - 1, maxY < height - 1,
        Double(maxX - minX + 1) >= Double(width) * minimumGap,
        Double(maxY - minY + 1) >= Double(height) * minimumGap
      else { continue }
      // The middle of the part within reach is off the edge, but still in the hold that was tapped.
      let reachable = gap.map(offset).filter { squaredLength($0) <= reach * reach }
      let middle = reachable.reduce(SIMD2<Double>.zero, +) / Double(reachable.count)
      guard
        let seed = reachable.min(by: {
          squaredLength($0 - middle) < squaredLength($1 - middle)
        })
      else { continue }
      return WallPoint(x: position.x + seed.x, y: position.y + seed.y)
    }
    return nil
  }

  static func metalInput(for patch: CGImage) -> CVPixelBuffer? {
    guard patch.bitsPerComponent == 8, let colorSpace = patch.colorSpace,
      colorSpace.model == .rgb, !CGColorSpaceUsesExtendedRange(colorSpace), !colorSpace.isHDR()
    else { return nil }
    guard let metalContext else {
      logger.debug("Metal unavailable; using Vision's image input")
      return nil
    }
    return autoreleasepool {
      var buffer: CVPixelBuffer?
      let attributes =
        [
          kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
          kCVPixelBufferMetalCompatibilityKey: true,
        ] as CFDictionary
      let status = CVPixelBufferCreate(
        kCFAllocatorDefault, patch.width, patch.height, kCVPixelFormatType_32BGRA, attributes,
        &buffer)
      guard status == kCVReturnSuccess, let buffer else {
        logger.error("Metal input buffer allocation failed: \(status)")
        return nil
      }
      CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
      let destination = CIRenderDestination(pixelBuffer: buffer)
      destination.colorSpace = colorSpace
      do {
        let render = try metalContext.startTask(toRender: CIImage(cgImage: patch), to: destination)
        // Vision can read this buffer without using Metal.
        _ = try render.waitUntilCompleted()
        return buffer
      } catch {
        logger.error("Metal input rendering failed: \(error.localizedDescription)")
        return nil
      }
    }
  }

  static func hold(
    mask: CGImage, crop: CGRect, imageSize: CGSize, style: MarkStyle, shape: HoldShape? = nil
  ) throws -> Hold? {
    let width = mask.width
    let height = mask.height
    var pixels = [UInt8](repeating: 0, count: width * height)
    return try pixels.withUnsafeMutableBytes { bytes in
      guard
        let context = CGContext(
          data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
          bitmapInfo: CGImageAlphaInfo.none.rawValue)
      else { throw PintoError.invalidImage }
      context.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))

      var minX = width
      var minY = height
      var maxX = -1
      var maxY = -1
      var rowExtents: [(y: Int, left: Int, right: Int)] = []
      let buffer = bytes.bindMemory(to: UInt8.self)
      for y in 0..<height {
        if y.isMultiple(of: 64) { try Task.checkCancellation() }
        let row = y * width
        var left = 0
        while left < width && buffer[row + left] < 128 { left += 1 }
        guard left < width else { continue }
        var right = width - 1
        while right > left && buffer[row + right] < 128 { right -= 1 }
        // A mask cut off by the crop is not a complete hold.
        guard left > 0, right < width - 1, y > 0, y < height - 1 else { return nil }
        minX = min(minX, left)
        minY = min(minY, y)
        maxX = max(maxX, right)
        maxY = y
        if (maxX - minX + 1) * (maxY - minY + 1) > width * height / 2 { return nil }
        if shape != .rectangle { rowExtents.append((y, left, right)) }
      }
      guard maxX >= minX, maxY >= minY else { return nil }

      let centerX = Double(minX + maxX + 1) / 2
      let centerY = Double(minY + maxY + 1) / 2
      let rx = Double(maxX - minX + 1) / 2
      let ry = Double(maxY - minY + 1) / 2
      var scale = 1.0
      for (y, left, right) in rowExtents {
        scale = max(
          scale,
          hypot(
            max(centerX - Double(left), Double(right + 1) - centerX) / rx,
            (abs(Double(y) + 0.5 - centerY) + 0.5) / ry))
      }
      let scaleX = crop.width / Double(width)
      let scaleY = crop.height / Double(height)
      let imageRX = rx * scale * scaleX
      let imageRY = ry * scale * scaleY
      let shortRadius = min(imageRX, imageRY)
      let unit = SceneRenderer.markUnit(for: imageSize)
      let clearance = style.outlinedWidth * unit / 2 + max(3 * unit, shortRadius * 0.12)
      func fittedRadius(_ radius: CGFloat) -> CGFloat {
        if shape == .rectangle { return radius + clearance }
        // Include the line clearance along the ellipse's diagonals as well as its axes.
        return sqrt(
          radius * radius * (1 + clearance / shortRadius)
            + clearance * (shortRadius + clearance))
      }
      return Hold(
        position: WallPoint(
          x: (crop.minX + centerX * scaleX) / imageSize.width,
          y: (crop.minY + centerY * scaleY) / imageSize.height),
        radiusX: fittedRadius(imageRX) / imageSize.width,
        radiusY: fittedRadius(imageRY) / imageSize.height,
        style: style, shape: shape)
    }
  }
}
