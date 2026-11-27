import Foundation

/// ローカル CA が署名してよい名前の範囲（X.509 の name constraints）。
///
/// CA の鍵が漏れても、ここに無い名前の証明書は macOS とブラウザに拒否される。
/// 範囲は CA 証明書に書き込むので、広げるには CA を作り直して信頼し直す必要がある。
nonisolated enum CertificateScope {

    /// 公開 DNS に存在しないことが決まっている TLD。これらは TLD ごと許す。
    static let reservedTLDs = ["internal", "localhost", "test"]

    /// このホスト名のために許す名前。予約済み TLD なら TLD、それ以外はホスト名そのもの。
    ///
    /// 独自の TLD（`.plant` など）は将来実在する TLD になりうるので、TLD ごとは許さない。
    static func permittedName(for hostname: String) -> String {
        let normalized = HostnameValidator.normalizedHostname(hostname)
        guard let tld = normalized.split(separator: ".").last.map(String.init),
              reservedTLDs.contains(tld) else { return normalized }
        return tld
    }

    /// 新しく CA を作るときの範囲。既存の範囲は引き継ぐ。
    static func permittedNames(for hostnames: [String], existing: [String] = []) -> [String] {
        Set(reservedTLDs + existing + hostnames.map(permittedName)).sorted()
    }

    /// name constraints の規則どおり、名前そのものか、その下位の名前なら範囲内。
    static func covers(_ hostname: String, permittedNames: [String]) -> Bool {
        let normalized = HostnameValidator.normalizedHostname(hostname)
        return permittedNames.contains { normalized == $0 || normalized.hasSuffix("." + $0) }
    }

    /// 範囲に入っていないホスト名。空なら今の CA のままでよい。
    static func uncovered(_ hostnames: [String], permittedNames: [String]) -> [String] {
        hostnames.filter { !covers($0, permittedNames: permittedNames) }
    }
}
