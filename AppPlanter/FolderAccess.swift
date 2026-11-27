import Foundation

/// macOS の「ファイルとフォルダ」の保護で、作業フォルダを読めないかどうか。
///
/// 起動したコマンドのアクセスは、原則として親の AppPlanter のものとして扱われる。拒否されると
/// コマンドは「Operation not permitted」で失敗するだけなので、原因をこちらで確かめて案内する。
nonisolated enum FolderAccess {
    enum Status: Equatable {
        case readable
        /// プライバシーの保護で拒否された。
        case blockedByPrivacy
        /// フォルダが無い、所有者の権限が無いなど、別の理由で読めない。
        case unreadable
    }

    /// 設定アプリの「プライバシーとセキュリティ > ファイルとフォルダ」。
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_FilesAndFolders")!

    /// まだ許可も拒否もされていないと、答えるまで戻らない。メインスレッドで呼ばないこと。
    static func status(of path: String) -> Status {
        guard let directory = opendir(path) else { return status(forErrno: errno) }
        closedir(directory)
        return .readable
    }

    /// 通常の権限の不足は EACCES、プライバシーの保護による拒否は EPERM になる。
    static func status(forErrno code: Int32) -> Status {
        code == EPERM ? .blockedByPrivacy : .unreadable
    }

    /// 出力が拒否をうかがわせるか。確かめるきっかけにするだけで、これだけでは判断しない。
    static func suggestsBlocking(in output: String) -> Bool {
        let lowercased = output.lowercased()
        return lowercased.contains("operation not permitted") || lowercased.contains("eperm")
    }
}
