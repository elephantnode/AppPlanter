import SwiftUI
import AppKit

extension ItemColor {
    var displayName: String {
        switch self {
        case .teal: String(localized: "Teal")
        case .blue: String(localized: "Blue")
        case .indigo: String(localized: "Indigo")
        case .purple: String(localized: "Purple")
        case .pink: String(localized: "Pink")
        case .red: String(localized: "Red")
        case .orange: String(localized: "Orange")
        case .green: String(localized: "Green")
        case .gray: String(localized: "Gray")
        }
    }

    /// メニューの項目に付ける丸。テンプレート画像だと色が消えるので、そのまま描いた画像を使う。
    var menuSwatch: NSImage {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            Theme.nsColor(hue.bottom).setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

extension ItemColor.Hue {
    var topColor: Color { Color(nsColor: Theme.nsColor(top)) }
    var bottomColor: Color { Color(nsColor: Theme.nsColor(bottom)) }
    var gradient: LinearGradient { LinearGradient(colors: [topColor, bottomColor], startPoint: .top, endPoint: .bottom) }
}

/// 右クリックや ⋯ のメニューに入れる色の選択。
struct ItemColorMenu: View {
    let color: ItemColor?
    let onSelect: (ItemColor?) -> Void

    var body: some View {
        Picker(selection: Binding(get: { color }, set: { onSelect($0) })) {
            Text("Automatic").tag(ItemColor?.none)
            ForEach(ItemColor.allCases) { item in
                Label { Text(verbatim: item.displayName) } icon: { Image(nsImage: item.menuSwatch) }
                    .tag(ItemColor?.some(item))
            }
        } label: {
            Text("Color")
        }
        .pickerStyle(.menu)
    }
}

/// 編集シートの色の選択。左端が「自動」。
struct ItemColorPicker: View {
    @Binding var selection: ItemColor?

    var body: some View {
        HStack(spacing: 1) {
            swatch(nil, name: String(localized: "Automatic"))
            ForEach(ItemColor.allCases) { swatch($0, name: $0.displayName) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Color"))
    }

    private func swatch(_ color: ItemColor?, name: String) -> some View {
        let isSelected = selection == color
        return Button { selection = color } label: {
            ZStack {
                if let color {
                    Circle().fill(color.hue.gradient)
                } else {
                    Circle().strokeBorder(Theme.mute, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                    Text(verbatim: "A").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(Theme.ink)
                }
                // 色だけに頼らず、選択中は印も付ける。
                if isSelected, color != nil {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                }
            }
            .frame(width: 18, height: 18)
            .overlay { if isSelected { Circle().stroke(Theme.ink, lineWidth: 2).padding(-3) } }
            .padding(3.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
