import SwiftUI
import AppKit

/// HTTPS の待ち受けに問題があるときのバナー。問題が無ければ何も出さない。
struct HTTPSStatusView: View {
    let problem: HTTPSStore.Problem?
    let isWorking: Bool
    let setUp: () -> Void
    let retry: () -> Void

    var body: some View {
        switch problem {
        case nil:
            EmptyView()
        case .needsTrust:
            HostsStatusBanner(
                systemImage: "lock.trianglebadge.exclamationmark",
                tint: Theme.warning,
                title: String(localized: "HTTPS needs your approval"),
                detail: String(localized: "The local certificate is missing, expiring, no longer trusted, or does not cover a domain you added. Until you approve it, these apps open with http://.")
            ) {
                Button("Set Up HTTPS…") { setUp() }
                    .disabled(isWorking)
            }
        case .portInUse(let port):
            HostsStatusBanner(
                systemImage: "exclamationmark.triangle",
                tint: Theme.warning,
                title: String(format: String(localized: "Port %d is already in use"), Int(port)),
                detail: String(localized: "Another program is using this port on the IPv6 loopback address. Quit it and retry, or choose another HTTPS port in Settings > General.")
            ) {
                Button("Retry") { retry() }
                Button("Open Settings") { MainWindowNavigator.shared.showSettings(.general) }
            }
        case .failed(let message):
            HostsStatusBanner(
                systemImage: "xmark.octagon",
                tint: Theme.danger,
                title: String(localized: "HTTPS could not start"),
                detail: message
            ) {
                Button("Retry") { retry() }
            }
        }
    }
}

/// 初めて HTTPS を使うときと、証明書を作り直すときの説明。ここで承認して初めて macOS の確認を出す。
struct HTTPSSetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var httpsStore: HTTPSStore

    let hostnames: [String]
    /// 信頼の登録が済んだ後にすること。失敗したら理由を返す。
    let onReady: () async -> String?

    @State private var errorMessage: String?
    @State private var isSaving = false

    /// CA に書き込む範囲のうち、予約済み TLD 以外。利用者がここで見た範囲だけが信頼される。
    private var scope: [String] {
        CertificateScope.describedScope(httpsStore.plannedScope(adding: hostnames))
    }

    private var unreservedHostnames: [String] {
        hostnames.filter { CertificateScope.isEligible($0) && !CertificateScope.isReserved($0) }
            .map(HostnameValidator.normalizedHostname)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            Text("Set Up HTTPS")
                .font(.title2).fontWeight(.semibold)

            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                Text("AppPlanter creates a certificate authority that works only on this Mac, and asks macOS to trust it for your user account. macOS asks for your password.")
                Label("Its key stays in your login keychain.", systemImage: "key")
                if scope.isEmpty {
                    Label("It can only sign names ending in .test, .localhost, or .internal.", systemImage: "checkmark.shield")
                } else {
                    Label("It can only sign names ending in .test, .localhost, or .internal, and these domains together with every name under them:", systemImage: "checkmark.shield")
                    Text(scope.joined(separator: "\n"))
                        .font(Theme.Typography.code)
                        .foregroundStyle(Theme.mute)
                        .textSelection(.enabled)
                        .padding(.leading, Theme.Space.xl)
                }
                Label("You can remove it any time in Settings > General.", systemImage: "trash")
            }
            .fixedSize(horizontal: false, vertical: true)

            if !unreservedHostnames.isEmpty {
                Label {
                    Text(String(format: String(localized: "%@ does not end in .test, .localhost, or .internal. Such a name may become a real top-level domain one day, and every new one needs this approval again. Consider a name ending in .test instead."),
                                unreservedHostnames.joined(separator: ", ")))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                }
                .font(Theme.Typography.caption)
            }

            InlineErrorText(message: errorMessage)

            HStack {
                if isSaving || httpsStore.isWorking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .disabled(isSaving)
                Button("Trust and Continue…") { setUp() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving || httpsStore.isWorking)
            }
        }
        .padding(Theme.Space.window)
        .frame(width: 500)
        .interactiveDismissDisabled(isSaving)
    }

    private func setUp() {
        isSaving = true
        errorMessage = nil
        Task {
            if let failure = await httpsStore.prepare(adding: hostnames) {
                errorMessage = failure.message
            } else if let message = await onReady() {
                errorMessage = message
            } else {
                dismiss()
            }
            isSaving = false
        }
    }
}

/// アプリ 1 件の HTTPS スイッチ。
struct HTTPSToggle: View {
    @EnvironmentObject var hostsStore: HostsStore
    @EnvironmentObject var httpsStore: HTTPSStore

    let app: DevApp
    let binding: AppDomainBinding
    let onNeedsSetup: () -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { binding.usesHTTPS }, set: set)) {
            Text("HTTPS")
                .font(.caption)
                .foregroundStyle(binding.isEnabled ? Theme.ink : Theme.mute)
        }
        .toggleStyle(.checkbox)
        .tint(Theme.controlAccent)
        .disabled(hostsStore.isApplying || httpsStore.isWorking || (!canUseHTTPS && !binding.usesHTTPS))
        .help(!canUseHTTPS
              ? String(localized: "HTTPS needs a domain with a dot, such as myapp.test")
              : binding.isEnabled
              ? String(localized: "Open this app with https:// and no browser warning")
              : String(localized: "HTTPS takes effect when this app's domain is on"))
        .accessibilityLabel(Text(String(format: String(localized: "Use HTTPS for %@"), app.name)))
    }

    /// ドットの無い名前だけなら HTTPS にできない（CA の範囲が TLD 全体になってしまうため）。
    private var canUseHTTPS: Bool {
        binding.hostnames.contains(where: CertificateScope.isEligible)
    }

    private func set(_ isOn: Bool) {
        if isOn, httpsStore.needsTrust(for: binding.hostnames) { return onNeedsSetup() }
        Task { _ = await hostsStore.setHTTPS(app.id, enabled: isOn) }
    }
}

/// 設定 > 一般 の HTTPS 欄。
struct HTTPSSettingsSection: View {
    @EnvironmentObject var httpsStore: HTTPSStore
    @State private var portText = ""
    @State private var isConfirmingRemoval = false
    @State private var errorMessage: String?

    private var enteredPort: UInt16? { UInt16(portText).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        Section {
            HStack {
                TextField("HTTPS port", text: $portText)
                    .onSubmit(applyPort)
                Button("Apply") { applyPort() }
                    .disabled(enteredPort == nil || enteredPort == httpsStore.port)
            }
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                Text(portHelp)
                Text(statusText)
            }
            .font(Theme.Typography.caption)
            .foregroundStyle(Theme.mute)
            .fixedSize(horizontal: false, vertical: true)

            if hasAuthority {
                HStack {
                    Button("Show Certificate in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([httpsStore.certificateURL])
                    }
                    Button("Remove Certificate…") { isConfirmingRemoval = true }
                        .disabled(httpsStore.isWorking)
                }
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.danger)
            }
        } header: {
            Text("HTTPS")
        }
        .onAppear { portText = String(httpsStore.port) }
        .onChange(of: httpsStore.port) { portText = String(httpsStore.port) }
        .task { await httpsStore.loadStatus() }
        .confirmationDialog("Remove the local certificate?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task { errorMessage = await httpsStore.removeAuthority()?.message }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The certificate authority, its key, and its trust setting are removed from this Mac. Apps that use HTTPS open with http:// until you set it up again.")
        }
    }

    private var hasAuthority: Bool {
        switch httpsStore.authorityStatus {
        case .ready, .untrusted, .expiring: true
        case .missing, nil: false
        }
    }

    private var portHelp: String {
        String(localized: "443 lets you open https:// addresses without a port number. AppPlanter listens only on this Mac's IPv6 loopback address, so a proxy on 127.0.0.1, such as one in Docker, can keep using the same port.")
    }

    private var statusText: String {
        switch httpsStore.authorityStatus {
        case nil: String(localized: "Checking the local certificate…")
        case .missing: String(localized: "No local certificate. It is created when you first turn on HTTPS in the Hosts tab.")
        case .untrusted: String(localized: "The local certificate is not trusted by this Mac.")
        case .expiring(let record), .ready(let record):
            String(format: String(localized: "The local certificate is trusted until %@."), record.expiresAt.formatted(date: .abbreviated, time: .omitted))
        }
    }

    private func applyPort() {
        guard let enteredPort else { return }
        httpsStore.setPort(enteredPort)
    }
}
