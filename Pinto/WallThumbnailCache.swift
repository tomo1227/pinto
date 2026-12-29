import ImageIO
import UIKit
import UniformTypeIdentifiers
import os

actor WallThumbnailCache {
  static let shared = WallThumbnailCache()
  private static let logger = Logger(
    subsystem: "com.tomokiota.pinto", category: "WallThumbnailCache")

  struct Key: Hashable {
    let id: UUID
    let updatedAt: Date
    let maxPixels: Int

    var cacheKey: NSString {
      "\(id.uuidString)/\(updatedAt.timeIntervalSinceReferenceDate)/\(maxPixels)" as NSString
    }
  }

  /// Holds downsampled photos without annotations. A wall's photo never changes, so they outlive edits.
  private let directory: URL
  private let images: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.totalCostLimit = 24 * 1024 * 1024
    return cache
  }()

  init(directory: URL = .cachesDirectory.appending(path: "WallThumbnails")) {
    self.directory = directory
  }

  func image(for key: Key, content: WallContent, photoURL: URL) throws -> UIImage {
    try Task.checkCancellation()
    if let cached = images.object(forKey: key.cacheKey) { return cached }
    let bitmap = try photo(for: key, photoURL: photoURL)
    try Task.checkCancellation()
    let image = SceneRenderer.render(image: UIImage(cgImage: bitmap), content: content)
    images.setObject(image, forKey: key.cacheKey, cost: bitmap.width * bitmap.height * 4)
    return image
  }

  func removePhotos(for id: UUID) {
    let folder = photoDirectory(for: id)
    guard FileManager.default.fileExists(atPath: folder.path) else { return }
    do {
      try FileManager.default.removeItem(at: folder)
    } catch {
      Self.logger.error("Failed to remove cached photos: \(error.localizedDescription)")
    }
  }

  private func photoDirectory(for id: UUID) -> URL {
    directory.appending(path: id.uuidString, directoryHint: .isDirectory)
  }

  private func photo(for key: Key, photoURL: URL) throws -> CGImage {
    let savedURL = photoDirectory(for: key.id).appending(path: "\(key.maxPixels).jpg")
    if let saved = Self.downsample(savedURL, maxPixels: key.maxPixels) { return saved }
    guard let bitmap = Self.downsample(photoURL, maxPixels: key.maxPixels) else {
      throw PintoError.invalidImage
    }
    do {
      try Self.write(bitmap, to: savedURL)
    } catch {
      // The thumbnail is still usable; only the next launch has to decode the photo again.
      Self.logger.error("Failed to cache a photo: \(error.localizedDescription)")
    }
    return bitmap
  }

  private static func write(_ bitmap: CGImage, to url: URL) throws {
    let data = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        data, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw PintoError.exportFailed }
    let options = [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
    CGImageDestinationAddImage(destination, bitmap, options)
    guard CGImageDestinationFinalize(destination) else { throw PintoError.exportFailed }
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try (data as Data).write(to: url, options: .atomic)
  }

  private static func downsample(_ url: URL, maxPixels: Int) -> CGImage? {
    let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
    let thumbnailOptions =
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
      ] as CFDictionary
    guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions)
  }
}
