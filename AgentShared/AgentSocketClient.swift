import Foundation

/// アプリのソケットにつなぐ、同期型のクライアント。ツール（appplanter-agent）とテストで使う。
///
/// 1 つの要求を書いて、1 行の答えを待つ。待つ時間には上限を付ける（アプリが答えなくても止まらないように）。
nonisolated final class AgentSocketClient {

    enum ClientError: Error, Equatable {
        /// ソケットが無い、またはつながらない（アプリが動いていないか、アクセスが OFF）。
        case unavailable
        /// 答えが来る前に切られた（相手の確認で断られた、など）。
        case closed
        case timedOut
        case invalidResponse
    }

    private let descriptor: Int32
    private var buffer = AgentLineBuffer()
    private var pendingLines: [Data] = []

    /// - Parameter timeout: 1 回の読み書きを待つ秒数。
    init(socketURL: URL = AgentConstants.socketURL, timeout: TimeInterval = 30) throws(ClientError) {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw .unavailable }

        var address = sockaddr_un()
        let pathBytes = Array(socketURL.path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            close(descriptor)
            throw .unavailable
        }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
            raw[pathBytes.count] = 0
        }
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var wait = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - timeout.rounded(.down)) * 1_000_000))
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))

        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            close(descriptor)
            throw .unavailable
        }
        self.descriptor = descriptor
        self.defaultTimeout = timeout
    }

    private let defaultTimeout: TimeInterval

    private func setReceiveTimeout(_ seconds: TimeInterval) {
        var wait = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - seconds.rounded(.down)) * 1_000_000))
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
    }

    deinit {
        close(descriptor)
    }

    /// 要求を送り、同じ id の答えを返す。
    ///
    /// - Parameter timeout: この要求の答えを待つ秒数。起動して待つ操作のように、ふだんより長くかかるときに渡す。
    func send(_ request: AgentRequest, timeout: TimeInterval? = nil) throws(ClientError) -> AgentResponse {
        guard let data = try? AgentLineCodec.encode(request) else { throw .invalidResponse }
        if let timeout { setReceiveTimeout(timeout) }
        defer { if timeout != nil { setReceiveTimeout(defaultTimeout) } }
        try writeAll(data)
        while true {
            let line = try readLine()
            guard let response = try? AgentLineCodec.decode(AgentResponse.self, from: line) else {
                throw .invalidResponse
            }
            if response.id == request.id || response.id == 0 { return response }
        }
    }

    private func writeAll(_ data: Data) throws(ClientError) {
        var offset = 0
        while offset < data.count {
            let written = data.withUnsafeBytes { raw in
                write(descriptor, raw.baseAddress!.advanced(by: offset), data.count - offset)
            }
            if written > 0 {
                offset += written
            } else if written < 0, errno == EINTR {
                continue
            } else if written < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                throw .timedOut
            } else {
                throw .closed
            }
        }
    }

    private func readLine() throws(ClientError) -> Data {
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while pendingLines.isEmpty {
            let count = read(descriptor, &chunk, chunk.count)
            if count > 0 {
                do {
                    pendingLines += try buffer.append(Data(chunk[0..<count]))
                } catch {
                    throw .invalidResponse
                }
            } else if count == 0 {
                throw .closed
            } else if errno == EINTR {
                continue
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                throw .timedOut
            } else {
                throw .closed
            }
        }
        return pendingLines.removeFirst()
    }
}
