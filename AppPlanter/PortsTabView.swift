import SwiftUI

struct PortsTabView: View {
    @EnvironmentObject var portManager: PortManager
    @EnvironmentObject var appStore: AppRegistryStore
    @EnvironmentObject var processManager: ProcessManager

    @Binding var selectedTab: MainTab

    @State private var processToStop: PortInfo?
    @State private var hoveredPortID: UUID?

    // 見出しと行で列幅を共有し、停止操作の列も確保する。
    private enum Columns {
        static let port: CGFloat = 64
        static let pid: CGFloat = 88
        static let processMinimum: CGFloat = 140
        static let owner: CGFloat = 180
        static let action: CGFloat = 88
    }

    /// 起動中アプリのスナップショット。ポートの持ち主判定にだけ使う。
    private var runningApps: [PortOwnerMatcher.RunningApp] {
        appStore.apps.compactMap { app in
            guard let pid = processManager.launchedProcessID(for: app) else { return nil }
            return PortOwnerMatcher.RunningApp(
                id: app.id,
                name: app.name,
                pid: pid,
                detectedPort: PortOwnerMatcher.port(fromURLString: processManager.resolvedURL(for: app))
            )
        }
    }

    private var owners: [UUID: PortOwnerMatcher.RunningApp] {
        PortOwnerMatcher.owners(of: portManager.ports, in: runningApps)
    }

    private func owningApp(of target: PortInfo) -> DevApp? {
        ProcessStopCheck.owningApp(of: target, owner: owners[target.id], apps: appStore.apps)
    }

    /// AppPlanter が起動したアプリはアプリとして止める（停止の要求になり、クラッシュと知らせない）。
    /// それ以外のプロセスは、確かめ直してからシグナルを送る。
    private func stop(_ target: PortInfo) {
        if let app = owningApp(of: target) {
            processManager.stop(app: app)
            Task {
                try? await Task.sleep(for: .seconds(1))
                portManager.refresh()
            }
        } else {
            Task { await portManager.terminateProcess(target) }
        }
    }

    /// 登録アプリのフォルダで動いているのに、AppPlanter が起動していないもの。pid とポートで引く。
    private var strays: [String: StrayServer] {
        let found = StrayServerFinder.find(ports: portManager.ports, workingDirectories: portManager.workingDirectories,
                                           apps: appStore.apps, owners: runningApps)
        return Dictionary(found.map { ("\($0.pid):\($0.port)", $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack(spacing: Theme.Space.sm) {
                Text(String(format: String(localized: "%lld listening ports"), Int64(portManager.ports.count)))
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.mute)
                if portManager.isRefreshing && !portManager.ports.isEmpty {
                    Text("Scanning...")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.mute)
                }
            }
            let strayCount = strays.count
            if strayCount > 0 {
                Label(String(format: String(localized: "%lld dev servers are running in registered apps' folders but were not started by AppPlanter. They may be copies left by an AI agent or a terminal."), Int64(strayCount)),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if portManager.ports.isEmpty {
                emptyStateView
            } else {
                portsListView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: selectedTab) { _, newTab in
            if newTab == .ports && portManager.ports.isEmpty {
                portManager.refresh()
            }
        }
        .confirmationDialog(
            "Stop this process?",
            isPresented: $processToStop.isPresent(),
            titleVisibility: .visible
        ) {
            if let target = processToStop {
                Button("Stop Process", role: .destructive) {
                    stop(target)
                    processToStop = nil
                }
                Button("Cancel", role: .cancel) { processToStop = nil }
            }
        } message: {
            if let target = processToStop {
                if let app = owningApp(of: target) {
                    Text("\(target.processName) (PID \(target.pid)) on port \(target.port) belongs to “\(app.name)”, which AppPlanter started. AppPlanter stops the app the same way as its Stop button.")
                } else {
                    Text("\(target.processName) (PID \(target.pid)) is listening on port \(target.port).\n\nAppPlanter asks it to quit first, then forces it to stop if it does not respond. Any unsaved work in that process may be lost.")
                }
            }
        }
        .alert(
            "Could not stop the process",
            isPresented: $portManager.actionError.isPresent()
        ) {
            Button("OK") { portManager.actionError = nil }
        } message: {
            Text(portManager.actionError ?? "")
        }
    }

    private var emptyStateView: some View {
        HStack(alignment: .top, spacing: Theme.Space.md) {
            Image(systemName: "network")
                .font(.title2)
                .foregroundStyle(Theme.mute)
                .accessibilityHidden(true)
            Text(portManager.isRefreshing ? "Scanning..." : "Click Refresh to scan active ports")
                .foregroundStyle(Theme.mute)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedCard(padding: Theme.Space.lg)
    }

    private var portsListView: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                portTableHeader
                Divider()
                ForEach(portManager.ports) { portInfo in
                    portRow(portInfo)
                    if portInfo.id != portManager.ports.last?.id {
                        ThemedDivider()
                    }
                }
            }
            // 表全体を 1 枚のカードにする。
            .themedCard(padding: Theme.Space.controlVertical)
            .padding(Theme.Space.xs)
        }
    }

    private var portTableHeader: some View {
        HStack(spacing: Theme.Space.md) {
            Text("Port").frame(width: Columns.port, alignment: .leading)
            Text("PID").frame(width: Columns.pid, alignment: .leading)
            Text("Process").frame(minWidth: Columns.processMinimum, maxWidth: .infinity, alignment: .leading)
            Text("Used By").frame(width: Columns.owner, alignment: .leading)
            Color.clear.frame(width: Columns.action, height: 1).accessibilityHidden(true)
        }
        .font(Theme.Typography.captionEmphasized)
        .foregroundStyle(Theme.mute)
        .padding(.horizontal, Theme.Space.sm)
        .padding(.vertical, Theme.Space.sm)
    }

    @ViewBuilder
    private func portRow(_ portInfo: PortInfo) -> some View {
        let owner = owners[portInfo.id]

        HStack(spacing: Theme.Space.md) {
            Text(verbatim: String(portInfo.port))
                .font(.system(.body, design: .monospaced).weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: Columns.port, alignment: .leading)

            Text(verbatim: String(portInfo.pid))
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(Theme.mute)
                .frame(width: Columns.pid, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(portInfo.processName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(portInfo.processName)

                // `node` だけでは何が動いているのか分からないので、引数付きの
                // コマンドラインを 1 行だけ添える。全文はツールチップで見せる。
                if let commandLine = portInfo.commandLine {
                    Text(commandLine)
                        .font(.caption)
                        .foregroundStyle(Theme.mute)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(commandLine)
                }
            }
            .frame(minWidth: Columns.processMinimum, maxWidth: .infinity, alignment: .leading)

            ownerLabel(owner, stray: strays["\(portInfo.pid):\(portInfo.port)"])
                .frame(width: Columns.owner, alignment: .leading)

            Button(role: .destructive) { processToStop = portInfo } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .buttonStyle(SecondaryPillButtonStyle(tint: Theme.danger))
            .fixedSize()
            .frame(width: Columns.action, alignment: .trailing)
            .accessibilityLabel(Text(String(format: String(localized: "Stop %@ on port %@"), portInfo.processName, String(portInfo.port))))
        }
        .textSelection(.enabled)
        .padding(.horizontal, Theme.Space.sm)
        .padding(.vertical, Theme.Space.sm)
        .background(hoveredPortID == portInfo.id ? Theme.subtleFill : Color.clear,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.input))
        .onHover { hovering in
            if hovering { hoveredPortID = portInfo.id }
            else if hoveredPortID == portInfo.id { hoveredPortID = nil }
        }
    }

    /// 持ち主の表示。AppPlanter が起動したアプリだけ名前を出し、
    /// それ以外は「自分が起動したものではない」と分かるようにしておく。
    @ViewBuilder
    private func ownerLabel(_ owner: PortOwnerMatcher.RunningApp?, stray: StrayServer? = nil) -> some View {
        if let owner {
            Label(owner.name, systemImage: "square.grid.2x2")
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(Theme.success)
                .help(String(
                    format: String(localized: "Started by AppPlanter as \"%@\"."),
                    owner.name
                ))
        } else if let stray {
            Label(String(format: String(localized: "In %@'s folder"), stray.appName), systemImage: "exclamationmark.triangle")
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(Theme.warning)
                .help(String(format: String(localized: "Not started by AppPlanter. It runs in %1$@, the folder of “%2$@”."), stray.workingDirectory, stray.appName))
        } else {
            Text("Other process")
                .font(.caption)
                .foregroundStyle(Theme.faint)
        }
    }
}
