import XCTest
@testable import AppPlanter

/// 文字が面に埋もれないことを、WCAG のコントラスト比で確かめる。
final class ThemePaletteTests: XCTestCase {

    private func luminance(_ hex: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let value = Double((hex >> shift) & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (high, low) = (max(luminance(a), luminance(b)), min(luminance(a), luminance(b)))
        return (high + 0.05) / (low + 0.05)
    }

    /// `tint` を `opacity` で `base` に重ねた色。バッジやボタンの淡い面。
    private func blend(_ tint: UInt32, _ opacity: Double, over base: UInt32) -> UInt32 {
        [UInt32(16), 8, 0].reduce(0) { result, shift in
            let mixed = Double((tint >> shift) & 0xFF) * opacity + Double((base >> shift) & 0xFF) * (1 - opacity)
            return result | (UInt32(mixed.rounded()) << shift)
        }
    }

    private let palettes = [
        ("light", ThemePalette.light),
        ("dark", ThemePalette.dark),
        ("midnightSlate", ThemePalette.midnightSlate)
    ]

    func testTextIsReadableOnEverySurface() {
        for (name, palette) in palettes {
            for surface in [palette.canvas, palette.rail, palette.card, palette.elevated] {
                for text in [palette.ink, palette.mute, palette.faint, palette.accent] {
                    XCTAssertGreaterThanOrEqual(contrast(text, surface), 4.5, "\(name) \(String(text, radix: 16)) on \(String(surface, radix: 16))")
                }
            }
        }
    }

    func testTextOnAccentIsReadable() {
        for (name, palette) in palettes {
            XCTAssertGreaterThanOrEqual(contrast(palette.onAccent, palette.accent), 4.5, name)
            XCTAssertGreaterThanOrEqual(contrast(palette.onAccent, palette.accentEnd), 4.5, name)
        }
    }

    /// 状態の色は、自分自身を淡く敷いた面の上の文字としても使う。
    func testStatusColorsAreReadableOnTheirTint() {
        for (name, palette) in palettes {
            for color in [palette.success, palette.warning, palette.danger, palette.mute, palette.accent] {
                for surface in [palette.card, palette.canvas] {
                    XCTAssertGreaterThanOrEqual(contrast(color, blend(color, 0.12, over: surface)), 4.5, "\(name) \(String(color, radix: 16))")
                }
            }
        }
    }

    /// クイックスイッチャーは半透明。背景が真っ白でも真っ黒でも（ぼかしが効かない最悪の場合でも）読めるようにする。
    func testQuickSwitcherTextIsReadableOverAnyBackdrop() {
        for (name, palette) in [("light", ThemePalette.light), ("midnightSlate", ThemePalette.midnightSlate)] {
            for backdrop: UInt32 in [0x000000, 0xFFFFFF, 0x808080] {
                let panel = blend(palette.canvas, Theme.Surface.switcherOpacity, over: backdrop)
                let washes = ItemColor.allCases.map(\.hue).map {
                    blend($0.top, Theme.Surface.switcherWashOpacity, over: panel)
                }
                for surface in washes + [panel] {
                    for text in [palette.ink, palette.mute] {
                        XCTAssertGreaterThanOrEqual(contrast(text, surface), 4.5, "\(name) \(String(text, radix: 16)) on \(String(surface, radix: 16))")
                    }
                }
            }
        }
    }

    /// タイルの白い頭文字は大きな太字なので 3:1 を下限にする。
    func testQuickSwitcherTileLettersAreReadable() {
        for hue in ItemColor.allCases.map(\.hue) {
            for color in [hue.top, hue.bottom] {
                XCTAssertGreaterThanOrEqual(contrast(0xFFFFFF, color), 3, String(color, radix: 16))
            }
        }
    }

    func testConsoleTextIsReadable() {
        XCTAssertGreaterThanOrEqual(contrast(ThemePalette.consoleText, ThemePalette.console), 7)
    }

    /// 単色の面だけでは検出できない、背景最明部での補助文字の沈み込みを防ぐ。
    func testMidnightSlateTextAcrossGradientAndTranslucentCards() {
        let palette = ThemePalette.midnightSlate
        let stops = [palette.gradientStart, palette.gradientMiddle, palette.canvas]
        for (start, end) in zip(stops, stops.dropFirst()) {
            for step in 0...100 {
                let background = blend(end, Double(step) / 100, over: start)
                let card = blend(palette.card, Theme.Surface.opacity, over: background)
                for surface in [background, card] {
                    for text in [palette.ink, palette.mute, palette.faint, palette.accent] {
                        XCTAssertGreaterThanOrEqual(
                            contrast(text, surface), 4.5,
                            "\(String(text, radix: 16)) on gradient/card \(String(surface, radix: 16))"
                        )
                    }
                }
            }
        }
    }

    /// 状態バッジはelevatedや選択面でも使用できること。
    func testMidnightSlateStatusAndSelectionSurfaces() {
        let palette = ThemePalette.midnightSlate
        for base in [palette.canvas, palette.card, palette.elevated] {
            let selected = blend(palette.accent, Theme.Surface.selectionOpacity, over: base)
            for text in [palette.ink, palette.mute] {
                XCTAssertGreaterThanOrEqual(contrast(text, selected), 4.5)
            }
            for color in [palette.success, palette.warning, palette.danger, palette.mute] {
                for opacity in [Theme.Surface.secondaryFillOpacity, Theme.Surface.statusOpacity, Theme.Surface.secondaryPressedOpacity] {
                    let badge = blend(color, opacity, over: base)
                    XCTAssertGreaterThanOrEqual(
                        contrast(color, badge), 4.5,
                        "\(String(color, radix: 16)) at \(opacity) over \(String(base, radix: 16))"
                    )
                }
            }
            for opacity in [Theme.Surface.secondaryFillOpacity, Theme.Surface.secondaryPressedOpacity] {
                XCTAssertGreaterThanOrEqual(contrast(palette.accent, blend(palette.accent, opacity, over: base)), 4.5)
            }
        }
    }

    func testMidnightSlateFocusAndHighContrastOutline() {
        let palette = ThemePalette.midnightSlate
        for base in [palette.canvas, palette.rail, palette.card, palette.elevated, palette.gradientStart] {
            XCTAssertGreaterThanOrEqual(contrast(palette.accent, base), 3)
            XCTAssertGreaterThanOrEqual(contrast(palette.mute, base), 3)
        }
    }

    func testNativeControlAccentSupportsWhiteLabels() {
        for (name, palette) in palettes {
            XCTAssertGreaterThanOrEqual(contrast(0xFFFFFF, palette.controlAccent), 4.5, name)
        }
    }
}
