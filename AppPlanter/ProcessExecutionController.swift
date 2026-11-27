import Foundation

/// プロセス起動まわりの純粋な組み立て処理。
///
/// `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` によりデフォルトでは
/// MainActor 隔離になるが、ここは MainActor の状態に一切触れず、
/// `fetchShellEnvironment()` に至ってはサブプロセスの終了を同期的に待つため
/// メインスレッドで実行してはいけない。明示的に nonisolated にする。
enum ProcessExecutionController {
    nonisolated static func fetchShellEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment

        let helper = Process()
        let pipe = Pipe()
        helper.executableURL = URL(fileURLWithPath: "/bin/zsh")
        helper.arguments = ["-l", "-c", "env"]
        helper.standardOutput = pipe
        helper.standardError = Pipe()

        guard (try? helper.run()) != nil else { return env }
        helper.waitUntilExit()

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else { return env }

        for line in output.components(separatedBy: "\n") {
            guard let eqIdx = line.firstIndex(of: "="), !line.isEmpty else { continue }
            let key = String(line[line.startIndex..<eqIdx])
            let value = String(line[line.index(after: eqIdx)...])
            if !key.isEmpty { env[key] = value }
        }

        return env
    }

    nonisolated static func makeProcess(for app: DevApp, environment: [String: String]) -> (process: Process, pipe: Pipe) {
        makeShellProcess(arguments: ["-c", app.shellCommand], directory: app.workingDirectory, environment: environment)
    }

    /// `/bin/zsh` を指定の引数で動かす Process を作る。stdout と stderr は同じ Pipe にまとめる。
    nonisolated static func makeShellProcess(
        arguments: [String],
        directory: String,
        environment: [String: String]
    ) -> (process: Process, pipe: Pipe) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: directory)
        process.environment = environment
        process.standardOutput = pipe
        process.standardError = pipe
        return (process, pipe)
    }
}
