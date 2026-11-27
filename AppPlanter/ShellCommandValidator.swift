import Foundation

struct ShellCommandWarning {
    let reason: String
}

enum ShellCommandValidator {

    private struct Pattern {
        let regex: NSRegularExpression
        let reason: String
    }

    // MARK: - Pattern definitions

    private static let patterns: [Pattern] = {
        let defs: [(String, String)] = [

            // ── A: Destructive commands ────────────────────────────────────────

            (#"\brm\s+-[a-zA-Z]*r"#,
             String(localized: "Contains a command to recursively delete directories (`rm -r` / `rm -rf`)")),

            (#"\bmkfs\b"#,
             String(localized: "Contains `mkfs` which formats a filesystem")),

            (#"\bdd\s+if="#,
             String(localized: "Contains `dd if=` which directly manipulates disks")),

            (#":\(\)\s*\{.*:\|.*:.*&"#,
             String(localized: "Contains a fork bomb pattern (infinite process spawning)")),

            (#"\bshred\b"#,
             String(localized: "Contains `shred` which overwrites and deletes files")),

            (#"\bdiskutil\s+erase"#,
             String(localized: "Contains `diskutil erase` which erases a disk")),

            (#">+\s*/dev/[sh]d[a-z]"#,
             String(localized: "Contains a direct write to a disk device")),

            // chmod / chown applied to root or system directories
            (#"\bchmod\s+-[a-zA-Z]*R\b.*\s(/\s*$|/\s*;|/ )"#,
             String(localized: "Contains `chmod -R` targeting the root directory `/`")),

            (#"\bchown\s+-[a-zA-Z]*R\b"#,
             String(localized: "Contains `chown -R` to recursively change ownership")),

            // rsync --delete syncing root (leads to full deletion)
            (#"\brsync\b.*--delete\b.*\s/\s"#,
             String(localized: "Contains `rsync --delete` targeting the root directory")),

            // Overwriting critical system files like /etc/passwd
            (#">+\s*/etc/(passwd|shadow|sudoers|hosts)\b"#,
             String(localized: "Contains a write redirect to critical system files (/etc/passwd, etc.)")),

            // iptables DROP blocking all network
            (#"\biptables\b.*-[jJ]\s+DROP"#,
             String(localized: "Contains `iptables DROP` to block network connections")),

            // ── B: Remote script execution via pipe or process substitution ──────

            // Piping curl/wget output to a shell
            (#"(curl|wget|fetch)\b.*\|\s*(bash|sh|zsh|fish|python3?|ruby|perl|node)\b"#,
             String(localized: "Contains a pattern to pipe remotely downloaded scripts for direct execution")),

            // eval $(curl ...) / eval `curl ...`
            (#"\beval\s*[\$`]\(?\s*(curl|wget|fetch)\b"#,
             String(localized: "Contains `eval` to execute remote scripts")),

            // bash <(curl ...) process substitution
            (#"\b(bash|sh|zsh)\s+<\(\s*(curl|wget|fetch)\b"#,
             String(localized: "Contains process substitution to execute remote scripts")),

            // bash <<< '...' herestring execution
            (#"\b(bash|sh|zsh)\s+<<<\s*['\"]"#,
             String(localized: "Contains a herestring to directly execute shell scripts")),

            // Base64 decode → shell execution
            (#"\bbase64\s+(-d|--decode).*\|\s*(bash|sh|zsh)\b"#,
             String(localized: "Contains a pattern to execute Base64-decoded scripts")),

            // ── B: Reverse shells ─────────────────────────────────────────

            // bash -i with redirect (classic reverse shell)
            (#"\bbash\s+-i\b.*[<>]"#,
             String(localized: "Contains a reverse shell pattern (`bash -i` + redirect)")),

            // Network connection via /dev/tcp/ or /dev/udp/
            (#"/dev/(tcp|udp)/[^\s]"#,
             String(localized: "Contains a reverse shell pattern using `/dev/tcp/`")),

            // Scripting language socket reverse shell
            (#"\b(python3?|perl|ruby)\b.*socket.*connect"#,
             String(localized: "Contains a scripting language socket connection pattern (reverse shell)")),

            // ── B: Write redirect to system paths ──────────────────────────

            (#">+\s*(/etc/|/usr/|/bin/|/sbin/|/System/|/Library/)"#,
             String(localized: "Contains a write redirect to system directories")),

            // ── B: Obfuscation patterns ─────────────────────────────────────────

            // Hex/octal encoded command strings (e.g. $'\x72\x6d')
            (#"\$'(\\x[0-9a-fA-F]{2}|\\[0-7]{3})+"#,
             String(localized: "Contains command obfuscation using hex/octal encoding")),

            // ${IFS} as separator for obfuscation (e.g. rm${IFS}-rf)
            (#"\$\{IFS\}"#,
             String(localized: "Contains command obfuscation using `${IFS}`")),

            // alias overriding a safe command with rm
            (#"\balias\s+(cd|ls|cp|mv|cat)\s*=\s*['\"]?rm\b"#,
             String(localized: "Contains an `alias` that overrides a safe command with `rm`")),

            // Writing self-reference into bashrc / zshrc (infinite loop)
            (#"(>>|>)\s*~/?\.(bash_profile|bashrc|zshrc|zprofile)"#,
             String(localized: "Contains a write to shell config files (.bashrc, etc.)")),
        ]

        return defs.compactMap { pattern, reason in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
            return Pattern(regex: regex, reason: reason)
        }
    }()

    // MARK: - Normalization

    /// Normalize the command string before matching to reduce obfuscation effectiveness.
    private static func normalize(_ command: String) -> String {
        var result = command

        // Collapse consecutive spaces/tabs to a single space
        result = result.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)

        // Remove empty quotes (r''m → rm, etc.)
        result = result.replacingOccurrences(of: #"(''|"")"#, with: "", options: .regularExpression)

        // Join backslash-continued lines
        result = result.replacingOccurrences(of: "\\\n", with: " ")

        return result
    }

    // MARK: - Public API

    static func warnings(for command: String) -> [ShellCommandWarning] {
        let normalized = normalize(command)
        let range = NSRange(normalized.startIndex..., in: normalized)
        return patterns.compactMap { def in
            guard def.regex.firstMatch(in: normalized, range: range) != nil else { return nil }
            return ShellCommandWarning(reason: def.reason)
        }
    }
}
