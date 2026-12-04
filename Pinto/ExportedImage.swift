import Foundation
import OSLog

final class ExportedImage: Identifiable {
  private static let logger = Logger(subsystem: "com.tomokiota.pinto", category: "ImageExport")

  let id = UUID()
  let url: URL

  init() {
    url = FileManager.default.temporaryDirectory.appendingPathComponent("\(id).heic")
  }

  deinit {
    removeFile()
  }

  func removeFile() {
    do {
      try FileManager.default.removeItem(at: url)
    } catch let error as CocoaError where error.code == .fileNoSuchFile {
      // Export can fail before creating a file, or the file may already be cleaned up.
    } catch {
      Self.logger.error("Could not remove temporary image export: \(error.localizedDescription)")
    }
  }
}
