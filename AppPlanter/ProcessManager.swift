import Foundation
import AppKit
import Combine
import UserNotifications

struct AppLaunchAlertInfo: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

@MainActor
final class ProcessManager: NSObject, ObservableObject {
    @Published var logsByAppID: [UUID: String] = [:]
    @Published var selectedLogAppID: UUID?
    @Published var statusTextByAppID: [UUID: String] = [:]
    @Published var detectedURLByAppID: [UUID: String] = [:]
    @Published var launchAlert: AppLaunchAlertInfo?

    private var runningProcesses: [UUID: Process] = [:]
    private var outputPipes: [UUID: Pipe] = [:]
    private var appNamesByID: [UUID: String] = [:]
    private var logFileHandles: [UUID: FileHandle] = [:]
    private var terminationObserver: NSObjectProtocol?
    // AppPlanter が SIGTERM を送ったプロセス。終了コードが 0 以外でもクラッシュ扱いにしない。
    // app.id ではなく Process 単位で持つのは、停止直後に再起動した新しいプロセスと混ざらないようにするため。
    private var stopRequestedProcesses: Set<ObjectIdentifier> = []
    /// 作業フォルダへのアクセスを確かめたプロセス。案内は 1 回の起動につき 1 度だけ。
    private var folderCheckedProcesses: Set<ObjectIdentifier> = []
    /// macOS の保護で作業フォルダを読めないと分かったとき。
    var onFolderAccessBlocked: ((DevApp) -> Void)?

    // ~/.appplanter/logs/ ディレクトリ（初回アクセス時に作成）
    private static let logDirectory: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".appplanter/logs")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            print("[AppPlanter] Failed to create log directory: \(error.localizedDescription)")
        }
        return dir
    }()

    // ユーザーのシェル環境変数 — バックグラウンドで解決してキャッシュ
    private var resolvedEnvironment: [String: String]?
    private let preparesRuntime: Bool

    override convenience init() {
        self.init(preparesRuntime: true)
    }

    /// 表示検証では通知要求・ログインシェル取得・実ログ参照を行わない。
    init(preparesRuntime: Bool) {
        self.preparesRuntime = preparesRuntime
        super.init()
        guard preparesRuntime else { return }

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

    // MARK: - Public API

    func terminateAll() {
        for (_, process) in runningProcesses where process.isRunning {
            stopRequestedProcesses.insert(ObjectIdentifier(process))
            kill(-process.processIdentifier, SIGTERM)
        }
    }

    func start(app: DevApp) {
        guard preparesRuntime else { return }
        guard !isRunning(app: app) else { return }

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
            return
        }

        let launch = ProcessExecutionController.makeProcess(for: app, environment: shellEnvironment())
        let process = launch.process
        let pipe = launch.pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }

            Task { @MainActor [weak self, text] in
                guard let self else { return }
                self.appendLog(text, for: app.id)
                self.detectURLIfNeeded(in: text, for: app)
                if FolderAccess.suggestsBlocking(in: text), let running = self.runningProcesses[app.id] {
                    self.checkFolderAccess(for: app, processID: ObjectIdentifier(running))
                }
                if self.selectedLogAppID == nil { self.selectedLogAppID = app.id }
            }
        }

        process.terminationHandler = { [weak self] p in
            let code = p.terminationStatus
            let processID = ObjectIdentifier(p)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let stopRequested = self.stopRequestedProcesses.remove(processID) != nil
                switch ProcessExitClassifier.classify(exitCode: code, stopRequested: stopRequested) {
                case .stopped:
                    self.statusTextByAppID[app.id] = "Stopped"
                    if code != 0 {
                        self.appendSystemLogLine("Stopped (exit code \(code))", for: app.id)
                    }
                case .crashed:
                    self.checkFolderAccess(for: app, processID: processID)
                    self.statusTextByAppID[app.id] = "Exited with code \(code)"
                    let crashLine = "\nProcess exited with code \(code)\n"
                    self.logsByAppID[app.id, default: ""] += crashLine
                    if let data = crashLine.data(using: .utf8) {
                        self.logFileHandles[app.id]?.write(data)
                    }
                    if UserDefaults.standard.object(forKey: "notifyOnCrash") as? Bool ?? true {
                        Task {
                            await AppNotificationService.sendIfAuthorized(
                                title: String(format: String(localized: "%@ crashed"), app.name),
                                body: String(format: String(localized: "Exit code: %d"), code)
                            )
                        }
                    }
                }
                self.closeLogFile(for: app.id)
                self.runningProcesses[app.id] = nil
                self.outputPipes[app.id]?.fileHandleForReading.readabilityHandler = nil
                self.outputPipes[app.id] = nil
                self.folderCheckedProcesses.remove(processID)
            }
        }

        do {
            clearLog(for: app)
            detectedURLByAppID[app.id] = nil
            openLogFile(for: app)

            try process.run()

            // zsh を独自のプロセスグループに移動する。
            // これにより kill(-pid, SIGTERM) で zsh とその子プロセス全体を停止できる。
            setpgid(process.processIdentifier, process.processIdentifier)

            runningProcesses[app.id] = process
            outputPipes[app.id] = pipe
            appNamesByID[app.id] = app.name
            statusTextByAppID[app.id] = "Running"
            selectedLogAppID = app.id

            appendSystemLogLine("Started: \(app.name)", for: app.id)
            appendSystemLogLine("Directory: \(app.workingDirectory)", for: app.id)
            appendSystemLogLine("Command: \(app.shellCommand)", for: app.id)
            appendSystemLogLine("", for: app.id)

            if UserDefaults.standard.object(forKey: "notifyOnStart") as? Bool ?? true {
                Task {
                    await AppNotificationService.sendIfAuthorized(
                        title: String(format: String(localized: "%@ started"), app.name),
                        body: app.shellCommand
                    )
                }
            }
        } catch {
            statusTextByAppID[app.id] = "Start failed: \(error.localizedDescription)"
            selectedLogAppID = app.id
            appNamesByID[app.id] = app.name
            appendSystemLogLine("Start failed", for: app.id)
            appendSystemLogLine("Error: \(error.localizedDescription)", for: app.id)
            closeLogFile(for: app.id)
            launchAlert = AppLaunchAlertInfo(title: String(localized: "Launch Failed"), message: "\(app.name)\n\n\(error.localizedDescription)")
        }
    }

    func stop(app: DevApp) {
        guard let process = runningProcesses[app.id] else { return }

        if process.isRunning {
            appendSystemLogLine("", for: app.id)
            appendSystemLogLine("Stopping process...", for: app.id)
            selectedLogAppID = app.id
            stopRequestedProcesses.insert(ObjectIdentifier(process))
            kill(-process.processIdentifier, SIGTERM)
        } else {
            closeLogFile(for: app.id)
            runningProcesses[app.id] = nil
            outputPipes[app.id]?.fileHandleForReading.readabilityHandler = nil
            outputPipes[app.id] = nil
            statusTextByAppID[app.id] = "Stopped"
        }
    }

    func isRunning(app: DevApp) -> Bool {
        runningProcesses[app.id]?.isRunning == true
    }

    /// AppPlanter が起動したプロセスの PID。プロセスグループのリーダーでもあるので、
    /// ポート一覧の持ち主判定に使う。停止済みなら nil。
    func launchedProcessID(for app: DevApp) -> Int? {
        guard let process = runningProcesses[app.id], process.isRunning else { return nil }
        return Int(process.processIdentifier)
    }

    func runningAppNames() -> [String] {
        runningProcesses.compactMap { id, p in p.isRunning ? appNamesByID[id] : nil }.sorted()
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

    func selectedLogText() -> String {
        guard let id = selectedLogAppID else { return "" }
        return logsByAppID[id] ?? ""
    }

    func selectedLogAppName() -> String? {
        guard let id = selectedLogAppID else { return nil }
        return appNamesByID[id]
    }

    func selectedDetectedURL() -> String? {
        guard let id = selectedLogAppID else { return nil }
        return detectedURLByAppID[id]
    }

    func clearLog(for app: DevApp) { logsByAppID[app.id] = "" }

    func clearSelectedLog() {
        guard let id = selectedLogAppID else { return }
        logsByAppID[id] = ""
    }

    func logFileURL(for app: DevApp) -> URL? {
        guard preparesRuntime else { return nil }
        let fileURL = Self.logDirectory.appendingPathComponent(logFileName(for: app.name))
        return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
    }

    func revealLogFileInFinder(for app: DevApp) {
        guard let url = logFileURL(for: app) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Private: Log file

    private func logFileName(for appName: String) -> String {
        ProcessLogService.logFileName(for: appName)
    }

    private func openLogFile(for app: DevApp) {
        let fileURL = Self.logDirectory.appendingPathComponent(logFileName(for: app.name))
        FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        do {
            logFileHandles[app.id] = try FileHandle(forWritingTo: fileURL)
        } catch {
            launchAlert = AppLaunchAlertInfo(
                title: String(localized: "Could not open log file"),
                message: "\(app.name)\n\n\(error.localizedDescription)"
            )
        }
    }

    private func closeLogFile(for appID: UUID) {
        do {
            try logFileHandles[appID]?.close()
        } catch {
            print("[AppPlanter] Failed to close log file: \(error.localizedDescription)")
        }
        logFileHandles[appID] = nil
    }

    // MARK: - Private: Log append

    private func appendLog(_ text: String, for appID: UUID) {
        let current = logsByAppID[appID, default: ""]
        logsByAppID[appID] = ProcessLogService.append(text, to: current)
        if let data = text.data(using: .utf8) {
            logFileHandles[appID]?.write(data)
        }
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
