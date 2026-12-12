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
  static func assetRequest() -> GenerateIterativeSegmentationRequest {
    let request = GenerateIterativeSegmentationRequest(
      seedPoint: NormalizedPoint(x: 0.5, y: 0.5))
    request.qualityLevel = .fast
    return request
  }

  static func detect(
    image: UIImage, position: WallPoint, style: MarkStyle, shape: HoldShape? = nil
  ) async throws -> Hold? {
    guard #available(iOS 27, *) else {
      return try LegacyHoldDetection.detect(
        image: image, position: position, style: style, shape: shape)
    }
    #if DEBUG
      if let testMode = ProcessInfo.processInfo.environment["PINTO_MODEL_DOWNLOAD_UI_TEST"] {
        if testMode == "ready" { return nil }
        throw PintoError.holdModelNotReady
      }
    #endif
    guard let source = image.cgImage else { throw PintoError.invalidImage }
    let imageSize = CGSize(width: source.width, height: source.height)
    let crop = cropRect(for: position, in: imageSize)
    guard let patch = source.cropping(to: crop) else { throw PintoError.invalidImage }
    let localPosition = WallPoint(
      x: (position.x * imageSize.width - crop.minX) / crop.width,
      y: (position.y * imageSize.height - crop.minY) / crop.height)
    let request = GenerateIterativeSegmentationRequest(seedPoint: seedPoint(for: localPosition))
    request.qualityLevel = .fast
    guard await request.assetStatus == .ready else { throw PintoError.holdModelNotReady }
    try Task.checkCancellation()
    let input = metalInput(for: patch)
    try Task.checkCancellation()
    let observation =
      if let input {
        try await request.perform(on: input)
      } else {
        try await request.perform(on: patch)
      }
    guard let observation else { return nil }
    try Task.checkCancellation()
    return try hold(
      mask: observation.cgImage, crop: crop, imageSize: imageSize, style: style, shape: shape)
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
