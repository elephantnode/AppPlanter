import SwiftUI
import AppKit

struct EditorIconButton: View {
    let editor: EditorApp
    var size: CGFloat = 36
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            EditorIconView(editor: editor, size: size)
        }
        .buttonStyle(.borderless)
        .help(editor.name)
        .accessibilityLabel(Text(String(format: String(localized: "Open in %@"), editor.name)))
        .disabled(!EditorOpener.isInstalled(editor))
    }
}
