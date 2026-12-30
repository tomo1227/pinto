import ImageIO
import UIKit
import UniformTypeIdentifiers
import os

actor WallImageWorker {
  static let shared = WallImageWorker()
  static let editorPreviewMaxPixels = 2560
  private static let registrationPreviewMaxPixels = 1024
  private static let logger = Logger(subsystem: "com.tomokiota.pinto", category: "ModelPreparation")

  static let holdModelProgress = HoldModelProgress()
  /// How long preparation may go without any progress before detection stops waiting for it.
  private static let holdModelStallLimit = Duration.seconds(20)
  private static let holdDetectionLimit = Duration.seconds(10)

  private var holdModelReady = false
  private var holdModelWaitExpired = false
  /// Vision detections that have not returned yet, and whether each one has timed out.
  private var runningDetections: [UUID: Bool] = [:]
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
        holdModelWaitExpired = false
      }
      throw error
    }
  }

  /// Returns false when preparation stalls or the user chooses not to wait.
  /// Preparation keeps running, so later detections use the model once it is ready.
  @available(iOS 27, *)
  private func waitForHoldModel() async throws -> Bool {
    if holdModelReady { return true }
    if holdModelWaitExpired, holdModelPreparation != nil { return false }
    let finished = try await Self.finishes(
      stallLimit: Self.holdModelStallLimit, progress: Self.holdModelProgress
    ) {
      try await self.prepareHoldModel()
    }
    if !finished, !holdModelReady {
      holdModelWaitExpired = true
      Self.logger.error(
        "Stopped waiting for the model (skipped: \(Self.holdModelProgress.skipRequested), phase: \(String(describing: Self.holdModelProgress.phase), privacy: .public)); using the legacy detector"
      )
    }
    return finished || holdModelReady
  }

  static func finishes(
    stallLimit: Duration, progress: HoldModelProgress,
    pollInterval: Duration = .milliseconds(250),
    _ operation: @escaping @Sendable () async throws -> Void
  ) async throws -> Bool {
    try await value(
      stallLimit: stallLimit, progress: progress, pollInterval: pollInterval, operation) != nil
  }

  /// Returns nil on a stall or skip, even if the operation ignores cancellation.
  /// A task group can't do this because it waits for all of its child tasks.
  private static func value<Value: Sendable>(
    stallLimit: Duration, progress: HoldModelProgress,
    pollInterval: Duration = .milliseconds(250),
    _ operation: @escaping @Sendable () async throws -> Value
  ) async throws -> Value? {
    progress.beginWaiting()
    let (results, continuation) = AsyncThrowingStream<Value?, Error>.makeStream()
    let work = Task {
      do {
        continuation.yield(.some(try await operation()))
        continuation.finish()
      } catch {
        continuation.finish(throwing: error)
      }
    }
    let monitor = Task {
      var lastPhase = progress.phase
      // Count polls, not wall time, so time suspended in the background is not a stall.
      var stalled = Duration.zero
      while stalled < stallLimit, !progress.skipRequested {
        try await Task.sleep(for: pollInterval)
        let phase = progress.phase
        stalled = phase == lastPhase ? stalled + pollInterval : .zero
        lastPhase = phase
      }
      continuation.yield(nil)
      continuation.finish()
    }
    defer {
      work.cancel()
      monitor.cancel()
    }
    for try await result in results { return result }
    throw CancellationError()
  }

  @available(iOS 27, *)
  private static func downloadAndWarmUpHoldModel() async throws {
    defer { holdModelProgress.end() }
    let clock = ContinuousClock()
    let downloadTime = try await clock.measure { try await downloadHoldModelAssets() }
    logger.notice("Model assets ready after \(downloadTime, privacy: .public)")
    holdModelProgress.beginWarmUp()
    do {
      let warmUpTime = try await clock.measure { try await HoldDetection.warmUp() }
      logger.notice("Model warm-up finished after \(warmUpTime, privacy: .public)")
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      logger.error("Model warm-up failed: \(error.localizedDescription, privacy: .public)")
    }
  }

  @available(iOS 27, *)
  private static func downloadHoldModelAssets() async throws {
    let progress = ProgressManager(totalCount: 100)
    #if DEBUG
      if let testMode = ProcessInfo.processInfo.environment["PINTO_MODEL_DOWNLOAD_UI_TEST"] {
        if testMode == "progress" {
          holdModelProgress.beginDownload { progress.fractionCompleted }
          for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(100))
            progress.complete(count: 1)
          }
        } else if testMode == "stalled" {
          holdModelProgress.beginDownload { progress.fractionCompleted }
          try await Task.sleep(for: .seconds(3600))
        } else if testMode == "failure" {
          throw NSError(
            domain: "PintoModelPreparationTest", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "テスト用の接続エラー"])
        }
        return
      }
    #endif
    let request = HoldDetection.assetRequest()
    let status = await request.assetStatus
    logger.notice("Model asset status: \(String(describing: status), privacy: .public)")
    guard status != .ready else { return }
    holdModelProgress.beginDownload { progress.fractionCompleted }
    try await request.downloadAssets(progress: progress.subprogress(assigningCount: 100))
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
    let preview = try Self.downsample(data: data, maxPixels: Self.registrationPreviewMaxPixels)
    guard let original = UIImage(data: data) else { throw PintoError.invalidImage }
    return (original, preview)
  }

  @concurrent
  static func registrationPreview(of image: UIImage) async throws -> UIImage {
    let pixels = CGSize(
      width: image.size.width * image.scale, height: image.size.height * image.scale)
    let longSide = max(pixels.width, pixels.height)
    guard longSide > 0 else { throw PintoError.invalidImage }
    let ratio = min(1, CGFloat(registrationPreviewMaxPixels) / longSide)
    let size = CGSize(
      width: (pixels.width * ratio).rounded(), height: (pixels.height * ratio).rounded())
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: size, format: format).image { _ in
      image.draw(in: CGRect(origin: .zero, size: size))
    }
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
    in image: UIImage, at position: WallPoint, reach: Double = 0, style: MarkStyle,
    shape: HoldShape?
  ) async throws -> Hold? {
    try Task.checkCancellation()
    if #available(iOS 27, *) {
      guard try await waitForHoldModel() else {
        try Task.checkCancellation()
        return try LegacyHoldDetection.detect(
          image: image, position: position, reach: reach, style: style, shape: shape)
      }
      try Task.checkCancellation()
      return try await detectWithinLimit(
        in: image, at: position, reach: reach, style: style, shape: shape)
    }
    return try await HoldDetection.detect(
      image: image, position: position, reach: reach, style: style, shape: shape)
  }

  @available(iOS 27, *)
  private func detectWithinLimit(
    in image: UIImage, at position: WallPoint, reach: Double, style: MarkStyle,
    shape: HoldShape?
  ) async throws -> Hold? {
    // Don't wait again, or pile up more Vision work, while a timed-out detection is still stuck.
    if !runningDetections.values.contains(true) {
      let id = UUID()
      runningDetections[id] = false
      let result: Hold?? = try await Self.value(
        stallLimit: Self.holdDetectionLimit, progress: HoldModelProgress()
      ) {
        do {
          let hold = try await HoldDetection.detect(
            image: image, position: position, reach: reach, style: style, shape: shape)
          await self.detectionReturned(id)
          return hold
        } catch {
          await self.detectionReturned(id)
          throw error
        }
      }
      if let hold = result { return hold }
      if runningDetections[id] != nil { runningDetections[id] = true }
      Self.logger.error("Hold detection timed out; using the legacy detector")
    }
    try Task.checkCancellation()
    return try LegacyHoldDetection.detect(
      image: image, position: position, reach: reach, style: style, shape: shape)
  }

  private func detectionReturned(_ id: UUID) { runningDetections[id] = nil }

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
