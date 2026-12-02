import Foundation

/// `~/.appplanter` の下に置くフォルダとファイルを、本人だけが読める権限で作る。
///
/// ログには開発サーバーの出力（DB の URL、トークン、ログイン用のリンクなど）が、バックアップには
/// 登録したコマンドがそのまま入る。既定の umask（022）のままだとフォルダは 0755、ファイルは 0644 になり、
/// macOS のホームフォルダは既定で他のユーザーも辿れるので、同じ Mac の別アカウントから読めてしまう。
/// 設定そのもの（UserDefaults の plist）は本人だけが読めるので、ここも合わせる。
nonisolated enum PrivateFiles {
    static let directoryPermissions: Int16 = 0o700
    static let filePermissions: Int16 = 0o600

    /// `~/.appplanter`。
    static var rootDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".appplanter", isDirectory: true)
    }

    /// フォルダを本人だけのものとして用意する。途中に作るフォルダも同じ権限にし、すでにあれば権限を直す。
    /// 親が `.appplanter` なら、それも直す（そこを閉じれば、下にある古いファイルも他人から辿れなくなる）。
    static func prepareDirectory(_ directory: URL, fileManager: FileManager = .default) throws {
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: directoryPermissions]
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: attributes)
        try fileManager.setAttributes(attributes, ofItemAtPath: directory.path)
        let parent = directory.deletingLastPathComponent()
        if parent.lastPathComponent == ".appplanter" {
            try fileManager.setAttributes(attributes, ofItemAtPath: parent.path)
        }
    }

    /// 空のファイルを本人だけが読める権限で作る。すでにあれば空にして、権限を直す。
    @discardableResult
    static func createFile(at url: URL, contents: Data? = nil, fileManager: FileManager = .default) -> Bool {
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: filePermissions]
        guard fileManager.createFile(atPath: url.path, contents: contents, attributes: attributes) else { return false }
        return (try? fileManager.setAttributes(attributes, ofItemAtPath: url.path)) != nil
    }

    /// 前のバージョンが 0755 で作った `~/.appplanter` と、その下のフォルダの権限を直す。起動時に 1 回呼ぶ。
    /// 無いものは作らない。直せなかったものは黙って残す（次に書くときにもう一度直す）。
    static func tightenExisting(root: URL = rootDirectory, fileManager: FileManager = .default) {
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: directoryPermissions]
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else { return }
        try? fileManager.setAttributes(attributes, ofItemAtPath: root.path)
        for name in ["logs", "backups", "https", "exports", "agent"] {
            let child = root.appendingPathComponent(name, isDirectory: true)
            if fileManager.fileExists(atPath: child.path, isDirectory: &isDirectory), isDirectory.boolValue {
                try? fileManager.setAttributes(attributes, ofItemAtPath: child.path)
            }
        }
    }
}
