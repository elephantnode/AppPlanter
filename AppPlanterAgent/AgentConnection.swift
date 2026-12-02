import AppKit

/// アプリへの接続。つながらなければ AppPlanter を裏で起動して待ち、版が合うかを確かめる。
final class AgentConnection {

    enum Failure: Error {
        case message(String)

        var text: String {
            switch self { case .message(let text): text }
        }
    }

    private var client: AgentSocketClient?
    private var nextID = 1_000_000
    private let launchTimeout: TimeInterval = 15

    /// 要求を送る。接続が切れていれば、1 度だけつなぎ直す。
    ///
    /// 起動して待つ操作は長くかかるので、待つ秒数 + 15 秒まで答えを待つ。
    func send(_ request: AgentRequest) -> AgentResponse {
        for attempt in 0..<2 {
            do {
                let client = try connected()
                return try client.send(request, timeout: Self.responseTimeout(for: request))
            } catch let failure as Failure {
                return .failure(id: request.id, AgentError(.internal, failure.text))
            } catch AgentSocketClient.ClientError.closed where attempt == 0 {
                self.client = nil
                continue
            } catch {
                self.client = nil
                return .failure(id: request.id, AgentError(.internal, "AppPlanter did not answer (\(error))."))
            }
        }
        return .failure(id: request.id, AgentError(.internal, "AppPlanter closed the connection."))
    }

    static func responseTimeout(for request: AgentRequest) -> TimeInterval? {
        switch AgentMethod(rawValue: request.method) {
        case .startApp?, .restartApp?:
            let wait = TimeInterval(min(max(request.params["timeout"]?.intValue ?? 45, 1), 120))
            return wait + 15 + (request.method == AgentMethod.restartApp.rawValue ? 10 : 0)
        case .stopApp?, .setDomainEnabled?, .setHostsProfileEnabled?:
            return 60
        default:
            return nil
        }
    }

    // MARK: - 接続

    private func connected() throws -> AgentSocketClient {
        if let client { return client }
        let client = try openClient()
        try checkVersion(client)
        self.client = client
        return client
    }

    private func openClient() throws -> AgentSocketClient {
        if let client = try? AgentSocketClient() { return client }
        if !NSRunningApplication.runningApplications(withBundleIdentifier: AgentConstants.appBundleIdentifier).isEmpty {
            throw Failure.message("AppPlanter is running, but AI agent access is off. Ask the user to turn it on in AppPlanter: Settings > AI Agents.")
        }
        launchApp()
        let deadline = Date().addingTimeInterval(launchTimeout)
        while Date() < deadline {
            if let client = try? AgentSocketClient() { return client }
            Thread.sleep(forTimeInterval: 0.25)
        }
        throw Failure.message("AppPlanter did not open its agent connection. Make sure AppPlanter is installed, its terms are accepted, and AI agent access is on in Settings > AI Agents.")
    }

    /// このツールを含む AppPlanter.app を裏で起動する。アプリの外で動かしているときは、バンドル ID で探す。
    private func launchApp() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        if let bundle = Self.containingAppBundle() {
            process.arguments = ["-g", "-a", bundle.path]
        } else {
            process.arguments = ["-g", "-b", AgentConstants.appBundleIdentifier]
        }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }

    /// `…/AppPlanter.app/Contents/MacOS/appplanter-agent` から見た `AppPlanter.app`。
    static func containingAppBundle() -> URL? {
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let bundle = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return bundle.pathExtension == "app" ? bundle : nil
    }

    private func checkVersion(_ client: AgentSocketClient) throws {
        nextID += 1
        let response: AgentResponse
        do {
            response = try client.send(AgentRequest(id: nextID, method: .hello))
        } catch {
            throw Failure.message("AppPlanter refused the connection. Use the appplanter-agent inside AppPlanter.app, and the same version as the app.")
        }
        if let error = response.error {
            throw Failure.message(error.message)
        }
        guard let hello = try? response.result?.decoded(as: AgentHello.self) else {
            throw Failure.message("AppPlanter sent an answer this tool cannot read.")
        }
        guard hello.protocolVersion == AgentConstants.protocolVersion else {
            throw Failure.message("AppPlanter \(hello.appVersion) speaks agent protocol \(hello.protocolVersion), but this tool speaks \(AgentConstants.protocolVersion). Use the appplanter-agent inside the installed AppPlanter.app.")
        }
    }
}
