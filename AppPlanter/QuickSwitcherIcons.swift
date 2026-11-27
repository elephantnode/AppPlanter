import SwiftUI
import AppKit

/// グループのフォルダー。選ぶと手前の面が倒れ、中の紙がせり上がる。
struct QuickSwitcherFolder: View {
    let hue: QuickSwitcherAppearance.Hue
    var isOpen = false
    var symbol: String? = nil
    let size: CGFloat

    var body: some View {
        ZStack(alignment: .bottom) {
            FolderBack()
                .fill(LinearGradient(colors: [hue.bottomColor, hue.bottomColor.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                .frame(width: size, height: size * 0.78)
            paper(width: 0.74, tilt: -3, lift: 0.17).opacity(0.75)
            paper(width: 0.8, tilt: 2, lift: 0.1)
            FolderFront(openness: isOpen ? 1 : 0)
                .fill(hue.gradient)
                .overlay {
                    // 上端の光。面の境目を見せる。
                    FolderFront(openness: isOpen ? 1 : 0)
                        .stroke(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0)], startPoint: .top, endPoint: .center), lineWidth: 1)
                }
                .overlay {
                    if let symbol {
                        Image(systemName: symbol).font(.system(size: size * 0.24, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                    }
                }
                .frame(width: size, height: size * 0.56)
        }
        .frame(width: size, height: size, alignment: .bottom)
        .padding(.bottom, size * 0.04)
        .accessibilityHidden(true)
    }

    private func paper(width: CGFloat, tilt: Double, lift: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: size * 0.05, style: .continuous)
            .fill(LinearGradient(colors: [.white, Color(white: 0.88)], startPoint: .top, endPoint: .bottom))
            .frame(width: size * width, height: size * 0.5)
            .rotationEffect(.degrees(isOpen ? tilt : 0))
            .offset(y: -size * (isOpen ? 0.12 + lift : 0.1))
    }
}

/// フォルダーの手前の面。開くと上辺が下がって広がり、手前に倒れて見える。
private nonisolated struct FolderFront: Shape {
    var openness: CGFloat
    var animatableData: CGFloat {
        get { openness }
        set { openness = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let top = rect.minY + rect.height * 0.2 * openness
        let flare = rect.width * 0.055 * openness
        let r = rect.width * 0.12
        let topLeft = CGPoint(x: rect.minX - flare, y: top), topRight = CGPoint(x: rect.maxX + flare, y: top)
        let bottomLeft = CGPoint(x: rect.minX, y: rect.maxY), bottomRight = CGPoint(x: rect.maxX, y: rect.maxY)
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: top))
        path.addArc(tangent1End: topRight, tangent2End: bottomRight, radius: r)
        path.addArc(tangent1End: bottomRight, tangent2End: bottomLeft, radius: r)
        path.addArc(tangent1End: bottomLeft, tangent2End: topLeft, radius: r)
        path.addArc(tangent1End: topLeft, tangent2End: topRight, radius: r)
        path.closeSubpath()
        return path
    }
}

/// フォルダーの背面。左上に見出しの耳が付く。
private nonisolated struct FolderBack: Shape {
    func path(in rect: CGRect) -> Path {
        let r = rect.width * 0.12
        let tabWidth = rect.width * 0.4, step = rect.height * 0.15
        var path = Path()
        path.addRoundedRect(in: CGRect(x: rect.minX, y: rect.minY + step, width: rect.width, height: rect.height - step), cornerSize: .init(width: r, height: r), style: .continuous)
        path.addRoundedRect(in: CGRect(x: rect.minX, y: rect.minY, width: tabWidth, height: rect.height * 0.6), cornerSize: .init(width: r * 0.8, height: r * 0.8), style: .continuous)
        return path
    }
}

/// 「すべて」のアイコン。選ぶと 4 枚が少し開く。
struct QuickSwitcherAllIcon: View {
    var isOpen = false
    let size: CGFloat

    var body: some View {
        let gap = size * (isOpen ? 0.12 : 0.06)
        Grid(horizontalSpacing: gap, verticalSpacing: gap) {
            GridRow { cell(.teal); cell(.blue) }
            GridRow { cell(.purple); cell(.red) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func cell(_ color: ItemColor) -> some View {
        RoundedRectangle(cornerRadius: size * 0.12, style: .continuous)
            .fill(color.hue.gradient)
            .overlay { RoundedRectangle(cornerRadius: size * 0.12, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 0.5) }
            .frame(width: size * 0.4, height: size * 0.4)
    }
}

/// 文字のタイル。アイコンを持たないものを、頭文字と色で見分ける。
struct QuickSwitcherLetterTile: View {
    let text: String
    let hue: QuickSwitcherAppearance.Hue
    let size: CGFloat

    init(app: DevApp, size: CGFloat) {
        self.init(text: QuickSwitcherAppearance.monogram(app.name), hue: QuickSwitcherAppearance.appHue(app), size: size)
    }
    init(text: String, hue: QuickSwitcherAppearance.Hue, size: CGFloat) {
        self.text = text
        self.hue = hue
        self.size = size
    }

    var body: some View {
        let radius = size * 0.24
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(hue.gradient)
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .overlay {
                Text(verbatim: text)
                    .font(.system(size: size * 0.4, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, size * 0.08)
                    .foregroundStyle(.white)
            }
            .frame(width: size * 0.94, height: size * 0.94)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// 操作のタイル。エディタのアイコンと見分けられるよう、丸い形にする。
struct QuickSwitcherSymbolTile: View {
    let symbol: String
    var badge: String? = nil
    let hue: ItemColor.Hue
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(hue.gradient)
            .overlay { Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 1) }
            .overlay { Image(systemName: symbol).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.white) }
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Image(systemName: badge)
                        .font(.system(size: size * 0.15, weight: .bold)).foregroundStyle(.white)
                        .frame(width: size * 0.34, height: size * 0.34)
                        .background(ItemColor.green.hue.gradient, in: Circle())
                        .overlay { Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5) }
                }
            }
            .frame(width: size * 0.92, height: size * 0.92)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// パネルの面。背景をぼかした上に配色の色を重ね、壁紙の色によらず文字を読めるようにする。
struct QuickSwitcherSurface: View {
    let cornerRadius: CGFloat
    /// 選んでいる項目の色。上端にうっすら差す。
    var wash: Color? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var style: Theme.Style { .application(for: colorScheme) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .circular)
        ZStack {
            if !reduceTransparency { QuickSwitcherBlur(cornerRadius: cornerRadius) }
            shape.fill(style.color(\.canvas).opacity(reduceTransparency ? 1 : Theme.Surface.switcherOpacity))
            if let wash, contrast != .increased {
                shape.fill(LinearGradient(colors: [wash.opacity(Theme.Surface.switcherWashOpacity), wash.opacity(0)], startPoint: .top, endPoint: .center))
            }
            if contrast == .increased {
                shape.strokeBorder(style.mute, lineWidth: 1)
            } else {
                shape.strokeBorder(style.color(\.line).opacity(colorScheme == .dark ? 0.6 : 1), lineWidth: 1)
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(colorScheme == .dark ? 0.32 : 0.95), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.16), radius: 18, y: 10)
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.25 : 0.08), radius: 2, y: 1)
    }
}

private struct QuickSwitcherBlur: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        // パネルはアプリを前面にしないので、常に有効な見た目にする。
        view.state = .active
        let edge = cornerRadius * 2 + 1
        let mask = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        mask.resizingMode = .stretch
        view.maskImage = mask
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
