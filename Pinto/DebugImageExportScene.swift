#if DEBUG
  import SwiftUI

  struct DebugImageExportScene: View {
    @StateObject private var store = WallStore()
    @State private var model: EditorModel?
    @State private var errorMessage: String?
    @State private var existingExports: Set<URL> = []

    var body: some View {
      NavigationStack {
        ZStack {
          if let model {
            EditorView(model: model)
          } else if let errorMessage {
            Text(errorMessage)
          } else {
            ProgressView()
          }
        }
      }
      .environmentObject(store)
      .overlay(alignment: .bottomTrailing) {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
          Text(exportCount)
            .accessibilityIdentifier("temporary-export-count")
            .allowsHitTesting(false)
        }
      }
      .task { await prepare() }
    }

    private var exportCount: String {
      do {
        return String(try exportedFiles().subtracting(existingExports).count)
      } catch {
        return error.localizedDescription
      }
    }

    private func exportedFiles() throws -> Set<URL> {
      Set(
        try FileManager.default.contentsOfDirectory(
          at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "heic" })
    }

    private func prepare() async {
      do {
        existingExports = try exportedFiles()
        await store.load(
          directory: FileManager.default.temporaryDirectory.appendingPathComponent(
            "PintoImageExportUITest", isDirectory: true))
        guard let url = Bundle.main.url(forResource: "test", withExtension: "PNG"),
          let image = UIImage(contentsOfFile: url.path)
        else { throw PintoError.invalidImage }
        model = try EditorModel(
          document: WallDocument(
            imageData: try image.normalizedPNG(), content: WallContent(name: "共有テスト")))
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }
#endif
