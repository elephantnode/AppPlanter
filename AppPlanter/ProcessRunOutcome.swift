import Foundation

/// アプリの直前の実行がどう終わったか。`ProcessManager` が記録し、エージェントに状態を返すときに使う。
nonisolated enum ProcessRunOutcome: Equatable {
    /// 止める操作で終わった、または 0 で終わった。
    case stopped
    /// 止める操作をしていないのに 0 以外で終わった。
    case crashed(exitCode: Int32)
    /// 起動できなかった。
    case failedToStart(message: String)

    init(_ exit: ProcessExitClassifier.Outcome) {
        switch exit {
        case .stopped: self = .stopped
        case .crashed(let code): self = .crashed(exitCode: code)
        }
    }

    /// エージェントに返す状態。動いていればそれを優先し、止まっていれば直前の終わり方を返す。
    static func status(isRunning: Bool, last: ProcessRunOutcome?) -> AgentAppStatus {
        if isRunning { return AgentAppStatus(kind: .running) }
        switch last {
        case nil, .stopped?:
            return AgentAppStatus(kind: .stopped)
        case .crashed(let code)?:
            return AgentAppStatus(kind: .crashed, exitCode: code)
        case .failedToStart(let message)?:
            return AgentAppStatus(kind: .failedToStart, message: message)
        }
    }
}
