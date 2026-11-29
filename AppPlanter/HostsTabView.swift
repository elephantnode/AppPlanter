import SwiftUI
import AppKit

/// 左カラムの選択。アプリのドメインは Apps タブと同じグループで絞り込む。
enum HostsSelection: Hashable {
    case appDomains(AppListSelection)
    case group(UUID)
}

/// Hosts 管理の画面。アプリのドメインと、グループ／プロファイルの ON/OFF を扱う。
///
/// 書き込みの成否はストアが判断する。この画面は状態の表示と操作の受け付けだけを担当し、
/// 失敗は `HostsStore.lastFailure` 経由で `ContentView` のアラートに出る。
struct HostsTabView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var style: Theme.Style { .application(for: colorScheme) }
    @EnvironmentObject var hostsStore: HostsStore
    @EnvironmentObject var httpsStore: HTTPSStore
    @EnvironmentObject var helperManager: HostsHelperManager
    @EnvironmentObject var appStore: AppRegistryStore
    @EnvironmentObject var groupStore: GroupRegistryStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: HostsSelection = .appDomains(.all)
    @State private var editingDomainApp: DevApp?
    /// HTTPS の説明シート。アプリが nil なら、今の設定のまま証明書だけを用意する。
    @State private var httpsSetup: HTTPSSetup?
    @State private var editingGroup: HostsGroup?
    @State private var isShowingNewGroupSheet = false
    @State private var groupToDelete: HostsGroup?
    @State private var editingProfile: HostsProfile?
    @State private var newProfileGroupID: UUID?
    @State private var profileToDelete: HostsProfile?
    @State private var isConfirmingTurnAllOff = false
    @State private var isShowingCurrentHosts = false
    // 左カラムの節の開閉。UI の状態なので設定（UserDefaults・バックアップ）には入れない。
    @SceneStorage("hostsSidebarAppDomainsExpanded") private var isAppDomainsExpanded = true
    @SceneStorage("hostsSidebarHostsGroupsExpanded") private var isHostsGroupsExpanded = true

    init(initialSelection: HostsSelection = .appDomains(.all), showsCurrentHosts: Bool = false) {
        _selection = State(initialValue: initialSelection)
        _isShowingCurrentHosts = State(initialValue: showsCurrentHosts)
    }

    private var configuration: HostsConfiguration { hostsStore.configuration }

    /// ヘルパーが使えない間と、違う版のヘルパーが動いている間は ON/OFF を受け付けない
    /// （押しても必ず失敗するため）。理由はバナーで示す。
    private var canToggle: Bool {
        guard helperManager.status == .enabled, !hostsStore.isApplying else { return false }
        return !helperManager.compatibility.needsUpdate
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            helperBanner
            fileStatusBanner
            HTTPSStatusView(problem: httpsStore.problem, isWorking: httpsStore.isWorking,
                            setUp: { httpsSetup = HTTPSSetup(app: nil) },
                            retry: { Task { await httpsStore.reload() } })

            HSplitView {
                sidebar
                    .frame(minWidth: 180, idealWidth: 220, maxWidth: 300)
                detail
                    .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            helperManager.refresh()
            hostsStore.refresh()
        }
        // システム設定で承認して戻ってきたとき、状態を取り直す。
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            helperManager.refresh()
            hostsStore.refresh()
        }
        .onChange(of: configuration.groups) { _, groups in
            if case .group(let id) = selection, !groups.contains(where: { $0.id == id }) {
                selection = .appDomains(.all)
            }
        }
        // アプリのグループが消えたら「すべて」に戻す（Apps タブと同じ規則）。
        .onChange(of: groupStore.groups) { _, groups in
            if case .appDomains(let appSelection) = selection {
                selection = .appDomains(AppListGrouping.resolvedSelection(appSelection, groups: groups))
            }
        }
        .sheet(item: $editingDomainApp) { app in
            AppDomainEditSheet(app: app)
        }
        .sheet(item: $httpsSetup) { setup in
            HTTPSSetupSheet(hostnames: setup.app.flatMap { configuration.appDomain(for: $0.id)?.hostnames } ?? []) {
                guard let app = setup.app else { return nil }
                let failure = await hostsStore.attempt {
                    HostsConfigurationEditing.settingHTTPS(true, forApp: app.id, in: $0)
                }
                return failure?.message { $0.displayName(apps: appStore.apps, configuration: hostsStore.configuration) }
            }
        }
        .sheet(isPresented: $isShowingNewGroupSheet) {
            HostsGroupEditSheet(originalGroup: nil) { group in
                selection = .group(group.id)
            }
        }
        .sheet(item: $editingGroup) { group in
            HostsGroupEditSheet(originalGroup: group) { _ in }
        }
        .sheet(item: $editingProfile) { profile in
            HostsProfileEditSheet(originalProfile: profile, groupID: profile.groupID)
        }
        .sheet(isPresented: $newProfileGroupID.isPresent()) {
            if let groupID = newProfileGroupID {
                HostsProfileEditSheet(originalProfile: nil, groupID: groupID)
            }
        }
        .confirmationDialog(
            "Delete this hosts group?",
            isPresented: $groupToDelete.isPresent(),
            titleVisibility: .visible
        ) {
            if let group = groupToDelete {
                Button("Delete", role: .destructive) {
                    Task { _ = await hostsStore.removeGroup(group.id) }
                    groupToDelete = nil
                }
                Button("Cancel", role: .cancel) { groupToDelete = nil }
            }
        } message: {
            if let group = groupToDelete {
                Text("\"\(group.name)\" and its profiles will be deleted. Profiles that are on are removed from /etc/hosts.")
            }
        }
        .confirmationDialog(
            "Delete this profile?",
            isPresented: $profileToDelete.isPresent(),
            titleVisibility: .visible
        ) {
            if let profile = profileToDelete {
                Button("Delete", role: .destructive) {
                    Task { _ = await hostsStore.removeProfile(profile.id) }
                    profileToDelete = nil
                }
                Button("Cancel", role: .cancel) { profileToDelete = nil }
            }
        } message: {
            if let profile = profileToDelete {
                Text("\"\(profile.name)\" will be deleted. If it is on, its entries are removed from /etc/hosts.")
            }
        }
        .confirmationDialog("Turn off all hosts entries?", isPresented: $isConfirmingTurnAllOff, titleVisibility: .visible) {
            Button("Turn All Off", role: .destructive) {
                Task { _ = await hostsStore.disableAllAndRemoveBlock() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every app domain and profile is turned off and AppPlanter's section is removed from /etc/hosts. Lines outside that section are not changed. Your settings are kept, and Turn On Previous turns the same entries back on.")
        }
    }

    // MARK: - バナー

    private var helperBanner: some View {
        HostsHelperStatusView(status: helperManager.status, errorMessage: helperManager.lastErrorMessage,
                              install: { helperManager.install() },
                              openSettings: { HostsHelperRegistration.openSystemSettings() },
                              refresh: { helperManager.refresh() },
                              compatibility: helperManager.compatibility,
                              update: { Task { await helperManager.update() } })
    }

    private var fileStatusBanner: some View {
        HostsFileStatusView(status: hostsStore.fileStatus, canToggle: canToggle,
                            reapply: { Task { _ = await hostsStore.reapply() } },
                            turnAllOff: { isConfirmingTurnAllOff = true },
                            reload: { hostsStore.refresh() })
    }

    // MARK: - 左カラム

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(selection: Binding(
                get: { Optional(selection) },
                set: { if let value = $0 { selection = value } }
            )) {
                Section(isExpanded: $isAppDomainsExpanded) {
                    SidebarLabel(title: String(localized: "All"), systemImage: "square.grid.2x2",
                                 isSelected: selection == .appDomains(.all))
                        .tag(HostsSelection.appDomains(.all))
                        .sidebarRow(isSelected: selection == .appDomains(.all))
                    ForEach(groupStore.groups) { group in
                        appGroupSidebarRow(name: group.name, systemImage: "folder", selection: .group(group.id),
                                           hue: QuickSwitcherAppearance.groupHue(group.id, in: groupStore.groups))
                    }
                    appGroupSidebarRow(name: String(localized: "Ungrouped"), systemImage: "tray", selection: .ungrouped)
                } header: {
                    SidebarSectionTitle(title: "App Domains")
                }

                Section(isExpanded: $isHostsGroupsExpanded) {
                    ForEach(configuration.groups) { group in
                        groupSidebarRow(group)
                            .tag(HostsSelection.group(group.id))
                            .sidebarRow(isSelected: selection == .group(group.id))
                            .contextMenu {
                                Button("Edit Group…") { editingGroup = group }
                                Button("Delete Group…", role: .destructive) { groupToDelete = group }
                            }
                    }
                } header: {
                    SidebarSectionTitle(title: "Hosts Groups")
                }
            }
            .listStyle(.sidebar)
            // List 自身の背景を消して、下のパネルの角丸を見せる（Apps タブの GroupSidebarView と同じ）。
            .scrollContentBackground(.hidden)

            ThemedDivider()
            SidebarAddButton(title: "New Hosts Group") { isShowingNewGroupSheet = true }
        }
        .sidebarPanel()
    }

    /// アプリのグループの行。ON のドメインの数を右に出す。
    private func appGroupSidebarRow(name: String, systemImage: String, selection appSelection: AppListSelection, hue: ItemColor.Hue? = nil) -> some View {
        let apps = AppListGrouping.apps(in: appSelection, apps: appStore.apps, groups: groupStore.groups)
        let enabledCount = apps.filter { configuration.appDomain(for: $0.id)?.isEnabled == true }.count
        return HStack {
            SidebarLabel(title: name, systemImage: systemImage, isSelected: selection == .appDomains(appSelection), hue: hue)
            Spacer()
            if enabledCount > 0 {
                SidebarCountBadge(count: enabledCount, isActive: true)
                    .accessibilityLabel(Text("\(enabledCount) on"))
            }
        }
        .tag(HostsSelection.appDomains(appSelection))
        .sidebarRow(isSelected: selection == .appDomains(appSelection))
    }

    private func groupSidebarRow(_ group: HostsGroup) -> some View {
        let enabledCount = configuration.profiles(in: group.id).filter(\.isEnabled).count
        return HStack {
            SidebarLabel(title: group.name, systemImage: group.effectiveMode == .exclusive ? "circle.circle" : "checklist",
                         isSelected: selection == .group(group.id))
            Spacer()
            if enabledCount > 0 {
                SidebarCountBadge(count: enabledCount, isActive: true)
                    .accessibilityLabel(Text("\(enabledCount) on"))
            }
        }
    }

    // MARK: - 右カラム

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .appDomains(let appSelection):
            appDomainsDetail(appSelection)
        case .group(let id):
            if let group = configuration.groups.first(where: { $0.id == id }) {
                groupDetail(group)
            } else {
                appDomainsDetail(.all)
            }
        }
    }

    /// Apps タブと同じ区切りと並び順。「すべて」ではグループごとに見出しを付ける。
    private func appDomainSections(_ appSelection: AppListSelection) -> [AppListSection] {
        switch appSelection {
        case .all:
            return AppListGrouping.sections(apps: appStore.apps, groups: groupStore.groups)
        case .group, .ungrouped:
            let apps = AppListGrouping.apps(in: appSelection, apps: appStore.apps, groups: groupStore.groups)
            let group = groupStore.groups.first { AppListSelection.group($0.id) == appSelection }
            return [AppListSection(group: group, apps: apps)]
        }
    }

    private func appDomainsTitle(_ appSelection: AppListSelection) -> String {
        switch appSelection {
        case .all:
            return String(localized: "App Domains")
        case .group(let id):
            return groupStore.groups.first { $0.id == id }?.name ?? String(localized: "App Domains")
        case .ungrouped:
            return String(localized: "Ungrouped")
        }
    }

    private func appDomainsDetail(_ appSelection: AppListSelection) -> some View {
        let sections = appDomainSections(appSelection)
        return VStack(alignment: .leading, spacing: 8) {
            Text(appDomainsTitle(appSelection)).font(.title3).fontWeight(.semibold)
            Text("Give a registered app its own local domain, such as myapp.test, pointing to this Mac (127.0.0.1 and ::1). When it is on, Open URL uses the domain instead of localhost and keeps the port. With HTTPS, it opens https:// without a browser warning.")
                .font(.callout)
                .foregroundStyle(Theme.mute)
                .fixedSize(horizontal: false, vertical: true)

            if appStore.apps.isEmpty {
                Text("No registered apps")
                    .foregroundStyle(Theme.mute)
                    .padding(.top, 8)
            } else {
                List {
                    ForEach(sections) { section in
                        Section {
                            ForEach(section.apps) { app in
                                appDomainRow(app)
                                    .cardListRow()
                            }
                            if section.apps.isEmpty {
                                Text("No apps in this group")
                                    .font(.caption)
                                    .foregroundStyle(Theme.mute)
                            }
                        } header: {
                            if appSelection == .all {
                                Text(section.name ?? String(localized: "Ungrouped"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.ink)
                                    .textCase(nil)
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .padding(.leading, Theme.Space.md)
    }

    private func appDomainRow(_ app: DevApp) -> some View {
        let binding = configuration.appDomain(for: app.id)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Space.md) {
                appDomainSummary(app, binding: binding)
                Spacer(minLength: Theme.Space.sm)
                appDomainActions(app, binding: binding)
            }
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                appDomainSummary(app, binding: binding)
                HStack { Spacer(minLength: 0); appDomainActions(app, binding: binding) }
            }
        }
        .themedCard(padding: Theme.Space.md, isHighlighted: binding?.isEnabled == true)
    }

    private func entryIcon(_ symbol: String, isOn: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(isOn
                             ? (colorScheme == .dark ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.accentGradient))
                             : AnyShapeStyle(Theme.faint))
            .frame(width: 30, height: 30)
            .background(isOn ? Theme.accent.opacity(0.12) : Theme.subtleFill,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            .accessibilityHidden(true)
    }

    private func appDomainSummary(_ app: DevApp, binding: AppDomainBinding?) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.sm) {
            entryIcon("globe", isOn: binding?.isEnabled == true)
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(app.name).font(Theme.Typography.rowTitle).lineLimit(2).help(app.name)
                if let binding, !binding.hostnames.isEmpty {
                    Text(binding.hostnames.joined(separator: ", "))
                        .font(Theme.Typography.code)
                        .foregroundStyle(binding.isEnabled ? Theme.ink : Theme.mute)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(binding.hostnames.joined(separator: ", "))
                        .textSelection(.enabled)
                } else {
                    Text("No domain").font(.caption).foregroundStyle(Theme.faint)
                }
            }
        }
    }

    private func appDomainActions(_ app: DevApp, binding: AppDomainBinding?) -> some View {
        HStack(spacing: Theme.Space.sm) {
            if let binding, !binding.hostnames.isEmpty {
                HTTPSToggle(app: app, binding: binding) { httpsSetup = HTTPSSetup(app: app) }
            }
            Button(binding == nil ? "Add Domain…" : "Edit…") { editingDomainApp = app }
                .buttonStyle(SecondaryPillButtonStyle())
            Toggle(isOn: Binding(
                get: { binding?.isEnabled ?? false },
                set: { newValue in Task { _ = await hostsStore.setAppDomain(app.id, enabled: newValue) } }
            )) {
                Text(String(format: String(localized: "Use domain for %@"), app.name))
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(Theme.controlAccent)
            .disabled(binding == nil || !canToggle)
        }
        .fixedSize()
    }

    private func groupDetail(_ group: HostsGroup) -> some View {
        let profiles = configuration.profiles(in: group.id)
        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.md) {
                    groupTitle(group)
                    Spacer(minLength: Theme.Space.sm)
                    groupControls(group)
                }
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    groupTitle(group)
                    groupControls(group)
                }
            }

            Text(group.effectiveMode == .exclusive
                 ? String(localized: "Turning a profile on turns the others in this group off. All can be off.")
                 : String(localized: "Any number of profiles in this group can be on at the same time."))
                .font(.callout)
                .foregroundStyle(Theme.mute)

            if profiles.isEmpty {
                Text("No profiles in this group")
                    .foregroundStyle(Theme.mute)
                    .padding(.top, 8)
            } else {
                List(profiles) { profile in
                    profileRow(profile)
                        .cardListRow()
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }

            Button {
                newProfileGroupID = group.id
            } label: {
                Label("New Profile", systemImage: "plus")
            }
        }
        .padding(.leading, Theme.Space.md)
    }

    private func groupTitle(_ group: HostsGroup) -> some View {
        Text(group.name).font(.title3.weight(.semibold))
            .lineLimit(2).help(group.name)
    }

    private func groupControls(_ group: HostsGroup) -> some View {
        HStack(spacing: Theme.Space.sm) {
            if HostsFeatures.exclusiveGroups {
                Picker("Mode", selection: Binding(
                    get: { group.mode },
                    set: { mode in
                        var updated = group
                        updated.mode = mode
                        Task { _ = await hostsStore.saveGroup(updated) }
                    }
                )) {
                    Text("One at a time").tag(HostsGroupMode.exclusive)
                    Text("Multiple").tag(HostsGroupMode.multiple)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(hostsStore.isApplying)
            }

            Menu {
                Button("Edit Group…") { editingGroup = group }
                Button("Delete Group…", role: .destructive) { groupToDelete = group }
            } label: {
                Label("Group Actions", systemImage: "ellipsis")
                    .frame(width: Theme.Metrics.controlHeight, height: Theme.Metrics.controlHeight)
            }
            .labelStyle(.iconOnly)
            .accessibilityLabel(Text(String(format: String(localized: "Actions for %@"), group.name)))
            .help("Group Actions")
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .fixedSize()
    }

    private func profileRow(_ profile: HostsProfile) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Space.md) {
                profileDetails(profile)
                Spacer(minLength: Theme.Space.sm)
                profileActions(profile)
            }
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                profileDetails(profile)
                HStack { Spacer(minLength: 0); profileActions(profile) }
            }
        }
        .themedCard(padding: Theme.Space.md, isHighlighted: profile.isEnabled)
    }

    private func profileDetails(_ profile: HostsProfile) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.sm) {
            entryIcon("list.bullet.rectangle", isOn: profile.isEnabled)
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(profile.name).font(Theme.Typography.rowTitle).lineLimit(2).help(profile.name)
                Text(profileSummary(profile))
                    .font(Theme.Typography.code)
                    .foregroundStyle(Theme.mute)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(HostsProfileText.format(profile.entries))
                    .textSelection(.enabled)
            }
        }
    }

    private func profileActions(_ profile: HostsProfile) -> some View {
        HStack(spacing: Theme.Space.sm) {
            Button { editingProfile = profile } label: {
                Label("Edit…", systemImage: "pencil")
            }
            .buttonStyle(CircleIconButtonStyle())
            .help("Edit…")
            .accessibilityLabel(Text(String(format: String(localized: "Edit %@"), profile.name)))
            Button(role: .destructive) { profileToDelete = profile } label: {
                Label("Delete…", systemImage: "trash")
            }
            .buttonStyle(CircleIconButtonStyle(tint: Theme.danger))
            .help("Delete…")
            .accessibilityLabel(Text(String(format: String(localized: "Delete %@"), profile.name)))
            Toggle(isOn: Binding(
                get: { profile.isEnabled },
                set: { newValue in Task { _ = await hostsStore.setProfile(profile.id, enabled: newValue) } }
            )) {
                Text(String(format: String(localized: "Turn on %@"), profile.name))
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(Theme.controlAccent)
            .disabled(!canToggle || profile.entries.isEmpty)
        }
        .fixedSize()
    }

    private func profileSummary(_ profile: HostsProfile) -> String {
        guard !profile.entries.isEmpty else { return String(localized: "No entries") }
        let shown = profile.entries.prefix(3).map { "\($0.address) \($0.hostname)" }
        let rest = profile.entries.count - shown.count
        return shown.joined(separator: ", ") + (rest > 0 ? String(format: String(localized: " and %lld more"), Int64(rest)) : "")
    }

    // MARK: - 下部

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup(isExpanded: $isShowingCurrentHosts) {
                currentHostsView
            } label: {
                // macOS の DisclosureGroup は三角形しか反応しないので、見出しの文字でも開閉させる。
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: Theme.Motion.panelDuration)) { isShowingCurrentHosts.toggle() }
                } label: {
                    Text("Current /etc/hosts")
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            HStack {
                if helperManager.status == .enabled {
                    // 誤操作を避けるため、アンインストールは 設定 > 一般 に置いている。
                    Label("Helper installed", systemImage: "checkmark.shield")
                        .font(.caption)
                        .foregroundStyle(Theme.mute)
                }
                Spacer()
                if configuration.canRestoreLastEnabled {
                    Button("Turn On Previous") {
                        Task { _ = await hostsStore.restoreLastEnabled() }
                    }
                    .buttonStyle(PrimaryPillButtonStyle())
                    .help("Turn back on the entries that were on before Turn All Off.")
                    .disabled(!canToggle)
                }
                Button("Turn All Off…", role: .destructive) { isConfirmingTurnAllOff = true }
                    .buttonStyle(SecondaryPillButtonStyle(tint: Theme.danger))
                    .disabled(!canToggle || configuration.isAllOff)
            }
        }
    }

    private var currentHostsView: some View {
        VStack(alignment: .trailing, spacing: 4) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(highlightedLines.enumerated()), id: \.offset) { _, line in
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(Theme.Typography.code)
                            .foregroundStyle(line.isManaged ? Theme.accent : Theme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .textSelection(.enabled)
                .padding(8)
            }
            .frame(height: 180)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.input))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.input).stroke(style.border(increasedContrast: contrast == .increased), lineWidth: contrast == .increased ? 1 : 0.5))

            HStack {
                Text("Lines in AppPlanter's section are highlighted. Lines outside it are never changed.")
                    .font(.caption)
                    .foregroundStyle(Theme.mute)
                Spacer()
                Button("Reload") { hostsStore.refresh() }
            }
        }
        .padding(.top, 4)
    }

    private struct HighlightedLine {
        let text: String
        let isManaged: Bool
    }

    private var highlightedLines: [HighlightedLine] {
        guard let text = hostsStore.fileText else { return [] }
        let lines = text.components(separatedBy: "\n")
        let managedRange: ClosedRange<Int>?
        if case .present(let range) = HostsFileDocument.blockState(in: text) {
            managedRange = range
        } else {
            managedRange = nil
        }
        return lines.enumerated().map { index, line in
            HighlightedLine(
                text: line.trimmingCharacters(in: CharacterSet(charactersIn: "\r")),
                isManaged: managedRange?.contains(index) ?? false
            )
        }
    }
}

private struct HTTPSSetup: Identifiable {
    let id = UUID()
    let app: DevApp?
}
