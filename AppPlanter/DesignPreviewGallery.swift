#if DEBUG || DESIGN_SNAPSHOT
import SwiftUI

/// 本番ストア・ファイル・プロセスに触れない比較用画面。ボタンはローカルの表示状態だけを変える。
struct DesignPreviewGallery: View {
    var colorScheme: ColorScheme = .dark
    var accessibilityPreview = false
    var isEmpty = false

    var body: some View {
        HStack(spacing: 0) {
            DesignPreviewColumn(
                title: "Current",
                style: colorScheme == .dark ? .currentDark : .currentLight,
                isEmpty: isEmpty
            )
            DesignPreviewColumn(
                title: colorScheme == .dark ? "Midnight Slate" : "Candidate · light preserved",
                style: (colorScheme == .dark ? Theme.Style.midnightSlate : .currentLight)
                    .previewingAccessibility(accessibilityPreview),
                isEmpty: isEmpty
            )
        }
        .environment(\.colorScheme, colorScheme)
        .frame(width: 1180, height: 860)
    }
}

private struct DesignPreviewColumn: View {
    let title: String
    let style: Theme.Style
    let isEmpty: Bool
    @Environment(\.locale) private var locale

    @State private var searchText = ""
    @State private var selectedGroup: Int? = 0
    @State private var sampleRunning = true

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: title)
                    .font(style.isMidnightSlate ? Theme.Typography.title : .system(size: 24, weight: .bold, design: .rounded))
                Spacer()
                Text(verbatim: "Component preview")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(style.ink)
            }

            HStack(alignment: .top, spacing: Theme.Space.md) {
                sidebar.frame(width: 150)
                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    HStack {
                        Text("Apps").font(.headline)
                        Spacer()
                        Button {} label: { Label("New App", systemImage: "plus") }
                            .buttonStyle(PrimaryPillButtonStyle(style: style))
                    }
                    ThemedSearchField(prompt: "Search apps…", text: $searchText, style: style)
                    sampleApplications
                    console
                    helperBanner
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(Theme.Space.window)
        .foregroundStyle(style.ink)
        .font(Theme.Typography.body)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(CanvasBackground(style: style))
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $selectedGroup) {
                Section {
                    sidebarRow(localized("All"), symbol: "square.grid.2x2", count: isEmpty ? 0 : 12, id: 0)
                    sidebarRow("Web", symbol: "folder", count: isEmpty ? 0 : 8, id: 1)
                    sidebarRow("Tools", symbol: "folder", count: isEmpty ? 0 : 4, id: 2)
                } header: {
                    SidebarSectionTitle(title: "Groups", style: style)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            ThemedDivider(style: style)
            SidebarAddButton(title: "New Group", style: style) {}
        }
        .sidebarPanel(style: style)
    }

    private func sidebarRow(_ title: String, symbol: String, count: Int, id: Int) -> some View {
        HStack(spacing: Theme.Space.xs) {
            SidebarLabel(title: title, systemImage: symbol, isSelected: selectedGroup == id, style: style)
            Spacer(minLength: 0)
            SidebarCountBadge(count: count, style: style)
        }
        .tag(id)
        .sidebarRow(isSelected: selectedGroup == id, style: style)
    }

    private func applicationCard(name: String, running: Bool, hasCommand: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            HStack(alignment: .top) {
                Text(verbatim: name)
                    .font(Theme.Typography.rowTitle)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Theme.Space.xs)
                StatusPill(
                    title: running ? localized("Running") : localized("Stopped"),
                    color: running ? style.success : style.mute,
                    style: style
                )
            }
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                MetaLine(systemImage: "folder", text: "~/Developer/projects/appplanter/documentation", style: style)
                MetaLine(systemImage: "terminal", text: hasCommand ? "npm run dev -- --port 4321" : "—", style: style)
            }
            ThemedDivider(style: style)
            HStack(spacing: Theme.Space.sm) {
                Button { sampleRunning.toggle() } label: {
                    Label(running ? "Stop" : "Start", systemImage: running ? "stop.fill" : "play.fill")
                }
                .buttonStyle(SecondaryPillButtonStyle(tint: running ? style.danger : style.accent, style: style))
                .disabled(!hasCommand)
                Button {} label: { Label("Logs", systemImage: "text.alignleft") }
                    .buttonStyle(CircleIconButtonStyle(style: style))
                Spacer()
                Button {} label: { Label("Edit", systemImage: "pencil") }
                    .buttonStyle(CircleIconButtonStyle(style: style))
                    .disabled(running)
            }
        }
        .themedCard(padding: Theme.Space.md, isHighlighted: running, style: style)
    }

    @ViewBuilder
    private var sampleApplications: some View {
        if isEmpty {
            Label("No registered apps", systemImage: "square.grid.2x2")
                .foregroundStyle(style.mute)
                .frame(maxWidth: .infinity, minHeight: 180)
                .themedCard(padding: Theme.Space.md, style: style)
        } else {
            let showsDocs = matchesSearch("AppPlanter Docs")
            let showsPlayground = matchesSearch("Frontend Playground")
            if showsDocs {
                applicationCard(name: "AppPlanter Docs", running: sampleRunning, hasCommand: true)
            }
            if showsPlayground {
                applicationCard(name: "Frontend Playground", running: false, hasCommand: false)
            }
            if !showsDocs && !showsPlayground {
                Text("No results for \"\(searchText)\"")
                    .foregroundStyle(style.mute)
                    .frame(maxWidth: .infinity, minHeight: 180)
            }
        }
    }

    private func matchesSearch(_ name: String) -> Bool {
        searchText.isEmpty || name.localizedCaseInsensitiveContains(searchText)
    }

    private func localized(_ key: String.LocalizationValue) -> String {
        let language = locale.language.languageCode?.identifier ?? "en"
        let bundle = Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        return String(localized: key, bundle: bundle, locale: locale)
    }

    private var console: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack {
                Text("Logs").font(.headline)
                Spacer()
                Button {} label: { Label("Copy to clipboard", systemImage: "doc.on.doc") }
                    .buttonStyle(CircleIconButtonStyle(style: style))
            }
            Text(verbatim: "$ npm run dev\n\n  ready in 184 ms\n  http://localhost:4321/\n\n  watching for file changes…")
                .font(Theme.Typography.code)
                .foregroundStyle(Theme.consoleText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Space.md)
                .background(Theme.console, in: RoundedRectangle(cornerRadius: style.cardRadius))
        }
    }

    private var helperBanner: some View {
        HStack(alignment: .top, spacing: Theme.Space.sm) {
            Image(systemName: "lock.shield")
                .foregroundStyle(style.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                Text("Install the helper to change /etc/hosts")
                    .font(Theme.Typography.captionEmphasized)
                Text("/etc/hosts can only be changed with administrator rights. AppPlanter installs a small helper that changes only AppPlanter's own section. You approve it once in System Settings.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(style.mute)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Install Helper…") {}
                    .buttonStyle(SecondaryPillButtonStyle(tint: style.accent, style: style))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedCard(padding: Theme.Space.md, style: style)
    }
}

#if DEBUG
#Preview("Dark · current / Midnight Slate") {
    DesignPreviewGallery()
}

#Preview("Light · compatibility") {
    DesignPreviewGallery(colorScheme: .light)
}

#Preview("Dark · empty") {
    DesignPreviewGallery(isEmpty: true)
}

#Preview("Dark · accessibility") {
    DesignPreviewGallery(accessibilityPreview: true)
        .environment(\.locale, Locale(identifier: "ja"))
}
#endif
#endif
