import SwiftUI
import AppKit

extension EditorIconColor {
    var color: Color {
        switch self {
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .mint: .mint
        case .cyan: .cyan
        case .indigo: .indigo
        case .brown: .brown
        case .gray: .gray
        }
    }

    var displayName: String {
        switch self {
        case .blue: String(localized: "Blue")
        case .purple: String(localized: "Purple")
        case .pink: String(localized: "Pink")
        case .red: String(localized: "Red")
        case .orange: String(localized: "Orange")
        case .yellow: String(localized: "Yellow")
        case .green: String(localized: "Green")
        case .mint: String(localized: "Mint")
        case .cyan: String(localized: "Cyan")
        case .indigo: String(localized: "Indigo")
        case .brown: String(localized: "Brown")
        case .gray: String(localized: "Gray")
        }
    }
}

/// 記号が SF Symbols に存在するか。名前を手入力したときの確認に使う。
@MainActor
func isKnownSymbol(_ name: String) -> Bool {
    let trimmed = EditorIconCatalog.normalizedSymbolName(name)
    return !trimmed.isEmpty && NSImage(systemSymbolName: trimmed, accessibilityDescription: nil) != nil
}

/// SF Symbols を色付きの角丸タイルに載せたアイコン。アプリのアイコンと並んでも違和感のない形にする。
struct EditorSymbolTile: View {
    let icon: EditorIcon
    let size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(icon.color.color.gradient)
            .overlay {
                Image(systemName: isKnownSymbol(icon.symbolName) ? icon.symbolName : "questionmark")
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// エディタのアイコン。指定があれば記号のタイル、なければアプリのアイコン。
/// どちらも無い（コマンド専用、またはアプリが見つからない）ときは短いラベルのタイル —
/// コマンド専用のエディタが複数あっても見分けられるように、記号ではなくラベルにする。
struct EditorIconView: View {
    let editor: EditorApp
    let size: CGFloat
    /// Switcherではセッション開始時に解決した画像を使い、選択中のディスク照会を避ける。
    var resolvedImage: NSImage? = nil
    var usesResolvedImage = false

    var body: some View {
        Group {
            if let icon = editor.icon {
                EditorSymbolTile(icon: icon, size: size * 0.84)
            } else if let image = usesResolvedImage ? resolvedImage : EditorOpener.appIcon(for: editor) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: size * 0.18, style: .continuous)
                    .fill(Color.secondary.opacity(0.15))
                    .overlay {
                        Text(editor.shortLabel)
                            .font(.system(size: size * 0.3, weight: .semibold))
                            .foregroundStyle(Theme.mute)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    .frame(width: size * 0.84, height: size * 0.84)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
