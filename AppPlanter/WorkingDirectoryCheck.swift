import Darwin
import Foundation

/// 登録する作業ディレクトリが、今この Mac にあるフォルダか。
///
/// 無いフォルダを登録させない。起動できないだけでなく、`/tmp` のように誰でも書ける場所なら、
/// 後から別の人やアプリがそのフォルダを作り、登録済みのコマンドをその中身で走らせられるため。
/// URL の要求に限らず、どのシートでも追加・保存を止める（`AppNameConflict` と同じ扱い）。
nonisolated enum WorkingDirectoryCheck {
    enum Problem: Equatable {
        case notAbsolute
        case missing
        case notAFolder

        func message(for path: String) -> String {
            switch self {
            case .notAbsolute:
                String(format: String(localized: "The working directory must be an absolute path: %@"), path)
            case .missing:
                String(localized: "This folder does not exist. Choose a folder that is on this Mac.")
            case .notAFolder:
                String(localized: "This path is a file, not a folder.")
            }
        }
    }

    /// 止める理由。nil なら登録してよい。
    ///
    /// 編集で作業ディレクトリを変えていなければ確かめない。外付けのディスクを外している間なども、
    /// ほかの項目を直せるようにするため。
    /// `stat` を呼ぶので、ネットワーク上の場所で待たされないよう、メインスレッドの外で呼ぶ。
    static func problem(for path: String, editing original: DevApp?) -> Problem? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if let original, original.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed {
            return nil
        }
        return problem(for: trimmed)
    }

    /// 空の欄は別に「必須」として扱うので、ここでは問題にしない。
    static func problem(for path: String) -> Problem? {
        guard !path.isEmpty else { return nil }
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return .notAbsolute }

        var info = stat()
        guard stat(expanded, &info) == 0 else {
            // 無いと分かったときだけ止める。権限で確かめられないフォルダ（macOS のプライバシー保護など）は
            // 実際にはあることが多く、止めると正しい登録ができなくなる。
            return errno == ENOENT || errno == ENOTDIR ? .missing : nil
        }
        return info.st_mode & S_IFMT == S_IFDIR ? nil : .notAFolder
    }
}
