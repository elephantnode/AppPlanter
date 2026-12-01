import Foundation
import Combine
import AppKit

/// AI エージェントの窓口。設定 > AI エージェントのスイッチに合わせてソケットを開け閉めし、
/// 届いた要求に、ストアから写し取った値で答える。
///
/// 第 1 段階は読み取りだけで、ストアを変える操作は持たない（docs/AI_AGENTS.md）。
/// 開くのは `AppPlanterApp.handleLaunch` からなので、テストの宿と、後から起動した 2 つ目の
/// AppPlanter では開かない。
@MainActor
final class AgentService: ObservableObject {

    struct ActivityEntry: Identifiable, Equatable {
        let id = UUID()
        let date: Date
        let client: String
        let method: String
        /// 許可して答えたときは nil。断ったときはその理由。
        let failure: AgentError.Code?
    }

    static let activityLimit = 100

    @Published private(set) var isListening = false
    @Published private(set) var listenFailure: String?
    /// 最近の要求。メモリにだけ持ち、ディスクには書かない。
    @Published private(set) var activity: [ActivityEntry] = []

    /// 写し取り元のストア。`connect` で受け取る。
    private struct Sources {
        let apps: AppRegistryStore
        let groups: GroupRegistryStore
        let processes: ProcessManager
        let hosts: HostsStore
        let https: HTTPSStore
        let settings: SettingsStore
    }

    private var sources: Sources?
    private var server: AgentControlServer?
    private var cancellables: Set<AnyCancellable> = []

    /// ストアをつなぎ、スイッチと利用規約の同意に合わせてソケットを開け閉めし始める。
    func connect(apps: AppRegistryStore, groups: GroupRegistryStore, processes: ProcessManager,
                 hosts: HostsStore, https: HTTPSStore, settings: SettingsStore) {
        guard sources == nil else { return }
        sources = Sources(apps: apps, groups: groups, processes: processes, hosts: hosts, https: https, settings: settings)
        settings.$agentAccessEnabled
            .combineLatest(settings.$hasAcceptedTerms)
            .map { $0 && $1 }
            .removeDuplicates()
            .sink { [weak self] shouldListen in self?.setListening(shouldListen) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in self?.shutDown() }
            .store(in: &cancellables)
    }

    /// 終了するときにソケットのファイルを片付ける。
    func shutDown() {
        setListening(false)
    }

    // MARK: - ソケット

    private func setListening(_ shouldListen: Bool) {
        if !shouldListen {
            server?.stop()
            server = nil
            isListening = false
            return
        }
        guard server == nil else { return }
        do {
            try PrivateFiles.prepareDirectory(AgentConstants.directory)
            server = try AgentControlServer(socketURL: AgentConstants.socketURL) { [weak self] request in
                await self?.respond(to: request)
                    ?? .failure(id: request.id, AgentError(.internal, "AppPlanter is quitting."))
            }
            isListening = true
            listenFailure = nil
        } catch {
            isListening = false
            listenFailure = String(describing: error)
        }
    }

    // MARK: - 要求への答え

    private func respond(to request: AgentRequest) async -> AgentResponse {
        guard let snapshot = makeSnapshot() else {
            return .failure(id: request.id, AgentError(.internal, "AppPlanter is not ready."))
        }
        // ログの読み取りと lsof はファイルやプロセスを待つので、main actor の外で行う。
        let response = await Task.detached(priority: .userInitiated) {
            AgentRequestHandler.handle(request, snapshot: snapshot)
        }.value
        record(request, failure: response.error?.code)
        return response
    }

    private func record(_ request: AgentRequest, failure: AgentError.Code?) {
        let entry = ActivityEntry(date: Date(), client: request.client?.name ?? "appplanter-agent",
                                  method: request.method, failure: failure)
        activity.insert(entry, at: 0)
        if activity.count > Self.activityLimit { activity.removeLast(activity.count - Self.activityLimit) }
    }

    private func makeSnapshot() -> AgentSnapshot? {
        guard let sources else { return nil }
        let groupNames = Dictionary(sources.groups.groups.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let processes = sources.processes
        let apps = sources.apps.apps.map { app -> AgentSnapshot.App in
            let binding = sources.hosts.configuration.appDomain(for: app.id)
            let enabled = binding?.isEnabled == true
            return AgentSnapshot.App(
                app: app,
                groupName: app.groupID.flatMap { groupNames[$0] },
                isRunning: processes.isRunning(app: app),
                pid: processes.launchedProcessID(for: app),
                lastOutcome: processes.lastOutcomeByAppID[app.id],
                url: processes.resolvedURL(
                    for: app,
                    preferredHost: sources.hosts.activeHostname(for: app.id),
                    httpsPort: sources.https.activePort(for: app.id)
                ),
                detectedURL: processes.resolvedURL(for: app),
                domains: enabled ? (binding?.hostnames ?? []) : [],
                usesHTTPS: enabled && binding?.usesHTTPS == true,
                logFile: processes.expectedLogFileURL(for: app),
                runStart: processes.runStartDate(for: app)
            )
        }
        return AgentSnapshot(
            apps: apps,
            hosts: sources.hosts.configuration,
            hostsFileStatus: sources.hosts.fileStatus,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            accessEnabled: sources.settings.agentAccessEnabled,
            logAccessEnabled: sources.settings.agentLogAccessEnabled,
            termsAccepted: sources.settings.hasAcceptedTerms
        )
    }
}
