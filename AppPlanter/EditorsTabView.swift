import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct EditorsTabView: View {
    @EnvironmentObject var editorStore: EditorRegistryStore

    let onAddEditor: () -> Void

    @State private var editorToDelete: EditorApp?
    @State private var editorToEdit: EditorApp?
    /// 見るのは行ごとの `AppRowReorderAppearance` だけ。この画面で観察すると、動かすたびに一覧全体を描き直す。
    @State private var reorderController = AppRowReorderController()

    var body: some View {
        // 並び替えのつまみは NSTableView の行の位置で挿入先を決めるので、ScrollView ではなく List にする。
        List {
            Section {
                terminalSection
                    .cardListRow()
            } header: {
                sectionTitle("Terminal")
            }

            Section {
                if editorStore.editors.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.md) {
                        Text("No registered editors")
                            .foregroundStyle(Theme.mute)
                        Button("New Editor") { onAddEditor() }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .themedCard(padding: Theme.Space.md)
                    .cardListRow()
                } else {
                    let editorIDs = editorStore.editors.map(\.id)
                    ForEach(editorStore.editors) { editor in
                        editorRow(editor, editorIDs: editorIDs)
                            .modifier(AppRowReorderAppearance(appID: editor.id, controller: reorderController))
                            .cardListRow()
                    }
                }
            } header: {
                sectionTitle("Editors")
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .sheet(item: $editorToEdit) { editor in
            EditorEditSheet(originalEditor: editor) { updated in
                editorStore.update(updated)
            }
        }
        .confirmationDialog(
            "Delete this editor?",
            isPresented: $editorToDelete.isPresent(),
            titleVisibility: .visible
        ) {
            if let editor = editorToDelete {
                Button("Delete", role: .destructive) {
                    editorStore.remove(editor)
                    editorToDelete = nil
                }
                Button("Cancel", role: .cancel) {
                    editorToDelete = nil
                }
            }
        } message: {
            if let editor = editorToDelete {
                Text("This will delete \"\(editor.name)\".")
            }
        }
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(Theme.ink)
            .textCase(nil)
    }

    // MARK: - Editor row

    /// 並び替えはアプリの一覧と同じく、つまみ（AppRowHandle）で行う。List の onMove と併用しないこと。
    private func editorRow(_ editor: EditorApp, editorIDs: [UUID]) -> some View {
        HStack(alignment: .top, spacing: 6) {
            AppRowHandle(appID: editor.id, sectionIDs: editorIDs, controller: reorderController) { movedID, edge, targetID in
                guard let move = AppOrdering.move(movedID, to: edge, of: targetID, within: editorIDs) else { return }
                editorStore.move(from: move.source, to: move.destination, within: editorIDs)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.md) {
                    editorSummary(editor)
                    Spacer(minLength: Theme.Space.md)
                    editorActions(editor)
                }
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    editorSummary(editor)
                    HStack {
                        Spacer(minLength: 0)
                        editorActions(editor)
                    }
                }
            }
        }
        .themedCard(padding: Theme.Space.md)
        .contextMenu { editorManagementItems(editor) }
    }

    private func editorSummary(_ editor: EditorApp) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.md) {
            EditorIconView(editor: editor, size: 36)
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(editor.name)
                    .font(Theme.Typography.rowTitle)
                    .lineLimit(2)
                    .help(editor.name)
                if !editor.isCommandOnly {
                    MetaLine(systemImage: "app", text: editor.appPath)
                }
                Text("Label: \(editor.shortLabel)")
                    .font(.caption)
                    .foregroundStyle(Theme.mute)
                    .lineLimit(1)
                    .help(editor.shortLabel)
                openMethodLabel(editor)
            }
        }
    }

    private func editorActions(_ editor: EditorApp) -> some View {
        HStack(spacing: Theme.Space.sm) {
            Button { editorToEdit = editor } label: {
                Label("Edit...", systemImage: "pencil")
            }
            .buttonStyle(SecondaryPillButtonStyle())

            Menu { editorManagementItems(editor) } label: {
                Label("Editor Actions", systemImage: "ellipsis")
                    .frame(width: Theme.Metrics.controlHeight, height: Theme.Metrics.controlHeight)
            }
            .labelStyle(.iconOnly)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .accessibilityLabel(Text(String(format: String(localized: "Actions for %@"), editor.name)))
            .help("Editor Actions")
        }
        .fixedSize()
    }

    @ViewBuilder
    private func editorManagementItems(_ editor: EditorApp) -> some View {
        Button { editorToEdit = editor } label: { Label("Edit...", systemImage: "pencil") }
        Divider()
        Button { editorStore.moveUp(editor) } label: { Label("Move Up", systemImage: "chevron.up") }
            .disabled(!editorStore.canMoveUp(editor))
        Button { editorStore.moveDown(editor) } label: { Label("Move Down", systemImage: "chevron.down") }
            .disabled(!editorStore.canMoveDown(editor))
        Divider()
        Button(role: .destructive) { editorToDelete = editor } label: { Label("Delete", systemImage: "trash") }
    }

    /// スクリプトで開くエディタと、フォルダを受け取れそうにないエディタを一覧で見分けられるようにする。
    @ViewBuilder
    private func openMethodLabel(_ editor: EditorApp) -> some View {
        if editor.isCommandOnly {
            // 1 行目だけ見せる。`cursor .` のような短いコマンドを想定している。
            Label(editor.effectiveOpenScript?.components(separatedBy: .newlines).first ?? "", systemImage: "terminal")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(Theme.mute)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(editor.effectiveOpenScript ?? "")
        } else if editor.effectiveOpenScript != nil {
            Label("Opens with a script", systemImage: "terminal")
                .font(.caption)
                .foregroundStyle(Theme.mute)
        } else if !EditorOpener.acceptsFolders(editor) {
            Label("May not open folders. Set an open script with Edit.", systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(Theme.warning)
        }
    }

    // MARK: - Terminal section

    private var terminalSection: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Space.md) {
                terminalSummary
                Spacer(minLength: Theme.Space.md)
                terminalActions
            }
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                terminalSummary
                HStack {
                    Spacer(minLength: 0)
                    terminalActions
                }
            }
        }
        .themedCard(padding: Theme.Space.md)
    }

    @ViewBuilder
    private var terminalSummary: some View {
        if let terminal = editorStore.preferredTerminal {
            HStack(spacing: Theme.Space.md) {
                if let icon = EditorOpener.appIcon(for: terminal) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 36, height: 36)
                }
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(terminal.name)
                        .font(Theme.Typography.rowTitle)
                        .lineLimit(2)
                        .help(terminal.name)
                    Text(terminal.appPath)
                        .font(.caption)
                        .foregroundStyle(Theme.mute)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(terminal.appPath)
                }
            }
        } else {
            Text("Not configured — Terminal.app will be used")
                .foregroundStyle(Theme.mute)
        }
    }

    private var terminalActions: some View {
        HStack(spacing: Theme.Space.sm) {
            if editorStore.preferredTerminal != nil {
                Button("Change...") { selectTerminalFromPanel() }
                    .buttonStyle(SecondaryPillButtonStyle())
                Button("Remove", role: .destructive) { editorStore.clearTerminal() }
                    .buttonStyle(SecondaryPillButtonStyle(tint: Theme.danger))
            } else {
                Button("Set Terminal...") { selectTerminalFromPanel() }
                    .buttonStyle(SecondaryPillButtonStyle())
            }
        }
        .fixedSize()
    }

    private func selectTerminalFromPanel() {
        if let url = OpenPanel.chooseFile(
            of: [.application],
            message: String(localized: "Select the terminal app to use"),
            startingAt: URL(fileURLWithPath: "/Applications")
        ) {
            let appName = url.deletingPathExtension().lastPathComponent
            editorStore.setTerminal(EditorApp(name: appName, appPath: url.path, shortLabel: "T"))
        }
    }
}
