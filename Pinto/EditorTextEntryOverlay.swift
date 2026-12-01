import SwiftUI

@MainActor
struct EditorTextEntryOverlay<Controls: View>: View {
  let style: MarkStyle
  let cancelTextEntry: () -> Void
  let finishTextEntry: (String) -> Void
  let controls: Controls
  @State private var text: String

  init(
    style: MarkStyle, cancelTextEntry: @escaping () -> Void,
    finishTextEntry: @escaping (String) -> Void, initialText: String,
    @ViewBuilder controls: () -> Controls
  ) {
    self.style = style
    self.cancelTextEntry = cancelTextEntry
    self.finishTextEntry = finishTextEntry
    self.controls = controls()
    _text = State(initialValue: initialText)
  }

  var body: some View {
    VStack(spacing: 12) {
      HStack {
        cancelButton
        Spacer()
        doneButton
      }
      .padding(.horizontal, 20)

      Spacer(minLength: 0)
      StyledTextEntry(text: $text, style: style)
        .frame(minHeight: 52, idealHeight: 144, maxHeight: 144)
        .padding(.horizontal, 20)
      Spacer(minLength: 0)
      controlsPanel
        .padding(.horizontal, 20)
    }
    .padding(.top, 16)
    .background {
      // Taps outside the buttons and text entry end the input like Done.
      Color.black.opacity(0.76)
        .ignoresSafeArea()
        .onTapGesture(perform: submit)
        // The Done button already exposes this action to VoiceOver.
        .accessibilityHidden(true)
    }
    .environment(\.colorScheme, .dark)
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
