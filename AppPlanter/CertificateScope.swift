import Foundation

/// ローカル CA が署名してよい名前の範囲（X.509 の name constraints）。
///
/// CA の鍵が漏れても、ここに無い名前の証明書は macOS とブラウザに拒否される。
/// 範囲は CA 証明書に書き込むので、広げるには CA を作り直して信頼し直す必要がある。
///
/// name constraints の dNSName は「その名前と、その下位のすべての名前」を許す。
/// `staging.example.com` を許せば `a.staging.example.com` も含まれる。名前そのものだけに
/// 絞る手段は無いので、確認の画面には範囲をそのまま見せる（`describedScope`）。
nonisolated enum CertificateScope {

    /// 公開 DNS に存在しないことが決まっている TLD。これらは TLD ごと許す。
    static let reservedTLDs = ["internal", "localhost", "test"]

    /// HTTPS にできない理由。
    enum Ineligibility: Equatable {
        /// ドットの無い名前（`myapp`、`com`）。範囲に入れると TLD 全体に署名できてしまう。
        case singleLabel
        /// hosts の名前としても不正。
        case invalid
    }

    /// HTTPS にできない理由。できるなら nil。
    static func ineligibility(of hostname: String) -> Ineligibility? {
        guard HostnameValidator.hostnameError(for: hostname) == nil else { return .invalid }
        let labels = HostnameValidator.normalizedHostname(hostname).split(separator: ".")
        return labels.count >= 2 ? nil : .singleLabel
    }

    static func isEligible(_ hostname: String) -> Bool {
        ineligibility(of: hostname) == nil
    }

    /// 予約済み TLD の名前か。そうでなければ、名前を足すたびに CA を作り直すことになり、
    /// 将来その TLD が実在するようになる恐れもある。
    static func isReserved(_ hostname: String) -> Bool {
        guard let tld = HostnameValidator.normalizedHostname(hostname).split(separator: ".").last else { return false }
        return reservedTLDs.contains(String(tld))
    }

    /// このホスト名のために許す名前。予約済み TLD なら TLD、それ以外はホスト名そのもの。
    /// HTTPS にできない名前は nil — 範囲に入れない。
    ///
    /// 独自の TLD（`.plant` など）は将来実在する TLD になりうるので、TLD ごとは許さない。
    static func permittedName(for hostname: String) -> String? {
        guard isEligible(hostname) else { return nil }
        let normalized = HostnameValidator.normalizedHostname(hostname)
        guard let tld = normalized.split(separator: ".").last.map(String.init),
              reservedTLDs.contains(tld) else { return normalized }
        return tld
    }

    /// 新しく CA を作るときの範囲。予約済み TLD と、`hostnames` のための名前だけ。
    ///
    /// 前の CA の範囲は引き継がない。引き継ぐ元の記録（authority.json）は書き換えられるうえ、
    /// 引き継ぐと、利用者が確認の画面で見ていない名前まで信頼されたまま残り続ける。
    static func permittedNames(for hostnames: [String]) -> [String] {
        Set(reservedTLDs + hostnames.compactMap(permittedName)).sorted()
    }

    /// 確認の画面に出す、予約済み TLD 以外の範囲（その下位の名前も含まれる）。
    static func describedScope(_ permittedNames: [String]) -> [String] {
        permittedNames.filter { !reservedTLDs.contains($0) }.sorted()
    }

    /// name constraints の規則どおり、名前そのものか、その下位の名前なら範囲内。
    static func covers(_ hostname: String, permittedNames: [String]) -> Bool {
        let normalized = HostnameValidator.normalizedHostname(hostname)
        return permittedNames.contains { normalized == $0 || normalized.hasSuffix("." + $0) }
    }

    /// 範囲に入っていないホスト名。空なら今の CA のままでよい。HTTPS にできない名前は数えない。
    static func uncovered(_ hostnames: [String], permittedNames: [String]) -> [String] {
        hostnames.filter { isEligible($0) && !covers($0, permittedNames: permittedNames) }
    }
}
