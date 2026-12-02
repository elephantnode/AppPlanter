#if DEBUG || DESIGN_SNAPSHOT
import SwiftUI
import Combine

/// 通常と同じContentViewを使う読み取り専用の表示検証。サンプル設定はメモリ内に隔離する。
enum DesignHostsScenario {
    case domains, profiles, outOfSync, broken, unreadable, current
    static let groupID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
}

struct DesignApplicationPreview: View {
    let tab: MainTab
    let hostsScenario: DesignHostsScenario
    @StateObject private var data: DesignApplicationPreviewData

    init(tab: MainTab = .apps, stress: Bool = false, hostsScenario: DesignHostsScenario = .domains, extraEditors: Int = 0, empty: Bool = false, scanning: Bool = false) {
        self.tab = tab
        self.hostsScenario = hostsScenario
        _data = StateObject(wrappedValue: DesignApplicationPreviewData(stress: stress, extraEditors: extraEditors, hostsScenario: tab == .hosts ? hostsScenario : nil, empty: empty, scanning: scanning))
    }

    var body: some View {
        Group {
            if tab == .settings {
                // SettingsStore はログイン項目の状態を読むので、設定は専用のPreviewで確認する。
                DesignSettingsPreview()
            } else if tab == .hosts && (hostsScenario == .profiles || hostsScenario == .current) {
                HostsTabView(initialSelection: hostsScenario == .profiles ? .group(DesignHostsScenario.groupID) : .appDomains(.all),
                             showsCurrentHosts: hostsScenario == .current)
                    .padding(Theme.Space.window)
                    .background(CanvasBackground())
            } else {
                ContentView(initialTab: tab)
            }
        }
            .environmentObject(data.apps)
            .environmentObject(data.processes)
            .environmentObject(data.processes.logs)
            .environmentObject(data.editors)
            .environmentObject(data.ports)
            .environmentObject(data.groups)
            .environmentObject(data.router)
            .environmentObject(data.hosts)
            .environmentObject(data.https)
            .environmentObject(data.helper)
            .environmentObject(data.quickSwitcher)
            .environmentObject(data.agent)
            .allowsHitTesting(false)
    }
}

@MainActor
private final class DesignApplicationPreviewData: ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
    let apps: AppRegistryStore
    let groups: GroupRegistryStore
    /// エージェントの窓口。プレビューではつながず、印も出さない。
    let agent = AgentService()
    let editors: EditorRegistryStore
    let processes = ProcessManager(runtime: .preview)
    let ports = PortManager()
    let hosts: HostsStore
    /// 待ち受けもキーチェーンの参照も、`follow` か操作をするまで始まらない。
    let https: HTTPSStore
    let helper = HostsHelperManager()
    let router = URLCommandRouter()
    /// OSへの登録もパネルの表示もしない。
    let quickSwitcher: QuickSwitcherController

    init(stress: Bool = false, extraEditors: Int = 0, hostsScenario: DesignHostsScenario? = nil, empty: Bool = false, scanning: Bool = false) {
        let defaults = DesignPreviewDefaults()
        apps = AppRegistryStore(defaults: defaults)
        https = HTTPSStore(defaults: defaults)
        quickSwitcher = QuickSwitcherController(settings: QuickSwitcherSettingsStore(defaults: defaults),
                                                presentsPanel: false, allowsRegistration: false)
        groups = GroupRegistryStore(defaults: defaults)
        editors = EditorRegistryStore(defaults: defaults)

        let web = AppGroup(name: "Web")
        let tools = AppGroup(name: "Tools")
        groups.groups = [web, tools]
        let docs = DevApp(name: "AppPlanter Docs", workingDirectory: "/Preview/projects/documentation", shellCommand: "npm run dev -- --port 4321", localURL: "http://localhost:4321/", groupID: web.id)
        apps.apps = [
            docs,
            DevApp(name: "Frontend Playground", workingDirectory: "/Preview/projects/frontend", shellCommand: "npm run dev", groupID: web.id),
            DevApp(name: "Local API", workingDirectory: "/Preview/projects/api", shellCommand: "swift run", groupID: tools.id)
        ]
        editors.editors = [
            EditorApp(name: "Code", appPath: "", shortLabel: "C", openScript: "code \"$1\"", icon: EditorIcon(symbolName: "curlybraces", color: .blue)),
            EditorApp(name: "Terminal", appPath: "", shortLabel: "T", openScript: "echo \"$1\"", icon: EditorIcon(symbolName: "terminal", color: .gray))
        ]
        if stress {
            groups.groups[0].name = "開発ツール・Documentation and Preview Services"
            apps.apps[0].name = "AppPlanter Documentation — 開発者向けプレビュー環境とコンポーネントライブラリ"
            apps.apps[0].workingDirectory = "/Preview/workspaces/AppPlanter/documentation-and-component-library/packages/developer-preview"
            apps.apps[0].shellCommand = "npm run development:preview -- --host localhost --port 4321 --config ./configuration/preview.config.ts"
            for index in 1...(8 + max(0, extraEditors)) {
                editors.editors.append(EditorApp(
                    name: index == 1 ? "Visual Studio Code — プロジェクト専用の開発環境とデバッグツール" : "Workspace Editor \(index)",
                    appPath: "", shortLabel: "E\(index)", openScript: "code --new-window --profile AppPlanter-Development \"$1\"",
                    icon: EditorIcon(symbolName: "chevron.left.forwardslash.chevron.right", color: .blue)
                ))
            }
            editors.editors.append(EditorApp(name: "未インストールのエディタ", appPath: "/Preview/Applications/Unavailable Editor.app", shortLabel: "UE"))
            editors.preferredTerminal = EditorApp(name: "開発用ターミナル — AppPlanter Workspace", appPath: "/Preview/Applications/Development Workspace Terminal.app", shortLabel: "T")
        }
        ports.ports = [
            PortInfo(port: 4321, pid: 2147483647, processGroupID: 2147483647, processName: "node", commandLine: "node astro dev"),
            PortInfo(port: 5173, pid: 2147483646, processGroupID: 2147483646, processName: "node", commandLine: "node vite --host localhost")
        ]
        processes.selectedLogAppID = docs.id
        processes.logs.replace("$ npm run dev\n\n  ready in 184 ms\n  http://localhost:4321/\n\n  watching for file changes…", for: docs.id)
        processes.detectedURLByAppID[docs.id] = "http://localhost:4321/"
        if stress {
            ports.ports[0] = PortInfo(port: 65535, pid: 2147483647, processGroupID: 2147483647,
                                      processName: "AppPlanter Documentation Preview Server", commandLine: "node /Preview/workspaces/documentation-and-component-library/node_modules/.bin/astro dev --host localhost --port 65535")
            processes.detectedURLByAppID[docs.id] = "http://localhost:4321/development/documentation-and-component-library/preview?workspace=AppPlanter"
            processes.logs.replace((1...36).map { "[preview] \($0)  GET /documentation/components/application-launcher 200  12ms" }.joined(separator: "\n"), for: docs.id)
        }
        if empty {
            ports.ports = []
            processes.selectedLogAppID = nil
        }
        ports.isRefreshing = scanning

        var backend = DesignPreviewHostsBackend()
        if let hostsScenario {
            let group = HostsGroup(id: DesignHostsScenario.groupID, name: "Workspace Environments — 開発環境の切り替え", mode: .exclusive)
            let configuration = HostsConfiguration(
                appDomains: [AppDomainBinding(appID: docs.id, hostnames: stress
                    ? ["documentation-and-component-library.appplanter.test", "preview.developer-workspace.appplanter.test"]
                    : ["docs.appplanter.test"], isEnabled: true)],
                groups: [group],
                profiles: [
                    HostsProfile(groupID: group.id, name: "Development — ドキュメントとAPIの開発環境", entries: [HostsEntry(address: "127.0.0.1", hostname: "api.appplanter.test"), HostsEntry(address: "::1", hostname: "api.appplanter.test")]),
                    HostsProfile(groupID: group.id, name: "Staging Preview", entries: [HostsEntry(address: "127.0.0.2", hostname: "staging.appplanter.test")])
                ])
            defaults.set(try! JSONEncoder().encode(configuration), forKey: HostsStore.userDefaultsKey)
            let entries = HostsPlanBuilder.plan(for: configuration, unmanagedEntries: []).entries
            backend.text = "127.0.0.1 localhost\n::1 localhost\n" + HostsFileDocument.beginMarker + "\n"
                + entries.map { "\($0.address) \($0.hostname)" }.joined(separator: "\n") + "\n" + HostsFileDocument.endMarker + "\n"
            switch hostsScenario {
            case .outOfSync: backend.text = "127.0.0.1 localhost\n::1 localhost\n"
            case .broken: backend.text = "127.0.0.1 localhost\n" + HostsFileDocument.beginMarker + "\n"
            case .unreadable: backend.isReadable = false
            default: break
            }
        }
        hosts = HostsStore(defaults: defaults, backend: backend)
    }

}

/// 本番と同じストアを使いつつ、標準ドメインやディスクに書き込まない。
private nonisolated final class DesignPreviewDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    override func object(forKey key: String) -> Any? {
        lock.withLock { values[key] }
    }

    override func data(forKey key: String) -> Data? {
        object(forKey: key) as? Data
    }

    override func set(_ value: Any?, forKey key: String) {
        lock.withLock { values[key] = value }
    }
}

/// 表示用の読み取りだけを返す。操作されても実ファイル・ヘルパーには到達しない。
private nonisolated struct DesignPreviewHostsBackend: HostsFileBackend {
    var text = "127.0.0.1 localhost\n::1 localhost\n"
    var isReadable = true
    func read() throws -> Data {
        guard isReadable else { throw HostsUpdateError.unreadable }
        return Data(text.utf8)
    }
    func apply(entries: [HostsEntry], expectedDigest: String) async throws(HostsUpdateError) {
        throw .helperUnavailable
    }
}

struct DesignHostsProfileSheetPreview: View {
    var invalid = false
    @StateObject private var data = DesignApplicationPreviewData(hostsScenario: .profiles)

    private var profile: HostsProfile {
        var profile = data.hosts.configuration.profiles[0]
        if invalid {
            profile.entries = (1...12).map { HostsEntry(address: "127.0.0.1", hostname: "invalid_hostname_\($0).appplanter.test") }
        }
        return profile
    }

    var body: some View {
        HostsProfileEditSheet(originalProfile: profile, groupID: DesignHostsScenario.groupID)
            .background(Color(nsColor: .windowBackgroundColor))
            .environmentObject(data.hosts)
            .environmentObject(data.apps)
            .allowsHitTesting(false)
    }
}

/// 本番の表示部品へ状態と無操作のクロージャを渡す。権限・ストアを変更しない。
struct DesignHostsStatesPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            HostsApplyProgressView()
            HostsHelperStatusView(status: .notRegistered, errorMessage: nil, install: {}, openSettings: {}, refresh: {})
            HostsHelperStatusView(status: .requiresApproval, errorMessage: nil, install: {}, openSettings: {}, refresh: {})
            HostsFileStatusView(status: .outOfSync(missing: [], unexpected: []), canToggle: true, reapply: {}, turnAllOff: {}, reload: {})
            HostsFileStatusView(status: .brokenMarkers(.missingEnd), canToggle: false, reapply: {}, turnAllOff: {}, reload: {})
            HostsFileStatusView(status: nil, canToggle: false, reapply: {}, turnAllOff: {}, reload: {})
        }
        .foregroundStyle(Theme.ink)
        .padding(Theme.Space.window)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(CanvasBackground())
        .allowsHitTesting(false)
    }
}

/// Asset Catalogの標準アクセントと、独自ボタン用の淡いアクセントを混同しないための比較。
struct DesignNativeControlsPreview: View {
    @State private var isOn = true
    @State private var mode = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.section) {
            Text("Settings").font(Theme.Typography.title)
            Toggle("Launch at Login", isOn: $isOn)
                .toggleStyle(.switch)
                .tint(Theme.controlAccent)
            Picker("Mode", selection: $mode) {
                Text("One at a time").tag(0)
                Text("Multiple").tag(1)
            }
            .pickerStyle(.segmented)
            HStack {
                Button("Save") {}.buttonStyle(.borderedProminent)
                Button("Cancel") {}.buttonStyle(.bordered)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(Theme.Space.section)
        .frame(width: 460)
        .background(CanvasBackground())
        .allowsHitTesting(false)
    }
}

#if DEBUG
#Preview("Applications · Midnight Slate") {
    DesignApplicationPreview().preferredColorScheme(.dark).environment(\.controlActiveState, .key).frame(width: 1200, height: 800)
}
#Preview("Hosts · Midnight Slate") {
    DesignApplicationPreview(tab: .hosts).preferredColorScheme(.dark).frame(width: 1200, height: 800)
}
#Preview("Applications · light") {
    DesignApplicationPreview().preferredColorScheme(.light).frame(width: 960, height: 700)
}
#Preview("Applications · narrow · many editors") {
    DesignApplicationPreview(stress: true).preferredColorScheme(.dark).frame(width: 960, height: 700)
}
#Preview("Applications · all editor icons · wrapping") {
    DesignApplicationPreview(stress: true, extraEditors: 12).preferredColorScheme(.dark).frame(width: 960, height: 700)
}
#Preview("Editors · long names") {
    DesignApplicationPreview(tab: .editors, stress: true).preferredColorScheme(.dark).frame(width: 960, height: 700)
}
#Preview("Logs · narrow · long URL") {
    DesignApplicationPreview(tab: .logs, stress: true).preferredColorScheme(.dark).frame(width: 960, height: 700)
}
#Preview("Hosts · profile errors") {
    DesignHostsProfileSheetPreview(invalid: true).preferredColorScheme(.dark)
}
#Preview("Hosts · states") {
    DesignHostsStatesPreview().preferredColorScheme(.dark).frame(width: 960, height: 700)
}
#Preview("Native controls · dark") {
    DesignNativeControlsPreview().preferredColorScheme(.dark).environment(\.controlActiveState, .key)
}
#endif
#endif
