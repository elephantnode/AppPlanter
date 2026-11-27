import Foundation

/// ローカル URL 欄の検証。
///
/// 編集シートと URL スキーム経由の登録で同じルールを使うため、View から切り出してある。
/// `openLocalURL` が http/https しか開かない以上、入口でも同じ allowlist を守る。
enum LocalURLValidator {
    /// 妥当なら nil、そうでなければ表示用のエラーメッセージを返す。空文字は「未入力」で妥当。
    static func validationMessage(for rawValue: String) -> String? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else {
            return String(localized: "Invalid URL format")
        }
        guard scheme == "http" || scheme == "https" else {
            return String(format: String(localized: "Only http:// or https:// is allowed (entered: %@://)"), scheme)
        }
        return nil
    }
}
