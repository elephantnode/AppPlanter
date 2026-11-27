import SwiftUI

// Apps タブと Hosts タブの左カラムで共通に使う行の部品。
// 文字・選択・件数・面を1か所で決め、2つのタブの見た目をそろえる。

/// 左カラムの行のラベル。右の一覧の行と同じく、アイコンを淡い色のタイルに載せる。
struct SidebarLabel: View {
    let title: String
    let systemImage: String
    var isSelected: Bool = false
    /// グループの色。指定したときは選択中でもこの色のタイルにする（選択は行の面で示す）。
    var hue: ItemColor.Hue? = nil
    var style: Theme.Style? = nil
    @Environment(\.colorScheme) private var colorScheme
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }
    private var tileFill: AnyShapeStyle {
        if let hue { return AnyShapeStyle(hue.gradient) }
        return AnyShapeStyle(isSelected ? resolvedStyle.accent : resolvedStyle.accent.opacity(0.12))
    }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(hue != nil ? Color.white : isSelected ? resolvedStyle.onAccent : resolvedStyle.accent)
                .frame(width: 24, height: 24)
                .background(tileFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(resolvedStyle.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(title)
        }
    }
}

/// 総数は中立色、有効な件数は状態色。ライトは従来の表示を維持する。
struct SidebarCountBadge: View {
    let count: Int
    var isActive: Bool = false
    var style: Theme.Style? = nil
    @Environment(\.colorScheme) private var colorScheme
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }

    private var tint: Color { resolvedStyle.isMidnightSlate && !isActive ? resolvedStyle.mute : resolvedStyle.success }

    var body: some View {
        Text("\(count)")
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .monospacedDigit()
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            .background(tint.opacity(0.12), in: Capsule())
    }
}

/// 選択中の行の面。淡いアクセントの面と、左端のアクセントの線。
private struct SidebarSelectionBackground: View {
    let isSelected: Bool
    var style: Theme.Style?
    @Environment(\.colorScheme) private var colorScheme
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.isFocused) private var isFocused
    private var selectionTint: Color {
        resolvedStyle.isMidnightSlate && activeState == .inactive ? resolvedStyle.mute : resolvedStyle.accent
    }

    var body: some View {
        RoundedRectangle(cornerRadius: resolvedStyle.isMidnightSlate ? Theme.Radius.control : 8, style: .continuous)
            .fill(isSelected ? selectionTint.opacity(Theme.Surface.selectionOpacity) : .clear)
            .overlay(alignment: .leading) {
                if isSelected {
                    Capsule()
                        .fill(selectionTint)
                        .frame(width: 3)
                        .padding(.vertical, 7)
                }
            }
            .overlay {
                if resolvedStyle.isMidnightSlate && isSelected && isFocused {
                    RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                        .stroke(resolvedStyle.accent, lineWidth: 1.5)
                }
            }
            .padding(.horizontal, 6)
            .background(SystemSelectionRemover(isSelected: isSelected))
    }
}

/// List 標準の選択ハイライトを消す。
///
/// 標準の色は利用者のアクセントカラーやウィンドウの状態で変わり、上に載せる文字やアイコンとの
/// コントラストを保証できない。`selection` 自体は残すので、矢印キーでの移動はそのまま使える。
private struct SystemSelectionRemover: NSViewRepresentable {
    /// 選択が変わるたびに更新を受け取り、List が付け直した設定も消す。
    let isSelected: Bool

    final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            var view = superview
            while let current = view {
                if let table = current as? NSTableView {
                    table.selectionHighlightStyle = .none
                    return
                }
                view = current.superview
            }
        }
    }

    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) { view.apply() }
}

extension View {
    /// 左カラムの行。選択中の見た目を自前で描く。
    func sidebarRow(isSelected: Bool, style: Theme.Style? = nil) -> some View {
        self
            .listRowBackground(SidebarSelectionBackground(isSelected: isSelected, style: style))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 左カラムの節の見出し。右の一覧のグループ見出しと同じ太さにする。
struct SidebarSectionTitle: View {
    let title: LocalizedStringKey
    var style: Theme.Style? = nil
    @Environment(\.colorScheme) private var colorScheme
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(resolvedStyle.mute)
            .textCase(nil)
    }
}

/// 左カラム下部の「新規…」ボタン。
struct SidebarAddButton: View {
    let title: LocalizedStringKey
    var style: Theme.Style? = nil
    @Environment(\.colorScheme) private var colorScheme
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "plus")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(SecondaryPillButtonStyle(tint: resolvedStyle.accent, style: resolvedStyle))
        .padding(10)
    }
}

extension View {
    /// 左カラムのパネル。右の一覧のカードと同じ面・角丸・枠・影にする。
    func sidebarPanel(style: Theme.Style? = nil) -> some View {
        modifier(SidebarPanelModifier(style: style))
    }
}

private struct SidebarPanelModifier: ViewModifier {
    let style: Theme.Style?
    @Environment(\.colorScheme) private var colorScheme
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .background(resolvedStyle.sidebarBackground.opacity(resolvedStyle.isMidnightSlate && !reduceTransparency && !resolvedStyle.isAccessibilityPreview ? Theme.Surface.opacity : 1), in: RoundedRectangle(cornerRadius: resolvedStyle.cardRadius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: resolvedStyle.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: resolvedStyle.cardRadius, style: .continuous)
                    .stroke(resolvedStyle.border(increasedContrast: contrast == .increased), lineWidth: resolvedStyle.isMidnightSlate && (contrast == .increased || resolvedStyle.isAccessibilityPreview) ? 1 : 0.5)
            )
            .shadow(color: .black.opacity(resolvedStyle.isMidnightSlate ? 0 : 0.06), radius: 6, y: 2)
            // 角丸と影が分割線に食われないよう、パネルの周りを少しだけ空ける。
            .padding(.vertical, 4)
            .padding(.leading, 2)
            .padding(.trailing, 8)
    }
}
