import SwiftUI
import AppKit

struct EditDevAppSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var groupStore: GroupRegistryStore
    @EnvironmentObject var hostsStore: HostsStore
    @EnvironmentObject var appStore: AppRegistryStore

    let originalApp: DevApp?
    /// URL スキーム経由で届いた初期値。`originalApp == nil`（新規）のときだけ効く。
    /// 「New App」として開いたまま値が入っているので、承認前に人が直せる。
    let draft: DevAppDraft?
    let onSave: (DevApp) -> Void

    @State private var name: String
    @State private var workingDirectory: String
    @State private var shellCommand: String
    @State private var localURL: String
    @State private var groupID: UUID?
    @State private var showsInMenuBar: Bool
    @State private var color: ItemColor?
    /// 新規のアプリの id。自動の色は id で決まるので、登録前に見えた色のまま登録する。
    @State private var draftID = UUID()
    /// ローカルドメイン（カンマ区切り）。設定の実体は HostsStore にあり、DevApp には持たせない。
    /// URL スキーム経由の draft では空のまま始める — 外部から hosts の設定を送り込ませない。
    @State private var domainText = ""
    @State private var domainSaveError: String?

    private var usesHTTPS: Bool {
        originalApp.flatMap { hostsStore.configuration.appDomain(for: $0.id)?.usesHTTPS } ?? false
    }
    @State private var isSaving = false

    @State private var pendingWarnings: [ShellCommandWarning] = []

    private var localURLError: String? {
        LocalURLValidator.validationMessage(for: localURL)
    }

    init(originalApp: DevApp?, draft: DevAppDraft? = nil, onSave: @escaping (DevApp) -> Void) {
        self.originalApp = originalApp
        self.draft = draft
        self.onSave = onSave

        // 編集中のアプリ → URL 由来の初期値 → 空、の順で埋める。
        _name = State(initialValue: originalApp?.name ?? draft?.name ?? "")
        _workingDirectory = State(initialValue: originalApp?.workingDirectory ?? draft?.workingDirectory ?? "")
        _shellCommand = State(initialValue: originalApp?.shellCommand ?? draft?.shellCommand ?? "")
        _localURL = State(initialValue: originalApp?.localURL ?? draft?.localURL ?? "")
        _groupID = State(initialValue: originalApp?.groupID)
        _showsInMenuBar = State(initialValue: originalApp?.showsInMenuBar ?? draft?.showsInMenuBar ?? true)
        _color = State(initialValue: originalApp?.color)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.window) {
            header

            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SheetFieldRow(title: "Name") {
                    TextField("Name", text: $name, prompt: Text(verbatim: "")).labelsHidden()
                }
                SheetFieldRow(title: "Working Directory") {
                    HStack(spacing: Theme.Space.sm) {
                        TextField("Working Directory", text: $workingDirectory, prompt: Text(verbatim: "")).labelsHidden()
                        Button("Browse...") { selectDirectory() }
                    }
                }
                SheetFieldRow(title: "Shell Command") {
                    TextField("Shell Command", text: $shellCommand, prompt: optionalPrompt("npm run dev")).labelsHidden()
                }
            }

            ThemedDivider()

            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SheetFieldRow(title: "Local URL") {
                    TextField("Local URL", text: $localURL, prompt: optionalPrompt("http://localhost:3000")).labelsHidden()
                    if let localURLError { SheetNote(text: localURLError, color: Theme.danger) }
                }
                SheetFieldRow(title: "Local Domain") {
                    AppDomainField(text: $domainText, usesHTTPS: usesHTTPS)
                    if let domainSaveError { SheetNote(text: domainSaveError, color: Theme.danger) }
                }
            }

            ThemedDivider()

            VStack(alignment: .leading, spacing: Theme.Space.md) {
                // 所属グループはここか、Apps タブでカードをサイドバーのグループへドラッグして変える。
                // つまみ（≡）での並び替えはセクション内だけで、グループは変わらない。
                SheetFieldRow(title: "Group") {
                    Picker("Group", selection: $groupID) {
                        Text("Ungrouped").tag(UUID?.none)
                        ForEach(groupStore.groups) { group in
                            Text(group.name).tag(UUID?.some(group.id))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SheetFieldRow(title: "Color") {
                    // 丸の周りの余白を打ち消して、ほかの入力欄の左端とそろえる。
                    ItemColorPicker(selection: $color).padding(.leading, -3.5)
                }
                // 登録数が増えるとメニューバーが縦に伸びるので、常用しないアプリは外せる。
                SheetFieldRow(title: "Menu Bar") {
                    Toggle("Show in Menu Bar", isOn: $showsInMenuBar)
                    SheetNote(text: String(localized: "When off, this app is left out of the menu bar list. It stays in the Apps tab and can be started from there."))
                }
            }

            HStack(spacing: Theme.Space.sm) {
                Spacer()

                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(originalApp == nil ? "Add" : "Save") {
                    attemptSave()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(Theme.Space.section)
        .frame(width: Theme.Metrics.appSheetWidth)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            if let originalApp {
                domainText = hostsStore.configuration.appDomain(for: originalApp.id)?.hostnames.joined(separator: ", ") ?? ""
            }
        }
        .task {
            // グループは名前で届くので、実在するグループへの解決はここで行う。
            // groupStore は @EnvironmentObject なので init では見られない。
            guard originalApp == nil, let groupName = draft?.groupName else { return }
            groupID = groupStore.groups.first { $0.name == groupName }?.id
        }
        .alert("Potentially dangerous command detected", isPresented: .init(
            get: { !pendingWarnings.isEmpty },
            set: { if !$0 { pendingWarnings = [] } }
        )) {
            Button("Register", role: .destructive) {
                pendingWarnings = []
                save()
            }
            Button("Cancel", role: .cancel) {
                pendingWarnings = []
            }
        } message: {
            Text(pendingWarnings.map { "・\($0.reason)" }.joined(separator: "\n"))
        }
    }

    /// 名前と色を変えると、一覧に出るタイルもその場で変わる。
    private var header: some View {
        HStack(spacing: Theme.Space.md) {
            QuickSwitcherLetterTile(text: trimmedName.isEmpty ? "+" : QuickSwitcherAppearance.monogram(trimmedName),
                                    hue: (color ?? QuickSwitcherAppearance.automaticColor(for: originalApp?.id ?? draftID)).hue, size: 40)
            Text(originalApp == nil ? "New App" : "Edit App")
                .font(.title2)
                .fontWeight(.semibold)
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func optionalPrompt(_ example: String) -> Text {
        Text(verbatim: String(format: String(localized: "Optional, e.g. %@"), example))
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        localURLError == nil &&
        AppDomainField.errors(for: domainText).isEmpty &&
        !isSaving
    }

    private func attemptSave() {
        let trimmed = shellCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            save()
            return
        }
        let warnings = ShellCommandValidator.warnings(for: trimmed)
        if warnings.isEmpty {
            save()
        } else {
            pendingWarnings = warnings
        }
    }

    private func save() {
        let trimmedURL = localURL.trimmingCharacters(in: .whitespacesAndNewlines)

        let app = DevApp(
            id: originalApp?.id ?? draftID,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            workingDirectory: workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines),
            shellCommand: shellCommand.trimmingCharacters(in: .whitespacesAndNewlines),
            localURL: trimmedURL.isEmpty ? nil : trimmedURL,
            groupID: groupStore.groups.contains { $0.id == groupID } ? groupID : nil,
            showsInMenuBar: showsInMenuBar,
            color: color
        )

        // ドメインが変わらなければ hosts には触れない。
        let hostnames = HostsProfileText.hostnames(fromList: domainText)
        let currentHostnames = hostsStore.configuration.appDomain(for: app.id)?.hostnames ?? []
        guard hostnames != currentHostnames else {
            onSave(app)
            dismiss()
            return
        }

        // 有効なドメインの変更は /etc/hosts の書き換えを伴う。失敗したらアプリの変更も保存せず、
        // シートを開いたまま理由を出す（片方だけ保存されると、どちらが反映済みか分からなくなる）。
        isSaving = true
        domainSaveError = nil
        Task {
            let failure = await hostsStore.attemptDescribingFailure(apps: appStore) {
                HostsConfigurationEditing.settingHostnames(hostnames, forApp: app.id, in: $0)
            }
            isSaving = false
            if let failure {
                domainSaveError = failure
                return
            }
            onSave(app)
            dismiss()
        }
    }

    private func selectDirectory() {
        if let url = OpenPanel.chooseFolder(message: String(localized: "Select the working directory for the app")) {
            workingDirectory = url.path

            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                name = url.lastPathComponent
            }

            // 既存コマンドが空の場合のみ自動提案
            if shellCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let suggested = ProjectCommandDetector.suggestedCommand(at: url) {
                    shellCommand = suggested
                }
            }
        }
    }
}
