import SwiftUI
import AppKit

struct AboutView: View {
    /// 自動の確認と同じものを使い、メニューバーに出た知らせと表示を揃える。
    @EnvironmentObject var updateChecker: UpdateChecker

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "\(v) (\(b))"
    }

    var body: some View {
        AboutPresentation(version: version, status: updateChecker.status, onRetry: { updateChecker.checkForUpdates() })
            .onAppear { updateChecker.checkForUpdates() }
    }
}

struct AboutPresentation: View {
    let version: String
    let status: UpdateStatus
    let onRetry: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 20) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)

            VStack(spacing: 6) {
                Text("AppPlanter")
                    .font(.title)
                    .fontWeight(.bold)

                Text("Version \(version)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Text("A macOS menu bar app for managing\nlocal development processes.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            UpdateCheckView(status: status, onRetry: onRetry)

            Divider()

            // OSS として無料で配布する。気に入ってもらえたら GitHub Sponsors で応援を受け付ける
            VStack(spacing: 8) {
                Text("AppPlanter is free to use. If it saves you time, you can support its development.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                SponsorCard(onSponsor: { openURL(AppLinks.currentSupport) }, compact: true)
            }

            VStack(spacing: 4) {
                Link(destination: AppLinks.developer) {
                    Text("© 2026 elephantnode solutions")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .help(Text(verbatim: AppLinks.developer.absoluteString))

                HStack(spacing: 12) {
                    Link("Website", destination: AppLinks.website)
                    Link("Source Code", destination: AppLinks.repository)
                    Link("Send Feedback", destination: AppLinks.feedback)
                }
                .font(.caption)
            }
        }
        .padding(32)
        .frame(width: 320)
    }
}

// MARK: - Update Check View

private struct UpdateCheckView: View {
    let status: UpdateStatus
    let onRetry: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            switch status {
            case .idle:
                EmptyView()

            case .checking:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Checking for updates…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

            case .upToDate:
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("You're up to date.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

            case .available(let version, let url):
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.fill")
                            .foregroundStyle(.blue)
                        Text("Version \(version) is available.")
                            .font(.caption)
                    }
                    Link("Download", destination: url)
                        .font(.caption)
                        .buttonStyle(.borderedProminent)
                }

            case .failed:
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Could not check for updates.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Retry") { onRetry() }
                        .font(.caption)
                        .buttonStyle(.borderless)
                }
            }
        }
    }
}

#if DEBUG
#Preview {
    AboutPresentation(version: "1.0 (Preview)", status: .upToDate(current: "1.0"), onRetry: {})
}
#endif
