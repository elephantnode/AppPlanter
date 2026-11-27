import Foundation
import Combine

nonisolated struct QuickShortcut: Codable, Equatable, Hashable {
    struct Modifiers: OptionSet, Codable, Hashable {
        let rawValue: UInt32
        static let command = Self(rawValue: 1)
        static let option = Self(rawValue: 2)
        static let control = Self(rawValue: 4)
        static let shift = Self(rawValue: 8)
        static let supported: Self = [.command, .option, .control, .shift]
        var hold: Self { intersection([.command, .option, .control]) }
    }

    var keyCode: UInt16
    var modifiers: Modifiers
    static let initial = Self(keyCode: 48, modifiers: .option)

    var validationError: String? {
        let codes = Set(Array(UInt16(0)...50) + [51, 65, 67, 69, 75, 76, 78, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92, 93, 94, 95, 96, 98, 99, 100, 101, 103, 105, 106, 107, 109, 111, 113, 114, 115, 116, 117, 118, 119, 120, 121, 122])
        guard codes.contains(keyCode), !modifiers.hold.isEmpty,
              modifiers.subtracting(.supported).isEmpty else {
            return String(localized: "Choose a key with Command, Option, or Control.")
        }
        // OSと本アプリの標準操作、およびSwitcherの領域移動を保護する。
        if keyCode == 36 || keyCode == 76
            || (keyCode == 48 && (modifiers.contains(.command) || modifiers.contains(.control)))
            || (keyCode == 49 && (modifiers.contains(.command) || modifiers.contains(.control)))
            || (modifiers.contains(.command) && keyCode == 12)
            || (modifiers.isSuperset(of: [.command, .shift]) && [20, 21, 23].contains(keyCode))
            || (modifiers == .command && [12, 13, 4, 46, 45, 43, 18, 19, 20, 21, 23, 44, 50].contains(keyCode)) {
            return String(localized: "This shortcut is reserved. Choose another combination.")
        }
        return nil
    }
}

nonisolated struct QuickSwitcherConfiguration: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable { case toggle, hold }
    var enabled = true
    var shortcut: QuickShortcut? = .initial
    var mode: Mode = .toggle
    static let initial = Self()
    var validationError: String? { shortcut?.validationError }
}

@MainActor
final class QuickSwitcherSettingsStore: ObservableObject {
    static let key = "quickSwitcherConfiguration"
    @Published private(set) var configuration: QuickSwitcherConfiguration
    @Published var notice: String?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key) {
            if let value = try? JSONDecoder().decode(QuickSwitcherConfiguration.self, from: data), value.validationError == nil {
                configuration = value
            } else {
                // 壊れた値を既定値で上書きせず、明示的な再設定まで登録しない。
                configuration = .initial
                configuration.enabled = false
                notice = String(localized: "Quick Switcher settings could not be loaded. Set a shortcut again.")
            }
        } else {
            configuration = .initial
        }
    }

    func save(_ value: QuickSwitcherConfiguration) {
        guard value.validationError == nil, let data = try? JSONEncoder().encode(value) else { return }
        configuration = value
        defaults.set(data, forKey: Self.key)
    }
}
