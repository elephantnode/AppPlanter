import Foundation
import AppIntents
import AppKit

/// ショートカット・Spotlight・Siri からの操作の窓口。
///
/// できるのは、メニューバーで押すのと同じ範囲（登録アプリの起動・停止・ブラウザで開く）だけ。
/// 使うのは利用者自身なので、AI エージェントのスイッチとは別に扱う。利用規約に同意する前は何もしない。
/// インテントはアプリの起動の直後に届くことがあるので、起動時の作業でつながるまで少し待つ。
@MainActor
final class AppIntentBridge {

    static let shared = AppIntentBridge()

    struct Actions {
        var apps: () -> [DevApp]
        var termsAccepted: () -> Bool
        var isRunning: (DevApp) -> Bool
        var start: (DevApp) -> Void
        var stop: (DevApp) -> Void
        /// 応答するのを待ってから開く（Quick Switcher の「起動して開く」と同じ `BrowserLaunchService`）。
        /// 起動の直後に開くと、URL がまだ分からず、エラーの画面になるため。
        var openWhenReady: (DevApp, @escaping (String) -> Void) -> Void
    }

    enum Failure: Error, Equatable, CustomLocalizedStringResourceConvertible {
        case notReady
        case termsNotAccepted
        case appNotFound
        /// macOS が、動いている AppPlanter とは別のコピー（Xcode のビルドなど）を起動した。そのコピーは
        /// 同時起動の防止ですぐ終わるので、ここでは何もできない。
        case otherCopyRunning(path: String)

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .notReady: "AppPlanter is still starting. Try again in a moment."
            case .termsNotAccepted: "Open AppPlanter and accept the terms of use first."
            case .appNotFound: "This app is no longer registered in AppPlanter."
            case .otherCopyRunning(let path):
                "macOS opened another copy of AppPlanter, but AppPlanter is already running from \(path). Remove or eject the other copies of AppPlanter, such as builds left by Xcode or a mounted disk image, then try again."
            }
        }
    }

    /// 動いている AppPlanter が別にいれば、その場所。インテントを受けたのがこのコピーなら nil。
    var otherRunningCopy: () -> String? = {
        AppDelegate.earlierInstance.map { $0.bundleURL?.path ?? "AppPlanter" }
    }

    private(set) var actions: Actions?

    func connect(_ actions: Actions) {
        self.actions = actions
    }

    /// つながるまで最大 `timeout` 秒待つ。
    func ready(timeout: Duration = .seconds(5)) async throws -> Actions {
        // 別のコピーとして起動されたなら、待ってもつながらない。何が起きているかを伝える。
        if let path = otherRunningCopy() { throw Failure.otherCopyRunning(path: path) }
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while actions == nil, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard let actions else { throw Failure.notReady }
        guard actions.termsAccepted() else { throw Failure.termsNotAccepted }
        return actions
    }

    func entities() async throws -> [DevAppEntity] {
        try await ready().apps().map(DevAppEntity.init)
    }

    func start(_ id: UUID) async throws -> String {
        let actions = try await ready()
        let app = try find(id, in: actions)
        if actions.isRunning(app) {
            return String(format: String(localized: "%@ is already running."), app.name)
        }
        guard !app.shellCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return String(format: String(localized: "%@ has no start command."), app.name)
        }
        actions.start(app)
        return actions.isRunning(app)
            ? String(format: String(localized: "Started %@."), app.name)
            : String(format: String(localized: "%@ could not start. See its log in AppPlanter."), app.name)
    }

    func stop(_ id: UUID) async throws -> String {
        let actions = try await ready()
        let app = try find(id, in: actions)
        guard actions.isRunning(app) else {
            return String(format: String(localized: "%@ is not running."), app.name)
        }
        actions.stop(app)
        return String(format: String(localized: "Stopped %@."), app.name)
    }

    /// 止まっているアプリは開かない（エラーの画面を開くだけになるため）。
    func openInBrowser(_ id: UUID) async throws -> String {
        let actions = try await ready()
        let app = try find(id, in: actions)
        guard actions.isRunning(app) else {
            return String(format: String(localized: "%@ is not running. Start it first, or use Start and Open App."), app.name)
        }
        var failure: String?
        actions.openWhenReady(app) { failure = $0 }
        return failure ?? String(format: String(localized: "Opening %@ in the browser as soon as it answers."), app.name)
    }

    /// 起動して、応答したらブラウザで開く。すでに動いていれば開くだけ。
    func startAndOpen(_ id: UUID) async throws -> String {
        let actions = try await ready()
        let app = try find(id, in: actions)
        if !actions.isRunning(app) {
            guard !app.shellCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return String(format: String(localized: "%@ has no start command."), app.name)
            }
            actions.start(app)
            guard actions.isRunning(app) else {
                return String(format: String(localized: "%@ could not start. See its log in AppPlanter."), app.name)
            }
        }
        var failure: String?
        actions.openWhenReady(app) { failure = $0 }
        return failure ?? String(format: String(localized: "Starting %@. It opens in the browser as soon as it answers."), app.name)
    }

    private func find(_ id: UUID, in actions: Actions) throws -> DevApp {
        guard let app = actions.apps().first(where: { $0.id == id }) else { throw Failure.appNotFound }
        return app
    }
}

/// ショートカットで選ぶ登録アプリ。
nonisolated struct DevAppEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "App"
    static let defaultQuery = DevAppQuery()

    let id: UUID
    let name: String

    init(_ app: DevApp) {
        id = app.id
        name = app.name
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

nonisolated struct DevAppQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [DevAppEntity] {
        try await AppIntentBridge.shared.entities().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [DevAppEntity] {
        try await AppIntentBridge.shared.entities()
    }

    func entities(matching string: String) async throws -> [DevAppEntity] {
        try await AppIntentBridge.shared.entities().filter { $0.name.localizedCaseInsensitiveContains(string) }
    }
}

/// インテントは main actor の型にする。`@Parameter` の値は書き換えられる値なので、`nonisolated` の型には置けず、
/// 処理もどのみち main actor の `AppIntentBridge` を呼ぶため。
struct StartAppIntent: AppIntent {
    static let title: LocalizedStringResource = "Start App"
    static let description = IntentDescription("Start a registered app in AppPlanter with its own command.")

    @Parameter(title: "App")
    var app: DevAppEntity

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await AppIntentBridge.shared.start(app.id)
        return .result(dialog: "\(message)")
    }
}

struct StopAppIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop App"
    static let description = IntentDescription("Stop a registered app that AppPlanter started.")

    @Parameter(title: "App")
    var app: DevAppEntity

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await AppIntentBridge.shared.stop(app.id)
        return .result(dialog: "\(message)")
    }
}

struct OpenAppInBrowserIntent: AppIntent {
    static let title: LocalizedStringResource = "Open App in Browser"
    static let description = IntentDescription("Open a registered app's URL in the browser, with its local domain and HTTPS when they are on.")

    @Parameter(title: "App")
    var app: DevAppEntity

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await AppIntentBridge.shared.openInBrowser(app.id)
        return .result(dialog: "\(message)")
    }
}

struct StartAndOpenAppIntent: AppIntent {
    static let title: LocalizedStringResource = "Start and Open App"
    static let description = IntentDescription("Start a registered app and open it in the browser as soon as it answers.")

    @Parameter(title: "App")
    var app: DevAppEntity

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await AppIntentBridge.shared.startAndOpen(app.id)
        return .result(dialog: "\(message)")
    }
}

nonisolated struct AppPlanterShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartAppIntent(),
                    phrases: ["Start \(\.$app) in \(.applicationName)", "Start an app in \(.applicationName)"],
                    shortTitle: "Start App", systemImageName: "play.fill")
        AppShortcut(intent: StartAndOpenAppIntent(),
                    phrases: ["Start \(\.$app) and open it with \(.applicationName)"],
                    shortTitle: "Start and Open App", systemImageName: "play.rectangle")
        AppShortcut(intent: StopAppIntent(),
                    phrases: ["Stop \(\.$app) in \(.applicationName)", "Stop an app in \(.applicationName)"],
                    shortTitle: "Stop App", systemImageName: "stop.fill")
        AppShortcut(intent: OpenAppInBrowserIntent(),
                    phrases: ["Open \(\.$app) in the browser with \(.applicationName)"],
                    shortTitle: "Open in Browser", systemImageName: "safari")
    }
}
