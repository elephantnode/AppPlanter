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

/// ヘルパーの状態を画面に出すための観測可能な入れ物。
@MainActor
final class HostsHelperManager: ObservableObject {
    @Published private(set) var status: HostsHelperRegistration.Status
    @Published var lastErrorMessage: String?

    init() {
        status = HostsHelperRegistration.status()
    }

    func refresh() {
        status = HostsHelperRegistration.status()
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
