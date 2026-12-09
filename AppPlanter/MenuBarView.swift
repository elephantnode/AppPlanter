import SwiftUI

struct MenuBarItemData: Identifiable {
    let id: UUID
    let name: String
    let workingDirectory: String
    let localURL: String?
    let isRunning: Bool
    let hasCommand: Bool
}

/// メニューバーの 1 セクション。未分類は `id == nil`。
struct MenuBarSectionData: Identifiable {
    let id: UUID?
    /// 見出し。グループが 1 つも無いときのフラット描画では nil。
    let title: String?
    let items: [MenuBarItemData]
}

/// メニューバーの Hosts メニューのスナップショット。
struct MenuBarHostsData {
    struct Item: Identifiable {
        let id: UUID
        let title: String
        let isOn: Bool
    }

    struct Group: Identifiable {
        let id: UUID
        let name: String
        let isExclusive: Bool
        let profiles: [Item]
    }

    /// アプリのドメイン。id は appID。
    let appDomains: [Item]
    let groups: [Group]
    /// ヘルパー未承認・書き込み中などで、切り替えを受け付けない。
    let canToggle: Bool
    /// 何か対応が要るときの 1 行（ヘルパー未承認、hosts の食い違いなど）。
    let notice: String?
    /// ON の項目が 1 つも無い。「すべて解除」を出さない。
    var isAllOff: Bool = true
    /// 「すべて解除」の直前の状態に戻せる。
    var canRestore: Bool = false

    static let empty = MenuBarHostsData(appDomains: [], groups: [], canToggle: false, notice: nil)

    var isEmpty: Bool { appDomains.isEmpty && groups.isEmpty }
}

struct MenuBarView: View {
    @Environment(\.openWindow) private var openWindow

    /// 利用規約に同意していない。規約・ヘルプ・終了のほかは何も出さない。
    var needsTerms = false
    var onShowTerms: () -> Void = {}
    /// メニューバー上部に出す起動中のアプリ。メニューバーで非表示にしたアプリも含む。
    let runningApps: [MenuBarItemData]
    let sections: [MenuBarSectionData]
    /// 登録済みだが非表示にしているアプリの数。空状態の文言の出し分けにだけ使う。
    let hiddenItemCount: Int
    let editors: [EditorApp]
    let onStart: (UUID) -> Void
    let onStop: (UUID) -> Void
    let onOpenURL: (UUID) -> Void
    let onRevealInFinder: (UUID) -> Void
    let onOpenInTerminal: (UUID) -> Void
    let onShowLogs: (UUID) -> Void
    let onOpenEditor: (UUID, UUID) -> Void
    var hosts: MenuBarHostsData = .empty
    var onToggleAppDomain: (UUID, Bool) -> Void = { _, _ in }
    var onToggleHostsProfile: (UUID, Bool) -> Void = { _, _ in }
    var onManageHosts: () -> Void = {}
    var onShowSettings: () -> Void = {}
    var onShowSupport: () -> Void = {}
    var onTurnAllHostsOff: () -> Void = {}
    var onRestoreHosts: () -> Void = {}
    /// 自動の確認で見つかった新しい版。nil なら何も出さない。
    var availableUpdateVersion: String?
    var onShowUpdate: () -> Void = {}

    /// グループが 1 つも無い状態。見出しを一切出さず、従来どおり平坦に描く。
    private var isFlat: Bool {
        sections.count <= 1 && sections.first?.title == nil
    }

    var body: some View {
        Text("AppPlanter")
            .font(.headline)

        if needsTerms {
            termsMenu
        } else {
            mainMenu
        }
    }

    @ViewBuilder
    private var termsMenu: some View {
        Text("Accept the terms of use to start.")
            .foregroundStyle(.secondary)

        Button("Terms of Use…", action: onShowTerms)

        Divider()

        helpButton

        Divider()

        quitButton
    }

    private var helpButton: some View {
        Button("AppPlanter Help") {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "help")
        }
    }

    private var quitButton: some View {
        Button("Quit AppPlanter") {
            NSApplication.shared.terminate(nil)
        }
    }

    @ViewBuilder
    private var mainMenu: some View {
        if runningApps.isEmpty {
            Text("No app running")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            Text("Running: \(runningApps.map(\.name).joined(separator: ", "))")
                .font(.subheadline)
                .foregroundStyle(.green)

            // 起動中アプリも、下の一覧と同じサブメニューで操作できるようにする。
            // 従来どおり、行のクリックで URL を開く。
            ForEach(runningApps) { item in
                runningItemMenu(item)
            }
        }

        Divider()

        Button("Open Window") {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "main")
        }

        Divider()

        if sections.isEmpty {
            // 全部隠しただけの状態を「未登録」と言い切ると誤解を招く。
            Text(hiddenItemCount > 0 ? "All apps are hidden from the menu bar" : "No registered apps")
                .foregroundStyle(.secondary)
        } else if isFlat {
            // グループ未使用時は従来とまったく同じ平坦な並び。
            ForEach(sections[0].items) { item in
                itemMenu(item)
            }
        } else {
            ForEach(sections) { section in
                Section(section.title ?? String(localized: "Ungrouped")) {
                    ForEach(section.items) { item in
                        itemMenu(item)
                    }
                }
            }
        }

        if !hosts.isEmpty {
            Divider()
            hostsMenu
        }

        Divider()

        if let availableUpdateVersion {
            Button(String(format: String(localized: "AppPlanter %@ Is Available…"), availableUpdateVersion)) {
                onShowUpdate()
            }
            Divider()
        }

        // 設定とヘルプはアプリメニュー経由でしか開けなかったので、
        // メニューバー常駐時でも 1 手で開けるようにする。
        Button("Settings…") {
            onShowSettings()
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "main")
        }

        helpButton

        // メイン画面の「開発を応援」を開く。ブラウザは、その画面のボタンを押したときだけ開く。
        Button("Support Development…") {
            onShowSupport()
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "main")
        }

        Divider()

        quitButton
    }

    /// アプリのドメインとプロファイルの ON/OFF。チェックの付いた項目が有効。
    private var hostsMenu: some View {
        Menu {
            if let notice = hosts.notice {
                Text(notice)
                Divider()
            }

            if !hosts.appDomains.isEmpty {
                Section("App Domains") {
                    ForEach(hosts.appDomains) { item in
                        Toggle(item.title, isOn: Binding(
                            get: { item.isOn },
                            set: { onToggleAppDomain(item.id, $0) }
                        ))
                        .disabled(!hosts.canToggle)
                    }
                }
            }

            ForEach(hosts.groups) { group in
                Section(group.name) {
                    ForEach(group.profiles) { item in
                        Toggle(item.title, isOn: Binding(
                            get: { item.isOn },
                            set: { onToggleHostsProfile(item.id, $0) }
                        ))
                        .disabled(!hosts.canToggle)
                    }
                }
            }

            Divider()

            if hosts.canRestore {
                Button("Turn On Previous") { onRestoreHosts() }
                    .disabled(!hosts.canToggle)
            }
            if !hosts.isAllOff {
                Button("Turn All Off") { onTurnAllHostsOff() }
                    .disabled(!hosts.canToggle)
            }

            Button("Manage Hosts…") {
                onManageHosts()
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
        } label: {
            Label("Hosts", systemImage: "list.bullet.rectangle")
        }
    }

    /// 一覧の行。ホバーでサブメニューを開く。
    private func itemMenu(_ item: MenuBarItemData) -> some View {
        Menu {
            itemMenuContent(item)
        } label: {
            itemLabel(item)
        }
    }

    /// 上部の起動中の行。ホバーでサブメニューを開き、URL があればクリックでそのまま開く。
    @ViewBuilder
    private func runningItemMenu(_ item: MenuBarItemData) -> some View {
        if let url = item.localURL {
            Menu {
                itemMenuContent(item)
            } label: {
                runningLabel(String(format: String(localized: "%1$@ — %2$@"), item.name, url))
            } primaryAction: {
                onOpenURL(item.id)
            }
        } else {
            Menu {
                itemMenuContent(item)
            } label: {
                runningLabel(item.name)
            }
        }
    }

    /// 上部の起動中の行のタイトル。印は先頭に付ける。
    private func runningLabel(_ title: String) -> Text {
        Self.runningDotText(title, dotLeading: true)
    }

    @ViewBuilder
    private func itemMenuContent(_ item: MenuBarItemData) -> some View {
        Text(item.workingDirectory)
            .font(.caption)

        Divider()

        Button {
            onStart(item.id)
        } label: {
            Label(item.isRunning ? "Running..." : "Start", systemImage: "play.fill")
        }
        .disabled(item.isRunning || !item.hasCommand)

        Button(role: .destructive) {
            onStop(item.id)
        } label: {
            Label("Stop", systemImage: "stop.fill")
        }
        .disabled(!item.isRunning)

        if item.localURL != nil {
            Button("Open URL") {
                onOpenURL(item.id)
            }
        }

        if !editors.isEmpty {
            Menu("Open in Editor") {
                ForEach(editors) { editor in
                    Button(editor.name) {
                        onOpenEditor(item.id, editor.id)
                    }
                    .disabled(!EditorOpener.isInstalled(editor))
                }
            }
        }

        Button("Open in Terminal") {
            onOpenInTerminal(item.id)
        }

        Button("Reveal in Finder") {
            onRevealInFinder(item.id)
        }

        Button("Show Logs") {
            onShowLogs(item.id)
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "main")
        }
    }

    /// 一覧の行のタイトル。起動中なら名前の後ろに緑の ● を付ける。
    private func itemLabel(_ item: MenuBarItemData) -> Text {
        item.isRunning ? Self.runningDotText(item.name, dotLeading: false) : Text(verbatim: item.name)
    }

    /// 起動中の印（緑の ●）とタイトルを 1 つの Text にする。
    ///
    /// サブメニュー行では画像が落ち（SF Symbols も Label のアイコンも出ない）、HStack に分けた
    /// 要素の色も落ちるので、印は文字にして、色付きの文字列としてタイトルごと 1 つの Text で渡す
    /// （1 つの Text なら文字色が残ることを実機で確認済み）。絵文字の 🟢 はグラデーションが付くので使わない。
    /// `Text + Text` は macOS 26 で非推奨、Text の補間はタイトルが翻訳キー（"%@ %@"）になるので、
    /// AttributedString で組む。
    static func runningDotText(_ title: String, dotLeading: Bool) -> Text {
        var dot = AttributedString("●")
        dot.foregroundColor = .green
        let name = AttributedString(title)
        let space = AttributedString(" ")
        return Text(dotLeading ? dot + space + name : name + space + dot)
    }
}
