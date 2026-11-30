import Foundation

// Hosts 管理の表示用文言。判定ロジック（Shared/ やストア）からは切り離し、ここにまとめる。
// Shared/ はヘルパーにもコンパイルされるので、ローカライズ文字列を持ち込まない。

extension HostnameValidator.HostnameError {
    var message: String {
        switch self {
        case .empty: return String(localized: "Enter a hostname.")
        case .containsWhitespace: return String(localized: "A hostname cannot contain spaces or line breaks.")
        case .looksLikeURL: return String(localized: "Enter only the hostname, without http:// or a path.")
        case .containsPort: return String(localized: "Hosts entries cannot include a port. Put the port in the app's URL instead.")
        case .wildcard: return String(localized: "Wildcards (*) are not supported by /etc/hosts.")
        case .tooLong: return String(localized: "The hostname is too long.")
        case .emptyLabel: return String(localized: "The hostname has an empty part (a leading, trailing, or double dot).")
        case .labelTooLong: return String(localized: "Each part of a hostname must be 63 characters or fewer.")
        case .invalidCharacter: return String(localized: "Use only letters, numbers, hyphens, and dots.")
        case .hyphenAtLabelEdge: return String(localized: "A part of a hostname cannot start or end with a hyphen.")
        case .numericOnly: return String(localized: "A hostname cannot consist only of numbers.")
        case .reserved: return String(localized: "This name is reserved by macOS and cannot be changed.")
        }
    }
}

extension HostnameValidator.Warning {
    var message: String {
        switch self {
        case .multicastDNS:
            return String(localized: ".local is used by Bonjour, so name lookups can take several seconds. .test is recommended.")
        case .httpsOnlyTLD(let tld):
            return String(format: String(localized: "Browsers always use https:// for .%@ domains, so an http:// dev server will not open. .test is recommended."), tld)
        }
    }
}

extension HostsProfileText.LineError {
    var message: String {
        switch problem {
        case .missingHostname:
            return String(format: String(localized: "Line %lld: add a hostname after the address."), Int64(line))
        case .invalidAddress(let address):
            return String(format: String(localized: "Line %lld: %@ is not an IP address."), Int64(line), address)
        case .invalidHostname(let hostname, let error):
            return String(format: String(localized: "Line %lld: %@ — %@"), Int64(line), hostname, error.message)
        }
    }
}

nonisolated extension HostsUpdateError {
    var message: String {
        switch self {
        case .externallyModified:
            return String(localized: "/etc/hosts was changed by something else while AppPlanter was updating it. Nothing was written. Try again.")
        case .brokenMarkers:
            return String(localized: "AppPlanter's section markers in /etc/hosts are damaged, so nothing was written.")
        case .invalidEntry:
            return String(localized: "An entry was rejected as invalid, so nothing was written.")
        case .unreadable:
            return String(localized: "/etc/hosts could not be read as text.")
        case .writeFailed:
            return String(localized: "/etc/hosts could not be replaced. It may be a symbolic link or locked.")
        case .helperUnavailable:
            return String(localized: "The AppPlanter helper is not available. Install and approve it in the Hosts tab.")
        case .addressNotAllowed:
            return String(localized: "Only administrators can point a name to an address outside this Mac and the local network, so nothing was written. Use an address such as 127.0.0.1 or 192.168.x.x, or ask an administrator.")
        case .hostnameNotAllowed:
            return String(localized: "Only administrators can add names other than those ending in .test, .localhost, .internal, .example, .invalid, or .home.arpa, so nothing was written. Use a name such as myapp.test, or ask an administrator.")
        case .helperOutdated:
            return String(localized: "The hosts helper that is running belongs to another version of AppPlanter, so nothing was written. Update it in the Hosts tab.")
        }
    }
}

nonisolated extension HostsFileDocument.BrokenReason {
    var message: String {
        switch self {
        case .missingEnd: return String(localized: "The end marker of AppPlanter's section is missing.")
        case .missingBegin: return String(localized: "The start marker of AppPlanter's section is missing.")
        case .duplicated: return String(localized: "AppPlanter's section markers appear more than once.")
        case .endBeforeBegin: return String(localized: "AppPlanter's section markers are in the wrong order.")
        }
    }
}

extension HostsStore.Failure {
    /// - Parameter sourceName: 衝突・不正の原因（アプリのドメインやプロファイル）を表示名にする。
    func message(sourceName: (HostsPlanBuilder.Source) -> String) -> String {
        switch self {
        case .conflicts(let conflicts):
            let lines = conflicts.map { conflict in
                let claims = conflict.claims
                    .map { "\($0.address) (\(sourceName($0.source)))" }
                    .joined(separator: ", ")
                return "・\(conflict.hostname): \(claims)"
            }
            return String(localized: "The same hostname points to different addresses, so nothing was written. Turn off one of them or fix the entries.")
                + "\n\n" + lines.joined(separator: "\n")
        case .invalidEntries(let invalid):
            let lines = invalid.map { "・\($0.entry.address) \($0.entry.hostname) (\(sourceName($0.source)))" }
            return String(localized: "Some entries are invalid, so nothing was written.")
                + "\n\n" + lines.joined(separator: "\n")
        case .outOfSync:
            return String(localized: "AppPlanter's section in /etc/hosts does not match its settings, so nothing was written. Use Reapply or Turn All Off in the Hosts tab.")
        case .brokenMarkers(let reason):
            return reason.message + "\n\n" + String(localized: "Fix or remove the AppPlanter lines in /etc/hosts by hand, then reload.")
        case .unreadable(let detail):
            return String(localized: "/etc/hosts could not be read.") + "\n\n" + detail
        case .update(let error):
            return error.message
        case .notConfirmed:
            return String(localized: "You did not confirm the new lines, so nothing was written.")
        }
    }
}

extension HostsPlanBuilder.Source {
    /// アプリ名・プロファイル名を引けないときの既定の表示名。
    func displayName(apps: [DevApp], configuration: HostsConfiguration) -> String {
        switch self {
        case .appDomain(let appID):
            return apps.first { $0.id == appID }?.name ?? String(localized: "App domain")
        case .profile(let profileID):
            return configuration.profiles.first { $0.id == profileID }?.name ?? String(localized: "Profile")
        case .existingLine:
            return String(localized: "existing line in /etc/hosts")
        }
    }
}
