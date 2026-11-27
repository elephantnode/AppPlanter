import Foundation
import Combine

/// エディタの左に並ぶ、アプリそのものへの操作。
nonisolated enum QuickSwitcherAction: String, CaseIterable, Hashable {
    case startAndOpen, start, openInBrowser, stop

    /// 左から右への並び。エディタに近いほど先に選ばれるので、「起動」を右に置く。起動中は同じ位置が「停止」になる。
    static func available(hasCommand: Bool, isRunning: Bool, hasURL: Bool) -> [QuickSwitcherAction] {
        if isRunning { return hasURL ? [.openInBrowser, .stop] : [.stop] }
        return hasCommand ? [.startAndOpen, .start] : []
    }

    /// プロジェクトのコマンドを実行する操作。フォルダが無ければ実行できない。
    var startsProcess: Bool { self == .start || self == .startAndOpen }
}

/// 操作の実体。コントローラーはプロセスやブラウザを直接知らず、これを通して使う。
struct QuickSwitcherRuntime {
    let actions: @MainActor (DevApp) -> [QuickSwitcherAction]
    let perform: @MainActor (QuickSwitcherAction, DevApp) -> Void
    /// 起動・停止・URL の検出などで、使える操作が変わり得るとき。
    let changes: AnyPublisher<Void, Never>
}
