import SwiftUI

struct AppsTabView: View {
    @EnvironmentObject var appStore: AppRegistryStore
    @EnvironmentObject var processManager: ProcessManager
    @EnvironmentObject var editorStore: EditorRegistryStore
    @EnvironmentObject var groupStore: GroupRegistryStore
    @EnvironmentObject var hostsStore: HostsStore
    @EnvironmentObject var httpsStore: HTTPSStore
    @EnvironmentObject var helperManager: HostsHelperManager
    /// エージェントが起動したアプリの印だけに使う。要求が来るたびに描き直すが、要求はまれなので気にしない。
    @EnvironmentObject var agentService: AgentService

    @Binding var editingApp: DevApp?
    @Binding var isShowingNewAppSheet: Bool
    @Binding var appToDelete: DevApp?
    @Binding var selectedTab: MainTab

    @State private var actionError: (title: String, message: String)?
    @State private var searchText = ""
    @State private var selection: AppListSelection = .all
    // 中身の変化は行の部品だけが見る。ここで監視すると、動かすたびに一覧全体を描き直す。
    @State private var reorderController = AppRowReorderController()

    @State private var isShowingNewGroupSheet = false
    @State private var editingGroup: AppGroup?
    @State private var groupToDelete: AppGroup?

    private var isSearching: Bool { !searchText.isEmpty }

    /// 見出しは表示対象が複数グループにまたがるときだけ出す。
    /// 単一グループ（または未分類）を選んでいるときはフラットに並べる。
    private var showsSectionHeaders: Bool {
        isSearching || selection == .all
    }

    private func filtered(_ apps: [DevApp]) -> [DevApp] {
        guard isSearching else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.workingDirectory.localizedCaseInsensitiveContains(searchText)
        }
    }

    /// 検索中は左カラムの選択を無視して全アプリから探す。
    private var visibleSections: [AppListSection] {
        guard !isSearching else {
            return AppListGrouping.sections(apps: appStore.apps, groups: groupStore.groups)
                .compactMap { section in
                    let matched = filtered(section.apps)
                    return matched.isEmpty ? nil : AppListSection(group: section.group, apps: matched)
                }
        }

        switch selection {
        case .all:
            return AppListGrouping.sections(apps: appStore.apps, groups: groupStore.groups)
        case .group, .ungrouped:
            let apps = AppListGrouping.apps(in: selection, apps: appStore.apps, groups: groupStore.groups)
            let group = groupStore.groups.first { AppListSelection.group($0.id) == selection }
            return [AppListSection(group: group, apps: apps)]
        }
    }

    var body: some View {
        HSplitView {
            GroupSidebarView(
                selection: $selection,
                onNewGroup: { isShowingNewGroupSheet = true },
                onEditGroup: { editingGroup = $0 },
                onDeleteGroup: { groupToDelete = $0 }
            )
            .frame(minWidth: 180, idealWidth: 220, maxWidth: 320)

            detailColumn
                .frame(minWidth: 460)
        }
        // グループが消えたら選択を「すべて」に戻す。
        .onChange(of: groupStore.groups) { _, groups in
            selection = AppListGrouping.resolvedSelection(selection, groups: groups)
        }
        .sheet(isPresented: $isShowingNewGroupSheet) {
            EditGroupSheet(originalGroup: nil) { newGroup in
                groupStore.add(newGroup)
                selection = .group(newGroup.id)
            }
        }
        .sheet(item: $editingGroup) { group in
            EditGroupSheet(originalGroup: group) { updated in
                groupStore.update(updated)
            }
        }
        .confirmationDialog(
            "Delete this group?",
            isPresented: $groupToDelete.isPresent(),
            titleVisibility: .visible
        ) {
            if let group = groupToDelete {
                Button("Delete", role: .destructive) {
                    // 先にアプリの所属を外してからグループを消す。途中で落ちても
                    // 「空のグループ」で済み、宙に浮いた groupID は残らない。
                    appStore.clearGroup(group.id)
                    groupStore.remove(group)
                    groupToDelete = nil
                }
                Button("Cancel", role: .cancel) {
                    groupToDelete = nil
                }
            }
        } message: {
            if let group = groupToDelete {
                Text("This will permanently delete \"\(group.name)\". Apps in this group are not deleted; they move to Ungrouped.")
            }
        }
    }

    // MARK: - 右カラム

    @ViewBuilder
    private var detailColumn: some View {
        if appStore.apps.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "leaf")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(Theme.accentGradient)
                Text("No registered apps")
                    .font(.title3.weight(.semibold))
                Button { isShowingNewAppSheet = true } label: {
                    Label("New App", systemImage: "plus")
                }
                .buttonStyle(PrimaryPillButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 8) {
                searchField

                List {
                    ForEach(visibleSections) { section in
                        Section {
                            ForEach(section.apps) { app in
                                // 検索で絞られている間は、見えている順と apps 配列の順が
                                // 一致しないので並び替えさせない。
                                appRow(app, sectionIDs: isSearching ? nil : section.apps.map(\.id))
                                    .modifier(AppRowReorderAppearance(appID: app.id, controller: reorderController))
                                    .cardListRow()
                            }

                            if section.apps.isEmpty {
                                Text("No apps in this group")
                                    .font(.caption)
                                    .foregroundStyle(Theme.mute)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                            }
                        } header: {
                            if showsSectionHeaders {
                                sectionHeader(section)
                            }
                        }
                    }

                    if visibleSections.isEmpty && isSearching {
                        Text("No results for \"\(searchText)\"")
                            .foregroundStyle(Theme.mute)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 40)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .alert(actionError?.title ?? "", isPresented: .init(
                    get: { actionError != nil },
                    set: { if !$0 { actionError = nil } }
                )) {
                    Button("OK") { actionError = nil }
                } message: {
                    Text(actionError?.message ?? "")
                }
            }
            .padding(.leading, 8)
        }
    }

    private var searchField: some View {
        ThemedSearchField(prompt: "Search apps…", text: $searchText)
    }

    @ViewBuilder
    private func sectionHeader(_ section: AppListSection) -> some View {
        let runningCount = section.apps.filter { processManager.isRunning(app: $0) }.count

        HStack(spacing: 8) {
            Text(section.name ?? String(localized: "Ungrouped"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.ink)
                .textCase(nil)

            if runningCount > 0 {
                if runningCount == section.apps.count {
                    Label("Running", systemImage: "circle.fill")
                        .foregroundStyle(Theme.success)
                        .font(.caption)
                        .textCase(nil)
                } else {
                    Label("\(runningCount)/\(section.apps.count) Running", systemImage: "circle.lefthalf.filled")
                        .foregroundStyle(Theme.warning)
                        .font(.caption)
                        .textCase(nil)
                }
            }
        }
    }

    @ViewBuilder
    private func appRow(_ app: DevApp, sectionIDs: [UUID]?) -> some View {
        HStack(alignment: .top, spacing: 6) {
            if let sectionIDs {
                AppRowHandle(appID: app.id, sectionIDs: sectionIDs, controller: reorderController) { movedID, edge, targetID in
                    guard let move = AppOrdering.move(movedID, to: edge, of: targetID, within: sectionIDs) else { return }
                    appStore.move(from: move.source, to: move.destination, within: sectionIDs)
                }
            }
            appRowContent(app)
        }
        .themedCard(padding: Theme.Space.md, isHighlighted: processManager.isRunning(app: app))
        // 左カラムのグループ行へ落として所属を変える。
        // 並び替えはつまみ（AppRowHandle）で行う。List の onMove と併用しないこと。
        .onDrag { DevAppDrag.itemProvider(for: app) }
        .contextMenu {
            if let sectionIDs { reorderItems(app, sectionIDs: sectionIDs) }
            appManagementItems(app)
        }
    }

    /// 並び替えをドラッグせずに行う。
    @ViewBuilder
    private func reorderItems(_ app: DevApp, sectionIDs: [UUID]) -> some View {
        let index = sectionIDs.firstIndex(of: app.id) ?? 0
        Button("Move Up") { appStore.move(from: [index], to: index - 1, within: sectionIDs) }
            .disabled(index == 0)
        Button("Move Down") { appStore.move(from: [index], to: index + 2, within: sectionIDs) }
            .disabled(index >= sectionIDs.count - 1)
        Divider()
    }

    /// ドラッグの代替手段。ドラッグが使えない環境でも所属を変えられるようにする。
    @ViewBuilder
    private func moveToGroupMenu(_ app: DevApp) -> some View {
        Menu("Move to Group") {
            Button("Ungrouped") {
                appStore.setGroup(nil, for: [app.id])
            }
            .disabled(app.groupID == nil)

            if !groupStore.groups.isEmpty {
                Divider()
                ForEach(groupStore.groups) { group in
                    Button(group.name) {
                        appStore.setGroup(group.id, for: [app.id])
                    }
                    .disabled(app.groupID == group.id)
                }
            }
        }
    }

    /// アプリのドメインと ON/OFF。ON にすると Open URL が localhost の代わりにこのドメインを使う。
    private func domainRow(_ app: DevApp, binding: AppDomainBinding) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "globe")
                .foregroundStyle(binding.isEnabled ? Theme.success : Theme.mute)
                .accessibilityHidden(true)
            Text(binding.hostnames.joined(separator: ", "))
                .font(.caption.monospaced())
                .foregroundStyle(binding.isEnabled ? Theme.ink : Theme.mute)
                .lineLimit(2)
                .truncationMode(.middle)
                .help(binding.hostnames.joined(separator: ", "))
            Toggle(isOn: Binding(
                get: { binding.isEnabled },
                set: { newValue in Task { _ = await hostsStore.setAppDomain(app.id, enabled: newValue) } }
            )) {
                Text(String(format: String(localized: "Use domain for %@"), app.name))
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(Theme.controlAccent)
            .controlSize(.mini)
            .fixedSize()
            .disabled(helperManager.status != .enabled || hostsStore.isApplying)
            .help(helperManager.status == .enabled
                  ? String(localized: "Turn this app's domain on or off in /etc/hosts")
                  : String(localized: "Install the hosts helper in the Hosts tab to turn domains on"))
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func appRowContent(_ app: DevApp) -> some View {
        let isRunning = processManager.isRunning(app: app)
        let hasCommand = !app.shellCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack(alignment: .center, spacing: 8) {
                QuickSwitcherLetterTile(app: app, size: 26)
                Text(app.name)
                    .font(Theme.Typography.rowTitle)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(app.name)

                if !app.showsInMenuBar {
                    Image(systemName: "eye.slash")
                        .font(.caption)
                        .foregroundStyle(Theme.mute)
                        .help("Hidden from the menu bar")
                        .accessibilityLabel("Hidden from the menu bar")
                }

                Spacer()

                if isRunning {
                    if let agent = agentService.startedBy(app) {
                        Label(agent, systemImage: "sparkles")
                            .font(.caption)
                            .lineLimit(1)
                            .foregroundStyle(Theme.mute)
                            .help(String(format: String(localized: "Started by the AI agent “%@”."), agent))
                            .accessibilityLabel(String(format: String(localized: "Started by the AI agent “%@”."), agent))
                    }
                    StatusPill(title: String(localized: "Running"), color: Theme.success).fixedSize()
                } else {
                    StatusPill(title: String(localized: "Stopped"), color: Theme.mute).fixedSize()
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                MetaLine(systemImage: "folder", text: app.workingDirectory)
                if hasCommand {
                    MetaLine(systemImage: "terminal", text: app.shellCommand)
                }
            }

            if let binding = hostsStore.configuration.appDomain(for: app.id), !binding.hostnames.isEmpty {
                domainRow(app, binding: binding)
            }

            if let resolvedURL = processManager.resolvedURL(for: app, preferredHost: hostsStore.activeHostname(for: app.id), httpsPort: httpsStore.activePort(for: app.id)) {
                if isRunning {
                    Button {
                        processManager.openLocalURL(for: app, preferredHost: hostsStore.activeHostname(for: app.id), httpsPort: httpsStore.activePort(for: app.id)) { message in
                            actionError = (String(localized: "Could not open URL"), message)
                        }
                    } label: {
                        Label(resolvedURL, systemImage: "arrow.up.right")
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .buttonStyle(SecondaryPillButtonStyle(tint: Theme.accent))
                } else {
                    Label(resolvedURL, systemImage: "link")
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(Theme.faint)
                }
            }

            ViewThatFits(in: .horizontal) {
                appActions(app, compact: false)
                appActions(app, compact: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 全エディタを直接選べるようにし、幅が足りない場合はアイコンを下段で折り返す。
    private func appActions(_ app: DevApp, compact: Bool) -> some View {
        let isRunning = processManager.isRunning(app: app)
        let hasCommand = !app.shellCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack(spacing: Theme.Space.sm) {
                if isRunning {
                    Button(role: .destructive) { processManager.stop(app: app) } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                    .buttonStyle(SecondaryPillButtonStyle(tint: Theme.danger))
                    .fixedSize()
                } else {
                    Button { processManager.start(app: app) } label: {
                        Label("Start", systemImage: "play.fill")
                    }
                    .buttonStyle(PrimaryPillButtonStyle())
                    .disabled(!hasCommand)
                    .fixedSize()
                }

                Button {
                    processManager.selectLog(for: app)
                    selectedTab = .logs
                } label: {
                    Label("Logs", systemImage: "text.alignleft")
                }
                .buttonStyle(SecondaryPillButtonStyle())
                .fixedSize()

                Spacer(minLength: Theme.Space.sm)

                if !compact {
                    HStack(spacing: Theme.Space.sm) { editorIcons(for: app) }
                        .fixedSize()
                }

                Menu { appManagementItems(app) } label: {
                    Label("App Actions", systemImage: "ellipsis")
                        .frame(width: Theme.Metrics.controlHeight, height: Theme.Metrics.controlHeight)
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(Text(String(format: String(localized: "Actions for %@"), app.name)))
                .help("App Actions")
            }
            if compact && !editorStore.editors.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Theme.Metrics.controlHeight,
                                                      maximum: Theme.Metrics.controlHeight),
                                            spacing: Theme.Space.sm)],
                          alignment: .leading, spacing: Theme.Space.sm) {
                    editorIcons(for: app)
                }
            }
        }
    }

    private func editorIcons(for app: DevApp) -> some View {
        ForEach(editorStore.editors) { editor in
            EditorIconButton(editor: editor, size: Theme.Metrics.controlHeight) {
                openEditor(editor, for: app)
            }
        }
    }

    private func openEditor(_ editor: EditorApp, for app: DevApp) {
        EditorOpener.open(app: app, in: editor) { message in
            actionError = (String(localized: "Could not open editor"), message)
        }
    }

    /// 操作メニューと右クリックで同じ経路を提供する。実行中の編集・削除は引き続き禁止する。
    @ViewBuilder
    private func appManagementItems(_ app: DevApp) -> some View {
        let isRunning = processManager.isRunning(app: app)
        Button { editingApp = app } label: { Label("Edit", systemImage: "pencil") }
            .disabled(isRunning)
        moveToGroupMenu(app)
        ItemColorMenu(color: app.color) { appStore.setColor($0, for: app.id) }
        Button(app.showsInMenuBar ? "Hide from Menu Bar" : "Show in Menu Bar") {
            appStore.setShowsInMenuBar(!app.showsInMenuBar, for: app.id)
        }
        Divider()
        Button { processManager.revealInFinder(for: app) } label: { Label("Finder", systemImage: "folder") }
        Button {
            processManager.openInTerminal(for: app, terminalPath: editorStore.preferredTerminal?.appPath) { message in
                actionError = (String(localized: "Could not open Terminal"), message)
            }
        } label: { Label("Terminal", systemImage: "apple.terminal") }
        Divider()
        Button(role: .destructive) { appToDelete = app } label: { Label("Delete", systemImage: "trash") }
            .disabled(isRunning)
    }
}
