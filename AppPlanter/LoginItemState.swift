import Foundation
import ServiceManagement

/// 「ログイン時に起動」（`SMAppService.mainApp`）の状態。
///
/// 登録に成功しても、システム設定の「バックグラウンドでの実行を許可」で AppPlanter が OFF だと、
/// macOS は承認待ち（`.requiresApproval`）として扱い、ログイン時に起動しない。以前は「有効」以外を
/// OFF として表示していたので、スイッチを入れても黙って OFF に戻り、理由も直し方も分からなかった。
nonisolated enum LoginItemState: Equatable {
    case off
    case on
    /// 登録したが、システム設定で利用者が許可するまで起動しない。
    case needsApproval

    init(_ status: SMAppService.Status) {
        switch status {
        case .enabled: self = .on
        case .requiresApproval: self = .needsApproval
        default: self = .off
        }
    }

    /// 登録済みか。承認待ちも含める（スイッチは ON に見せ、外すときは登録を解く）。
    var isRegistered: Bool { self != .off }
}
