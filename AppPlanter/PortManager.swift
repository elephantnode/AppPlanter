import Foundation
import AppKit
import Combine

nonisolated struct PortInfo: Identifiable {
    let id = UUID()
    let port: Int
    let pid: Int
    /// プロセスグループ ID。AppPlanter が起動したアプリはこの ID が
    /// 起動プロセス（zsh）の PID と一致するので、持ち主の判定に使う。
    let processGroupID: Int
    let processName: String
    /// 引数まで含んだコマンドライン。`node` のような名前だけでは
    /// どのプロジェクトなのか分からないので、補助表示に使う。
    let commandLine: String?
}

@MainActor
final class PortManager: ObservableObject {
    @Published var ports: [PortInfo] = []
    /// pid ごとの作業フォルダ。持ち主のいない dev サーバーの検出に使う（`StrayServerFinder`）。
    @Published private(set) var workingDirectories: [Int: String] = [:]
    @Published var isRefreshing = false
    @Published var actionError: String?

    /// SIGTERM を送ってから強制終了に切り替えるまでの猶予
    private static let terminationGracePeriod: Duration = .seconds(3)

    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let ports = Self.fetchListeningPorts()
            let directories = Self.workingDirectories(of: ports)
            await MainActor.run { [weak self] in
                self?.ports = ports
                self?.workingDirectories = directories
                self?.isRefreshing = false
            }
        }
    }

    /// 停止の結果。エージェントの依頼に、実際に何をしたかを返すために使う。
    enum StopOutcome: Equatable {
        /// SIGTERM を送った。
        case requested
        /// 確かめたときのプロセスはもう待ち受けていなかったので、何も送らなかった。
        case noLongerListening
        /// シグナルを送れなかった（権限不足など）。
        case failed
    }

    /// プロセスに終了を要求する。
    ///
    /// いきなり SIGKILL を送るとバッファの書き出しや一時ファイルの後始末ができない。
    /// まず SIGTERM を送り、猶予後もまだ同じポートを保持している場合にだけ SIGKILL に切り替える。
    /// `portInfo` は一覧を取った時点のものなので、SIGTERM の前にも同じプロセスかを確かめ直す（`ProcessStopCheck`）。
    @discardableResult
    func terminateProcess(_ portInfo: PortInfo) async -> StopOutcome {
        let current = await Task.detached(priority: .userInitiated) { Self.fetchListeningPorts() }.value
        guard ProcessStopCheck.isStillListening(portInfo, in: current) else {
            // 確認を待つ間に終わったか、PID が別のプロセスに再利用された。古い PID には何も送らない。
            ports = current
            actionError = Self.noLongerListeningMessage(portInfo: portInfo)
            return .noLongerListening
        }

        let pid = pid_t(portInfo.pid)

        guard kill(pid, SIGTERM) == 0 else {
            let code = errno
            if code == ESRCH {
                // すでに終了している。一覧から取り除くだけでよい。
                ports.removeAll { $0.pid == portInfo.pid }
                return .noLongerListening
            }
            // 以前は戻り値を捨てていたため、権限不足で終了できていないのに
            // 一覧から消えて「成功した」ように見えていた。
            actionError = Self.signalFailureMessage(code: code, portInfo: portInfo)
            return .failed
        }

        ports.removeAll { $0.pid == portInfo.pid }

        Task.detached(priority: .utility) {
            try? await Task.sleep(for: Self.terminationGracePeriod)

            // PID は再利用されうるので、PID だけで判断すると無関係のプロセスを
            // 強制終了しかねない。同じ PID・ポート・プロセス名がまだ LISTEN
            // している場合にだけ SIGKILL する。
            guard ProcessStopCheck.isStillListening(portInfo, in: Self.fetchListeningPorts()) else { return }

            kill(pid, SIGKILL)
        }
        return .requested
    }

    private static func noLongerListeningMessage(portInfo: PortInfo) -> String {
        let target = "\(portInfo.processName) (PID \(portInfo.pid)) — port \(portInfo.port)"
        return String(
            format: String(localized: "Nothing was stopped.\n\n%@\n\nThis process is no longer listening on that port. The list has been updated; check it and try again if needed."),
            target
        )
    }

    private static func signalFailureMessage(code: Int32, portInfo: PortInfo) -> String {
        let reason = code == EPERM
            ? String(localized: "AppPlanter is not allowed to stop this process. It is probably owned by the system or another user.")
            : String(cString: strerror(code))
        let target = "\(portInfo.processName) (PID \(portInfo.pid)) — port \(portInfo.port)"
        return String(
            format: String(localized: "Could not stop this process.\n\n%1$@\n\n%2$@"),
            target,
            reason
        )
    }

    /// 待ち受けているプロセスの作業フォルダ。読めないもの（ほかのユーザーのプロセスなど）は入れない。
    nonisolated static func workingDirectories(of ports: [PortInfo]) -> [Int: String] {
        var result: [Int: String] = [:]
        for pid in Set(ports.map(\.pid)) {
            if let path = ProcessWorkingDirectory.path(pid: pid) { result[pid] = path }
        }
        return result
    }

    nonisolated static func fetchListeningPorts() -> [PortInfo] {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        // -F pcgn: 構造化出力（p=PID, c=コマンド名フル, g=プロセスグループ ID, n=アドレス）
        // デフォルトの表形式は COMMAND 列が9文字で切り詰められるため -F を使う
        process.arguments = ["-iTCP", "-sTCP:LISTEN", "-P", "-n", "-F", "pcgn"]
        process.standardOutput = pipe
        process.standardError = Pipe()

        guard (try? process.run()) != nil else { return [] }
        // 先に読み切ってから待つ。待ってから読むと、出力がパイプの容量（約 64 KB）を超えたとき
        // lsof が書けずに止まり、終わりを待つこちらも止まる。
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let output = String(data: data, encoding: .utf8) else { return [] }

        let commandLines = fetchCommandLines()

        var results: [PortInfo] = []
        var seen = Set<String>()
        var currentPID: Int?
        var currentCommand: String?
        var currentGroupID: Int?

        // 各行は先頭1文字がフィールド種別:
        //   p → PID（プロセスごとに1回）
        //   g → プロセスグループ ID（プロセスごとに1回）
        //   c → コマンド名（プロセスごとに1回）
        //   f → ファイルディスクリプタ（無視）
        //   n → ネットワークアドレス "host:port"
        for line in output.components(separatedBy: "\n") {
            guard let typeChar = line.first else { continue }
            let value = String(line.dropFirst())

            switch typeChar {
            case "p":
                currentPID = Int(value)
                currentCommand = nil
                currentGroupID = nil
            case "g":
                currentGroupID = Int(value)
            case "c":
                currentCommand = value
            case "n":
                guard let pid = currentPID,
                      let command = currentCommand,
                      let colonIdx = value.lastIndex(of: ":") else { continue }
                let portStr = String(value[value.index(after: colonIdx)...])
                guard let port = Int(portStr) else { continue }

                let key = "\(pid):\(port)"
                guard !seen.contains(key) else { continue }
                seen.insert(key)

                results.append(
                    PortInfo(
                        port: port,
                        pid: pid,
                        // g が取れないことはまずないが、その場合は自分自身を
                        // グループリーダー扱いにしておく（PID 一致で拾える）。
                        processGroupID: currentGroupID ?? pid,
                        processName: command,
                        commandLine: commandLines[pid]
                    )
                )
            default:
                break
            }
        }

        return results.sorted { $0.port < $1.port }
    }

    /// PID → 引数付きコマンドライン。lsof の c フィールドは実行ファイル名しか
    /// 返さないので、`node` が何を動かしているのかはここから補う。
    private nonisolated static func fetchCommandLines() -> [Int: String] {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid=,command="]
        process.standardOutput = pipe
        process.standardError = Pipe()

        guard (try? process.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let output = String(data: data, encoding: .utf8) else { return [:] }

        var result: [Int: String] = [:]
        for line in output.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let separator = trimmed.firstIndex(of: " "),
                  let pid = Int(trimmed[trimmed.startIndex..<separator]) else { continue }
            let command = trimmed[trimmed.index(after: separator)...]
                .trimmingCharacters(in: .whitespaces)
            guard !command.isEmpty else { continue }
            result[pid] = command
        }
        return result
    }
}
