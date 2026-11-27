import SwiftUI

/// 状態と操作を受け取る表示部品。Previewでも本番と同じ警告・復旧操作を比較する。
struct HostsHelperStatusView: View {
    let status: HostsHelperRegistration.Status
    let errorMessage: String?
    let install: () -> Void
    let openSettings: () -> Void
    let refresh: () -> Void
    var compatibility = HostsHelperCompatibility.unknown
    var update: () -> Void = {}

    var body: some View {
        switch status {
        case .enabled:
            if compatibility.needsUpdate {
                HostsStatusBanner(
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: Theme.warning,
                    title: String(localized: "Update the helper"),
                    detail: compatibility == .unreachable
                        ? String(localized: "AppPlanter cannot reach the hosts helper that is running. This happens when AppPlanter is replaced while an older helper is still running. Update it before changing /etc/hosts. macOS may ask you to approve it again.")
                        : String(localized: "The hosts helper that is running belongs to another version of AppPlanter. Update it before changing /etc/hosts. macOS may ask you to approve it again.")
                ) {
                    Button("Update Helper") { update() }
                    Button("Check Again") { refresh() }
                }
            }
        case .notRegistered:
            HostsStatusBanner(
                systemImage: "lock.shield",
                tint: Theme.accent,
                title: String(localized: "Install the helper to change /etc/hosts"),
                detail: String(localized: "/etc/hosts can only be changed with administrator rights. AppPlanter installs a small helper that changes only AppPlanter's own section. You approve it once in System Settings.")
            ) {
                Button("Install Helper…") { install() }
            }
        case .requiresApproval:
            HostsStatusBanner(
                systemImage: "exclamationmark.shield",
                tint: Theme.warning,
                title: String(localized: "Approve the helper in System Settings"),
                detail: String(localized: "Turn on AppPlanter in System Settings > General > Login Items & Extensions, then come back here.")
            ) {
                Button("Open System Settings") { openSettings() }
                Button("Check Again") { refresh() }
            }
        case .notFound:
            HostsStatusBanner(
                systemImage: "xmark.octagon",
                tint: Theme.danger,
                title: String(localized: "The helper is missing"),
                detail: String(localized: "This copy of AppPlanter does not contain the hosts helper. Download AppPlanter again.")
            ) {
                EmptyView()
            }
        }
        if let message = errorMessage, status != .enabled {
            Text(message)
                .font(.caption)
                .foregroundStyle(Theme.mute)
        }
    }
}

struct HostsFileStatusView: View {
    let status: HostsReconciler.Status?
    let canToggle: Bool
    let reapply: () -> Void
    let turnAllOff: () -> Void
    let reload: () -> Void

    var body: some View {
        switch status {
        case .inSync:
            EmptyView()
        case .outOfSync:
            HostsStatusBanner(
                systemImage: "exclamationmark.triangle",
                tint: Theme.warning,
                title: String(localized: "/etc/hosts does not match these settings"),
                detail: String(localized: "AppPlanter's section was changed outside AppPlanter, or an earlier change was interrupted. Reapply writes the section from these settings; Turn All Off removes it.")
            ) {
                Button("Reapply") { reapply() }
                    .disabled(!canToggle)
                Button("Turn All Off") { turnAllOff() }
                    .disabled(!canToggle)
            }
        case .brokenMarkers(let reason):
            HostsStatusBanner(
                systemImage: "xmark.octagon",
                tint: Theme.danger,
                title: String(localized: "AppPlanter's section in /etc/hosts is damaged"),
                detail: reason.message + " " + String(localized: "Fix or remove the AppPlanter lines in /etc/hosts by hand, then reload.")
            ) {
                Button("Reload") { reload() }
            }
        case nil:
            HostsStatusBanner(
                systemImage: "xmark.octagon",
                tint: Theme.danger,
                title: String(localized: "/etc/hosts could not be read"),
                detail: String(localized: "AppPlanter needs to read /etc/hosts to show and change its entries.")
            ) {
                Button("Reload") { reload() }
            }
        }
    }
}

struct HostsApplyProgressView: View {
    var isApplying = true

    var body: some View {
        HStack(spacing: Theme.Space.sm) {
            ProgressView().controlSize(.small)
            Text("Applying hosts changes…")
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.mute)
        }
        .accessibilityElement(children: .combine)
        // ヘッダー内の領域を保ち、開始・完了時に周囲の配置を変えない。
        .opacity(isApplying ? 1 : 0)
        .accessibilityHidden(!isApplying)
        .allowsHitTesting(false)
    }
}

struct HostsStatusBanner<Actions: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var style: Theme.Style { .application(for: colorScheme) }
    let systemImage: String
    let tint: Color
    let title: String
    let detail: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.md) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.mute)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.Space.sm) { actions }
                    .buttonStyle(SecondaryPillButtonStyle(tint: tint))
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.md)
        .background(tint.opacity(0.06), in: RoundedRectangle(cornerRadius: style.cardRadius, style: .continuous))
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: style.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: style.cardRadius, style: .continuous).stroke(tint.opacity(contrast == .increased ? 1 : 0.4), lineWidth: 1))
    }
}
