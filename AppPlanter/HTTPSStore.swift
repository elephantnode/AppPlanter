import Foundation
import Combine

/// プロキシの操作。テストでは差し替え、実際には待ち受けない。
nonisolated protocol HTTPSServing: AnyObject, Sendable {
    func start(port: UInt16, identity: SecIdentity, routes: [String: HTTPSRoute])
    func update(routes: [String: HTTPSRoute])
    func stop()
}

nonisolated extension HTTPSProxyServer: HTTPSServing {}

/// HTTPS の状態。設定と実行中の URL から行き先を決め、証明書とプロキシを動かす。
///
/// 「どのアプリで HTTPS を使うか」は `HostsStore` の設定にあり、ここには持たない。
/// キーチェーンと信頼設定の操作は止まることがあるので、`authorityQueue` で行う。
@MainActor
final class HTTPSStore: ObservableObject {

    enum Problem: Equatable {
        /// CA がまだ無い、信頼が外された、範囲が足りない、期限が近い。利用者の確認が要る。
        case needsTrust
        case portInUse(UInt16)
        case failed(String)
    }

    struct Input: Equatable {
        var configuration = HostsConfiguration.empty
        var urlByAppID: [UUID: String] = [:]
        var hasAcceptedTerms = false
    }

    nonisolated static let portKey = "httpsPort"

    @Published private(set) var authorityStatus: LocalCertificateAuthority.Status?
    @Published private(set) var serverState = HTTPSProxyServer.State.stopped
    @Published private(set) var problem: Problem?
    /// CA の作成・削除の途中。
    @Published private(set) var isWorking = false
    @Published private(set) var port: UInt16

    private let defaults: UserDefaults
    private let authority: LocalCertificateAuthority
    private var server: (any HTTPSServing)?
    private let authorityQueue = DispatchQueue(label: "com.elephantnode.AppPlanter.https.authority", qos: .userInitiated)
    private var input = Input()
    // リンクの表示（activePort）がこの 2 つで決まるので、変化を画面に知らせる。知らせないと、
    // URL の検出で先に描き直された画面が http のまま残る。
    @Published private var routes: [String: HTTPSRoute] = [:]
    /// 今の証明書に入っている名前と期限。待ち受けていなければ nil。
    @Published private var served: (hostnames: [String], port: UInt16, expiresAt: Date)?
    /// 古い非同期処理の結果で、新しい状態を上書きしないための番号。
    private var generation = 0
    private var cancellables: Set<AnyCancellable> = []
    private var renewalTask: Task<Void, Never>?

    init(
        defaults: UserDefaults = .standard,
        authority: LocalCertificateAuthority = .forThisUser(),
        makeServer: (@escaping @Sendable (HTTPSProxyServer.State) -> Void) -> any HTTPSServing = { HTTPSProxyServer(onStateChange: $0) }
    ) {
        self.defaults = defaults
        self.authority = authority
        self.port = Self.storedPort(in: defaults)
        self.server = makeServer { [weak self] state in
            // 通知の順序を保つため、Task ではなくメインキューに積む。
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.serverDidChange(state) }
            }
        }
    }

    // MARK: - 接続

    /// 各ストアの変化に追従する。アプリの起動時に 1 度だけ呼ぶ。
    ///
    /// テストはアプリ本体に載って動くので、そのときは何もしない。実際の 443 番やキーチェーンに触れないため。
    func follow(hosts: HostsStore, apps: AppRegistryStore, processes: ProcessManager, settings: SettingsStore) {
        guard cancellables.isEmpty, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        Publishers.CombineLatest4(hosts.$configuration, apps.$apps, processes.$detectedURLByAppID, settings.$hasAcceptedTerms)
            .map { configuration, apps, detected, accepted in
                let urls = apps.compactMap { app -> (UUID, String)? in
                    if let url = detected[app.id], !url.isEmpty { return (app.id, url) }
                    if let url = app.localURL, !url.isEmpty { return (app.id, url) }
                    return nil
                }
                return Input(configuration: configuration, urlByAppID: Dictionary(urls, uniquingKeysWith: { first, _ in first }), hasAcceptedTerms: accepted)
            }
            .removeDuplicates()
            .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
            .sink { [weak self] input in
                MainActor.assumeIsolated { self?.sync(input) }
            }
            .store(in: &cancellables)

        // サーバー証明書は 30 日で切れる。起動したままでも切れる前に発行し直す。
        renewalTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6 * 3600))
                await self?.reload()
            }
        }
    }

    // MARK: - 問い合わせ

    /// リンクを https にするなら、その URL で使うポート。nil なら元の URL のまま開く。
    ///
    /// URL がまだ分からないアプリも https にする（開くと、起動を促す案内が出る）。
    /// このマシンへ転送できない URL のアプリは、元の URL なら開けるので変えない。
    func activePort(for appID: UUID) -> UInt16? {
        guard serverState == .running, let served,
              let binding = input.configuration.appDomain(for: appID), binding.isEnabled, binding.usesHTTPS,
              let hostname = binding.hostnames.first.map(HostnameValidator.normalizedHostname),
              served.hostnames.contains(hostname) else { return nil }
        switch routes[hostname] {
        case .upstream, .unavailable(.noURL): return served.port
        case .unavailable, nil: return nil
        }
    }

    /// 追加で `hostnames` を HTTPS にするとき、利用者の確認が要るか。
    func needsTrust(for hostnames: [String]) -> Bool {
        guard case .ready(let record) = authorityStatus else { return true }
        return !CertificateScope.uncovered(hostnames, permittedNames: record.permittedNames).isEmpty
    }

    /// `prepare(adding:)` で CA を作り直したときの範囲。確認の画面に全体を見せるために使う。
    ///
    /// `prepare` と同じ名前から作る。前の CA の範囲は引き継がない（`LocalCertificateAuthority.prepare`）。
    func plannedScope(adding hostnames: [String]) -> [String] {
        CertificateScope.permittedNames(for: hostnames + activeHTTPSHostnames)
    }

    var certificateURL: URL { authority.pemURL }

    // MARK: - 操作

    /// 今の状態に合わせて動かす。`force` なら証明書と待ち受けもやり直す。
    func sync(_ newInput: Input, force: Bool = false) {
        input = newInput
        let newRoutes = newInput.hasAcceptedTerms
            ? HTTPSRouteBuilder.routes(for: newInput.configuration, urlByAppID: newInput.urlByAppID, httpsPort: port)
            : [:]
        if routes != newRoutes { routes = newRoutes }
        let hostnames = routes.keys.sorted()

        guard !hostnames.isEmpty else {
            stop()
            if force || authorityStatus == nil { refreshStatus() }
            return
        }
        if !force, let served, served.hostnames == hostnames, served.port == port,
           served.expiresAt.timeIntervalSinceNow > 10 * 86_400 {
            server?.update(routes: routes)
            return
        }
        startServing(hostnames)
    }

    /// 証明書の状態を読み直し、必要ならやり直す。
    func reload() async {
        sync(input, force: true)
    }

    /// CA を用意して信頼を登録する。macOS の確認が出る。失敗したら理由を返し、成功なら nil。
    func prepare(adding hostnames: [String] = []) async -> LocalCertificateAuthority.AuthorityError? {
        guard !isWorking else { return .cancelled }
        isWorking = true
        defer { isWorking = false }
        let names = Array(Set(hostnames.map(HostnameValidator.normalizedHostname) + activeHTTPSHostnames)).sorted()
        let failure = await perform { [authority] in _ = try authority.prepare(hostnames: names) }
        await loadStatus()
        if failure == nil { sync(input, force: true) }
        return failure
    }

    /// CA の信頼、証明書、鍵をすべて消す。
    func removeAuthority() async -> LocalCertificateAuthority.AuthorityError? {
        guard !isWorking else { return .cancelled }
        isWorking = true
        defer { isWorking = false }
        let failure = await perform { [authority] in try authority.remove() }
        await loadStatus()
        sync(input, force: true)
        return failure
    }

    func setPort(_ newPort: UInt16) {
        guard newPort > 0, newPort != port else { return }
        port = newPort
        defaults.set(Int(newPort), forKey: Self.portKey)
        sync(input, force: true)
    }

    // MARK: - 内部

    /// 今 ON で HTTPS を使っている名前。CA を作り直すときは、これと今回足す名前だけを入れる。
    ///
    /// OFF のものやバックアップから取り込んだだけのものは入れない — 利用者が確認の画面で
    /// 見ていない名前を、信頼アンカーの範囲に黙って足さないため。
    private var activeHTTPSHostnames: [String] {
        input.configuration.appDomains.filter { $0.isEnabled && $0.usesHTTPS }
            .flatMap(\.hostnames).map(HostnameValidator.normalizedHostname)
    }

    private static func storedPort(in defaults: UserDefaults) -> UInt16 {
        guard let value = defaults.object(forKey: portKey) as? Int, let port = UInt16(exactly: value), port > 0 else {
            return HTTPSRouteBuilder.defaultPort
        }
        return port
    }

    private func stop() {
        generation += 1
        if served != nil { served = nil }
        server?.stop()
        serverState = .stopped
        problem = nil
    }

    private func startServing(_ hostnames: [String]) {
        generation += 1
        let current = generation
        let port = port
        Task {
            let result = await issue(hostnames)
            guard current == generation else { return }
            authorityStatus = result.status
            switch result.identity {
            case .success(let identity):
                served = (hostnames, port, identity.expiresAt)
                problem = nil
                server?.start(port: port, identity: identity.identity, routes: routes)
            case .failure(.notReady):
                stop()
                problem = .needsTrust
            case .failure(let error):
                stop()
                problem = .failed(error.message)
            }
        }
    }

    private func serverDidChange(_ state: HTTPSProxyServer.State) {
        // 止めた後に届いた古い通知は無視する。
        guard served != nil || state == .stopped else { return }
        serverState = state
        switch state {
        case .portInUse:
            problem = .portInUse(port)
            served = nil
        case .failed(let message):
            problem = .failed(message)
            served = nil
        case .running: problem = nil
        case .stopped, .starting: break
        }
    }

    private struct Issued: Sendable {
        let status: LocalCertificateAuthority.Status
        let identity: Result<LocalCertificateAuthority.ServerIdentity, LocalCertificateAuthority.AuthorityError>
    }

    private func issue(_ hostnames: [String]) async -> Issued {
        await withCheckedContinuation { continuation in
            authorityQueue.async { [authority] in
                let status = authority.status()
                let identity = Result { try authority.issue(hostnames: hostnames) }
                    .mapError { $0 as? LocalCertificateAuthority.AuthorityError ?? .file($0.localizedDescription) }
                continuation.resume(returning: Issued(status: status, identity: identity))
            }
        }
    }

    private func perform(_ body: @escaping @Sendable () throws -> Void) async -> LocalCertificateAuthority.AuthorityError? {
        await withCheckedContinuation { continuation in
            authorityQueue.async {
                do {
                    try body()
                    continuation.resume(returning: nil)
                } catch {
                    continuation.resume(returning: error as? LocalCertificateAuthority.AuthorityError ?? .file(error.localizedDescription))
                }
            }
        }
    }

    private func refreshStatus() {
        Task { await loadStatus() }
    }

    /// CA の状態だけを読み直す。待ち受けには触れない。
    func loadStatus() async {
        authorityStatus = await withCheckedContinuation { continuation in
            authorityQueue.async { [authority] in continuation.resume(returning: authority.status()) }
        }
    }
}

extension LocalCertificateAuthority {
    /// 実際のキーチェーンと信頼設定を使う CA。
    nonisolated static func forThisUser() -> LocalCertificateAuthority {
        LocalCertificateAuthority(
            directory: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".appplanter/https", isDirectory: true),
            keyStore: KeychainCertificateKeyStore(),
            trustStore: UserCertificateTrustStore()
        )
    }
}

extension LocalCertificateAuthority.AuthorityError {
    var message: String {
        switch self {
        case .cancelled:
            return String(localized: "The change was cancelled, so nothing was changed.")
        case .notReady:
            return String(localized: "The local certificate is not set up yet.")
        case .rejected:
            return String(localized: "macOS did not accept the certificate. Remove the local certificate in Settings and set it up again.")
        case .keychain(let status):
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"
            return String(format: String(localized: "The keychain reported an error: %@"), detail)
        case .file(let detail):
            return String(format: String(localized: "The certificate files could not be saved: %@"), detail)
        }
    }
}
