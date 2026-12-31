import SwiftUI

struct EditorColorPalette: View {
  let selectedColor: String
  let title: String?
  var accessibilityTitle: String?
  let onSelect: (String) -> Void

  var body: some View {
    HStack(spacing: 8) {
      if let title {
        EditorControlLabel(title: title)
      }
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(WallCatalog.colors, id: \.self) { hex in
            Button {
              onSelect(hex)
            } label: {
              Circle().fill(Color(uiColor: UIColor(hex: hex)))
                .frame(width: 26, height: 26)
                .overlay(Circle().strokeBorder(.gray, lineWidth: 0.5))
                .overlay(
                  Circle().stroke(isSelected(hex) ? Color.accentColor : .clear, lineWidth: 2))
            }
            .accessibilityLabel(
              (accessibilityTitle ?? title).map { "\($0): \(colorLabel(hex))" } ?? colorLabel(hex)
            )
            .accessibilityIdentifier("palette-color-\(hex)")
            .accessibilityAddTraits(isSelected(hex) ? .isSelected : [])
          }
        }
        .padding(2)
      }
      .scrollBounceBehavior(.basedOnSize)
    }
  }

  private func isSelected(_ hex: String) -> Bool {
    selectedColor == hex
  }

  private func colorLabel(_ hex: String) -> String {
    let names = [
      String(localized: "黒"), String(localized: "白"), String(localized: "赤"),
      String(localized: "オレンジ"), String(localized: "黄"), String(localized: "緑"),
      String(localized: "青"), String(localized: "紫"),
    ]
    return names[WallCatalog.colors.firstIndex(of: hex) ?? 0]
  }
}
