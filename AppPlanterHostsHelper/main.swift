import Foundation
import os

/// AppPlanter の hosts 書き込みヘルパー。SMAppService で登録された LaunchDaemon として
/// root で動き、Mach サービスへの接続があったときだけ launchd に起動される。

/// 使われていない間は終了する。
///
/// 起動したまま居座ると、アプリを更新しても古いバイナリが root で動き続ける。launchd は
/// Mach サービスへの次の接続で、アプリ内の今のバイナリから起動し直す（plist に KeepAlive は無い）。
/// 判定は書き込みと同じキューで行うので、書き込みの途中で終了することはない。
final class IdleExit: @unchecked Sendable {
    private let queue: DispatchQueue
    private let timer: DispatchSourceTimer
    private let idleSeconds: Double
    private var activeConnections = 0
    private var lastActivity = DispatchTime.now()
    private let logger = Logger(subsystem: HostsHelperConstants.label, category: "idle")

    init(queue: DispatchQueue, idleSeconds: Double) {
        self.queue = queue
        self.idleSeconds = idleSeconds
        timer = DispatchSource.makeTimerSource(queue: queue)
    }

    func start() {
        timer.schedule(deadline: .now() + idleSeconds, repeating: idleSeconds / 4)
        timer.setEventHandler { [weak self] in self?.exitIfIdle() }
        timer.resume()
    }

    func connectionOpened() {
        queue.async { self.activeConnections += 1; self.lastActivity = .now() }
    }

    func connectionClosed() {
        queue.async { self.activeConnections = max(0, self.activeConnections - 1); self.lastActivity = .now() }
    }

    private func exitIfIdle() {
        let idle = Double(DispatchTime.now().uptimeNanoseconds - lastActivity.uptimeNanoseconds) / 1_000_000_000
        guard activeConnections == 0, idle >= idleSeconds else { return }
        logger.info("idle for \(Int(idle)) seconds; exiting until the next request")
        exit(0)
    }
}

final class HelperListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let logger = Logger(subsystem: HostsHelperConstants.label, category: "listener")
    private let idle: IdleExit

    init(idle: IdleExit) {
        self.idle = idle
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // 接続元の署名は listener 側の要件で検証済み。念のため接続単位でも同じ要件を課し、
        // 要件を満たさない相手からのメッセージは XPC が届けずに無効化する。
        connection.setCodeSigningRequirement(HostsHelperConstants.clientRequirement)
        connection.exportedInterface = NSXPCInterface(with: HostsHelperProtocol.self)
        // 誰からの依頼かで、書けるアドレスが変わる（HostsHelperPolicy）。
        connection.exportedObject = HostsHelperService(callerUID: connection.effectiveUserIdentifier)
        idle.connectionOpened()
        // 無効化（invalidation）は一度だけ届く。途切れた（interruption）だけの接続は、まだ使われうる。
        connection.invalidationHandler = { [logger, idle] in
            logger.debug("connection invalidated")
            idle.connectionClosed()
        }
        connection.resume()
        return true
    }
}

let idle = IdleExit(queue: HostsHelperService.queue, idleSeconds: HostsHelperConstants.idleExitSeconds)
let delegate = HelperListenerDelegate(idle: idle)
idle.start()
let listener = NSXPCListener(machServiceName: HostsHelperConstants.machServiceName)
listener.setConnectionCodeSigningRequirement(HostsHelperConstants.clientRequirement)
listener.delegate = delegate
listener.resume()
dispatchMain()
