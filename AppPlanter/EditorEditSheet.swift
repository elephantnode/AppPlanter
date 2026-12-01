import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct EditorEditSheet: View {
    /// エディタの開き方。コマンドだけのエディタは appPath を空にして保存する。
    enum OpenMode: Hashable {
        case passFolder
        case script
        case commandOnly
    }

    @Environment(\.dismiss) private var dismiss

    let originalEditor: EditorApp?
    let onSave: (EditorApp) -> Void

    @State private var name: String
    @State private var appPath: String
    @State private var shortLabel: String
    @State private var openMode: OpenMode
    @State private var openScript: String
    @State private var usesSymbolIcon: Bool
    @State private var symbolName: String
    @State private var iconColor: EditorIconColor
    @State private var isShowingIconPicker = false

    init(originalEditor: EditorApp?, onSave: @escaping (EditorApp) -> Void) {
        self.originalEditor = originalEditor
        self.onSave = onSave

        _name = State(initialValue: originalEditor?.name ?? "")
        _appPath = State(initialValue: originalEditor?.appPath ?? "")
        _shortLabel = State(initialValue: originalEditor?.shortLabel ?? "")
        _openMode = State(initialValue: {
            guard let originalEditor else { return .passFolder }
            if originalEditor.isCommandOnly { return .commandOnly }
            return originalEditor.effectiveOpenScript != nil ? .script : .passFolder
        }())
        _openScript = State(initialValue: originalEditor?.openScript ?? "")
        _usesSymbolIcon = State(initialValue: originalEditor?.icon != nil)
        _symbolName = State(initialValue: originalEditor?.icon?.symbolName ?? EditorIconCatalog.defaultSymbol)
        _iconColor = State(initialValue: originalEditor?.icon?.color ?? .blue)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(originalEditor == nil ? "New Editor" : "Edit Editor")
                .font(.title2)
                .fontWeight(.semibold)

            Form {
                TextField("Name", text: $name)

                Picker("Open With", selection: $openMode) {
                    Text("Pass the folder to the app").tag(OpenMode.passFolder)
                    Text("Run a script").tag(OpenMode.script)
                    Text("Command line only").tag(OpenMode.commandOnly)
                }
                .pickerStyle(.radioGroup)

                if openMode != .commandOnly {
                    HStack {
                        TextField("Application Path", text: $appPath)

                        Button("Browse...") {
                            selectApplication()
                        }
                    }
                }

                TextField("Short Label", text: $shortLabel)

                LabeledContent("Icon") {
                    HStack(spacing: 10) {
                        EditorIconView(editor: draftEditor, size: 32)
                        Button("Choose…") { isShowingIconPicker = true }
                            .popover(isPresented: $isShowingIconPicker, arrowEdge: .bottom) {
                                iconPicker
                            }
                    }
                }
            }

            if openMode != .passFolder {
                openScriptSection
            } else if !acceptsFolders {
                warningLabel(String(localized: "This app does not declare that it can open folders. If the project does not open, choose Run a script."))
            }

            HStack {
                Spacer()

                Button("Cancel") {
                    dismiss()
                }

                Button(originalEditor == nil ? "Add" : "Save") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(minWidth: 560, minHeight: openMode == .passFolder ? 260 : 480)
    }

    // MARK: - アイコン

    private var trimmedSymbolName: String {
        EditorIconCatalog.normalizedSymbolName(symbolName)
    }

    private var chosenIcon: EditorIcon? {
        usesSymbolIcon ? EditorIcon(symbolName: trimmedSymbolName, color: iconColor) : nil
    }

    /// プレビュー用。保存前の入力から組み立てる。
    private var draftEditor: EditorApp {
        EditorApp(
            name: name,
            appPath: openMode == .commandOnly ? "" : trimmedAppPath,
            shortLabel: shortLabel,
            icon: chosenIcon
        )
    }

    private var iconPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Icon", selection: $usesSymbolIcon) {
                Text(openMode == .commandOnly ? "Short Label" : "App Icon").tag(false)
                Text("Symbol").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if usesSymbolIcon {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 6), count: 9), spacing: 6) {
                    ForEach(EditorIconCatalog.symbols, id: \.self) { symbol in
                        Button {
                            symbolName = symbol
                        } label: {
                            Image(systemName: symbol)
                                .font(.system(size: 15))
                                .frame(width: 32, height: 32)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(trimmedSymbolName == symbol ? Color.accentColor.opacity(0.25) : Color.clear)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(symbol)
                        .accessibilityLabel(Text(symbol))
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    TextField("Symbol Name", text: $symbolName, prompt: Text("e.g., hammer.fill"))
                        .textFieldStyle(.roundedBorder)
                    if !isKnownSymbol(trimmedSymbolName) {
                        Text("No SF Symbol has this name.")
                            .font(.caption)
                            .foregroundStyle(Theme.danger)
                    } else {
                        Text("Any SF Symbols name works. The SF Symbols app lists them all.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 6) {
                    ForEach(EditorIconColor.allCases) { color in
                        Button {
                            iconColor = color
                        } label: {
                            Circle()
                                .fill(color.color)
                                .frame(width: 18, height: 18)
                                .overlay {
                                    if iconColor == color {
                                        Circle().stroke(Color.primary, lineWidth: 2).padding(-3)
                                    }
                                }
                                .padding(3)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(color.displayName)
                        .accessibilityLabel(Text(color.displayName))
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 360)
    }

    // MARK: - 開くスクリプト

    private var openScriptSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Group {
                    if openMode == .commandOnly {
                        Text("Command")
                    } else {
                        Text("Open Script")
                    }
                }
                .font(.headline)

                Spacer()

                if openMode == .script, let preset = presetScript {
                    Button("Use Preset") { openScript = preset }
                        .disabled(openScript == preset)
                }
            }

            TextEditor(text: $openScript)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 140)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color(NSColor.separatorColor))
                )

            Group {
                if openMode == .commandOnly {
                    Text("Runs with zsh in the project folder using your login shell environment, so `cursor .` opens the project in Grok Build. $1 is also the project folder.")
                } else {
                    Text("Runs with zsh using your login shell environment. $1 is the project folder and $2 is the path to the app. When the script succeeds, the app is brought to the front.")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            ForEach(scriptWarnings, id: \.reason) { warning in
                warningLabel(warning.reason)
            }
        }
    }

    private func warningLabel(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(Theme.warning)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var trimmedAppPath: String {
        appPath.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var presetScript: String? {
        guard !trimmedAppPath.isEmpty else { return nil }
        return EditorOpenScript.presetScript(forAppAt: URL(fileURLWithPath: trimmedAppPath))
    }

    private var acceptsFolders: Bool {
        guard !trimmedAppPath.isEmpty else { return true }
        return EditorOpenScript.acceptsFolders(appAt: URL(fileURLWithPath: trimmedAppPath))
    }

    private var trimmedScript: String {
        openScript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var scriptWarnings: [ShellCommandWarning] {
        ShellCommandValidator.warnings(for: trimmedScript)
    }

    // MARK: - 保存

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (openMode == .commandOnly || !trimmedAppPath.isEmpty) &&
        !shortLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (openMode == .passFolder || !trimmedScript.isEmpty) &&
        (!usesSymbolIcon || isKnownSymbol(trimmedSymbolName))
    }

    private func save() {
        let editor = EditorApp(
            id: originalEditor?.id ?? UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            appPath: openMode == .commandOnly ? "" : trimmedAppPath,
            shortLabel: shortLabel.trimmingCharacters(in: .whitespacesAndNewlines),
            openScript: openMode == .passFolder ? nil : trimmedScript,
            icon: chosenIcon
        )

        onSave(editor)
        dismiss()
    }

    private func selectApplication() {
        // ターミナルを選ぶときと同じく、アプリケーションフォルダから開く。
        if let url = OpenPanel.chooseFile(
            of: [.application],
            message: String(localized: "Select the .app to register"),
            startingAt: URL(fileURLWithPath: "/Applications")
        ) {
            appPath = url.path

            let baseName = url.deletingPathExtension().lastPathComponent
            name = baseName

            if shortLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                shortLabel = String(baseName.prefix(2)).uppercased()
            }

            // 既知のツールなら、書いたスクリプトが無いときだけプリセットを入れる。
            if let preset = EditorOpenScript.presetScript(forAppAt: url), trimmedScript.isEmpty {
                openScript = preset
                openMode = .script
            }
        }
    }
}
