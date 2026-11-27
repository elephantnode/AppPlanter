import Foundation

/// 権限ヘルパー（/etc/hosts を書く LaunchDaemon）との約束事。アプリとヘルパーの両方でコンパイルする。
nonisolated enum HostsHelperConstants {
    static let label = "com.elephantnode.AppPlanter.HostsHelper"
    static let machServiceName = label
    /// アプリ内 `Contents/Library/LaunchDaemons/` に置く launchd plist の名前。
    static let plistName = "\(label).plist"

    /// 互換性のないプロトコル変更をしたら上げる。古いヘルパーが登録されたまま残っていると
    /// 新しいアプリと話が通じないため、アプリ側はこれを見て再登録を促す。
    static let protocolVersion = 1

    static let teamIdentifier = "P4Q6T79UFJ"
    static let appBundleIdentifier = "com.elephantnode.AppPlanter"
    static let helperIdentifier = label

    /// ヘルパーが受け入れる接続元。AppPlanter 本体（同じチームの署名）以外からの依頼は断る。
    /// root で動くヘルパーに任意のプロセスが話しかけられると、hosts を好きに書き換えられてしまう。
    static let clientRequirement =
        #"anchor apple generic and identifier "\#(appBundleIdentifier)" and certificate leaf[subject.OU] = "\#(teamIdentifier)""#

    /// アプリが接続先として認めるヘルパー。同名の Mach サービスを騙る別プロセスに依頼を渡さないため。
    static let helperRequirement =
        #"anchor apple generic and identifier "\#(helperIdentifier)" and certificate leaf[subject.OU] = "\#(teamIdentifier)""#

    /// 1 回の依頼で受け取る JSON の上限。件数の上限（`HostsFileUpdater.maxEntries`）より手前で弾く。
    static let maxRequestBytes = 512 * 1024
}

/// ヘルパーが公開する操作。意図的にこれだけに絞っている。
///
/// - ファイルパスやコマンドは受け取らない。書く先は /private/etc/hosts 固定で、
///   書く内容は AppPlanter の管理区画のエントリだけ。
/// - エントリは JSON（`[HostsEntry]`）で受け取り、ヘルパー側で全件を検証し直す。
@objc nonisolated protocol HostsHelperProtocol {
    /// 管理区画を差し替える。空の配列なら区画を取り除く。
    ///
    /// - Parameters:
    ///   - entriesJSON: `[HostsEntry]` の JSON。
    ///   - expectedDigest: アプリが判断に使った hosts のハッシュ。食い違えば書かない。
    ///   - reply: 0 は成功。それ以外は `HostsUpdateError` の raw value。
    func apply(entriesJSON: Data, expectedDigest: String, reply: @escaping (Int) -> Void)

    func protocolVersion(reply: @escaping (Int) -> Void)
}
