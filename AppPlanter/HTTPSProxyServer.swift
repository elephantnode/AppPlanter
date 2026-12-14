import Foundation
import Network
import Security
import os

/// HTTPS の待ち受け。IPv6 ループバックだけで受け、自分の名前の接続だけを復号して開発サーバーへ渡す。
///
/// それ以外の名前は、復号せずに `127.0.0.1` の同じポートへそのまま流す。IPv4 側では別のプロキシ
/// （Docker の Caddy など）が動いていることがあり、`::1` を先に試すブラウザからそれを隠さないため。
///
/// 状態はすべて `queue` の上でだけ触る。
nonisolated final class HTTPSProxyServer: @unchecked Sendable {

    enum State: Equatable, Sendable {
        case stopped
        case starting
        case running
        case portInUse
        case failed(String)
    }

    private let queue = DispatchQueue(label: "com.elephantnode.AppPlanter.https")
    private static let logger = Logger(subsystem: "com.elephantnode.AppPlanter", category: "https")
    private static let handshakeTimeout: TimeInterval = 10

    /// 同時に持つ接続の上限（外側の接続と、復号した接続のそれぞれ）。
    ///
    /// 1 本の HTTPS 接続は、外側と内側でそれぞれ 2 つの記述子を使う。上限が無いと、ループバックに
    /// つなげるプロセスが接続を開き続けるだけで、AppPlanter の記述子が尽きる（SEC-08）。
    /// ブラウザは 1 つの名前に 6 本ほどしか開かないので、開発には十分な数にしている。
    static let defaultMaxLinks = 128
    /// TLS の確立から最初のリクエストのヘッダーが届くまでの上限。届かない接続を持ち続けない。
    static let defaultRequestHeadTimeout: TimeInterval = 30

    private let onStateChange: @Sendable (State) -> Void
    /// 素通しの宛先。テストでだけ差し替える。
    private let passthroughPort: UInt16?
    private let maxLinks: Int
    private let requestHeadTimeout: TimeInterval

    private var front: LoopbackListener?
    private var inner: NWListener?
    private var pendingInner: NWListener?
    private var innerPort: UInt16?
    private var port: UInt16 = 0
    private var routes: [String: HTTPSRoute] = [:]
    private var links: [ObjectIdentifier: AnyObject] = [:]
    private var state = State.stopped

    init(passthroughPort: UInt16? = nil, maxLinks: Int = defaultMaxLinks,
         requestHeadTimeout: TimeInterval = defaultRequestHeadTimeout,
         onStateChange: @escaping @Sendable (State) -> Void) {
        self.passthroughPort = passthroughPort
        self.maxLinks = maxLinks
        self.requestHeadTimeout = requestHeadTimeout
        self.onStateChange = onStateChange
    }

    // MARK: - 操作

    /// 待ち受けを始める。既に同じポートで動いていれば、証明書と行き先だけを差し替える。
    func start(port: UInt16, identity: SecIdentity, routes: [String: HTTPSRoute]) {
        let box = IdentityBox(identity: identity)
        queue.async { [self] in
            self.routes = routes
            // 内側の準備ができてから外側を開く。先に開くと、その間の接続の行き先が無い。
            replaceInner(identity: box.identity) { [weak self] in
                guard let self else { return }
                if self.front != nil, self.port == port { return }
                self.startFront(port: port)
            }
        }
    }

    /// 行き先だけを差し替える。接続中のものには影響しない。
    func update(routes: [String: HTTPSRoute]) {
        queue.async { [self] in self.routes = routes }
    }

    func stop() {
        queue.async { [self] in
            tearDown()
            setState(.stopped)
        }
    }

    private struct IdentityBox: @unchecked Sendable { let identity: SecIdentity }

    private func tearDown() {
        front?.cancel()
        front = nil
        inner?.cancel()
        inner = nil
        pendingInner?.cancel()
        pendingInner = nil
        innerPort = nil
        for link in links.values {
            (link as? TunnelLink)?.cancel()
            (link as? ProxyLink)?.cancel()
        }
        links = [:]
    }

    private func setState(_ new: State) {
        guard state != new else { return }
        state = new
        onStateChange(new)
    }

    // MARK: - 待ち受け

    private func startFront(port: UInt16) {
        front?.cancel()
        front = nil
        self.port = port
        setState(.starting)
        do throws(LoopbackListener.ListenError) {
            front = try LoopbackListener(port: port, queue: queue) { [weak self] descriptor in
                guard let self else { close(descriptor); return }
                self.accept(descriptor)
            }
            setState(.running)
        } catch {
            switch error {
            case .inUse: setState(.portInUse)
            case .system(let code):
                Self.logger.error("listen failed: \(code, privacy: .public)")
                setState(.failed(String(cString: strerror(code))))
            }
        }
    }

    /// TLS を終端する内側の待ち受け。証明書を替えるたびに作り直す。
    ///
    /// 新しい方の準備ができるまで古い方を残すので、差し替えの間も接続を受けられる。
    private func replaceInner(identity: SecIdentity, onReady: @escaping @Sendable () -> Void) {
        pendingInner?.cancel()
        pendingInner = nil

        let tls = NWProtocolTLS.Options()
        guard let local = sec_identity_create(identity) else { return setState(.failed("identity")) }
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, local)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        // HTTP/2 は広告しない。1 枚の証明書に複数の名前があると、ブラウザが別の名前の要求を同じ接続に混ぜる。
        sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.requiredInterfaceType = .loopback
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4

        do {
            let listener = try NWListener(using: parameters, on: .any)
            listener.stateUpdateHandler = { [weak self, weak listener] newState in
                guard let self, let listener, listener === self.pendingInner || listener === self.inner else { return }
                switch newState {
                case .ready where listener === self.pendingInner:
                    self.inner?.cancel()
                    self.inner = listener
                    self.pendingInner = nil
                    self.innerPort = listener.port?.rawValue
                    onReady()
                case .waiting(let error), .failed(let error):
                    self.tearDown()
                    self.setState(.failed(error.localizedDescription))
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.acceptSecure(connection) }
            pendingInner = listener
            listener.start(queue: queue)
        } catch {
            setState(.failed(error.localizedDescription))
        }
    }

    // MARK: - 接続

    private func accept(_ descriptor: Int32) {
        guard count(of: TunnelLink.self) < maxLinks else {
            Self.logger.notice("too many connections; refused one")
            close(descriptor)
            return
        }
        let link = TunnelLink(client: SocketChannel(descriptor: descriptor, queue: queue), queue: queue, timeout: Self.handshakeTimeout) { [weak self] name in
            guard let self else { return nil }
            if let name, self.routes[name] != nil { return self.innerPort }
            return self.passthroughPort ?? self.port
        }
        track(link) { link.onClose = $0 }
        link.start()
    }

    private func acceptSecure(_ connection: NWConnection) {
        guard Self.isLoopback(connection.endpoint) else { return connection.cancel() }
        // 内側の待ち受けは 127.0.0.1 の一時ポートなので、外側を通らずにつながれることもある。こちらでも数える。
        guard count(of: ProxyLink.self) < maxLinks else {
            Self.logger.notice("too many decrypted connections; refused one")
            return connection.cancel()
        }
        let link = ProxyLink(client: connection, queue: queue, port: port, requestHeadTimeout: requestHeadTimeout) { [weak self] name in self?.routes[name] }
        track(link) { link.onClose = $0 }
        link.start()
    }

    private func count<Link>(of type: Link.Type) -> Int {
        links.values.reduce(0) { $0 + ($1 is Link ? 1 : 0) }
    }

    private func track(_ link: AnyObject, setHandler: (@escaping () -> Void) -> Void) {
        let id = ObjectIdentifier(link)
        links[id] = link
        setHandler { [weak self] in self?.links[id] = nil }
    }

    static func isLoopback(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let address): return address.isLoopback
        case .ipv6(let address): return address.isLoopback || address.asIPv4?.isLoopback == true
        default: return false
        }
    }
}

// MARK: - 共通

nonisolated private let maxReceive = 64 * 1024

// MARK: - SNI で振り分ける接続

/// 復号前の接続。最初のデータから名前を読み、行き先を決めたら両方向をそのまま流す。
nonisolated private final class TunnelLink: @unchecked Sendable {
    var onClose: (() -> Void)?
    private let client: SocketChannel
    private var target: NWConnection?
    private let queue: DispatchQueue
    private let timeout: TimeInterval
    /// 名前（無ければ nil）から、接続先の 127.0.0.1 のポートを返す。
    private let choosePort: (String?) -> UInt16?
    private var received = Data()
    private var isDecided = false
    private var clientEnded = false
    private var isReading = false
    private var isRelaying = false
    /// 受け取ったが、まだ宛先へ送り終えていない回数。0 になるまで次を読まず、データを溜めない。
    private var pendingSends = 0
    private var finishedDirections = 0
    private var isClosed = false

    init(client: SocketChannel, queue: DispatchQueue, timeout: TimeInterval, choosePort: @escaping (String?) -> UInt16?) {
        self.client = client
        self.queue = queue
        self.timeout = timeout
        self.choosePort = choosePort
    }

    func start() {
        readClient()
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self, !self.isRelaying else { return }
            self.cancel()
        }
    }

    // MARK: クライアント → 宛先

    private func readClient() {
        guard !isReading, !clientEnded, !isClosed else { return }
        isReading = true
        client.read(length: maxReceive) { [weak self] data, done, reachedEnd, failed in
            guard let self, !self.isClosed else { return }
            if failed { return self.cancel() }
            if done { self.isReading = false }
            if reachedEnd { self.clientEnded = true }
            if !data.isEmpty { self.handle(data) }
            if reachedEnd { return self.clientDidEnd() }
            self.continueReading()
        }
    }

    private func handle(_ data: Data) {
        if isRelaying { return forward(data) }
        received += data
        if !isDecided { decide() }
    }

    private func continueReading() {
        // 宛先につながるまでは、最初のデータ以上を読み込まない。
        if isRelaying ? pendingSends == 0 : !isDecided { readClient() }
    }

    private func clientDidEnd() {
        guard isRelaying else {
            // 続きが来ないことが分かったので、届いた分だけで決める。
            if !isDecided { received.isEmpty ? cancel() : connect(nil) }
            return
        }
        finishTarget()
    }

    private func decide() {
        switch TLSClientHelloParser.parse(received) {
        case .needsMoreData: break
        case .serverName(let name): connect(name)
        case .noServerName, .notTLS: connect(nil)
        }
    }

    private func connect(_ name: String?) {
        isDecided = true
        guard let rawPort = choosePort(name), let port = NWEndpoint.Port(rawValue: rawPort) else { return cancel() }
        let parameters = NWParameters.tcp
        parameters.preferNoProxies = true
        let target = NWConnection(host: .ipv4(.loopback), port: port, using: parameters)
        self.target = target
        target.stateUpdateHandler = { [weak self] state in
            guard let self, !self.isClosed else { return }
            switch state {
            case .ready: self.relay(target)
            case .waiting, .failed: self.cancel()
            default: break
            }
        }
        target.start(queue: queue)
    }

    private func relay(_ target: NWConnection) {
        guard !isRelaying else { return }
        isRelaying = true
        let first = received
        received = Data()
        forward(first)
        readTarget(target)
        if clientEnded { finishTarget() }
    }

    private func forward(_ data: Data) {
        pendingSends += 1
        target?.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self, !self.isClosed else { return }
            if error != nil { return self.cancel() }
            self.pendingSends -= 1
            self.continueReading()
        })
    }

    private func finishTarget() {
        target?.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] error in
            self?.finishDirection(error == nil)
        })
    }

    // MARK: 宛先 → クライアント

    private func readTarget(_ target: NWConnection) {
        target.receive(minimumIncompleteLength: 1, maximumLength: maxReceive) { [weak self] data, _, isComplete, error in
            guard let self, !self.isClosed else { return }
            let next = { [weak self] in
                guard let self, !self.isClosed else { return }
                if error != nil { return self.cancel() }
                if isComplete {
                    self.client.finishWriting()
                    self.finishDirection(true)
                } else {
                    self.readTarget(target)
                }
            }
            guard let data, !data.isEmpty else {
                // 何も届かず終わりでもないのは、接続の異常。
                return error == nil && !isComplete ? self.cancel() : next()
            }
            self.client.write(data) { [weak self] succeeded in
                succeeded ? next() : self?.cancel()
            }
        }
    }

    private func finishDirection(_ succeeded: Bool) {
        finishedDirections += 1
        if !succeeded || finishedDirections == 2 { cancel() }
    }

    func cancel() {
        guard !isClosed else { return }
        isClosed = true
        client.cancel()
        target?.cancel()
        onClose?()
    }
}

// MARK: - 復号して開発サーバーへ渡す接続

nonisolated private final class ProxyLink: @unchecked Sendable {
    var onClose: (() -> Void)?
    private let client: NWConnection
    private let queue: DispatchQueue
    private let port: UInt16
    private let lookUp: (String) -> HTTPSRoute?
    private let requestHeadTimeout: TimeInterval
    private var rewriter: HTTPRequestRewriter?
    /// 最初のリクエストを転送先へ渡したか。渡すまでは `requestHeadTimeout` で切る。
    private var hasForwarded = false
    /// WebSocket の切り替えの答えを調べるために溜める、応答の先頭。
    private var upgradeResponsePrefix = Data()
    private var serverName = ""
    private var upstream: NWConnection?
    /// 接続を試みている途中の転送先。
    private var attempt: NWConnection?
    private var hasResponded = false
    private var isClosed = false

    init(client: NWConnection, queue: DispatchQueue, port: UInt16, requestHeadTimeout: TimeInterval,
         lookUp: @escaping (String) -> HTTPSRoute?) {
        self.client = client
        self.queue = queue
        self.port = port
        self.requestHeadTimeout = requestHeadTimeout
        self.lookUp = lookUp
    }

    func start() {
        // TLS を確立しないまま、またはリクエストを送らないままの接続を持ち続けない（SEC-08）。
        queue.asyncAfter(deadline: .now() + requestHeadTimeout) { [weak self] in
            guard let self, !self.hasForwarded, !self.hasResponded else { return }
            self.cancel()
        }
        client.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: self.begin()
            case .failed, .waiting: self.cancel()
            default: break
            }
        }
        client.start(queue: queue)
    }

    private func begin() {
        guard rewriter == nil else { return }
        guard let metadata = client.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
              let pointer = sec_protocol_metadata_copy_server_name(metadata.securityProtocolMetadata) else { return cancel() }
        defer { free(UnsafeMutableRawPointer(mutating: pointer)) }
        serverName = HostnameValidator.normalizedHostname(String(cString: pointer))
        rewriter = HTTPRequestRewriter(serverName: serverName, port: port)
        readRequest()
    }

    private func readRequest() {
        client.receive(minimumIncompleteLength: 1, maximumLength: maxReceive) { [weak self] data, _, isComplete, error in
            guard let self, !self.isClosed else { return }
            let output = data.flatMap { self.rewriter?.consume($0) } ?? .init()
            if let rejection = output.rejection {
                return self.respond(status: rejection.rawValue, page: .rejected)
            }
            if error != nil { return self.cancel() }
            guard !output.forward.isEmpty else {
                if isComplete { self.finishRequests() } else { self.readRequest() }
                return
            }
            self.hasForwarded = true
            self.withUpstream { [weak self] upstream in
                upstream.send(content: output.forward, completion: .contentProcessed { [weak self] error in
                    guard let self, !self.isClosed else { return }
                    if error != nil { return self.cancel() }
                    if isComplete { self.finishRequests() } else { self.readRequest() }
                })
            }
        }
    }

    private func finishRequests() {
        guard let upstream else { return cancel() }
        upstream.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
    }

    // MARK: - 転送先

    private func withUpstream(_ body: @escaping @Sendable (NWConnection) -> Void) {
        if let upstream { return body(upstream) }
        switch lookUp(serverName) {
        case .upstream(let hosts, let port): connect(hosts, port: port, then: body)
        case .unavailable(let reason): respond(status: 502, page: .unavailable(reason))
        case nil: respond(status: 421, page: .rejected)
        }
    }

    /// 候補を順に試す。localhost の開発サーバーは IPv4 と IPv6 のどちらかでしか受けないことがある。
    private func connect(_ hosts: [String], port: UInt16, then body: @escaping @Sendable (NWConnection) -> Void) {
        guard let host = hosts.first, let endpointPort = NWEndpoint.Port(rawValue: port) else {
            return respond(status: 502, page: .notRunning(port: port))
        }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.preferNoProxies = true
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: parameters)
        attempt = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.isClosed else { return connection.cancel() }
            switch state {
            case .ready where self.attempt === connection:
                self.attempt = nil
                self.upstream = connection
                self.readResponses(connection)
                body(connection)
            case .waiting, .failed:
                connection.cancel()
                guard self.attempt === connection else {
                    if self.upstream === connection, !self.hasResponded {
                        self.respond(status: 502, page: .notRunning(port: port))
                    } else if self.upstream === connection {
                        self.cancel()
                    }
                    return
                }
                self.attempt = nil
                self.connect(Array(hosts.dropFirst()), port: port, then: body)
            default: break
            }
        }
        connection.start(queue: queue)
    }

    private func readResponses(_ upstream: NWConnection) {
        upstream.receive(minimumIncompleteLength: 1, maximumLength: maxReceive) { [weak self] data, _, isComplete, error in
            guard let self, !self.isClosed else { return }
            if let data, !data.isEmpty {
                self.hasResponded = true
                self.checkUpgradeAnswer(data)
                self.client.send(content: data, completion: .contentProcessed { [weak self] sendError in
                    guard let self, !self.isClosed else { return }
                    if sendError != nil || error != nil { return self.cancel() }
                    if isComplete { self.finishClient() } else { self.readResponses(upstream) }
                })
            } else if isComplete, error == nil {
                self.finishClient()
            } else {
                self.cancel()
            }
        }
    }

    /// WebSocket の切り替えを求めているなら、応答の先頭が 101 かを見て、溜めていたクライアントのデータを流す。
    ///
    /// ブラウザは 1 本の接続にリクエストを重ねて送らないので、切り替えを求めた後に最初に届く応答がその答えになる。
    private func checkUpgradeAnswer(_ data: Data) {
        guard rewriter?.isAwaitingUpgrade == true else { return }
        upgradeResponsePrefix += data.prefix(16)
        let answer = HTTPRequestRewriter.upgradeAnswer(upgradeResponsePrefix)
        guard answer != .needsMoreData, var rewriter else { return }
        upgradeResponsePrefix = Data()
        let output = rewriter.upgradeAnswered(switched: answer == .switched)
        self.rewriter = rewriter
        // 溜めていたものが拒否に当たったら、以降は何も送らない。届いている応答はそのまま返し、
        // 転送先への書き込みを閉じて、応答が終われば接続を閉じる。
        if output.rejection != nil { return finishRequests() }
        guard !output.forward.isEmpty, let upstream else { return }
        upstream.send(content: output.forward, completion: .contentProcessed { [weak self] error in
            if error != nil { self?.cancel() }
        })
    }

    /// 送ったデータが届いてから閉じる。すぐに切ると、応答の末尾が失われることがある。
    private func finishClient() {
        client.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            guard let self else { return }
            self.upstream?.cancel()
            self.queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.cancel() }
        })
    }

    private func respond(status: Int, page: HTTPSErrorPage.Content) {
        // 応答の途中に別の応答を混ぜない。
        guard !hasResponded else { return cancel() }
        hasResponded = true
        upstream?.cancel()
        client.send(content: HTTPSErrorPage.response(status: status, hostname: serverName, content: page),
                    completion: .contentProcessed { [weak self] _ in self?.finishClient() })
    }

    func cancel() {
        guard !isClosed else { return }
        isClosed = true
        client.cancel()
        attempt?.cancel()
        upstream?.cancel()
        onClose?()
    }
}

// MARK: - 案内ページ

nonisolated enum HTTPSErrorPage {
    enum Content: Equatable {
        case notRunning(port: UInt16)
        case unavailable(HTTPSRoute.Reason)
        case rejected
    }

    static func response(status: Int, hostname: String, content: Content) -> Data {
        let message: String
        switch content {
        case .notRunning(let port):
            message = String(format: String(localized: "The app is not responding on port %d. Start it in AppPlanter, then reload this page."), Int(port))
        case .unavailable(.noURL):
            message = String(localized: "AppPlanter does not know this app's URL yet. Start the app, or set its Local URL, then reload this page.")
        case .unavailable(.alreadyHTTPS):
            message = String(localized: "This app already serves HTTPS itself. Turn off HTTPS for it in AppPlanter and open its own URL.")
        case .unavailable(.notLocal):
            message = String(localized: "This app's URL does not point to this Mac, so AppPlanter does not forward to it.")
        case .unavailable(.loop):
            message = String(localized: "This app's URL points to AppPlanter's own HTTPS port.")
        case .rejected:
            message = String(localized: "AppPlanter could not handle this request.")
        }
        let body = """
        <!doctype html><html><head><meta charset="utf-8"><title>AppPlanter</title>\
        <style>:root{color-scheme:light dark}body{font:16px -apple-system,sans-serif;max-width:36em;margin:15vh auto;padding:0 1.5em}</style>\
        </head><body><h1>\(escape(hostname))</h1><p>\(escape(message))</p></body></html>
        """
        let data = Data(body.utf8)
        let head = "HTTP/1.1 \(status) \(reason(status))\r\nContent-Type: text/html; charset=utf-8\r\n"
            + "Content-Length: \(data.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + data
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 400: return "Bad Request"
        case 421: return "Misdirected Request"
        case 431: return "Request Header Fields Too Large"
        default: return "Bad Gateway"
        }
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
