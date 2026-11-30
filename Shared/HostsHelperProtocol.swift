import Foundation

/// 権限ヘルパー（/etc/hosts を書く LaunchDaemon）との約束事。アプリとヘルパーの両方でコンパイルする。
nonisolated enum HostsHelperConstants {
    static let label = "com.elephantnode.AppPlanter.HostsHelper"
    static let machServiceName = label
    /// アプリ内 `Contents/Library/LaunchDaemons/` に置く launchd plist の名前。
    static let plistName = "\(label).plist"

    /// ヘルパーとの約束事か、ヘルパーの振る舞いを変えたら上げる。アプリは書き込む前にこれを確かめ、
    /// 食い違えば何も書かずに入れ替えを案内する（`HostsHelperCompatibility`）。
    ///
    /// 2: 接続が途切れて 60 秒たったら終了するようにした。1 のヘルパーは終了しないので、アプリを
    ///    更新しても古いプロセスが root で動き続ける。上げておけば、それを見分けて入れ替えられる。
    /// 3: 標準ユーザーには、開発用に予約された名前（`.test` など）だけを書かせるようにした
    ///    （`HostsHelperPolicy.developmentSuffixes`）。2 のヘルパーは名前を確かめないので、入れ替えさせる。
    static let protocolVersion = 3

    /// 最後の接続が切れてから終了するまでの秒数。次の接続で launchd がアプリ内の今のバイナリから起動し直す。
    static let idleExitSeconds: Double = 60

    static let teamIdentifier = "P4Q6T79UFJ"
    static let appBundleIdentifier = "com.elephantnode.AppPlanter"
    static let helperIdentifier = label

    /// ヘルパーが受け入れる接続元。AppPlanter 本体（同じチームの署名）以外からの依頼は断る。
    /// root で動くヘルパーに任意のプロセスが話しかけられると、hosts を好きに書き換えられてしまう。
    static let clientRequirement = requirement(identifier: appBundleIdentifier)

    /// アプリが接続先として認めるヘルパー。同名の Mach サービスを騙る別プロセスに依頼を渡さないため。
    static let helperRequirement = requirement(identifier: helperIdentifier)

    /// 同じチームの署名なら、開発用（Apple Development）も満たす要件。Debug ビルドだけが使う。
    static func developmentRequirement(identifier: String) -> String {
        #"anchor apple generic and identifier "\#(identifier)" and certificate leaf[subject.OU] = "\#(teamIdentifier)""#
    }

    /// Developer ID の署名だけが満たす要件。配布版が使う。
    ///
    /// 開発用の署名のビルドは get-task-allow を持ち、同じユーザーのデバッガから中に入り込める。
    /// 配布版のヘルパーがそれを受け入れると、開発者の Mac に残ったビルドを踏み台に root で hosts を
    /// 書かせられる。OID は Developer ID の中間証明書（6.2.6）と、Developer ID Application の
    /// 証明書（6.1.13）。`codesign -dr -` で見える配布版の designated requirement と同じ条件。
    static func developerIDRequirement(identifier: String) -> String {
        #"anchor apple generic and identifier "\#(identifier)" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "\#(teamIdentifier)""#
    }

    private static func requirement(identifier: String) -> String {
        #if DEBUG
        developmentRequirement(identifier: identifier)
        #else
        developerIDRequirement(identifier: identifier)
        #endif
    }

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
