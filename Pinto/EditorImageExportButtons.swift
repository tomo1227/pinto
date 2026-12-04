import SwiftUI

struct EditorImageExportButtons: View {
  enum Operation {
    case save, share
  }

  let operation: Operation?
  let isSharingPresented: Bool
  let save: () -> Void
  let share: () -> Void

  var body: some View {
    Button(action: save) {
      if operation == .save {
        ProgressView()
      } else {
        Image(systemName: "square.and.arrow.down")
      }
    }
    .disabled(operation != nil || isSharingPresented)
    .accessibilityLabel("画像を写真ライブラリに保存")
    Button(action: share) {
      if operation == .share {
        ProgressView()
      } else {
        Image(systemName: "square.and.arrow.up")
      }
    }
    .disabled(operation != nil || isSharingPresented)
    .accessibilityLabel("画像を共有")
  }
}
