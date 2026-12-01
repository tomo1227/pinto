import SwiftUI

@MainActor
struct EditorTextEntryOverlay<Controls: View>: View {
  let style: MarkStyle
  let cancelTextEntry: () -> Void
  let finishTextEntry: (String) -> Void
  let dimsBackground: Bool
  let inlinePosition: WallPoint?
  let inlineImageFrame: CGRect
  let inlineRotation: Double
  let controls: Controls
  @State private var text: String

  init(
    style: MarkStyle, cancelTextEntry: @escaping () -> Void,
    finishTextEntry: @escaping (String) -> Void, initialText: String,
    dimsBackground: Bool,
    inlinePosition: WallPoint? = nil, inlineImageFrame: CGRect = .zero,
    inlineRotation: Double = 0,
    @ViewBuilder controls: () -> Controls
  ) {
    self.style = style
    self.cancelTextEntry = cancelTextEntry
    self.finishTextEntry = finishTextEntry
    self.dimsBackground = dimsBackground
    self.inlinePosition = inlinePosition
    self.inlineImageFrame = inlineImageFrame
    self.inlineRotation = inlineRotation
    self.controls = controls()
    _text = State(initialValue: initialText)
  }

  var body: some View {
    ZStack(alignment: .topLeading) {
      if let inlinePosition, inlineImageFrame.width > 0, inlineImageFrame.height > 0 {
        GeometryReader { _ in
          let drawingRect = inlineDrawingRect(position: inlinePosition)
          let size = CGSize(
            width: max(44, drawingRect.width + 8), height: max(44, drawingRect.height))
          StyledTextEntry(
            text: $text, style: style,
            unit: SceneRenderer.markUnit(for: inlineImageFrame.size), inline: true
          )
          .frame(width: size.width, height: size.height)
          .rotationEffect(
            .degrees(inlineRotation),
            anchor: UnitPoint(
              x: drawingRect.width / (2 * size.width), y: drawingRect.height / (2 * size.height))
          )
          .position(x: drawingRect.minX + size.width / 2, y: drawingRect.minY + size.height / 2)
        }
      }

      VStack(spacing: 12) {
        HStack {
          cancelButton
          Spacer()
          doneButton
        }
        .padding(.horizontal, 20)

        Spacer(minLength: 0)
        if inlinePosition == nil {
          StyledTextEntry(text: $text, style: style)
            .frame(minHeight: 52, idealHeight: 144, maxHeight: 144)
            .padding(.horizontal, 20)
          Spacer(minLength: 0)
        }
        if inlinePosition == nil {
          controlsPanel
            .padding(.horizontal, 20)
        }
      }
      .padding(.top, 16)
    }
    .background {
      // Taps outside the buttons and text entry end the input like Done.
      Color.black.opacity(dimsBackground ? 0.76 : 0)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture(perform: submit)
        // The Done button already exposes this action to VoiceOver.
        .accessibilityHidden(true)
    }
    .environment(\.colorScheme, .dark)
  }

  private func inlineDrawingRect(position: WallPoint) -> CGRect {
    let annotation = WallText(position: position, text: text.isEmpty ? " " : text, style: style)
    let rect = SceneRenderer.textDrawingRect(annotation, size: inlineImageFrame.size)
    return rect.offsetBy(dx: inlineImageFrame.minX, dy: inlineImageFrame.minY)
  }

  @ViewBuilder
  private var cancelButton: some View {
    if #available(iOS 26, *) {
      Button("テキスト編集をキャンセル", systemImage: "xmark", action: cancelTextEntry)
        .labelStyle(.iconOnly)
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.large)
    } else {
      Button(action: cancelTextEntry) {
        Image(systemName: "xmark")
          .font(.headline)
          .foregroundStyle(.primary)
          .frame(width: 44, height: 44)
          .background(.regularMaterial, in: Circle())
      }
      .accessibilityLabel("テキスト編集をキャンセル")
    }
  }

  @ViewBuilder
  private var doneButton: some View {
    if #available(iOS 26, *) {
      Button("完了", action: submit)
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    } else {
      Button(action: submit) {
        Text("完了")
          .font(.headline)
          .foregroundStyle(.primary)
          .padding(.horizontal, 18)
          .padding(.vertical, 10)
          .background(.regularMaterial, in: Capsule())
      }
    }
  }

  @ViewBuilder
  private var controlsPanel: some View {
    if #available(iOS 26, *) {
      controls.glassEffect(.regular, in: .rect(cornerRadius: 24))
    } else {
      controls.background(.regularMaterial, in: .rect(cornerRadius: 12))
    }
  }

  private func submit() {
    finishTextEntry(text)
  }
}
