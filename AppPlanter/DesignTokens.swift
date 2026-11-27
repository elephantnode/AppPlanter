import SwiftUI

extension Theme {
    // Midnight Slateの共通値。ライトと比較用の従来スタイルは元の寸法を維持する。
    enum Space {
        static let xs: CGFloat = 4
        static let controlVertical: CGFloat = 6
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let window: CGFloat = 20
        static let section: CGFloat = 24
        static let xl: CGFloat = 32
    }

    enum Radius {
        static let input: CGFloat = 6
        static let control: CGFloat = 8
        static let panel: CGFloat = 10
    }

    enum Typography {
        static let title = Font.system(size: 22, weight: .semibold)
        static let rowTitle = Font.system(size: 15, weight: .semibold)
        static let body = Font.system(size: 13)
        static let control = Font.system(size: 13, weight: .medium)
        static let caption = Font.system(size: 12)
        static let captionEmphasized = Font.system(size: 12, weight: .semibold)
        static let code = Font.system(size: 12, design: .monospaced)
    }

    enum Motion {
        static let feedbackDuration: TimeInterval = 0.15
        static let panelDuration: TimeInterval = 0.18

        static func feedback(reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : .easeOut(duration: feedbackDuration)
        }
    }

    enum Metrics {
        static let minimumWindowWidth: CGFloat = 960
        static let minimumWindowHeight: CGFloat = 700
        static let settingsContentWidth: CGFloat = 720
        static let sheetLabelWidth: CGFloat = 132
        static let appSheetWidth: CGFloat = 600
        static let railWidth: CGFloat = 68
        static let controlHeight: CGFloat = 28
        static let railButton: CGFloat = 42
        static let symbolColumn: CGFloat = 14
        static let statusDot: CGFloat = 6
        static let badgeVertical: CGFloat = 3
    }

    nonisolated enum Surface {
        static let opacity = 0.94
        static let borderOpacity = 0.08
        static let statusOpacity = 0.12
        static let selectionOpacity = 0.10
        static let secondaryFillOpacity = 0.07
        static let secondaryPressedOpacity = 0.10
        /// クイックスイッチャーの面。背景が真っ白でも真っ黒でも文字が読める濃さにする（ThemePaletteTests）。
        static let switcherOpacity = 0.90
        static let switcherWashOpacity = 0.12
    }

    /// 通常画面はSwiftUIの外観から選び、比較時は明示指定したスタイルを優先する。
    /// current / currentDarkは移行前の比較用に残す。
    struct Style {
        private let palette: ThemePalette?
        let isMidnightSlate: Bool
        private(set) var isAccessibilityPreview = false

        static let current = Style(palette: nil, isMidnightSlate: false)
        static let currentLight = Style(palette: .light, isMidnightSlate: false)
        static let currentDark = Style(palette: .dark, isMidnightSlate: false)
        static let midnightSlate = Style(palette: .midnightSlate, isMidnightSlate: true)

        static func application(for colorScheme: ColorScheme) -> Style {
            colorScheme == .dark ? .midnightSlate : .currentLight
        }

        /// macOSのアクセシビリティ環境値は読み取り専用。システム設定を変えず候補だけを比較する。
        func previewingAccessibility(_ enabled: Bool) -> Style {
            var copy = self
            copy.isAccessibilityPreview = enabled
            return copy
        }

        func color(_ key: KeyPath<ThemePalette, UInt32>) -> Color {
            if let palette {
                return Color(nsColor: Theme.nsColor(palette[keyPath: key]))
            }
            return Theme.dynamic(key, darkPalette: .dark)
        }

        var ink: Color { color(\.ink) }
        var mute: Color { color(\.mute) }
        var faint: Color { color(\.faint) }
        var accent: Color { color(\.accent) }
        var success: Color { color(\.success) }
        var warning: Color { color(\.warning) }
        var danger: Color { color(\.danger) }
        var onAccent: Color { color(\.onAccent) }
        var subtleFill: Color { ink.opacity(0.06) }
        var sidebarBackground: Color { color(isMidnightSlate ? \.rail : \.card) }
        var controlAccent: Color { color(\.controlAccent) }
        var cardRadius: CGFloat { isMidnightSlate ? Radius.panel : Theme.cardRadius }

        var accentGradient: LinearGradient {
            LinearGradient(colors: [accent, color(\.accentEnd)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }

        var canvasGradient: LinearGradient {
            LinearGradient(
                stops: [
                    .init(color: color(\.gradientStart), location: 0),
                    .init(color: color(\.gradientMiddle), location: 0.5),
                    .init(color: color(\.canvas), location: 1)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }

        var controlShape: AnyShape {
            isMidnightSlate
                ? AnyShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                : AnyShape(Capsule())
        }

        func cardFill(reduceTransparency: Bool) -> Color {
            color(\.card).opacity(isMidnightSlate && !reduceTransparency && !isAccessibilityPreview ? Surface.opacity : 1)
        }

        func border(increasedContrast: Bool) -> Color {
            guard isMidnightSlate else { return color(\.line) }
            return increasedContrast || isAccessibilityPreview ? mute : Color.white.opacity(Surface.borderOpacity)
        }
    }
}
