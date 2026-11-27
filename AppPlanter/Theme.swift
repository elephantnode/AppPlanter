import SwiftUI
import AppKit

// アプリ全体の見た目の約束事。色・角丸・カード・ボタンをここで決め、各画面はこれを使う。
// 色の値は `ThemePalette` にあり、ライトとダークの両方を必ず組で持つ。

enum Theme {
    // MARK: 形

    static let cardRadius: CGFloat = 14

    // MARK: 面

    static let canvas = dynamic(\.canvas)
    static let rail = dynamic(\.rail)
    static let cardBackground = dynamic(\.card)
    static let cardStroke = dynamic(\.line)
    static let subtleFill = ink.opacity(0.06)

    // MARK: 文字

    static let ink = dynamic(\.ink)
    static let mute = dynamic(\.mute)
    static let faint = dynamic(\.faint)

    // MARK: アクセント

    /// 自前の部品に使うアクセント（ライトはDeep Teal、ダークはMidnight Slate）。
    ///
    /// Assets の AccentColor とは別。標準のボタンや選択ハイライトは白い文字を載せるので、
    /// そちらはダークでも白が読める濃さのブルーグレーにしてある。
    static let accent = dynamic(\.accent)
    /// アクセントの面に載せる文字とアイコン。ダークのアクセントは明るいので白を載せないこと。
    static let onAccent = dynamic(\.onAccent)
    static let controlAccent = dynamic(\.controlAccent)
    static let accentGradient = LinearGradient(
        colors: [dynamic(\.accent), dynamic(\.accentEnd)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    // MARK: 状態

    static let success = dynamic(\.success)
    static let warning = dynamic(\.warning)
    static let danger = dynamic(\.danger)
    static let highlight = dynamic(\.highlight)

    // MARK: ログ

    static let console = Color(nsColor: nsColor(ThemePalette.console))
    static let consoleText = Color(nsColor: nsColor(ThemePalette.consoleText))

    static func dynamic(_ value: KeyPath<ThemePalette, UInt32>, darkPalette: ThemePalette = .midnightSlate) -> Color {
        let light = nsColor(ThemePalette.light[keyPath: value])
        let dark = nsColor(darkPalette[keyPath: value])
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    static func nsColor(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// 区切り線。標準の Divider はダークで明るく出すぎるので、カードの枠と同じ色で描く。
struct ThemedDivider: View {
    @Environment(\.colorScheme) private var colorScheme
    var style: Theme.Style? = nil
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }
    @Environment(\.colorSchemeContrast) private var contrast
    private var increasedContrast: Bool { contrast == .increased }

    var body: some View {
        Rectangle()
            .fill(resolvedStyle.border(increasedContrast: increasedContrast))
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

/// メインウィンドウの地の面。通常のダーク外観は静かな青灰色の対角グラデーション。
struct CanvasBackground: View {
    var style: Theme.Style? = nil
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            resolvedStyle.color(\.canvas)
            if resolvedStyle.isMidnightSlate {
                resolvedStyle.canvasGradient
            } else if colorScheme == .dark {
                RadialGradient(colors: [resolvedStyle.accent.opacity(0.10), .clear], center: .topLeading, startRadius: 0, endRadius: 560)
                RadialGradient(colors: [resolvedStyle.color(\.highlight).opacity(0.09), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 620)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - カード

private struct CardModifier: ViewModifier {
    var padding: CGFloat
    var isHighlighted: Bool
    @Environment(\.colorScheme) private var colorScheme
    var style: Theme.Style?
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    private var increasedContrast: Bool { contrast == .increased }

    private var strokeColor: Color {
        isHighlighted && !resolvedStyle.isMidnightSlate
            ? resolvedStyle.accent.opacity(0.55)
            : resolvedStyle.border(increasedContrast: increasedContrast)
    }

    private var strokeWidth: CGFloat {
        if resolvedStyle.isMidnightSlate && (increasedContrast || resolvedStyle.isAccessibilityPreview) { return 1 }
        return isHighlighted ? 1 : 0.5
    }

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(resolvedStyle.cardFill(reduceTransparency: reduceTransparency), in: RoundedRectangle(cornerRadius: resolvedStyle.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: resolvedStyle.cardRadius, style: .continuous)
                    .stroke(strokeColor, lineWidth: strokeWidth)
            )
            .shadow(color: .black.opacity(resolvedStyle.isMidnightSlate ? 0 : 0.06), radius: 6, y: 2)
    }
}

extension View {
    /// 現行の実行中カードは枠を強調し、候補は状態ラベルで示す。
    func themedCard(padding: CGFloat = 14, isHighlighted: Bool = false, style: Theme.Style? = nil) -> some View {
        modifier(CardModifier(padding: padding, isHighlighted: isHighlighted, style: style))
    }

    /// List の行をカードとして並べるための下ごしらえ。区切り線と行の背景を消す。
    func cardListRow() -> some View {
        self
            .listRowSeparator(.hidden)
            .listSectionSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 5, leading: 4, bottom: 5, trailing: 4))
    }
}

// MARK: - ボタン

/// 主要な操作のカプセル形ボタン（グラデーション塗り）。
struct PrimaryPillButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    var style: Theme.Style? = nil
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(resolvedStyle.isMidnightSlate ? Theme.Typography.control.weight(.semibold) : .callout.weight(.semibold))
            .foregroundStyle(resolvedStyle.onAccent)
            .padding(.horizontal, resolvedStyle.isMidnightSlate ? Theme.Space.md : 14)
            .padding(.vertical, Theme.Space.controlVertical)
            .frame(minHeight: resolvedStyle.isMidnightSlate ? Theme.Metrics.controlHeight : nil)
            .background {
                if resolvedStyle.isMidnightSlate {
                    RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(resolvedStyle.accent)
                } else {
                    Capsule().fill(resolvedStyle.accentGradient)
                }
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
            .contentShape(resolvedStyle.controlShape)
            .modifier(ThemedControlFeedback(style: resolvedStyle, shape: resolvedStyle.controlShape, isEnabled: isEnabled))
            .animation(resolvedStyle.isMidnightSlate ? Theme.Motion.feedback(reduceMotion: reduceMotion || resolvedStyle.isAccessibilityPreview) : nil, value: configuration.isPressed)
    }
}

/// 補助的な操作のカプセル形ボタン（淡い塗りと細い枠）。`tint` で停止などの色を付けられる。
struct SecondaryPillButtonStyle: ButtonStyle {
    var tint: Color? = nil
    @Environment(\.colorScheme) private var colorScheme
    var style: Theme.Style? = nil
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let tint = tint ?? resolvedStyle.ink
        let pressedOpacity = resolvedStyle.isMidnightSlate ? Theme.Surface.secondaryPressedOpacity : 0.14
        configuration.label
            .font(resolvedStyle.isMidnightSlate ? Theme.Typography.control : .callout.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, Theme.Space.md)
            .padding(.vertical, resolvedStyle.isMidnightSlate ? Theme.Space.controlVertical : 5)
            .frame(minHeight: resolvedStyle.isMidnightSlate ? Theme.Metrics.controlHeight : nil)
            .background {
                if resolvedStyle.isMidnightSlate {
                    RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                        .fill(tint.opacity(configuration.isPressed ? pressedOpacity : Theme.Surface.secondaryFillOpacity))
                } else {
                    Capsule().fill(tint.opacity(configuration.isPressed ? 0.14 : 0.07))
                }
            }
            .overlay {
                if resolvedStyle.isMidnightSlate {
                    RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).stroke(tint.opacity(0.18), lineWidth: 0.5)
                } else {
                    Capsule().stroke(tint.opacity(0.18), lineWidth: 0.5)
                }
            }
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(resolvedStyle.controlShape)
            .modifier(ThemedControlFeedback(style: resolvedStyle, shape: resolvedStyle.controlShape, isEnabled: isEnabled))
    }
}

/// アイコンだけの丸いボタン（設定・ヘルプ・行の操作など）。
struct CircleIconButtonStyle: ButtonStyle {
    var tint: Color? = nil
    var size: CGFloat = Theme.Metrics.controlHeight
    @Environment(\.colorScheme) private var colorScheme
    var style: Theme.Style? = nil
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }
    @Environment(\.colorSchemeContrast) private var contrast
    private var increasedContrast: Bool { contrast == .increased }
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let tint = tint ?? resolvedStyle.ink
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: size * 0.45, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(resolvedStyle.subtleFill.opacity(configuration.isPressed ? 2 : 1), in: Circle())
            .overlay(Circle().stroke(resolvedStyle.border(increasedContrast: increasedContrast), lineWidth: 0.5))
            .opacity(isEnabled ? 1 : 0.35)
            .contentShape(Circle())
            .modifier(ThemedControlFeedback(style: resolvedStyle, shape: AnyShape(Circle()), isEnabled: isEnabled))
    }
}

/// 標準Buttonのフォーカスを保ち、ダークの共通操作だけにhoverの輪郭を足す。
private struct ThemedControlFeedback: ViewModifier {
    let style: Theme.Style
    let shape: AnyShape
    let isEnabled: Bool
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if style.isMidnightSlate && isEnabled {
                    shape.stroke(style.accent.opacity(isFocused ? 1 : (isHovered ? 0.5 : 0)), lineWidth: isFocused ? 1.5 : 0.5)
                        .allowsHitTesting(false)
                }
            }
            .onHover { isHovered = $0 }
            .animation(style.isMidnightSlate ? Theme.Motion.feedback(reduceMotion: reduceMotion || style.isAccessibilityPreview) : nil, value: isHovered)
    }
}

// MARK: - 状態のバッジ

/// 「実行中」などを示す小さなカプセル。先頭に色付きの点を置く。
struct StatusPill: View {
    let title: String
    let color: Color
    @Environment(\.colorScheme) private var colorScheme
    var style: Theme.Style? = nil
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: Theme.Metrics.statusDot, height: Theme.Metrics.statusDot)
            Text(title)
                .font(resolvedStyle.isMidnightSlate ? Theme.Typography.captionEmphasized : .caption.weight(.semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, Theme.Space.sm)
        .padding(.vertical, Theme.Metrics.badgeVertical)
        .background {
            if resolvedStyle.isMidnightSlate {
                // ヘッダーの明るいグラデーション上でも状態文字のコントラストを保つ。
                Capsule().fill(resolvedStyle.color(\.card))
                    .overlay(Capsule().fill(color.opacity(Theme.Surface.statusOpacity)))
            } else {
                Capsule().fill(color.opacity(Theme.Surface.statusOpacity))
            }
        }
    }
}

/// 情報の 1 行（アイコン＋等幅の値）。パスやコマンドの表示に使う。
struct MetaLine: View {
    let systemImage: String
    let text: String
    @Environment(\.colorScheme) private var colorScheme
    var style: Theme.Style? = nil
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.caption)
                .foregroundStyle(resolvedStyle.faint)
                .frame(width: Theme.Metrics.symbolColumn)
                .accessibilityHidden(true)
            Text(text)
                .font(resolvedStyle.isMidnightSlate ? Theme.Typography.code : .caption.monospaced())
                .foregroundStyle(resolvedStyle.mute)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(text)
        }
    }
}

/// 角丸の検索欄。
struct ThemedSearchField: View {
    let prompt: LocalizedStringKey
    @Binding var text: String
    @Environment(\.colorScheme) private var colorScheme
    var style: Theme.Style? = nil
    private var resolvedStyle: Theme.Style { style ?? .application(for: colorScheme) }
    @FocusState private var isFocused: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    private var increasedContrast: Bool { contrast == .increased }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(resolvedStyle.mute)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(resolvedStyle.mute)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .foregroundStyle(resolvedStyle.isMidnightSlate ? resolvedStyle.ink : .primary)
        .background {
            if resolvedStyle.isMidnightSlate {
                RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous).fill(resolvedStyle.color(\.card))
            } else {
                Capsule().fill(resolvedStyle.color(\.card))
            }
        }
        .overlay {
            if resolvedStyle.isMidnightSlate {
                RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous)
                    .stroke(isFocused ? resolvedStyle.accent : resolvedStyle.border(increasedContrast: increasedContrast), lineWidth: isFocused || increasedContrast || resolvedStyle.isAccessibilityPreview ? 1 : 0.5)
            } else {
                Capsule().stroke(resolvedStyle.color(\.line), lineWidth: 0.5)
            }
        }
    }
}
