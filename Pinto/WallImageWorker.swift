import ImageIO
import UIKit
import UniformTypeIdentifiers
import os

actor WallImageWorker {
  static let shared = WallImageWorker()
  static let editorPreviewMaxPixels = 2560
  private static let logger = Logger(subsystem: "com.tomokiota.pinto", category: "ModelPreparation")

  private var holdModelReady = false
  private var holdModelPreparation: (id: UUID, task: Task<Void, Error>)?

  @available(iOS 27, *)
  func prepareHoldModel() async throws {
    try Task.checkCancellation()
    guard !holdModelReady else { return }
    let preparation: (id: UUID, task: Task<Void, Error>)
    if let current = holdModelPreparation {
      preparation = current
    } else {
      preparation = (UUID(), Task { try await Self.downloadAndWarmUpHoldModel() })
      holdModelPreparation = preparation
    }

    do {
      try await preparation.task.value
      if holdModelPreparation?.id == preparation.id {
        holdModelReady = true
        holdModelPreparation = nil
      }
      try Task.checkCancellation()
    } catch {
      if holdModelPreparation?.id == preparation.id {
        holdModelPreparation = nil
      }
      throw error
    }
  }

  @available(iOS 27, *)
  private static func downloadAndWarmUpHoldModel() async throws {
    try await downloadHoldModelAssets()
    do {
      try await HoldDetection.warmUp()
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      logger.error("Model warm-up failed: \(error.localizedDescription)")
    }
  }

  @available(iOS 27, *)
  private static func downloadHoldModelAssets() async throws {
    #if DEBUG
      if let testMode = ProcessInfo.processInfo.environment["PINTO_MODEL_DOWNLOAD_UI_TEST"] {
        if testMode == "progress" {
          try await Task.sleep(for: .seconds(8))
        } else if testMode == "failure" {
          throw NSError(
            domain: "PintoModelPreparationTest", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "テスト用の接続エラー"])
        }
        return
      }
    #endif
    let request = HoldDetection.assetRequest()
    if await request.assetStatus != .ready {
      try await request.downloadAssets()
    }
  }

  func editorPreview(data: Data) throws -> UIImage {
    try Self.downsample(data: data, maxPixels: Self.editorPreviewMaxPixels)
  }

  func importFile(_ url: URL) throws -> (original: UIImage, preview: UIImage) {
    try Task.checkCancellation()
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    return try registrationImages(data: Data(contentsOf: url))
  }

  func registrationImages(data: Data) throws -> (original: UIImage, preview: UIImage) {
    let preview = try Self.downsample(data: data, maxPixels: 1024)
    guard let original = UIImage(data: data) else { throw PintoError.invalidImage }
    return (original, preview)
  }

  private static func downsample(data: Data, maxPixels: Int) throws -> UIImage {
    try Task.checkCancellation()
    let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
    let options =
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
      ] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    else { throw PintoError.invalidImage }
    try Task.checkCancellation()
    return UIImage(cgImage: image)
  }

  func detectHold(
    in image: UIImage, at position: WallPoint, style: MarkStyle, shape: HoldShape?
  ) async throws -> Hold? {
    try Task.checkCancellation()
    if #available(iOS 27, *) {
      try await prepareHoldModel()
    }
    try Task.checkCancellation()
    return try await HoldDetection.detect(
      image: image, position: position, style: style, shape: shape)
  }

  @concurrent
  static func writeHEIC(image: UIImage, content: WallContent, to url: URL) async throws {
    try Task.checkCancellation()
    try autoreleasepool {
      guard
        let rendered = SceneRenderer.render(
          image: image, content: content, maxDimension: CGFloat(editorPreviewMaxPixels)
        ).cgImage,
        let destination = CGImageDestinationCreateWithURL(
          url as CFURL, UTType.heic.identifier as CFString, 1, nil)
      else { throw PintoError.exportFailed }
      try Task.checkCancellation()
      let options = [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
      CGImageDestinationAddImage(destination, rendered, options)
      guard CGImageDestinationFinalize(destination) else { throw PintoError.exportFailed }
    }
  }

  func normalize(_ image: UIImage) throws -> Data {
    try Task.checkCancellation()
    return try image.normalizedPNG()
  }
}
