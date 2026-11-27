import AppKit
import Combine

/// アプリの表示言語。
///
/// macOS の「言語と地域 > アプリケーション」と同じ、アプリ自身の `AppleLanguages` に書く。
/// そのため、システム設定で選んだ言語ともずれない。文字列は起動時に読み込まれるので、反映は次の起動から。
nonisolated enum AppLanguage: String, Codable, CaseIterable, Identifiable {
    case system
    case english = "en"
    case japanese = "ja"

    var id: String { rawValue }

    static let supportedCodes = allCases.filter { $0 != .system }.map(\.rawValue)

    /// アプリの設定から読み取る。`ja-JP` のような地域付きの値も同じ言語として扱う。
    init(appleLanguages: [String]?) {
        guard let first = appleLanguages?.first,
              let code = Locale.Language(identifier: first).languageCode?.identifier,
              Self.supportedCodes.contains(code), let language = Self(rawValue: code) else {
            self = .system
            return
        }
        self = language
    }

    /// 実際に表示される言語。`system` は macOS の優先順から選ばれる。
    func effectiveCode(systemLanguages: [String]) -> String {
        guard self == .system else { return rawValue }
        return Bundle.preferredLocalizations(from: Self.supportedCodes, forPreferences: systemLanguages).first ?? "en"
    }
}

/// 言語の保存先。テストで実際の設定に触れないよう差し替えられる。
struct AppLanguageStorage {
    var read: () -> [String]?
    var write: ([String]?) -> Void
    var systemLanguages: () -> [String]

    private static let key = "AppleLanguages"

    static let live = AppLanguageStorage(
        // UserDefaults で読むと macOS 全体の値が混ざるので、アプリ自身の値だけを読む。
        read: {
            CFPreferencesCopyValue(key as CFString, kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
        },
        write: { value in
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        },
        systemLanguages: {
            CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] ?? []
        }
    )
}

@MainActor
final class AppLanguageStore: ObservableObject {
    @Published private(set) var selection: AppLanguage

    private let storage: AppLanguageStorage
    /// 今の画面の言語。起動中は変わらない。
    private let activeCode: String

    init(storage: AppLanguageStorage? = nil, activeCode: String = Bundle.main.preferredLocalizations.first ?? "en") {
        let storage = storage ?? .live
        self.storage = storage
        self.activeCode = activeCode
        selection = AppLanguage(appleLanguages: storage.read())
    }

    /// 選んだ言語が、まだ画面に反映されていない。
    var needsRelaunch: Bool { selection.effectiveCode(systemLanguages: storage.systemLanguages()) != activeCode }

    func select(_ language: AppLanguage) {
        guard language != selection else { return }
        storage.write(language == .system ? nil : [language.rawValue])
        selection = language
    }

    /// システム設定で変えられた値を読み直す。
    func refresh() {
        let current = AppLanguage(appleLanguages: storage.read())
        if current != selection { selection = current }
    }
}

/// アプリの起動し直し。
enum AppRelauncher {
    /// 終了を待ってから開く。先に開くと、HTTPS のポートやショートカットを古い方と取り合う。
    /// 終了が取り消されたら、しばらくして何もせずにやめる。
    private static let script = """
    n=0
    while /bin/kill -0 "$1" 2>/dev/null; do
      n=$((n+1)); [ "$n" -gt 100 ] && exit 0
      /bin/sleep 0.1
    done
    exec /usr/bin/open "$2"
    """

    static func relaunch() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // パスは引数で渡し、スクリプトの文字列には埋め込まない。
        process.arguments = ["-c", script, "appplanter-relaunch", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        try process.run()
        NSApp.terminate(nil)
    }
}
