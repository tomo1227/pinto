import SwiftUI

extension View {
  @ViewBuilder
  func editorDockBar(@ViewBuilder dock: () -> some View) -> some View {
    if #available(iOS 26, *) {
      safeAreaBar(edge: .bottom, spacing: 0, content: dock)
    } else {
      safeAreaInset(edge: .bottom, spacing: 0, content: dock)
    }
  }
}

@MainActor
struct EditorDock: View {
  let requestReset: () -> Void
  @ObservedObject var model: EditorModel
  @Binding var editorDockExpanded: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var activeToolHasEditingControls: Bool {
    switch model.tool {
    case .hold, .stamp, .text: return true
    case .pan, .eraser: return false
    }
  }

  var body: some View {
    if #available(iOS 26, *) {
      GlassEffectContainer(spacing: 8) {
        VStack(spacing: 8) {
          if activeToolHasEditingControls && editorDockExpanded {
            EditorToolControlsPanel(model: model, mode: .dock)
              .glassEffect(.regular, in: .rect(cornerRadius: 24))
          }
          tools
            .padding(4)
            .glassEffect(.regular, in: .capsule)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
    } else {
      VStack(spacing: 0) {
        if activeToolHasEditingControls && editorDockExpanded {
          EditorToolControlsPanel(model: model, mode: .dock)
        }
        Divider()
        tools
      }
      .background(.bar)
    }
  }

  private func setEditorDockExpanded(_ expanded: Bool) {
    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
      editorDockExpanded = expanded
    }
  }

  private var tools: some View {
    HStack(spacing: 0) {
      ForEach(EditorTool.allCases, id: \.self) { tool in
        let isTextDoodling = tool == .text && model.isDoodling
        let label = VStack(spacing: 4) {
          Image(systemName: isTextDoodling ? "scribble.variable" : tool.icon)
            .font(.title3)
            .frame(height: 24)
          Text(isTextDoodling ? String(localized: "ラクガキ") : tool.title)
            .font(.caption2)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 10)
        .foregroundStyle(model.tool == tool ? Color.accentColor : .secondary)
        .background {
          if model.tool == tool {
            if #available(iOS 26, *) {
              Capsule().fill(Color.accentColor.opacity(0.14))
            } else {
              Color.accentColor.opacity(0.1)
            }
          }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(model.tool == tool ? .isSelected : [])

        if tool == .text {
          label
            .gesture(
              LongPressGesture(minimumDuration: 0.6)
                .exclusively(before: TapGesture())
                .onEnded { action in
                  switch action {
                  case .first:
                    if isTextDoodling {
                      selectTextMode()
                    } else {
                      selectDoodleMode()
                    }
                  case .second: selectTool(tool)
                  }
                }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isTextDoodling ? String(localized: "ラクガキ") : tool.title)
            .accessibilityHint(
              isTextDoodling ? "長押しで文字モードに戻る" : "長押しでラクガキモード"
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { selectTool(tool) }
            .accessibilityAction(
              named: Text(isTextDoodling ? "文字モード" : "ラクガキモード")
            ) {
              if isTextDoodling {
                selectTextMode()
              } else {
                selectDoodleMode()
              }
            }
        } else if tool == .eraser {
          label
            .gesture(
              LongPressGesture(minimumDuration: 0.6)
                .exclusively(before: TapGesture())
                .onEnded { action in
                  switch action {
                  case .first: requestReset()
                  case .second: selectTool(tool)
                  }
                }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tool.title)
            .accessibilityHint("長押しで編集を全リセット")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { selectTool(tool) }
            .accessibilityAction(named: Text("編集を全リセット")) {
              requestReset()
            }
        } else {
          Button {
            selectTool(tool)
          } label: {
            label
          }
        }
      }
    }
  }

  private func selectTool(_ tool: EditorTool) {
    let isCurrentTool = model.tool == tool
    model.isDoodling = false
    if !isCurrentTool {
      model.selection = nil
      model.tool = tool
    }
    if activeToolHasEditingControls {
      setEditorDockExpanded(!isCurrentTool || !editorDockExpanded)
    }
  }

  private func selectDoodleMode() {
    model.tool = .text
    model.isDoodling = true
    model.selection = nil
    setEditorDockExpanded(true)
  }

  private func selectTextMode() {
    model.tool = .text
    model.isDoodling = false
    model.selection = nil
    setEditorDockExpanded(true)
  }
}
