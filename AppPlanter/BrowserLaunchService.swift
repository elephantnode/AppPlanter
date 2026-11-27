import Foundation
import Network

/// 起動したアプリの、どの URL をいつ開けるか。
nonisolated enum BrowserLaunchPolicy {
    enum Readiness: Equatable {
        /// このポートが応答したら開ける。
        case whenListening(port: UInt16)
        /// このマシンの待ち受けか分からないので、応答は確かめない。少し待って開く。
        case afterGrace
        /// すぐ開ける。
        case now
        /// URL がまだ分からない。
        case unknown
    }

    static func readiness(detectedURL: String?, configuredURL: String?) -> Readiness {
        if let detected = nonEmpty(detectedURL) {
            // 出力に URL が出た時点では、まだ待ち受けていないことがある。
            return loopbackPort(of: detected).map { .whenListening(port: $0) } ?? .now
        }
        if let configured = nonEmpty(configuredURL) {
            return loopbackPort(of: configured).map { .whenListening(port: $0) } ?? .afterGrace
        }
        return .unknown
    }

    /// ループバックの URL のポート。それ以外のホストには接続を試みない（外部への通信を増やさない）。
    private static func loopbackPort(of urlString: String) -> UInt16? {
        guard let host = URLComponents(string: urlString)?.host?.lowercased(),
              LocalURLRewriter.loopbackHosts.contains(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))),
              let port = PortOwnerMatcher.port(fromURLString: urlString) else { return nil }
        return UInt16(exactly: port)
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// このマシンのポートが接続を受けるか。つないですぐ切るだけで、何も送らない。
nonisolated enum LocalPortProbe {
    static func isListening(port: UInt16) async -> Bool {
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else { return false }
        for host in ["127.0.0.1", "::1"] where await connects(to: NWEndpoint.Host(host), port: endpointPort) { return true }
        return false
    }

    private static func connects(to host: NWEndpoint.Host, port: NWEndpoint.Port) async -> Bool {
        let parameters = NWParameters.tcp
        parameters.preferNoProxies = true
        let connection = NWConnection(host: host, port: port, using: parameters)
        let queue = DispatchQueue(label: "com.elephantnode.AppPlanter.port-probe")
        return await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: once.resume(true); connection.cancel()
                case .waiting, .failed: once.resume(false); connection.cancel()
                case .cancelled: once.resume(false)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 1) { once.resume(false); connection.cancel() }
        }
    }

    /// 状態の通知とタイムアウトのどちらが先でも、一度だけ返す。
    private final class ResumeOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Bool, Never>?
        init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }
        func resume(_ value: Bool) {
            let pending = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
                defer { continuation = nil }
                return continuation
            }
            pending?.resume(returning: value)
        }
    }
}

/// アプリの起動を待って、ブラウザで開く。
@MainActor
final class BrowserLaunchService {
    /// 待っている間に見る、アプリの今の状態。
    struct Snapshot {
        /// 起動したプロセス。止まった・起動し直された場合は別の値か nil になる。
        let processID: Int?
        let detectedURL: String?
        let configuredURL: String?
    }

    private let interval: Duration
    private let grace: Duration
    private let timeout: Duration
    private let isListening: @Sendable (UInt16) async -> Bool
    private var tasks: [UUID: Task<Void, Never>] = [:]

    init(interval: Duration = .milliseconds(300), grace: Duration = .seconds(3), timeout: Duration = .seconds(120),
         isListening: @escaping @Sendable (UInt16) async -> Bool = { await LocalPortProbe.isListening(port: $0) }) {
        self.interval = interval
        self.grace = grace
        self.timeout = timeout
        self.isListening = isListening
    }

    /// プロセスが動いている間だけ待つ。途中で止まった・起動し直されたときは何も開かない。
    @discardableResult
    func openWhenReady(appID: UUID, snapshot: @escaping @MainActor () -> Snapshot,
                       open: @escaping @MainActor () -> Void, onTimeout: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        tasks[appID]?.cancel()
        let task = Task { [interval, grace, timeout, isListening] in
            let processID = snapshot().processID
            guard processID != nil else { return }
            let clock = ContinuousClock()
            let start = clock.now
            while !Task.isCancelled {
                let current = snapshot()
                guard current.processID == processID else { return }
                let isReady: Bool
                switch BrowserLaunchPolicy.readiness(detectedURL: current.detectedURL, configuredURL: current.configuredURL) {
                case .now: isReady = true
                case .afterGrace: isReady = clock.now - start >= grace
                case .whenListening(let port): isReady = await isListening(port)
                case .unknown: isReady = false
                }
                // 確かめている間に止まっていたら開かない。
                guard !Task.isCancelled, snapshot().processID == processID else { return }
                if isReady { return open() }
                if clock.now - start >= timeout { return onTimeout() }
                try? await Task.sleep(for: interval)
            }
        }
        tasks[appID] = task
        return task
    }
}
