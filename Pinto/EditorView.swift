import SwiftUI
import UIKit

@MainActor
struct EditorView: View {
  private struct ImageExportRequest: Identifiable {
    let id = UUID()
    let operation: EditorImageExportButtons.Operation
  }

  @StateObject var model: EditorModel
  @EnvironmentObject private var store: WallStore
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase
  @State private var showSettings = false
  @State private var showReset = false
  @State private var showLeave = false
  @State private var leaveSaveError = ""
  @State private var status: String?
  @State private var photoSaveConfirmationID: UUID?
  @State private var imageExportRequest: ImageExportRequest?
  @State private var sharedImage: ExportedImage?
  @State private var shareError: Error?
  @State private var editorDockExpanded = true
  @State private var canvasImageFrame = CGRect.zero
  @State private var showDetectionProgress = false

  var body: some View {
    ZStack {
      WallCanvas(model: model, imageFrame: $canvasImageFrame)
        .overlay(alignment: .topLeading) {
          if let status {
            Text(status).font(.caption).padding(10)
              .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(8)
          }
        }
        .overlay(alignment: .top) {
          if photoSaveConfirmationID != nil {
            HStack(spacing: 8) {
              Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.accentColor)
              Text("写真ライブラリに保存しました")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
          }
        }
        .allowsHitTesting(!model.textPrompt)
        .ignoresSafeArea(
          .keyboard, edges: model.textPrompt && model.inputMode == .drag ? [] : .bottom)
      if model.textPrompt {
        EditorTextEntryOverlay(
          style: model.activeStyle, cancelTextEntry: cancelTextEntry,
          finishTextEntry: finishTextEntry, initialText: model.initialTextDraft,
          dimsBackground: model.inputMode != .drag,
          inlinePosition: model.inputMode == .drag ? model.textPosition : nil,
          inlineImageFrame: canvasImageFrame,
          inlineRotation: model.selectedRotation ?? 0
        ) {
          EditorToolControlsPanel(model: model, mode: .textEntry)
        }
      }
    }
    .background(Color(uiColor: .systemBackground))
    .editorDockBar {
      if !model.textPrompt {
        EditorDock(
          requestReset: requestReset, model: model, editorDockExpanded: $editorDockExpanded)
      } else if model.inputMode == .drag {
        inlineTextControls
      }
    }
    .overlay { detectionProgress }
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarBackButtonHidden()
    .toolbar(model.textPrompt ? .hidden : .visible, for: .navigationBar)
    .toolbar {
      ToolbarItem(placement: .principal) {
        Text(model.content.name)
          .lineLimit(1)
          .truncationMode(.middle)
          .foregroundStyle(.primary)
      }
      ToolbarItem(placement: .topBarLeading) {
        Button(action: leaveEditor) {
          Image(systemName: "chevron.left")
            .frame(width: 44, height: 44)
        }
        .disabled(imageExportRequest != nil)
        .accessibilityLabel("課題一覧に戻る")
      }
      ToolbarItemGroup(placement: .topBarTrailing) {
        Button {
          model.undo()
        } label: {
          Image(systemName: "arrow.uturn.backward")
        }
        .disabled(!model.canUndo).accessibilityLabel("元に戻す")
        Button {
          model.redo()
        } label: {
          Image(systemName: "arrow.uturn.forward")
        }
        .disabled(!model.canRedo).accessibilityLabel("やり直す")
        EditorImageExportButtons(
          operation: imageExportRequest?.operation, isSharingPresented: sharedImage != nil,
          save: { requestImageExport(.save) }, share: { requestImageExport(.share) })
        Button {
          showSettings = true
        } label: {
          Image(systemName: "gearshape")
        }
        .accessibilityLabel("課題の設定")
      }
    }
    .sheet(isPresented: $showSettings) {
      WallSettingsView(content: model.content) { updated in
        model.change { $0 = updated }
      }
    }
    .sheet(item: $sharedImage, onDismiss: shareDismissed) { image in
      ImageShareSheet(image: image, onCompletion: sharingCompleted)
    }
    .background {
      Color.clear
        .alert("編集をすべてリセットしますか？", isPresented: $showReset) {
          Button("全リセット", role: .destructive, action: resetEdits)

          Button("キャンセル", role: .cancel) {}
        } message: {
          Text("ホールド・文字・スタンプ・ラクガキ・ルートをすべて削除します。\n壁の写真と設定は残ります。操作後は「元に戻す」で取り消せます。")
        }
        .tint(Color(uiColor: .label))
    }
    .confirmationDialog("未保存の編集があります", isPresented: $showLeave, titleVisibility: .visible) {
      Button("保存して戻る", action: leaveEditor)
      Button("変更を破棄して戻る", role: .destructive) { dismiss() }
      Button("編集を続ける", role: .cancel) {}
    } message: {
      Text("自動保存できませんでした。編集内容はこの画面に残っています。\n\(leaveSaveError)")
    }
    .alert(
      "処理できませんでした",
      isPresented: Binding(
        get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }
      )
    ) {
      Button("閉じる", role: .cancel) {}
    } message: {
      Text(model.errorMessage ?? "")
    }
    .onChange(of: model.content) { _, _ in status = nil }
    .task(id: model.content) { await autosave() }
    .task(id: imageExportRequest?.id) { await performImageExport() }
    .task(id: model.detectingHold) { await updateDetectionProgress() }
    .onDisappear { imageExportRequest = nil }
    .task(id: photoSaveConfirmationID) {
      guard let confirmationID = photoSaveConfirmationID else { return }
      try? await Task.sleep(for: .seconds(3))
      guard !Task.isCancelled, photoSaveConfirmationID == confirmationID else { return }
      photoSaveConfirmationID = nil
    }
    .onChange(of: scenePhase) { _, phase in saveWhenInactive(phase) }
  }

  @ViewBuilder
  private var detectionProgress: some View {
    if showDetectionProgress {
      ZStack {
        Color.black.opacity(0.35).ignoresSafeArea()
        VStack(spacing: 12) {
          ProgressView("処理中…")
          Text("初回は時間がかかる場合があります")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        .padding(32)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityIdentifier("hold-detection-progress")
        .padding(.horizontal, 24)
      }
    }
  }

  private func updateDetectionProgress() async {
    showDetectionProgress = false
    guard model.detectingHold else { return }
    do {
      try await Task.sleep(for: .milliseconds(400))
      guard !Task.isCancelled, model.detectingHold else { return }
      showDetectionProgress = true
    } catch is CancellationError {
    } catch {
      model.errorMessage = error.localizedDescription
    }
  }

  @ViewBuilder
  private var inlineTextControls: some View {
    if #available(iOS 26, *) {
      EditorToolControlsPanel(model: model, mode: .textEntry)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 20)
    } else {
      EditorToolControlsPanel(model: model, mode: .textEntry)
        .background(.regularMaterial, in: .rect(cornerRadius: 12))
        .padding(.horizontal, 20)
    }
  }

  private func requestReset() { showReset = true }

  private func resetEdits() {
    model.change {
      $0.holds = []
      $0.texts = []
      $0.stamps = []
      $0.doodles = []
      $0.route = []
    }
    model.selection = nil
  }

  private func autosave() async {
    do {
      try await model.autosave(to: store)
    } catch is CancellationError {
    } catch {
      reportSaveFailure(error)
    }
  }

  private func saveWhenInactive(_ phase: ScenePhase) {
    if phase != .active, model.dirty { Task { await save() } }
  }

  private func leaveEditor() {
    Task { await saveAndDismiss() }
  }

  private func saveAndDismiss() async {
    do {
      while model.dirty { try await model.save(to: store) }
      dismiss()
    } catch {
      leaveSaveError = error.localizedDescription
      showLeave = true
    }
  }

  private func cancelTextEntry() {
    model.cancelTextPrompt()
  }

  private func finishTextEntry(_ draft: String) {
    model.commitText(draft)
    model.textPrompt = false
  }

  @discardableResult
  private func save() async -> Bool {
    guard model.dirty else { return true }
    do {
      try await model.save(to: store)
      status = "端末内に保存しました"
      return true
    } catch {
      reportSaveFailure(error)
      return false
    }
  }

  private func reportSaveFailure(_ error: Error) {
    model.errorMessage = "保存できませんでした。編集内容はこの画面に残っています。\n\(error.localizedDescription)"
  }

  private func requestImageExport(_ operation: EditorImageExportButtons.Operation) {
    guard imageExportRequest == nil, sharedImage == nil else { return }
    if operation == .save {
      status = nil
      photoSaveConfirmationID = nil
    }
    imageExportRequest = ImageExportRequest(operation: operation)
  }

  private func performImageExport() async {
    guard let request = imageExportRequest else { return }
    defer {
      if imageExportRequest?.id == request.id { imageExportRequest = nil }
    }
    do {
      switch request.operation {
      case .save:
        guard await save() else { return }
        status = nil
        try Task.checkCancellation()
        try await model.saveImageToPhotos()
        try Task.checkCancellation()
        photoSaveConfirmationID = UUID()
        UIAccessibility.post(notification: .announcement, argument: "写真ライブラリに保存しました")
      case .share:
        sharedImage = try await model.exportImage()
      }
    } catch is CancellationError {
    } catch {
      switch request.operation {
      case .save:
        model.errorMessage =
          "編集データは端末内に保存しましたが、写真ライブラリに画像を保存できませんでした。\n\(error.localizedDescription)"
      case .share:
        model.errorMessage = "画像を共有できませんでした。\n\(error.localizedDescription)"
      }
    }
  }

  private func sharingCompleted(_ error: Error?) {
    shareError = error
    sharedImage = nil
  }

  private func shareDismissed() {
    if let error = shareError {
      shareError = nil
      model.errorMessage = "画像を共有できませんでした。\n\(error.localizedDescription)"
    }
  }
}
