import SwiftUI

// Hosts タブの編集シート群。
//
// 保存は `HostsStore.attempt` を使う。有効な項目の編集は /etc/hosts の書き換えを伴い、
// 失敗しうるので、失敗したらシートを閉じずにその場で理由を出し、入力を保つ。

// MARK: - ドメイン欄

/// アプリのドメイン欄。カンマか空白で区切って複数書ける。アプリ編集シートと共用する。
struct AppDomainField: View {
    @Binding var text: String
    /// HTTPS を使うなら、ブラウザが https を強制する TLD の注意は当てはまらない。
    var usesHTTPS = false

    private var hostnames: [String] { HostsProfileText.hostnames(fromList: text) }

    var errors: [String] { Self.errors(for: text) }

    static func errors(for text: String) -> [String] {
        HostsProfileText.hostnames(fromList: text).compactMap { hostname in
            HostnameValidator.hostnameError(for: hostname).map { "\(hostname): \($0.message)" }
        }
    }

    private var warnings: [String] {
        hostnames.flatMap { hostname in
            HostnameValidator.warnings(forHostname: hostname)
                .filter { warning in
                    if case .httpsOnlyTLD = warning { return !usesHTTPS }
                    return true
                }
                .map(\.message) + httpsNotes(for: hostname)
        } + httpsTurnsOffNote
    }

    /// 保存すると HTTPS が外れること（`HostsConfigurationEditing.settingHostnames`）を先に知らせる。
    private var httpsTurnsOffNote: [String] {
        guard usesHTTPS, !hostnames.isEmpty, !hostnames.contains(where: CertificateScope.isEligible) else { return [] }
        return [String(localized: "None of these domains can use HTTPS, so HTTPS is turned off for this app when you save.")]
    }

    /// HTTPS を使うアプリだけに当てはまる注意。CA の範囲の規則（`CertificateScope`）に合わせる。
    private func httpsNotes(for hostname: String) -> [String] {
        guard usesHTTPS, HostnameValidator.hostnameError(for: hostname) == nil else { return [] }
        if CertificateScope.ineligibility(of: hostname) == .singleLabel {
            return [String(format: String(localized: "%@ has no dot, so it cannot use HTTPS. Use a name such as myapp.test."), hostname)]
        }
        if !CertificateScope.isReserved(hostname) {
            return [String(format: String(localized: "%@ does not end in .test, .localhost, or .internal, so adding it asks you to approve the local certificate again."), hostname)]
        }
        return []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Local Domain", text: $text,
                      prompt: Text(verbatim: String(format: String(localized: "Optional, e.g. %@"), "myapp.test")))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
            ForEach(errors, id: \.self) { SheetNote(text: $0, color: Theme.danger) }
            ForEach(warnings, id: \.self) { SheetNote(text: $0, color: Theme.warning) }
            SheetNote(text: String(localized: "Separate several domains with commas. Turn the domain on in the Hosts tab or from the app's row."))
        }
    }
}

/// 失敗を表示名つきの文言にする。
@MainActor
extension HostsStore {
    /// hosts の変更を試し、失敗したら利用者に見せる説明を返す。成功したら nil。
    ///
    /// 編集シートの保存はどれもこの形で、失敗したらシートを開いたまま理由を出す。
    func attemptDescribingFailure(
        apps appStore: AppRegistryStore,
        _ transform: @escaping (HostsConfiguration) -> HostsConfiguration
    ) async -> String? {
        guard let failure = await attempt(transform) else { return nil }
        return failure.message { $0.displayName(apps: appStore.apps, configuration: configuration) }
    }
}

// MARK: - アプリのドメイン

struct AppDomainEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var hostsStore: HostsStore
    @EnvironmentObject var appStore: AppRegistryStore

    let app: DevApp

    @State private var text = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            Text(String(format: String(localized: "Domain for %@"), app.name))
                .font(.title2).fontWeight(.semibold)

            AppDomainField(text: $text, usesHTTPS: hostsStore.configuration.appDomain(for: app.id)?.usesHTTPS ?? false)

            InlineErrorText(message: errorMessage)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving || !AppDomainField.errors(for: text).isEmpty)
            }
        }
        .padding(Theme.Space.window)
        .frame(width: 480)
        .onAppear {
            text = hostsStore.configuration.appDomain(for: app.id)?.hostnames.joined(separator: ", ") ?? ""
        }
    }

    private func save() {
        isSaving = true
        let hostnames = HostsProfileText.hostnames(fromList: text)
        Task {
            let failure = await hostsStore.attemptDescribingFailure(apps: appStore) {
                HostsConfigurationEditing.settingHostnames(hostnames, forApp: app.id, in: $0)
            }
            isSaving = false
            if let failure {
                errorMessage = failure
            } else {
                dismiss()
            }
        }
    }
}

// MARK: - グループ

struct HostsGroupEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var hostsStore: HostsStore
    @EnvironmentObject var appStore: AppRegistryStore

    let originalGroup: HostsGroup?
    let onSaved: (HostsGroup) -> Void

    @State private var name: String
    @State private var mode: HostsGroupMode
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(originalGroup: HostsGroup?, onSaved: @escaping (HostsGroup) -> Void) {
        self.originalGroup = originalGroup
        self.onSaved = onSaved
        _name = State(initialValue: originalGroup?.name ?? "")
        // 排他を止めている間は新しいグループを「複数」で作る。既存のグループは保存されたモードを変えない。
        _mode = State(initialValue: originalGroup?.mode ?? (HostsFeatures.exclusiveGroups ? .exclusive : .multiple))
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            Text(originalGroup == nil ? "New Hosts Group" : "Edit Hosts Group")
                .font(.title2).fontWeight(.semibold)

            Form {
                TextField("Name", text: $name, prompt: Text("e.g., group-a"))
                if HostsFeatures.exclusiveGroups {
                    Picker("Mode", selection: $mode) {
                        Text("One at a time").tag(HostsGroupMode.exclusive)
                        Text("Multiple").tag(HostsGroupMode.multiple)
                    }
                    .pickerStyle(.radioGroup)
                    Text(mode == .exclusive
                         ? String(localized: "Use this to switch between alternatives, such as one project's domains at a time.")
                         : String(localized: "Use this for sets you combine freely, such as shared tools."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            InlineErrorText(message: errorMessage)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty || isSaving)
            }
        }
        .padding(Theme.Space.window)
        .frame(width: 440)
    }

    private func save() {
        isSaving = true
        let group = HostsGroup(id: originalGroup?.id ?? UUID(), name: trimmedName, mode: mode)
        Task {
            let failure = await hostsStore.attemptDescribingFailure(apps: appStore) {
                HostsConfigurationEditing.savingGroup(group, in: $0)
            }
            isSaving = false
            if let failure {
                errorMessage = failure
            } else {
                onSaved(group)
                dismiss()
            }
        }
    }
}

// MARK: - プロファイル

struct HostsProfileEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var hostsStore: HostsStore
    @EnvironmentObject var appStore: AppRegistryStore

    let originalProfile: HostsProfile?
    let groupID: UUID

    @State private var name: String
    @State private var text: String
    /// 一覧で入力している間の中身。切り替えるたびにテキストと相互に変換する。
    @State private var rows: [HostsProfileText.Row] = []
    @State private var entryFormat: EntryFormat = .list
    @State private var isSaving = false
    @State private var errorMessage: String?
    @FocusState private var focusedInput: Input?

    private enum Input: Hashable { case name, entries }

    /// hosts の書式のテキストか、1 行ごとにアドレスとホスト名を入れる一覧か。
    /// 選んだ方は保存しない。開くたびにリストから始める。
    private enum EntryFormat: Hashable { case text, list }

    init(originalProfile: HostsProfile?, groupID: UUID) {
        self.originalProfile = originalProfile
        self.groupID = groupID
        _name = State(initialValue: originalProfile?.name ?? "")
        let text = originalProfile.map { HostsProfileText.format($0.entries) } ?? ""
        _text = State(initialValue: text)
        _rows = State(initialValue: HostsProfileText.rows(from: text))
    }

    private var parsed: HostsProfileText.Result {
        entryFormat == .text ? HostsProfileText.parse(text) : HostsProfileText.parse(rows: rows)
    }

    /// 切り替える前の入力を、切り替えた先の形に移す。
    private var entryFormatBinding: Binding<EntryFormat> {
        Binding(get: { entryFormat }, set: { next in
            guard next != entryFormat else { return }
            switch next {
            case .list: rows = HostsProfileText.rows(from: text)
            case .text: text = HostsProfileText.text(from: rows)
            }
            entryFormat = next
        })
    }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            Text(originalProfile == nil ? "New Profile" : "Edit Profile")
                .font(.title2).fontWeight(.semibold)

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    TextField("Name", text: $name, prompt: Text("e.g., profile-1"))
                        .textFieldStyle(.plain)
                        .focused($focusedInput, equals: .name)
                        .focusEffectDisabled()
                        .padding(.horizontal, Theme.Space.sm)
                        .padding(.vertical, Theme.Space.controlVertical)
                        .modifier(HostsProfileInputBorder(isFocused: focusedInput == .name))

                    HStack {
                        Text("Entries")
                            .font(.headline)
                        Spacer()
                        Picker("Entry Format", selection: entryFormatBinding) {
                            Text("List").tag(EntryFormat.list)
                            Text(verbatim: "RAW").tag(EntryFormat.text)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }

                    switch entryFormat {
                    case .text: textInput
                    case .list: listInput
                    }

                    ForEach(parsed.errors, id: \.line) { error in
                        Text(error.message).font(.caption).foregroundStyle(Theme.danger)
                    }
                    ForEach(Array(parsed.warnings.enumerated()), id: \.offset) { _, item in
                        Text("\(item.hostname): \(item.warning.message)").font(.caption).foregroundStyle(Theme.warning)
                    }

                    if originalProfile?.isEnabled == true {
                        Text("This profile is on, so saving rewrites /etc/hosts.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    InlineErrorText(message: errorMessage)

                }
                .padding(.trailing, Theme.Space.xs)
            }

            HStack {
                if isSaving {
                    ProgressView().controlSize(.small).accessibilityLabel("Saving…")
                }
                Text(String(format: String(localized: "%lld entries"), Int64(parsed.entries.count)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty || !parsed.errors.isEmpty || isSaving)
            }
        }
        .padding(Theme.Space.window)
        .frame(width: 560, height: 600)
    }

    @ViewBuilder
    private var textInput: some View {
        Text("Write one entry per line, as in /etc/hosts: an address followed by hostnames. A line with only hostnames points to 127.0.0.1. Text after # is a comment.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        TextEditor(text: $text)
            .textEditorStyle(.plain)
            .scrollContentBackground(.hidden)
            .font(Theme.Typography.code)
            .focused($focusedInput, equals: .entries)
            .focusEffectDisabled()
            .padding(Theme.Space.xs)
            .frame(height: 180)
            .modifier(HostsProfileInputBorder(isFocused: focusedInput == .entries))
            .accessibilityLabel("Entries")
    }

    /// 1 行ごとにアドレスとホスト名を入れる。行番号はエラーの「◯行目」と対応する。
    @ViewBuilder
    private var listInput: some View {
        Text("Enter an address and a hostname on each row. If the address is empty, 127.0.0.1 is used.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        Grid(alignment: .leading, horizontalSpacing: Theme.Space.sm, verticalSpacing: Theme.Space.sm) {
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                Text("Address")
                Text("Hostname")
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            ForEach($rows) { $row in
                let number = (rows.firstIndex { $0.id == row.id } ?? 0) + 1
                GridRow {
                    Text(verbatim: "\(number)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    TextField("Address", text: $row.address, prompt: Text(verbatim: HostsProfileText.defaultAddress))
                        .font(Theme.Typography.code)
                        .frame(width: 170)
                    TextField("Hostname", text: $row.hostname, prompt: Text(verbatim: "myapp.test"))
                        .font(Theme.Typography.code)
                    Button {
                        removeRow(row.id)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove Entry")
                    .accessibilityLabel(Text("Remove Entry"))
                }
            }
        }
        .textFieldStyle(.roundedBorder)

        Button {
            rows.append(HostsProfileText.Row())
        } label: {
            Label("Add Entry", systemImage: "plus.circle")
        }
        .buttonStyle(.borderless)
    }

    /// 最後の 1 行は消さずに空にする。入力欄が無くなると追加の仕方が分かりにくい。
    private func removeRow(_ id: UUID) {
        guard rows.count > 1 else {
            rows = [HostsProfileText.Row()]
            return
        }
        rows.removeAll { $0.id == id }
    }

    private func save() {
        isSaving = true
        let profile = HostsProfile(
            id: originalProfile?.id ?? UUID(),
            groupID: groupID,
            name: trimmedName,
            entries: parsed.entries,
            isEnabled: originalProfile?.isEnabled ?? false
        )
        Task {
            let failure = await hostsStore.attemptDescribingFailure(apps: appStore) {
                HostsConfigurationEditing.savingProfile(profile, in: $0)
            }
            isSaving = false
            if let failure {
                errorMessage = failure
            } else {
                dismiss()
            }
        }
    }
}

/// プロファイル入力専用。フォーカスは影を重ねず、内側の均一な枠線で示す。
private struct HostsProfileInputBorder: ViewModifier {
    let isFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let style = Theme.Style.application(for: colorScheme)
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous)
        let border = isFocused ? style.accent : (contrast == .increased ? style.mute : style.border(increasedContrast: false))
        content
            .background(Color(nsColor: .textBackgroundColor), in: shape)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(border,
                                   lineWidth: isFocused ? 2 : (contrast == .increased ? 1.5 : 1))
                    .allowsHitTesting(false)
            }
    }
}
