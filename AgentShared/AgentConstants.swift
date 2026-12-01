import Foundation

/// AppPlanter 本体と、同梱するエージェント用のツール（`appplanter-agent`）で共有する定数。
///
/// `Shared/` は root で動く hosts ヘルパーにも入るので、エージェントのコードはこのフォルダに置く。
nonisolated enum AgentConstants {

    /// ソケットでやり取りする要求と応答の版。互いの版が違えば、何もせずにそのことを伝える。
    static let protocolVersion = 1

    static let teamIdentifier = "P4Q6T79UFJ"
    static let appBundleIdentifier = "com.elephantnode.AppPlanter"
    static let toolIdentifier = "com.elephantnode.AppPlanter.Agent"
    /// アプリの中でのツールの名前（`Contents/MacOS/` に置く）。
    static let toolExecutableName = "appplanter-agent"

    /// `~/.appplanter/agent`。持ち主だけが入れるフォルダ（0700）。
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".appplanter", isDirectory: true)
            .appendingPathComponent("agent", isDirectory: true)
    }

    /// アプリが待ち受けるソケット（0600）。
    static var socketURL: URL { directory.appendingPathComponent("control.sock") }

    /// ソケットにつないでよい相手のコード署名の要件。`HostsHelperConstants` と同じ作り方にする。
    ///
    /// リリースでは Developer ID で署名された、このチームのツールだけを受け付ける。開発中のビルドは
    /// Apple Development で署名されるので、チームと識別子だけで確かめる。
    static var toolRequirement: String {
        #if DEBUG
        developmentRequirement(identifier: toolIdentifier)
        #else
        developerIDRequirement(identifier: toolIdentifier)
        #endif
    }

    static func developmentRequirement(identifier: String) -> String {
        #"anchor apple generic and identifier "\#(identifier)" and certificate leaf[subject.OU] = "\#(teamIdentifier)""#
    }

    static func developerIDRequirement(identifier: String) -> String {
        #"anchor apple generic and identifier "\#(identifier)" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "\#(teamIdentifier)""#
    }
}
