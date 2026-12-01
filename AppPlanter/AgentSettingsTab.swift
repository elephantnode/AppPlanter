import SwiftUI
import AppKit

/// 設定 > AI エージェント。アクセスとログのスイッチ、つなぎ方、最近の要求を出す。
///
/// ほかのツール（Claude Code など）の設定は書き換えない。登録のコマンドや案内文はコピーするだけで、
/// 実行するのは利用者自身（docs/AI_AGENTS.md）。
struct AgentSettingsTab: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var agentService: AgentService

    var body: some View {
        AgentSettingsForm(
            accessEnabled: $settingsStore.agentAccessEnabled,
            logAccessEnabled: $settingsStore.agentLogAccessEnabled,
            isListening: agentService.isListening,
            listenFailure: agentService.listenFailure,
            toolPath: AgentSettingsForm.toolPath(in: Bundle.main.bundleURL),
            activity: agentService.activity,
            onCopy: { text in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        )
    }
}

/// 表示と、その場の入力だけ。プレビューからも使う。
struct AgentSettingsForm: View {
    @Binding var accessEnabled: Bool
    @Binding var logAccessEnabled: Bool
    let isListening: Bool
    let listenFailure: String?
    let toolPath: String
    let activity: [AgentService.ActivityEntry]
    let onCopy: (String) -> Void

    static let shownActivity = 20
    static let skillCommand = "npx skills add elephantnode/AppPlanter"
    /// CLAUDE.md や AGENTS.md に貼る案内文（skill も MCP の instructions も読まないエージェント向けの予備）。
    static let projectNote = """
    This project's dev server is managed by AppPlanter. Do not start or stop it yourself (npm run dev, etc.) \
    and do not kill processes on its port. Use the appplanter MCP tools: find_app_for_path for this folder, \
    then read_logs (pass the returned cursor as `since`). Ask me to start or stop the app.
    """

    static func toolPath(in bundleURL: URL) -> String {
        bundleURL.appendingPathComponent("Contents/MacOS/\(AgentConstants.toolExecutableName)").path
    }

    private var claudeCommand: String { "claude mcp add appplanter -- \"\(toolPath)\" mcp" }

    private var jsonConfig: String {
        """
        {
          "mcpServers": {
            "appplanter": {
              "command": "\(toolPath)",
              "args": ["mcp"]
            }
          }
        }
        """
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $accessEnabled) {
                    SettingsToggleLabel(
                        title: "Allow AI agents to connect",
                        detail: "Coding agents such as Claude Code or Codex can read your registered apps, their status and URLs, the listening ports, and your local domains through the appplanter-agent tool. In this version they cannot start, stop, or change anything."
                    )
                }
                .accessibilityLabel("Allow AI agents to connect")
                statusRow

                Toggle(isOn: $logAccessEnabled) {
                    SettingsToggleLabel(
                        title: "Allow reading logs",
                        detail: "Agents can read your apps' output. Logs can contain tokens and other secrets, and whatever an agent reads is sent to the company that runs it."
                    )
                }
                .disabled(!accessEnabled)
                .accessibilityLabel("Allow reading logs")
            } footer: {
                Text("Only appplanter-agent inside this app can connect, through a socket in ~/.appplanter that only your account can open. Nothing listens on the network.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Connect an Agent") {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text("Register the tool as an MCP server in your agent. AppPlanter does not change other apps' settings: copy the command and run it yourself.")
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Claude Code")
                        .font(Theme.Typography.caption.weight(.semibold))
                    SettingsCodeBlock(text: claudeCommand)
                    Button("Copy Command") { onCopy(claudeCommand) }

                    Text("Other agents (MCP settings JSON)")
                        .font(Theme.Typography.caption.weight(.semibold))
                    SettingsCodeBlock(text: jsonConfig)
                    Button("Copy JSON") { onCopy(jsonConfig) }
                }
            }

            Section("Teach Agents to Use AppPlanter") {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text("The AppPlanter skill tells agents to look up a project in AppPlanter instead of starting another dev server. Install it from Terminal:")
                        .fixedSize(horizontal: false, vertical: true)
                    SettingsCodeBlock(text: Self.skillCommand)
                    HStack {
                        Button("Copy Command") { onCopy(Self.skillCommand) }
                        Button("Copy Note for CLAUDE.md / AGENTS.md") { onCopy(Self.projectNote) }
                        Spacer()
                    }
                    Text("The note is for agents that read neither skills nor MCP instructions. Paste it into the project's instructions file.")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section {
                if activity.isEmpty {
                    Text("No requests yet.")
                        .foregroundStyle(Theme.mute)
                } else {
                    ForEach(activity.prefix(Self.shownActivity)) { entry in
                        HStack(alignment: .firstTextBaseline) {
                            Text(entry.date, format: .dateTime.hour().minute().second())
                                .font(Theme.Typography.code)
                                .foregroundStyle(Theme.mute)
                            Text(verbatim: entry.client)
                            Text(verbatim: entry.method)
                                .font(Theme.Typography.code)
                            Spacer()
                            if let failure = entry.failure {
                                Text(verbatim: failure.rawValue)
                                    .foregroundStyle(Theme.warning)
                            } else {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Theme.success)
                                    .accessibilityLabel("Answered")
                            }
                        }
                    }
                }
            } header: {
                Text("Recent Requests")
            } footer: {
                Text("Kept only while AppPlanter is running.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.mute)
            }
        }
        .modifier(SettingsFormStyle())
    }

    @ViewBuilder
    private var statusRow: some View {
        if let listenFailure {
            Label {
                Text(String(format: String(localized: "Could not open the agent connection: %@"), listenFailure))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
            }
        } else if isListening {
            Label {
                Text("Waiting for agents")
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
            }
        } else if accessEnabled {
            Label("Accept the terms of use to allow agents", systemImage: "info.circle")
                .foregroundStyle(Theme.mute)
        }
    }
}
