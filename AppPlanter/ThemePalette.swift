import Foundation

/// 配色の元になる値。画面で使う `Color` への変換は `Theme` が行う。
///
/// 値だけをここに分けてあるのは、文字と面のコントラストをテストで確かめるため（`ThemePaletteTests`）。
/// 明るいティールは白い文字を載せると読めないので、面の色と上に載せる色は必ず組で決める。
nonisolated struct ThemePalette {
    /// カードを載せる地の面。
    let canvas: UInt32
    /// 左端のアイコン列。
    let rail: UInt32
    /// カードと左カラムのパネル。
    let card: UInt32
    /// ホバーなど一段高い面。
    let elevated: UInt32
    /// 対角グラデーションの開始色・中間色。終点は canvas。
    let gradientStart: UInt32
    let gradientMiddle: UInt32
    /// 枠線と区切り。
    let line: UInt32

    /// 主な文字・補助の文字・さらに控えめな文字。
    let ink: UInt32
    let mute: UInt32
    let faint: UInt32

    /// 主要な操作と選択。`accentEnd` はグラデーションの終わり、`onAccent` は上に載せる文字とアイコン。
    let accent: UInt32
    let accentEnd: UInt32
    let onAccent: UInt32
    /// 白いラベルを描く標準コントロール用のアクセント。
    let controlAccent: UInt32

    /// 実行中・ON / 注意 / 停止・削除 / 差し色。
    let success: UInt32
    let warning: UInt32
    let danger: UInt32
    let highlight: UInt32

    /// Soft White の地に白いカード、アクセントは Deep Teal（文字にも使うので起点を少し濃くする）。
    static let light = ThemePalette(
        canvas: 0xF0F4F7, rail: 0xF8FAFC, card: 0xFFFFFF,
        elevated: 0xFFFFFF, gradientStart: 0xF0F4F7, gradientMiddle: 0xF0F4F7, line: 0xD8E1E8,
        ink: 0x0F1B24, mute: 0x4B5B68, faint: 0x5F6E7B,
        accent: 0x0B6780, accentEnd: 0x0E7490, onAccent: 0xFFFFFF, controlAccent: 0x0E7490,
        success: 0x04704F, warning: 0x8F4A06, danger: 0xB4232F, highlight: 0x6A45CF
    )

    /// 青みのある黒の地、文字は Soft White、アクセントは Calm Teal。
    static let dark = ThemePalette(
        canvas: 0x0A0D11, rail: 0x0E1217, card: 0x14191F,
        elevated: 0x1B232D, gradientStart: 0x0A0D11, gradientMiddle: 0x0A0D11, line: 0x262E37,
        ink: 0xF0F4F7, mute: 0xA3B0BC, faint: 0x8795A2,
        accent: 0x6EE7EA, accentEnd: 0x43CBD6, onAccent: 0x04262B, controlAccent: 0x0E7F96,
        success: 0x34D399, warning: 0xF3A93C, danger: 0xFB7C85, highlight: 0x9B7BF3
    )

    /// 通常画面のダーク外観。従来のdarkは比較用として残す。
    /// 補助文字は背景グラデーションの最明部でも余裕をもって読めるよう初期案より明るくする。
    static let midnightSlate = ThemePalette(
        canvas: 0x101722, rail: 0x151E2B, card: 0x1B2737,
        elevated: 0x243346, gradientStart: 0x293B50, gradientMiddle: 0x1B2737, line: 0x344457,
        ink: 0xE2E8F0, mute: 0xA0AFC2, faint: 0xA0AFC2,
        accent: 0x8CAED4, accentEnd: 0x8CAED4, onAccent: 0x101722, controlAccent: 0x476987,
        success: 0x79B9A4, warning: 0xF3A93C, danger: 0xF09AA3, highlight: 0x8CAED4
    )

    /// ログの面と文字。コンソールなのでライトでも暗くする。
    static let console: UInt32 = 0x0B1015
    static let consoleText: UInt32 = 0xDCE6EC
}
