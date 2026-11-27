import Foundation
import Combine
import ServiceManagement

/// 権限ヘルパー（LaunchDaemon）の登録状態。SMAppService の薄い包み。
///
/// 登録すると、利用者はシステム設定 > 一般 > ログイン項目と機能拡張 で一度だけ承認する。
/// 承認後は、hosts の切り替えでパスワードを求められない。
nonisolated enum HostsHelperRegistration {

    enum Status: Equatable {
        /// 未登録。
        case notRegistered
        /// 登録済みで、システム設定での承認待ち。
        case requiresApproval
        case enabled
        /// アプリ内に launchd plist が見つからない（ビルドの不備）。
        case notFound
    }

    static var service: SMAppService {
        SMAppService.daemon(plistName: HostsHelperConstants.plistName)
    }

    static func status() -> Status {
        switch service.status {
        case .notRegistered: return .notRegistered
        case .requiresApproval: return .requiresApproval
        case .enabled: return .enabled
        // 一度も register() していないデーモンでも .notFound が返る。
        // 「同梱されていない」とは限らないので、plist が実際にあるかで見分ける。
        case .notFound: return isBundled ? .notRegistered : .notFound
        @unknown default: return isBundled ? .notRegistered : .notFound
        }
    }

    /// launchd plist がアプリに同梱されているか。
    static var isBundled: Bool {
        let url = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/LaunchDaemons", isDirectory: true)
            .appendingPathComponent(HostsHelperConstants.plistName)
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// 登録する。初回は承認待ち（`requiresApproval`）になるので、呼び出し側でシステム設定へ案内する。
    static func register() throws {
        try service.register()
    }

    static func unregister() async throws {
        try await service.unregister()
    }

    /// ログイン項目の設定画面を開く。ヘルパーの承認はここで行う。
    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// 動いているヘルパーが、このアプリと同じ版か。
nonisolated enum HostsHelperCompatibility: Equatable {
    case current
    /// 違う版。古いアプリの頃から動き続けているか、アプリを古い版に戻した。
    case mismatched(reported: Int)
    /// 登録されているのに応答が無い。
    ///
    /// 典型は、古いヘルパーが動いたままアプリを置き換えた場合。動いているプロセスのバイナリが
    /// ディスク上で入れ替わるので、アプリはその署名を確かめられず、応答を受け取れない
    /// （XPC が "forbidden due to code signing requirement" で拒否する）。登録し直せば、
    /// launchd が古いプロセスを止め、今のアプリのバイナリから起動する。
    case unreachable
    /// まだ問い合わせていない。
    case unknown

    static func check(reported: Int?, expected: Int = HostsHelperConstants.protocolVersion) -> Self {
        guard let reported else { return .unreachable }
        return reported == expected ? .current : .mismatched(reported: reported)
    }

    /// 入れ替えを案内するか。どちらも、そのままでは書き込みが必ず失敗する。
    var needsUpdate: Bool {
        switch self {
        case .mismatched, .unreachable: true
        case .current, .unknown: false
        }
    }
}

/// ヘルパーの状態を画面に出すための観測可能な入れ物。
@MainActor
final class HostsHelperManager: ObservableObject {
    @Published private(set) var status: HostsHelperRegistration.Status
    @Published private(set) var compatibility = HostsHelperCompatibility.unknown
    @Published var lastErrorMessage: String?

    /// 古い問い合わせの結果で、新しい結果を上書きしないための番号。
    private var generation = 0

    init() {
        status = HostsHelperRegistration.status()
    }

    /// 登録の状態をその場で読み直し、使えるなら版も確かめる（版の結果だけ後から届く）。
    ///
    /// 登録の状態は同期で更新すること。`install`・`uninstall`・`update` と「元に戻す」は、
    /// 呼んだ直後の `status` で成否を判断する。ここを非同期にすると、解除に成功しても
    /// 古い `.enabled` を見て失敗と扱ってしまう（実機で起きた）。
    func refresh() {
        let current = readStatus()
        guard status == .enabled else { return }
        Task { await checkCompatibility(generation: current) }
    }

    /// `refresh` と同じだが、版を確かめ終わるまで待つ。
    func refreshAndCheck() async {
        let current = readStatus()
        guard status == .enabled else { return }
        await checkCompatibility(generation: current)
    }

    /// 登録の状態を読み、問い合わせの番号を進める。使えない間は版を「未確認」に戻す。
    private func readStatus() -> Int {
        status = HostsHelperRegistration.status()
        generation += 1
        if status != .enabled { compatibility = .unknown }
        return generation
    }

    private func checkCompatibility(generation current: Int) async {
        let reported = await PrivilegedHostsBackend.reportedProtocolVersion()
        guard current == generation else { return }
        compatibility = HostsHelperCompatibility.check(reported: reported)
    }

    /// 違う版のヘルパーを入れ替える。登録を解除すると launchd が古いプロセスを止め、
    /// 登録し直すとアプリ内の今のバイナリが使われる。承認を求められたらシステム設定を開く。
    func update() async {
        await uninstall()
        guard status != .enabled else { return }
        install()
    }

    /// 登録し、承認待ちならシステム設定を開く。
    func install() {
        // 既に登録済みで承認待ちの場合も register() はエラーを返す。状態を見て案内する。
        do {
            try HostsHelperRegistration.register()
            recordOutcome(nil)
        } catch {
            recordOutcome(error)
        }
        if status == .requiresApproval {
            HostsHelperRegistration.openSystemSettings()
        }
    }

    /// 登録を解除する。hosts の区画はそのまま残るので、先に「すべて解除」を済ませてもらう。
    func uninstall() async {
        do {
            try await HostsHelperRegistration.unregister()
            recordOutcome(nil)
        } catch {
            recordOutcome(error)
        }
    }

    /// 登録・解除の結果をエラー表示に反映し、状態を読み直す。
    private func recordOutcome(_ error: Error?) {
        lastErrorMessage = error?.localizedDescription
        refresh()
    }
}
