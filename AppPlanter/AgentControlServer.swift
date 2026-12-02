import Foundation

/// エージェント用のツール（appplanter-agent）からの要求を受ける、Unix ドメインソケットの待ち受け。
///
/// TCP や HTTP では待ち受けない。ブラウザのページから届く（CSRF や DNS rebinding）道を作らず、
/// 「通信しない」方針もそのまま守るため。ソケットは持ち主だけが入れるフォルダ（0700）に置き、
/// ソケット自体も 0600 にする。つないできた相手は 1 本ずつ `verifyPeer` で確かめ、合わなければ
/// 何も返さずに切る。1 行に 1 つの JSON（`AgentRequest`）を受け、1 行の `AgentResponse` を返す。
nonisolated final class AgentControlServer: @unchecked Sendable {

    enum ServerError: Error, Equatable {
        case pathTooLong
        /// ソケットの場所に、ソケットではないもの（またはほかのユーザーのもの）がある。消さずに止める。
        case pathOccupied
        case system(Int32)
    }

    /// 要求と、それが届いた接続の id。
    typealias Handler = @Sendable (AgentRequest, UUID) async -> AgentResponse

    static let maxConnections = 8
    static let idleTimeout: DispatchTimeInterval = .seconds(300)

    let socketURL: URL
    private let queue: DispatchQueue
    private let source: any DispatchSourceRead
    private let verifyPeer: @Sendable (Int32) -> Bool
    private let handler: Handler
    private let onDisconnect: @Sendable (UUID) -> Void
    /// `queue` の上でだけ触る。
    private var connections: [ObjectIdentifier: Connection] = [:]
    private var isStopped = false

    /// - Parameter verifyPeer: 受け付けた相手を確かめる。テストでは差し替える。
    init(
        socketURL: URL,
        queue: DispatchQueue = DispatchQueue(label: "com.elephantnode.AppPlanter.AgentControlServer"),
        verifyPeer: @escaping @Sendable (Int32) -> Bool = { AgentPeerVerifier.verify($0) },
        onDisconnect: @escaping @Sendable (UUID) -> Void = { _ in },
        handler: @escaping Handler
    ) throws(ServerError) {
        self.socketURL = socketURL
        self.queue = queue
        self.verifyPeer = verifyPeer
        self.handler = handler
        self.onDisconnect = onDisconnect

        let descriptor = try Self.bind(to: socketURL)
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptPending(descriptor) }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    deinit {
        source.cancel()
    }

    /// 待ち受けをやめ、つながっている接続を切り、ソケットのファイルを消す。何度呼んでもよい。
    func stop() {
        queue.sync {
            guard !isStopped else { return }
            isStopped = true
            source.cancel()
            for connection in connections.values { connection.channel.cancel() }
            connections.removeAll()
            unlink(socketURL.path)
        }
    }

    // MARK: - 待ち受けの準備

    private static func bind(to url: URL) throws(ServerError) -> Int32 {
        let path = url.path
        var address = sockaddr_un()
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw .pathTooLong }

        try removeStaleSocket(at: path)

        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw .system(errno) }

        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
            raw[pathBytes.count] = 0
        }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)

        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            let code = errno
            close(descriptor)
            throw .system(code)
        }
        // bind はその時の umask で作る。フォルダが 0700 なので開いている間も入れないが、ファイルも絞る。
        guard chmod(path, 0o600) == 0, listen(descriptor, 16) == 0 else {
            let code = errno
            close(descriptor)
            unlink(path)
            throw .system(code)
        }
        return descriptor
    }

    /// 前回の AppPlanter が残したソケットを消す。自分のソケットでなければ消さずに止める。
    private static func removeStaleSocket(at path: String) throws(ServerError) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return }
        guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == getuid() else { throw .pathOccupied }
        unlink(path)
    }

    // MARK: - 接続

    /// `queue` の上でだけ触る（答えを書くときも `queue.async` で戻ってから）。
    private final class Connection: @unchecked Sendable {
        let channel: SocketChannel
        /// 要求と一緒に渡す、この接続の id。切れたときの知らせにも使う。
        let id = UUID()
        var buffer = AgentLineBuffer()
        var idleTimer: DispatchWorkItem?

        init(channel: SocketChannel) {
            self.channel = channel
        }
    }

    private func acceptPending(_ listener: Int32) {
        while true {
            let client = accept(listener, nil, nil)
            guard client >= 0 else { return }
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            guard !isStopped, connections.count < Self.maxConnections, verifyPeer(client) else {
                close(client)
                continue
            }
            startConnection(client)
        }
    }

    private func startConnection(_ descriptor: Int32) {
        let connection = Connection(channel: SocketChannel(descriptor: descriptor, queue: queue))
        let key = ObjectIdentifier(connection)
        connections[key] = connection
        resetIdleTimer(connection, key: key)

        connection.channel.read(length: Int.max) { [weak self] data, done, _, failed in
            guard let self else { return }
            if !data.isEmpty {
                self.resetIdleTimer(connection, key: key)
                do {
                    for line in try connection.buffer.append(data) {
                        self.respond(to: line, on: connection)
                    }
                } catch {
                    self.closeConnection(key)
                    return
                }
            }
            if done || failed { self.closeConnection(key) }
        }
    }

    private func respond(to line: Data, on connection: Connection) {
        let handler = handler
        let queue = queue
        let connectionID = connection.id
        Task {
            let response: AgentResponse
            if let request = try? AgentLineCodec.decode(AgentRequest.self, from: line) {
                response = await handler(request, connectionID)
            } else {
                response = .failure(id: 0, AgentError(.badRequest, "The request is not valid JSON."))
            }
            guard let data = try? AgentLineCodec.encode(response) else { return }
            queue.async { connection.channel.write(data) { _ in } }
        }
    }

    private func resetIdleTimer(_ connection: Connection, key: ObjectIdentifier) {
        connection.idleTimer?.cancel()
        let timer = DispatchWorkItem { [weak self] in self?.closeConnection(key) }
        connection.idleTimer = timer
        queue.asyncAfter(deadline: .now() + Self.idleTimeout, execute: timer)
    }

    private func closeConnection(_ key: ObjectIdentifier) {
        guard let connection = connections.removeValue(forKey: key) else { return }
        connection.idleTimer?.cancel()
        connection.channel.cancel()
        onDisconnect(connection.id)
    }
}
