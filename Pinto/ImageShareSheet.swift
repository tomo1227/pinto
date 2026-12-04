import SwiftUI

@MainActor
struct ImageShareSheet: UIViewControllerRepresentable {
  let image: ExportedImage
  let onCompletion: @MainActor (Error?) -> Void

  func makeUIViewController(context: Context) -> UIActivityViewController {
    let controller = UIActivityViewController(
      activityItems: [image.url], applicationActivities: nil)
    controller.completionWithItemsHandler = { [image] _, _, _, error in
      // Keep the file alive until the share extension finishes reading it.
      withExtendedLifetime(image) {
        _ = Task { @MainActor in onCompletion(error) }
      }
    }
    return controller
  }

  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
