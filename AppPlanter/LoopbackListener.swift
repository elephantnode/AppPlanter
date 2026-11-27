import Foundation

/// IPv6 のループバックだけで受ける TCP の待ち受け。
///
/// `NWListener` は IPv6 を指定しても、IPv4 側で同じポートが使われていると開けない。
/// IPv4 では別のプロキシが動いている前提なので、ここだけ BSD ソケットを使う。
/// 443 番を一般ユーザーで使えるのは全アドレスへの bind だけなので、アドレスの代わりに
/// インターフェイス（lo0）で絞る。さらに相手のアドレスも 1 件ずつ確かめる。
nonisolated final class LoopbackListener: @unchecked Sendable {

    enum ListenError: Error, Equatable {
        case inUse
        case system(Int32)
    }

    private let source: any DispatchSourceRead

    /// `onAccept` は `queue` の上で呼ばれ、受け取ったソケットの後始末を引き受ける。
    init(port: UInt16, queue: DispatchQueue, onAccept: @escaping (Int32) -> Void) throws(ListenError) {
        let descriptor = socket(AF_INET6, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw .system(errno) }
        do throws(ListenError) {
            try Self.configure(descriptor, port: port)
        } catch {
            close(descriptor)
            throw error
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak source] in
            while true {
                var peer = sockaddr_in6()
                var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
                let client = withUnsafeMutablePointer(to: &peer) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(descriptor, $0, &length) }
                }
                guard client >= 0 else {
                    if errno == EMFILE || errno == ENFILE {
                        // 開けるファイルの上限。待たずに戻ると、空くまで回り続けてしまう。
                        source?.suspend()
                        queue.asyncAfter(deadline: .now() + 0.2) { [weak source] in source?.resume() }
                    }
                    return
                }
                guard Self.isLoopback(peer) else {
                    close(client)
                    continue
                }
                _ = fcntl(client, F_SETFD, FD_CLOEXEC)
                Self.enable(client, SOL_SOCKET, SO_NOSIGPIPE)
                Self.enable(client, IPPROTO_TCP, TCP_NODELAY)
                onAccept(client)
            }
        }
        source.setCancelHandler { close(descriptor) }
        self.source = source
        source.resume()
    }

    deinit { source.cancel() }

    func cancel() { source.cancel() }

    private static func configure(_ descriptor: Int32, port: UInt16) throws(ListenError) {
        var loopback = if_nametoindex("lo0")
        guard fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0,
              fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0,
              enable(descriptor, SOL_SOCKET, SO_REUSEADDR),
              enable(descriptor, IPPROTO_IPV6, IPV6_V6ONLY),
              loopback != 0,
              setsockopt(descriptor, IPPROTO_IPV6, IPV6_BOUND_IF, &loopback, socklen_t(MemoryLayout<UInt32>.size)) == 0
        else { throw .system(errno) }

        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_port = port.bigEndian
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }
        guard bound == 0, listen(descriptor, 128) == 0 else {
            throw errno == EADDRINUSE ? .inUse : .system(errno)
        }
    }

    @discardableResult
    private static func enable(_ descriptor: Int32, _ level: Int32, _ option: Int32) -> Bool {
        var on: Int32 = 1
        return setsockopt(descriptor, level, option, &on, socklen_t(MemoryLayout<Int32>.size)) == 0
    }

    static func isLoopback(_ address: sockaddr_in6) -> Bool {
        var copy = address.sin6_addr
        let expected = in6addr_loopback
        return withUnsafeBytes(of: &copy) { left in
            withUnsafeBytes(of: expected) { left.elementsEqual($0) }
        }
    }
}

/// 受け付けたソケットの読み書き。`queue` の上でだけ使う。
nonisolated final class SocketChannel: @unchecked Sendable {

    private let descriptor: Int32
    private let queue: DispatchQueue
    private let io: DispatchIO
    private var isClosed = false

    init(descriptor: Int32, queue: DispatchQueue) {
        self.descriptor = descriptor
        self.queue = queue
        io = DispatchIO(type: .stream, fileDescriptor: descriptor, queue: queue) { _ in close(descriptor) }
        io.setLimit(lowWater: 1)
    }

    /// 最大 `length` バイトまでを、届いた順に何度かに分けて渡す。`done` が来るまで次の `read` は呼ばない。
    func read(length: Int, _ handler: @escaping (_ data: Data, _ done: Bool, _ reachedEnd: Bool, _ failed: Bool) -> Void) {
        guard !isClosed else { return handler(Data(), true, false, true) }
        io.read(offset: 0, length: length, queue: queue) { done, data, error in
            let bytes = data.map { Data($0) } ?? Data()
            handler(bytes, done, done && error == 0 && bytes.isEmpty, error != 0)
        }
    }

    func write(_ data: Data, completion: @escaping (Bool) -> Void) {
        guard !isClosed else { return completion(false) }
        let dispatchData = data.withUnsafeBytes { DispatchData(bytes: $0) }
        io.write(offset: 0, data: dispatchData, queue: queue) { done, _, error in
            if done { completion(error == 0) }
        }
    }

    /// 書き込み側だけを閉じる。相手からはまだ読める。
    func finishWriting() {
        guard !isClosed else { return }
        shutdown(descriptor, SHUT_WR)
    }

    func cancel() {
        guard !isClosed else { return }
        isClosed = true
        io.close(flags: .stop)
    }
}
