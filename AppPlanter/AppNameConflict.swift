import Foundation

/// 登録済みのアプリと名前がぶつかるか。
///
/// ログファイルはアプリの名前から作る（`ProcessLogService.logFileName`）ので、同じ名前の 2 つのアプリは
/// 1 つのファイルに書き込み、起動のたびに相手のログを消してしまう。APFS は既定で大文字小文字と
/// Unicode の正規化を区別しないため、`MyApp` と `myapp`、`my app` と `my_app` も同じファイルになる。
nonisolated enum AppNameConflict {
    /// `name` とぶつかる登録済みのアプリ。`editing` は編集中のアプリで、自分自身とは比べない。
    /// 名前を変えずに保存するときは、以前からの重複があっても止めない（ほかの項目を直せなくなるため）。
    static func conflictingApp(for name: String, editing original: DevApp?, in apps: [DevApp]) -> DevApp? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let key = logFileKey(trimmed)
        if let original, logFileKey(original.name.trimmingCharacters(in: .whitespacesAndNewlines)) == key {
            return nil
        }
        return apps.first { $0.id != original?.id && logFileKey($0.name.trimmingCharacters(in: .whitespacesAndNewlines)) == key }
    }

    private static func logFileKey(_ name: String) -> String {
        ProcessLogService.logFileName(for: name).precomposedStringWithCanonicalMapping.lowercased()
    }
}
