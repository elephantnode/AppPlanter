import SwiftUI

/// Apps 画面の左カラム。グループの一覧・作成・並べ替え・名前変更・削除と、
/// アプリをドロップして所属を変える受け口を兼ねる。
struct GroupSidebarView: View {
    @EnvironmentObject var appStore: AppRegistryStore
    @EnvironmentObject var groupStore: GroupRegistryStore
    @EnvironmentObject var processManager: ProcessManager

    @Binding var selection: AppListSelection

    var onNewGroup: () -> Void
    var onEditGroup: (AppGroup) -> Void
    var onDeleteGroup: (AppGroup) -> Void

    /// ドロップ先としてハイライト中の行。
    @State private var dropTarget: AppListSelection?
    @State private var hoveredGroupID: UUID?

    /// List は Binding<Selection?> を要求する。nil 代入（選択解除）は無視して
    /// 常にどこか 1 つが選ばれている状態を保つ。
    private var listSelection: Binding<AppListSelection?> {
        Binding(
            get: { selection },
            set: { if let newValue = $0 { selection = newValue } }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            List(selection: listSelection) {
                // Hosts タブの左カラムと同じく見出し付きの節に入れて、行の文字サイズと色をそろえる。
                Section {
                    fixedRow(.all, title: String(localized: "All"), systemImage: "square.grid.2x2")

                    ForEach(groupStore.groups) { group in
                        groupRow(group)
                            .tag(AppListSelection.group(group.id))
                            .sidebarRow(isSelected: selection == .group(group.id))
                    }
                    .onMove { source, destination in
                        groupStore.move(from: source, to: destination)
                    }

                    fixedRow(.ungrouped, title: String(localized: "Ungrouped"), systemImage: "tray")
                } header: {
                    SidebarSectionTitle(title: "Groups")
                }
            }
            .listStyle(.sidebar)
            // List 自身の背景を消して、下のパネルの角丸を見せる。
            .scrollContentBackground(.hidden)

            ThemedDivider()

            SidebarAddButton(title: "New Group", action: onNewGroup)
        }
        .sidebarPanel()
    }


    // MARK: - Rows

    /// 「すべて」「未分類」の固定行。
    @ViewBuilder
    private func fixedRow(_ target: AppListSelection, title: String, systemImage: String) -> some View {
        let apps = AppListGrouping.apps(in: target, apps: appStore.apps, groups: groupStore.groups)

        HStack {
            SidebarLabel(title: title, systemImage: systemImage, isSelected: selection == target)
            Spacer()
            SidebarCountBadge(count: apps.count)
        }
        .padding(.vertical, 2)
        .background(dropHighlight(for: target))
        .contentShape(Rectangle())
        .tag(target)
        .sidebarRow(isSelected: selection == target)
        // 「すべて」に落としても意味が無いので受け付けない。
        .modifier(AppDropTarget(
            isEnabled: target != .all,
            isTargeted: dropBinding(for: target),
            onDrop: { assign(appID: $0, to: nil) }
        ))
    }

    @ViewBuilder
    private func groupRow(_ group: AppGroup) -> some View {
        let apps = appStore.apps.filter { $0.groupID == group.id }
        let anyRunning = apps.contains { processManager.isRunning(app: $0) }
        let isHovered = hoveredGroupID == group.id

        HStack(spacing: 4) {
            SidebarLabel(title: group.name, systemImage: "folder", isSelected: selection == .group(group.id),
                         hue: QuickSwitcherAppearance.groupHue(group.id, in: groupStore.groups))

            if !group.showsInMenuBar {
                Image(systemName: "eye.slash")
                    .font(.caption)
                    .foregroundStyle(Theme.mute)
                    .help("This group is hidden from the menu bar")
                    .accessibilityLabel("This group is hidden from the menu bar")
            }

            Spacer(minLength: 0)

            Menu {
                groupMenuItems(group, anyRunning: anyRunning)
            } label: {
                Label("Group Actions", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(isHovered ? Theme.ink : Theme.mute)
                    .frame(width: Theme.Metrics.controlHeight, height: Theme.Metrics.controlHeight)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            // hoverに依存せず、キーボードでも常に操作へ到達できるようにする。
            .accessibilityLabel(Text(String(format: String(localized: "Actions for %@"), group.name)))
            .help("Group Actions")

            SidebarCountBadge(count: apps.count)
        }
        .padding(.vertical, 2)
        .background(dropHighlight(for: .group(group.id)))
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering { hoveredGroupID = group.id }
            else if hoveredGroupID == group.id { hoveredGroupID = nil }
        }
        .contextMenu {
            groupMenuItems(group, anyRunning: anyRunning)
        }
        .modifier(AppDropTarget(
            isEnabled: true,
            isTargeted: dropBinding(for: .group(group.id)),
            onDrop: { assign(appID: $0, to: group.id) }
        ))
    }

    /// 右クリックメニューと ⋯ ボタンで同じ内容を使う。
    @ViewBuilder
    private func groupMenuItems(_ group: AppGroup, anyRunning: Bool) -> some View {
        Button("Edit Group…") { onEditGroup(group) }
        ItemColorMenu(color: group.color) { color in
            var updated = group
            updated.color = color
            groupStore.update(updated)
        }
        Button(group.showsInMenuBar ? "Hide Group from Menu Bar" : "Show Group in Menu Bar") {
            var updated = group
            updated.showsInMenuBar.toggle()
            groupStore.update(updated)
        }
        Divider()
        Button("Delete", role: .destructive) { onDeleteGroup(group) }
            .disabled(anyRunning)
    }


    // MARK: - Drop

    private func dropBinding(for target: AppListSelection) -> Binding<Bool> {
        Binding(
            get: { dropTarget == target },
            set: { isTargeted in
                if isTargeted { dropTarget = target }
                else if dropTarget == target { dropTarget = nil }
            }
        )
    }

    /// 行の内容の背面に敷く。listRowBackground だと選択中のハイライトを
    /// 打ち消してしまうため、行の中に置いている。
    private func dropHighlight(for target: AppListSelection) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Color.accentColor.opacity(dropTarget == target ? 0.25 : 0))
    }

    /// 受け取った ID が登録済みのときだけ所属を変える。
    private func assign(appID: UUID, to groupID: UUID?) {
        guard appStore.apps.contains(where: { $0.id == appID }) else { return }
        appStore.setGroup(groupID, for: [appID])
    }
}

/// 行に `.onDrop` を条件付きで付けるためのラッパ。
/// 「すべて」行だけドロップを受けたくないが、修飾子の有無は if では書けない。
private struct AppDropTarget: ViewModifier {
    let isEnabled: Bool
    @Binding var isTargeted: Bool
    let onDrop: (UUID) -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content.onDrop(of: [DevAppDrag.contentType], isTargeted: $isTargeted) { providers in
                guard let provider = providers.first else { return false }
                provider.loadDataRepresentation(forTypeIdentifier: DevAppDrag.typeIdentifier) { data, _ in
                    guard let data, let id = DevAppDrag.decodeAppID(data) else { return }
                    Task { @MainActor in onDrop(id) }
                }
                return true
            }
        } else {
            content
        }
    }
}
