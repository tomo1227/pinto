import SwiftUI

struct EditorImageExportButtons: View {
  private enum Operation {
    case save, share
  }

  @ObservedObject var model: EditorModel
  @Binding var isBusy: Bool
  @Binding var status: String?
  @Binding var photoSaveConfirmationID: UUID?
  let saveEdits: () async -> Bool
  @State private var operation: Operation?
  @State private var sharedImage: ExportedImage?

  var body: some View {
    Button(action: saveToPhotos) {
      if operation == .save {
        ProgressView()
      } else {
        Image(systemName: "square.and.arrow.down")
      }
    }
    .disabled(isBusy || sharedImage != nil)
    .accessibilityLabel("画像を写真ライブラリに保存")
    Button(action: shareImage) {
      if operation == .share {
        ProgressView()
      } else {
        Image(systemName: "square.and.arrow.up")
      }
    }
    .disabled(isBusy || sharedImage != nil)
    .accessibilityLabel("画像を共有")
    .sheet(item: $sharedImage) { image in
      ImageShareSheet(image: image, onError: reportShareFailure)
    }
  }

  private func saveToPhotos() {
    guard !isBusy, sharedImage == nil else { return }
    isBusy = true
    operation = .save
    status = nil
    photoSaveConfirmationID = nil
    Task {
      defer {
        operation = nil
        isBusy = false
      }
      guard await saveEdits() else { return }
      status = nil
      do {
        try await model.saveImageToPhotos()
        photoSaveConfirmationID = UUID()
        UIAccessibility.post(notification: .announcement, argument: "写真ライブラリに保存しました")
      } catch {
        model.errorMessage =
          "編集データは端末内に保存しましたが、写真ライブラリに画像を保存できませんでした。\n\(error.localizedDescription)"
      }
    }
  }

  private func shareImage() {
    guard !isBusy, sharedImage == nil else { return }
    isBusy = true
    operation = .share
    Task {
      defer {
        operation = nil
        isBusy = false
      }
      do {
        sharedImage = try await model.exportImage()
      } catch {
        reportShareFailure(error)
      }
    }
  }

  private func reportShareFailure(_ error: Error) {
    model.errorMessage = "画像を共有できませんでした。\n\(error.localizedDescription)"
  }
}
