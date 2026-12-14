import Foundation
import AppKit
import Combine
import UserNotifications

struct AppLaunchAlertInfo: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// 1 回の起動の記録。プロセス・出力のパイプ・ログファイルをまとめて持つ。
///
/// アプリの ID ではなく起動ごとに持つのは、停止の直後に起動し直したとき、古いプロセスの
/// 後片付けが新しいプロセスのパイプやログファイルを閉じないようにするため（ARC-02）。
@MainActor
final class RunningProcess {
    let process: Process
    let pipe: Pipe
    /// 出力を読み取る裏のスレッドから書く。メインスレッドではファイルに触らない。
    nonisolated let logFile: LogFileWriter
    /// 読み取った文字の受け渡し口。メインスレッドへの受け渡しを同時に 1 つまでにする。
    nonisolated let output = OutputBuffer()

    init(process: Process, pipe: Pipe, logFile: LogFileWriter) {
        self.process = process
        self.pipe = pipe
        self.logFile = logFile
    }

    var isRunning: Bool { process.isRunning }

    /// 出力の読み取りをやめ、ログファイルを閉じる。何度呼んでもよい。
    func closeOutput() {
        pipe.fileHandleForReading.readabilityHandler = nil
        logFile.close()
    }
}

/// ログファイル。出力を読み取る裏のスレッドと、メインスレッド（起動・停止の記録、後片付け）の
/// 両方から触るので、書き込みと閉じる処理はロックで順番を守る。
///
/// ファイルが `maxBytes` を超えそうになったら、今のファイルを `<名前>.log.1` に移して
/// 新しいファイルに書き続ける（PERF-02）。残すのは 1 つ前の分だけなので、1 回の起動で
/// ディスクを使うのは最大でおよそ `maxBytes` の 2 倍。上限が無いと、毎秒 2 MB 出すアプリで
/// 1 時間に約 7 GB になる。
nonisolated final class LogFileWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var handle: FileHandle?
    private let url: URL?
    private let maxBytes: Int
    private var writtenBytes = 0

    /// `url` が nil なら何も書かない（ファイルを開けなかったとき、プレビュー）。
    init(handle: FileHandle?, url: URL?, maxBytes: Int = ProcessLogService.maxLogFileBytes) {
        self.handle = handle
        self.url = url
        self.maxBytes = maxBytes
    }

    /// 書けなくなったら（ディスクがいっぱいなど）閉じて、以後は書かない。
    /// 古い `write(_:)` は失敗すると Objective-C の例外でアプリごと落ちるので使わない（ARC-09）。
    func write(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock {
            guard handle != nil else { return }
            if writtenBytes > 0, writtenBytes + data.count > maxBytes {
                rotate()
            }
            guard let handle else { return }
            do {
                try handle.write(contentsOf: data)
                writtenBytes += data.count
            } catch {
                try? handle.close()
                self.handle = nil
            }
        }
    }

    func close() {
        lock.withLock {
            try? handle?.close()
            handle = nil
        }
    }

    /// ロックの内側から呼ぶ。今のファイルを 1 つ前の分として残し、空のファイルを開き直す。
    /// どこかで失敗したら、以後は書かない（ディスクを使い続けるよりよい）。
    private func rotate() {
        try? handle?.close()
        handle = nil
        writtenBytes = 0
        guard let url else { return }
        let fileManager = FileManager.default
        let rotated = ProcessLogService.rotatedLogFileURL(for: url)
        try? fileManager.removeItem(at: rotated)
        guard (try? fileManager.moveItem(at: url, to: rotated)) != nil,
              PrivateFiles.createFile(at: url, fileManager: fileManager),
              let reopened = try? FileHandle(forWritingTo: url) else { return }
        handle = reopened
        let notice = Data(ProcessLogService.rotationNotice(rotatedFileName: rotated.lastPathComponent).utf8)
        if (try? reopened.write(contentsOf: notice)) != nil {
            writtenBytes = notice.count
        }
    }
}

/// 読み取った出力を文字にして溜め、メインスレッドにまとめて渡す。
///
/// 読み取りのたびにメインスレッドへ処理を予約すると、出力がメインスレッドより速いとき、予約が
/// 中のデータごと際限なく溜まる（毎秒 2 MB の出力で、メモリが毎秒 200 MB ずつ増えた）。ここで溜め、
/// 予約は同時に 1 つまでにする。溜める量も画面のログの上限までにし、追いつかない分は古い行から捨てる
/// （ファイルには `LogFileWriter` が全部書く）。
nonisolated final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var decoder = UTF8ChunkDecoder()
    private var text = ""
    private var isScheduled = false

    /// 溜める。true が返ったら、呼び出し側がメインスレッドへの受け渡しを 1 つ予約する。
    func append(_ data: Data) -> Bool {
        lock.withLock {
            text = ProcessLogService.append(decoder.decode(data), to: text)
            guard !isScheduled else { return false }
            isScheduled = true
            return true
        }
    }

    /// 溜まった分を受け取る。この後に届いた分は、次の予約で渡す。
    func take() -> String {
        lock.withLock {
            defer {
                text = ""
                isScheduled = false
            }
            return text
        }
    }
}

@MainActor
final class ProcessManager: NSObject, ObservableObject {
    /// どこで使われるか。プレビューでは何も起動しない。テストではログを一時フォルダに書き、通知を出さない。
    enum Runtime {
        case app
        case preview
        case testing(logDirectory: URL, maxLogFileBytes: Int = ProcessLogService.maxLogFileBytes)
    }

    /// 画面に出すログ。届くたびに描き直さないよう、状態とは別の `ObservableObject` に分けてある。
    let logs: LogStore
    @Published var selectedLogAppID: UUID?
    @Published var statusTextByAppID: [UUID: String] = [:]
    @Published var detectedURLByAppID: [UUID: String] = [:]
    @Published var launchAlert: AppLaunchAlertInfo?

    private var runs: [UUID: RunningProcess] = [:]
    /// アプリごとの直前の実行の終わり方。エージェントに状態を返すときに使う（`ProcessRunOutcome`）。
    /// 画面は `statusTextByAppID` を見るので、ここは `@Published` にしない（描き直しを増やさない）。
    private(set) var lastOutcomeByAppID: [UUID: ProcessRunOutcome] = [:]
    /// アプリごとの最後の実行を始めた時刻。ログは起動のたびに空になるので、エージェントのログの
    /// カーソル（`LogTail.Cursor`）が同じ実行のものかを、これで確かめる。
    private var runStartDates: [UUID: Date] = [:]
    /// アプリごとに、最後にログから見つけた URL のポート。起動し直しても残す。エージェントが起動する前に、
    /// そのポートがほかのプロセスに使われていないかを確かめるのに使う（`AgentPortConflict`）。
    private(set) var lastDetectedPortByAppID: [UUID: Int] = [:]
    private var appNamesByID: [UUID: String] = [:]
    /// あると分かったログファイル。描画のたびにディスクを見に行かないため。
    private var knownLogFiles: [UUID: URL] = [:]
    private var terminationObserver: NSObjectProtocol?
    // AppPlanter が SIGTERM を送ったプロセス。終了コードが 0 以外でもクラッシュ扱いにしない。
    // app.id ではなく Process 単位で持つのは、停止直後に再起動した新しいプロセスと混ざらないようにするため。
    private var stopRequestedProcesses: Set<ObjectIdentifier> = []
    /// 作業フォルダへのアクセスを確かめたプロセス。案内は 1 回の起動につき 1 度だけ。
    private var folderCheckedProcesses: Set<ObjectIdentifier> = []
    /// macOS の保護で作業フォルダを読めないと分かったとき。
    var onFolderAccessBlocked: ((DevApp) -> Void)?

    // ~/.appplanter/logs/ ディレクトリ（初回アクセス時に作成）
    private static let appLogDirectory: URL = {
        let dir = PrivateFiles.rootDirectory.appendingPathComponent("logs", isDirectory: true)
        do {
            // ログには開発サーバーの出力がそのまま入る。本人だけが読めるようにする（`PrivateFiles`）。
            try PrivateFiles.prepareDirectory(dir)
        } catch {
            print("[AppPlanter] Failed to create log directory: \(error.localizedDescription)")
        }
        return dir
    }()

    // ユーザーのシェル環境変数 — バックグラウンドで解決してキャッシュ
    private var resolvedEnvironment: [String: String]?
    private let runtime: Runtime

    override convenience init() {
        self.init(runtime: .app)
    }

    /// プレビューでは通知要求・ログインシェル取得・実ログ参照を行わない。
    /// テストでは起動はするが、通知とログインシェルの取得は行わず、ログは指定のフォルダに書く。
    init(runtime: Runtime, logs: LogStore? = nil) {
        self.runtime = runtime
        self.logs = logs ?? LogStore()
        super.init()
        guard case .app = runtime else { return }

        UNUserNotificationCenter.current().delegate = self
        Task { await requestNotificationPermissionIfNeeded() }

        // アプリ起動直後にバックグラウンドでシェル環境変数を取得する
        Task.detached(priority: .userInitiated) { [weak self] in
            let env = ProcessExecutionController.fetchShellEnvironment()
            guard let self else { return }
            await MainActor.run { self.resolvedEnvironment = env }
        }

        // アプリ終了時に全プロセスを停止する
        // block 形式の addObserver は戻り値を保持しないと即座に解除されるため変数に保存する
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.terminateAll() }
        }
    }

    private func shellEnvironment() -> [String: String] {
        resolvedEnvironment ?? ProcessInfo.processInfo.environment
    }

    private var canLaunch: Bool {
        if case .preview = runtime { return false }
        return true
    }

    private var sendsNotifications: Bool {
        if case .app = runtime { return true }
        return false
    }

    private var logDirectory: URL? {
        switch runtime {
        case .app: return Self.appLogDirectory
        case .preview: return nil
        case .testing(let directory, _): return directory
        }
    }

    private var maxLogFileBytes: Int {
        if case .testing(_, let limit) = runtime { return limit }
        return ProcessLogService.maxLogFileBytes
    }

    // MARK: - Public API

    func terminateAll() {
        for run in runs.values where run.isRunning {
            stopRequestedProcesses.insert(ObjectIdentifier(run.process))
            kill(-run.process.processIdentifier, SIGTERM)
        }
    }

    func start(app: DevApp) {
        guard canLaunch else { return }
        guard !isRunning(app: app) else { return }
        // 前回のプロセスは終わっているが、後片付けがまだ届いていない。ここで片付けておけば、
        // 後から届く古い後片付けは自分の分（もう閉じたもの）にしか触れない。
        if let previous = runs.removeValue(forKey: app.id) {
            previous.closeOutput()
        }

        if let errorMessage = validateBeforeLaunch(app: app) {
            statusTextByAppID[app.id] = "Validation failed"
            selectedLogAppID = app.id
            appNamesByID[app.id] = app.name
            clearLog(for: app)
            appendSystemLogLine("Validation failed", for: app.id)
            appendSystemLogLine("Directory: \(app.workingDirectory)", for: app.id)
            appendSystemLogLine("Command: \(app.shellCommand)", for: app.id)
            appendSystemLogLine("Error: \(errorMessage)", for: app.id)
            launchAlert = AppLaunchAlertInfo(title: String(localized: "Cannot Launch"), message: "\(app.name)\n\n\(errorMessage)")
            lastOutcomeByAppID[app.id] = .failedToStart(message: errorMessage)
            return
        }

        let launch = ProcessExecutionController.makeProcess(for: app, environment: shellEnvironment())
        let process = launch.process
        let pipe = launch.pipe
        let run = RunningProcess(process: process, pipe: pipe, logFile: openLogFile(for: app))

        // run はパイプを持ち、パイプはこのハンドラを持つので、ここでは弱く参照する（循環参照を避ける）。
        // ここは裏のスレッド。ファイルへの書き込みはここで済ませ、メインスレッドには文字だけを渡す。
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak run] handle in
            let data = handle.availableData
            guard !data.isEmpty, let run else { return }
            // ファイルには届いたバイトをそのまま書く（文字に直したものを書き戻さない）。
            run.logFile.write(data)
            // 受け渡しの予約がすでにあれば、溜めるだけでよい。
            guard run.output.append(data) else { return }

            // 読み取った分は、終了の後片付けの後に届いても出す（落ちる直前のエラーなど）。
            Task { @MainActor [weak self] in
                guard let self else { return }
                let text = run.output.take()
                // 起動し直した後に古いプロセスから届いた出力だけは、新しいログに混ぜない。
                if let current = self.runs[app.id], current !== run { return }
                self.logs.append(text, for: app.id)
                self.detectURLIfNeeded(in: text, for: app)
                if FolderAccess.suggestsBlocking(in: text) {
                    self.checkFolderAccess(for: app, processID: ObjectIdentifier(run.process))
                }
                if self.selectedLogAppID == nil { self.selectedLogAppID = app.id }
            }
        }

        process.terminationHandler = { [weak self, weak run] p in
            let code = p.terminationStatus
            let processID = ObjectIdentifier(p)
            Task { @MainActor [weak self, weak run] in
                guard let self else { return }
                let stopRequested = self.stopRequestedProcesses.remove(processID) != nil
                self.folderCheckedProcesses.remove(processID)
                // 片付けるのは、このプロセス自身のパイプとログファイルだけ。
                defer { run?.closeOutput() }
                // すでに起動し直していれば、アプリの状態は新しいプロセスのもの。触らない。
                guard let run, self.runs[app.id] === run else { return }
                let outcome = ProcessExitClassifier.classify(exitCode: code, stopRequested: stopRequested)
                self.lastOutcomeByAppID[app.id] = ProcessRunOutcome(outcome)
                switch outcome {
                case .stopped:
                    self.statusTextByAppID[app.id] = "Stopped"
                    if code != 0 {
                        self.appendSystemLogLine("Stopped (exit code \(code))", for: app.id)
                    }
                case .crashed:
                    self.checkFolderAccess(for: app, processID: processID)
                    self.statusTextByAppID[app.id] = "Exited with code \(code)"
                    self.appendLog("\nProcess exited with code \(code)\n", for: app.id)
                    if self.sendsNotifications, UserDefaults.standard.object(forKey: "notifyOnCrash") as? Bool ?? true {
                        Task {
                            await AppNotificationService.sendIfAuthorized(
                                title: String(format: String(localized: "%@ crashed"), app.name),
                                body: String(format: String(localized: "Exit code: %d"), code)
                            )
                        }
                    }
                }
                self.runs[app.id] = nil
            }
        }

        do {
            clearLog(for: app)
            detectedURLByAppID[app.id] = nil
            lastOutcomeByAppID[app.id] = nil
            runStartDates[app.id] = Date()
            // 状態とログを先に用意しておく。起動の直後に届く出力が、照合（runs[app.id] === run）で弾かれないように。
            runs[app.id] = run

            try process.run()

            // zsh を独自のプロセスグループに移動する。
            // これにより kill(-pid, SIGTERM) で zsh とその子プロセス全体を停止できる。
            setpgid(process.processIdentifier, process.processIdentifier)

            appNamesByID[app.id] = app.name
            statusTextByAppID[app.id] = "Running"
            selectedLogAppID = app.id

            appendSystemLogLine("Started: \(app.name)", for: app.id)
            appendSystemLogLine("Directory: \(app.workingDirectory)", for: app.id)
            appendSystemLogLine("Command: \(app.shellCommand)", for: app.id)
            appendSystemLogLine("", for: app.id)

            if sendsNotifications, UserDefaults.standard.object(forKey: "notifyOnStart") as? Bool ?? true {
                Task {
                    await AppNotificationService.sendIfAuthorized(
                        title: String(format: String(localized: "%@ started"), app.name),
                        // コマンドには秘密が入りうる。通知センターに残り、ロック画面にも出るので、フォルダだけを見せる。
                        body: (app.workingDirectory as NSString).abbreviatingWithTildeInPath
                    )
                }
            }
        } catch {
            statusTextByAppID[app.id] = "Start failed: \(error.localizedDescription)"
            selectedLogAppID = app.id
            appNamesByID[app.id] = app.name
            appendSystemLogLine("Start failed", for: app.id)
            appendSystemLogLine("Error: \(error.localizedDescription)", for: app.id)
            runs[app.id] = nil
            run.closeOutput()
            lastOutcomeByAppID[app.id] = .failedToStart(message: error.localizedDescription)
            launchAlert = AppLaunchAlertInfo(title: String(localized: "Launch Failed"), message: "\(app.name)\n\n\(error.localizedDescription)")
        }
    }

    func stop(app: DevApp) {
        guard let run = runs[app.id] else { return }

        if run.isRunning {
            appendSystemLogLine("", for: app.id)
            appendSystemLogLine("Stopping process...", for: app.id)
            selectedLogAppID = app.id
            stopRequestedProcesses.insert(ObjectIdentifier(run.process))
            kill(-run.process.processIdentifier, SIGTERM)
        } else {
            runs[app.id] = nil
            run.closeOutput()
            statusTextByAppID[app.id] = "Stopped"
            lastOutcomeByAppID[app.id] = .stopped
        }
    }

    /// 最後の実行を始めた時刻。この起動の間に一度も起動していなければ nil。
    func runStartDate(for app: DevApp) -> Date? {
        runStartDates[app.id]
    }

    func isRunning(app: DevApp) -> Bool {
        runs[app.id]?.isRunning == true
    }

    /// AppPlanter が起動したプロセスの PID。プロセスグループのリーダーでもあるので、
    /// ポート一覧の持ち主判定に使う。停止済みなら nil。
    func launchedProcessID(for app: DevApp) -> Int? {
        guard let run = runs[app.id], run.isRunning else { return nil }
        return Int(run.process.processIdentifier)
    }

    func runningAppNames() -> [String] {
        runs.compactMap { id, run in run.isRunning ? appNamesByID[id] : nil }.sorted()
    }

    func statusText(for app: DevApp) -> String { statusTextByAppID[app.id] ?? "Stopped" }

    /// - Parameter preferredHost: 有効にしているアプリのドメイン。localhost の URL ならホスト部分を
    ///   これに差し替える（ポートとパスはそのまま）。差し替えられない URL は元のまま返す。
    /// - Parameter httpsPort: HTTPS で開けるときの待ち受けポート。指定があれば https の URL にする。
    func resolvedURL(for app: DevApp, preferredHost: String? = nil, httpsPort: UInt16? = nil) -> String? {
        let resolved: String
        if let detected = detectedURLByAppID[app.id], !detected.isEmpty {
            resolved = detected
        } else if let configured = app.localURL, !configured.isEmpty {
            resolved = configured
        } else if let preferredHost, let httpsPort {
            // URL がまだ分からなくても、HTTPS のドメインは決まっている。
            return LocalURLRewriter.secureURL(hostname: preferredHost, port: httpsPort)
        } else {
            return nil
        }
        guard let preferredHost else { return resolved }
        if let httpsPort, let secure = LocalURLRewriter.secureURL(from: resolved, hostname: preferredHost, port: httpsPort) {
            return secure
        }
        return LocalURLRewriter.rewrite(resolved, toHost: preferredHost) ?? resolved
    }

    func openLocalURL(for app: DevApp, preferredHost: String? = nil, httpsPort: UInt16? = nil, onError: ((String) -> Void)? = nil) {
        guard let resolved = resolvedURL(for: app, preferredHost: preferredHost, httpsPort: httpsPort) else {
            onError?(String(localized: "No URL configured."))
            return
        }
        guard let url = URL(string: resolved) else {
            onError?(String(format: String(localized: "Invalid URL format.\n%@"), resolved))
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "http" || scheme == "https" else {
            onError?(String(format: String(localized: "Only http:// or https:// URLs can be opened.\n%@"), resolved))
            return
        }
        if !NSWorkspace.shared.open(url) {
            onError?(String(format: String(localized: "Could not open URL.\n%@"), resolved))
        }
    }

    func revealInFinder(for app: DevApp) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.workingDirectory)])
    }

    func openInTerminal(for app: DevApp, terminalPath: String? = nil, onError: ((String) -> Void)? = nil) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        if let path = terminalPath {
            process.arguments = ["-a", path, app.workingDirectory]
        } else {
            process.arguments = ["-a", "Terminal", app.workingDirectory]
        }
        do {
            try process.run()
        } catch {
            onError?(error.localizedDescription)
        }
    }

    func selectLog(for app: DevApp) { selectedLogAppID = app.id }

    func selectedLogAppName() -> String? {
        guard let id = selectedLogAppID else { return nil }
        return appNamesByID[id]
    }

    func selectedDetectedURL() -> String? {
        guard let id = selectedLogAppID else { return nil }
        return detectedURLByAppID[id]
    }

    func clearLog(for app: DevApp) { logs.clear(app.id) }

    func clearSelectedLog() {
        guard let id = selectedLogAppID else { return }
        logs.clear(id)
    }

    /// ログファイルがあればその場所。一度あると分かったものは覚えておき、描画のたびにディスクを見ない。
    /// ログファイルがあるはずの場所。まだ無くても返す（エージェントに場所を伝えるため）。
    func expectedLogFileURL(for app: DevApp) -> URL? {
        logDirectory?.appendingPathComponent(logFileName(for: app.name))
    }

    func logFileURL(for app: DevApp) -> URL? {
        guard let logDirectory else { return nil }
        let fileURL = logDirectory.appendingPathComponent(logFileName(for: app.name))
        if knownLogFiles[app.id] == fileURL { return fileURL }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        knownLogFiles[app.id] = fileURL
        return fileURL
    }

    func revealLogFileInFinder(for app: DevApp) {
        guard let url = logFileURL(for: app) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Private: Log file

    private func logFileName(for appName: String) -> String {
        ProcessLogService.logFileName(for: appName)
    }

    /// 起動のたびにログファイルを空にして開く。前の起動で残った 1 つ前の分（`.log.1`）も消す。
    /// 開けなければ知らせて、ファイル無しで続ける。
    private func openLogFile(for app: DevApp) -> LogFileWriter {
        guard let logDirectory else { return LogFileWriter(handle: nil, url: nil) }
        let fileURL = logDirectory.appendingPathComponent(logFileName(for: app.name))
        try? FileManager.default.removeItem(at: ProcessLogService.rotatedLogFileURL(for: fileURL))
        PrivateFiles.createFile(at: fileURL)
        do {
            let handle = try FileHandle(forWritingTo: fileURL)
            knownLogFiles[app.id] = fileURL
            return LogFileWriter(handle: handle, url: fileURL, maxBytes: maxLogFileBytes)
        } catch {
            launchAlert = AppLaunchAlertInfo(
                title: String(localized: "Could not open log file"),
                message: "\(app.name)\n\n\(error.localizedDescription)"
            )
            return LogFileWriter(handle: nil, url: nil)
        }
    }

    // MARK: - Private: Log append

    /// AppPlanter 自身が書く行（起動・停止の記録など）。画面とファイルの両方に出す。
    private func appendLog(_ text: String, for appID: UUID) {
        logs.append(text, for: appID)
        runs[appID]?.logFile.write(Data(text.utf8))
    }

    private func appendSystemLogLine(_ line: String, for appID: UUID) {
        appendLog(ProcessLogService.systemLine(line), for: appID)
    }

    // MARK: - Private: Notifications

    // メインウィンドウが表示されたタイミングで呼ぶ。
    // ウィンドウが開いている = アプリがアクティブ = ダイアログが確実に表示できる。
    func requestNotificationPermissionIfNeeded() async {
        await AppNotificationService.requestPermissionIfNeeded()
    }

    // MARK: - Private: Validation

    private func validateBeforeLaunch(app: DevApp) -> String? {
        let dir = app.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        let cmd = app.shellCommand.trimmingCharacters(in: .whitespacesAndNewlines)

        if dir.isEmpty { return String(localized: "Working directory is empty.") }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDir) else {
            return String(format: String(localized: "Working directory does not exist.\n%@"), dir)
        }
        guard isDir.boolValue else {
            return String(format: String(localized: "The specified working directory is not a folder.\n%@"), dir)
        }
        if cmd.isEmpty { return String(localized: "Shell command is empty.") }

        if let localURL = app.localURL,
           !localURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           URL(string: localURL) == nil {
            return String(format: String(localized: "Invalid Local URL format.\n%@"), localURL)
        }
        return nil
    }

    // MARK: - Private: Folder access

    /// 起動前には確かめない。未回答だと確認の表示中ずっと待つことになり、コマンド自身の確認と重なるため。
    private func checkFolderAccess(for app: DevApp, processID: ObjectIdentifier) {
        guard folderCheckedProcesses.insert(processID).inserted else { return }
        let path = app.workingDirectory
        Task {
            let status = await Task.detached { FolderAccess.status(of: path) }.value
            guard status == .blockedByPrivacy else { return }
            appendSystemLogLine("[AppPlanter] macOS blocked access to: \(path)", for: app.id)
            onFolderAccessBlocked?(app)
        }
    }

    // MARK: - Private: URL detection

    private func detectURLIfNeeded(in text: String, for app: DevApp) {
        guard detectedURLByAppID[app.id] == nil else { return }
        guard let normalized = LocalURLDetector.firstURL(in: text) else { return }
        detectedURLByAppID[app.id] = normalized
        if let port = PortOwnerMatcher.port(fromURLString: normalized) { lastDetectedPortByAppID[app.id] = port }
        appendSystemLogLine("[AppPlanter] Detected URL: \(normalized)", for: app.id)
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension ProcessManager: UNUserNotificationCenterDelegate {
    // フォアグラウンド時にも通知を表示する
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    // 通知をクリックしたときにメインウィンドウを前面に出す
    // （LSUIElement = YES アプリで新規インスタンスが起動するのを防ぐため
    //   AppDelegate の2重起動チェックと組み合わせて使う）
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first(where: { $0.identifier?.rawValue == "main" })?.makeKeyAndOrderFront(nil)
        }
        completionHandler()
    }
}
