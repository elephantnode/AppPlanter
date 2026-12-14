import Foundation

/// 止める直前に、確かめたときと同じプロセスがまだ待ち受けているかを判定する（脅威モデル T12、SEC-09）。
///
/// 一覧を取ってから利用者が「停止」を押すまでの時間に上限は無い（Ports タブの確認、エージェントの依頼）。
/// その間に元のプロセスが終わって PID が再利用されると、古い PID に送る SIGTERM は無関係のプロセスに届く。
/// そこで SIGTERM の直前にも、SIGKILL の直前と同じく PID・ポート・プロセス名がそろって待ち受けているかを見る。
nonisolated enum ProcessStopCheck {

    static func isStillListening(_ target: PortInfo, in ports: [PortInfo]) -> Bool {
        ports.contains { $0.pid == target.pid && $0.port == target.port && $0.processName == target.processName }
    }
}
