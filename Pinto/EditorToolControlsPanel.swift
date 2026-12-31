import SwiftUI
import UIKit

@MainActor
struct EditorToolControlsPanel: View {
  private static let stampPreviews = Dictionary(
    uniqueKeysWithValues: WallStampKind.allCases.map {
      ($0, SceneRenderer.stampPreviewImage(for: $0))
    }
  )

  enum Mode {
    case dock, textEntry
  }

  @ObservedObject var model: EditorModel
  let mode: Mode

  private var dockTool: EditorTool {
    if case .stamp = model.selection { return .stamp }
    return model.tool
  }

  var body: some View {
    EditorControlsPanel(contentAlignment: model.isDoodling ? .top : .bottom) {
      dockControls(for: .hold, editingText: false)
    } content: {
      switch mode {
      case .dock:
        dockControls(for: dockTool, editingText: model.editingText)
      case .textEntry:
        VStack(alignment: .leading, spacing: 10) {
          textColorControls
          styleControls(editingText: true)
        }
      }
    }
  }

  private func dockControls(for tool: EditorTool, editingText: Bool) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      if tool == .stamp {
        stampControls
      } else if tool == .text && model.isDoodling {
        VStack(alignment: .leading, spacing: 10) {
          colorControls(title: String(localized: "色"))
          styleSliderRow(String(localized: "線の太さ"), \.width, in: 1...20)
        }
      } else if editingText {
        textColorControls
      } else {
        HStack(spacing: 8) {
          if tool == .hold {
            holdShapePicker
              .frame(width: 76)
              .frame(width: EditorControlLabel.width, alignment: .leading)
          }
          colorControls()
        }
      }
      if tool != .stamp && !(tool == .text && model.isDoodling) {
        styleControls(editingText: editingText && !model.isDoodling)
      }
    }
  }

  private var stampControls: some View {
    LazyVGrid(
      columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8
    ) {
      ForEach(WallStampKind.allCases) { kind in
        let isSelected = model.selectedStampKind == kind
        Button {
          model.selectedStampKind = kind
        } label: {
          if let preview = Self.stampPreviews[kind] {
            Image(uiImage: preview)
              .resizable()
              .scaledToFit()
              .frame(maxWidth: .infinity)
              .frame(height: 64)
              .overlay(alignment: .topTrailing) {
                if isSelected {
                  Image(systemName: "checkmark")
                    .font(.caption.bold())
                    .foregroundStyle(Color.accentColor)
                }
              }
          }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
      }
    }
  }

  private var holdShapePicker: some View {
    Picker(
      "ホールドの形",
      selection: Binding(
        get: { model.activeHoldShape },
        set: { model.updateHoldShape($0) }
      )
    ) {
      ForEach(HoldShape.allCases, id: \.self) { shape in
        Image(systemName: shape == .oval ? "circle" : "square")
          .accessibilityLabel(Text(shape.label))
          .tag(shape)
      }
    }
    .pickerStyle(.segmented)
  }

  private func colorControls(title: String? = nil) -> some View {
    EditorColorPalette(selectedColor: model.activeStyle.color, title: title) { hex in
      model.updateStyle { $0.color = hex }
    }
  }

  private var textColorControls: some View {
    HStack(spacing: 8) {
      HStack(spacing: 8) {
        Toggle(isOn: styleBinding(\.isBold)) {
          Text("B").font(.title3.bold())
        }
        .accessibilityLabel("太字")
        Toggle(isOn: styleBinding(\.isItalic)) {
          Text("I").font(.title3.italic())
        }
        .accessibilityLabel("斜体")
      }
      .toggleStyle(.button)
      .frame(width: EditorControlLabel.width, alignment: .leading)
      EditorColorPalette(
        selectedColor: model.activeStyle.color, title: nil,
        accessibilityTitle: String(localized: "文字の色")
      ) {
        hex in
        model.updateStyle { $0.color = hex }
      }
    }
  }

  private func styleSliderRow(
    _ title: String, _ keyPath: WritableKeyPath<MarkStyle, Double>, in range: ClosedRange<Double>
  ) -> some View {
    EditorSliderRow(
      title: title, value: styleBinding(keyPath), range: range,
      onEditingChanged: { editing in
        if editing { model.beginSliderEdit() } else { model.endSliderEdit() }
      },
      onReset: { model.resetStyleValue(keyPath) })
  }

  @ViewBuilder
  private func styleControls(editingText: Bool) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      if editingText {
        ScrollView(.horizontal) {
          HStack(spacing: 8) {
            ForEach(TextFamily.allCases, id: \.self) { family in
              Button {
                model.updateStyle { $0.fontFamily = family }
              } label: {
                Text(family.label)
                  .font(fontOptionPreview(family))
                  .padding(.horizontal, 14)
                  .padding(.vertical, 10)
                  .background(
                    model.activeStyle.fontFamily == family
                      ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.12),
                    in: Capsule()
                  )
                  .overlay(
                    Capsule().strokeBorder(
                      model.activeStyle.fontFamily == family ? Color.accentColor : .clear,
                      lineWidth: 2
                    ))
              }
              .buttonStyle(.plain)
              .accessibilityLabel("フォント: \(family.label)")
              .accessibilityAddTraits(model.activeStyle.fontFamily == family ? .isSelected : [])
            }
          }
          .scrollBounceBehavior(.basedOnSize)
        }
        styleSliderRow(String(localized: "文字サイズ"), \.fontSize, in: MarkStyle.fontSizeRange)
      } else {
        styleSliderRow(String(localized: "線の太さ"), \.width, in: 1...20)
      }
      styleSliderRow(String(localized: "枠線の太さ"), \.outlineWidth, in: 0...12)
      EditorColorPalette(
        selectedColor: model.activeStyle.outlineColor, title: String(localized: "枠線の色")
      ) { hex in
        model.updateStyle { $0.outlineColor = hex }
      }
    }
  }

  private func fontOptionPreview(_ family: TextFamily) -> Font {
    var style = model.activeStyle
    style.fontFamily = family
    style.fontSize = 13
    return Font(SceneRenderer.font(style, unit: 1))
  }

  private func styleBinding<T>(_ keyPath: WritableKeyPath<MarkStyle, T>) -> Binding<T> {
    Binding(
      get: { model.activeStyle[keyPath: keyPath] },
      set: { value in model.updateStyle { $0[keyPath: keyPath] = value } })
  }
}
