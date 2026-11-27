import Foundation
import os

/// AppPlanter の hosts 書き込みヘルパー。SMAppService で登録された LaunchDaemon として
/// root で動き、Mach サービスへの接続があったときだけ launchd に起動される。

final class HelperListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let logger = Logger(subsystem: HostsHelperConstants.label, category: "listener")

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // 接続元の署名は listener 側の要件で検証済み。念のため接続単位でも同じ要件を課し、
        // 要件を満たさない相手からのメッセージは XPC が届けずに無効化する。
        connection.setCodeSigningRequirement(HostsHelperConstants.clientRequirement)
        connection.exportedInterface = NSXPCInterface(with: HostsHelperProtocol.self)
        connection.exportedObject = HostsHelperService()
        connection.invalidationHandler = { [logger] in
            logger.debug("connection invalidated")
        }
        connection.resume()
        return true
    }
}

let delegate = HelperListenerDelegate()
let listener = NSXPCListener(machServiceName: HostsHelperConstants.machServiceName)
listener.setConnectionCodeSigningRequirement(HostsHelperConstants.clientRequirement)
listener.delegate = delegate
listener.resume()
dispatchMain()
