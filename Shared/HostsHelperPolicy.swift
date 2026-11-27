import Foundation

/// 権限ヘルパーに書き込みを頼めるのは誰で、何を書けるか。アプリとヘルパーの両方でコンパイルする。
///
/// 管理者は `sudo` で /etc/hosts を自分で書き換えられるので、どのアドレスでも書ける。
/// 標準ユーザーは、このヘルパーが無ければ /etc/hosts に触れられない。ヘルパーは管理者が一度
/// 承認すれば同じ Mac の全ユーザーから使えるため、標準ユーザーにはこの Mac と手元のネットワークの
/// アドレスだけを許す — `apple.com` を別のサーバーに向けるような書き換えを、管理者の権限を
/// 借りてできないようにする。
nonisolated enum HostsHelperPolicy {

    /// macOS の admin グループ。
    static let adminGroupID: gid_t = 80

    /// 書けない項目。空なら書いてよい。
    static func disallowedEntries(_ entries: [HostsEntry], callerIsAdministrator: Bool) -> [HostsEntry] {
        guard !callerIsAdministrator else { return [] }
        return entries.filter { !isLocalAddress($0.address) }
    }

    /// この Mac か、手元のネットワークを指すアドレスか。
    ///
    /// IPv4: 127.0.0.0/8、10.0.0.0/8、172.16.0.0/12、192.168.0.0/16、169.254.0.0/16。
    /// IPv6: ::1、fc00::/7（ULA）、fe80::/10（リンクローカル）と、上の IPv4 を写した ::ffff:a.b.c.d。
    /// 0.0.0.0 や :: は含めない — 名前を潰す（アップデートの配信先を止めるなど）用途になるため。
    static func isLocalAddress(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var ipv4 = in_addr()
        if inet_pton(AF_INET, trimmed, &ipv4) == 1 {
            return isLocalIPv4(withUnsafeBytes(of: ipv4.s_addr) { Array($0) })
        }
        var ipv6 = in6_addr()
        guard !trimmed.contains("%"), inet_pton(AF_INET6, trimmed, &ipv6) == 1 else { return false }
        let bytes = withUnsafeBytes(of: ipv6) { Array($0) }
        if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return true }          // ::1
        if bytes[0] & 0xFE == 0xFC { return true }                                           // fc00::/7
        if bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80 { return true }                       // fe80::/10
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF { // ::ffff:a.b.c.d
            return isLocalIPv4(Array(bytes[12..<16]))
        }
        return false
    }

    /// ネットワークバイトオーダーの 4 バイト。
    private static func isLocalIPv4(_ octets: [UInt8]) -> Bool {
        guard octets.count == 4 else { return false }
        switch (octets[0], octets[1]) {
        case (127, _), (10, _), (192, 168), (169, 254): return true
        case (172, let second): return (16...31).contains(second)
        default: return false
        }
    }

    /// `uid` のユーザーが管理者（admin グループの一員）か。root も管理者として扱う。
    ///
    /// 所属は `getgrouplist` で引く。macOS ではディレクトリサービス経由で、入れ子のグループも含む。
    /// 引けないときは管理者ではないとみなす（制限が強い側に倒す）。
    static func isAdministrator(uid: uid_t) -> Bool {
        if uid == 0 { return true }
        guard let entry = getpwuid(uid), let name = entry.pointee.pw_name else { return false }
        var count: Int32 = 256
        var groups = [Int32](repeating: 0, count: Int(count))
        guard getgrouplist(name, Int32(bitPattern: entry.pointee.pw_gid), &groups, &count) == 0 else { return false }
        return groups.prefix(Int(count)).contains(Int32(bitPattern: adminGroupID))
    }
}
