import SwiftUI

struct QuickSwitcherView: View {
    @ObservedObject var controller: QuickSwitcherController
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var style: Theme.Style { .application(for: colorScheme) }
    private var state: QuickSwitcherState { controller.state }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace
    @State private var hasAppeared = false
    /// 直前の段階。進むときは下から、戻るときは上から候補を入れる。
    @State private var previousDepth = 0
    @State private var hoveredID: String?

    private var selectionAnimation: Animation? { reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.78) }
    private var stageAnimation: Animation? { reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86) }
    private var depth: Int {
        switch state.phase {
        case .hidden, .category: 0
        case .app: 1
        case .editor, .committing: 2
        }
    }

    var body: some View {
        VStack(spacing: Theme.Space.md) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                HStack(spacing: Theme.Space.sm) {
                    pathBar
                    Spacer(minLength: Theme.Space.sm)
                    modeHint
                }
                shelf
                selectionDetail
            }
            .padding(Theme.Space.window)
            .background { QuickSwitcherSurface(cornerRadius: Self.panelRadius, wash: selectedHue.topColor) }
            .offset(y: hasAppeared ? 0 : 14)

            toolbar
                .padding(Theme.Space.sm)
                .background { QuickSwitcherSurface(cornerRadius: 26) }
                .offset(y: hasAppeared ? 0 : 34)
                .opacity(hasAppeared ? 1 : 0)
        }
        .padding(.horizontal, 34)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(style.ink)
        .tint(style.controlAccent)
        .animation(selectionAnimation, value: selectedID)
        .animation(stageAnimation, value: state.phase)
        .onAppear {
            guard !reduceMotion else { hasAppeared = true; return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) { hasAppeared = true }
        }
        .onChange(of: depth) { _, depth in previousDepth = depth; hoveredID = nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Quick Switcher"))
    }

    private static let panelRadius: CGFloat = 30
    private static let shelfRadius: CGFloat = 20

    // MARK: - 上段

    /// 選んだ順に埋まる道筋。今の段階の面が横に滑る。
    private var pathBar: some View {
        HStack(spacing: Theme.Space.xs) {
            pathChip("Group", index: 0, value: categoryName(state.category)) { categoryIcon(state.category, isOpen: false, size: 16) }
            pathArrow
            pathChip("App", index: 1, value: state.selectedApp?.name) {
                if let app = state.selectedApp { QuickSwitcherLetterTile(app: app, size: 16) }
            }
            pathArrow
            pathChip("Editor", index: 2, value: state.selectedEditor?.name) { EmptyView() }
        }
    }

    private var pathArrow: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .bold)).foregroundStyle(style.mute)
            .accessibilityHidden(true)
    }

    private func pathChip<Icon: View>(_ stage: LocalizedStringKey, index: Int, value: String?, @ViewBuilder icon: () -> Icon) -> some View {
        let isCurrent = depth == index, isDone = depth > index
        return HStack(spacing: 6) {
            if isDone {
                icon().transition(reduceMotion ? .opacity : .scale(scale: 0.2, anchor: .bottom).combined(with: .opacity))
                Text(verbatim: value ?? "").lineLimit(1).truncationMode(.tail).foregroundStyle(style.ink)
                    .frame(maxWidth: 126, alignment: .leading).fixedSize(horizontal: true, vertical: false)
            } else {
                Text(stage).foregroundStyle(isCurrent ? style.onAccent : style.mute)
            }
        }
        .font(.system(size: 13, weight: isCurrent ? .semibold : .medium))
        .padding(.horizontal, Theme.Space.md)
        .frame(height: 28)
        .background {
            if isCurrent {
                Capsule(style: .circular).fill(style.accent)
                    .matchedGeometryEffect(id: "stage", in: namespace)
            } else if isDone {
                Capsule().fill(style.ink.opacity(0.07))
            }
        }
        .help(isDone ? (value ?? "") : "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(stage))
        .accessibilityValue(Text(verbatim: isDone ? (value ?? "") : ""))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var modeHint: some View {
        HStack(spacing: 6) {
            Image(systemName: state.mode == .hold ? "keyboard" : "return")
                .font(.system(size: 10, weight: .semibold)).accessibilityHidden(true)
            Text(hint).lineLimit(1)
        }
        .font(Theme.Typography.caption)
        .foregroundStyle(style.mute)
        .layoutPriority(-1)
    }

    // MARK: - 棚

    private struct Candidate: Identifiable {
        enum Kind { case category(AppListSelection), app(DevApp), action(QuickSwitcherAction), editor(EditorApp) }
        let id: String
        let title: String
        let detail: String
        let hue: QuickSwitcherAppearance.Hue
        let kind: Kind
    }

    private var candidates: [Candidate] {
        switch state.phase {
        case .hidden, .category:
            state.categories.map { category in
                let count = AppListGrouping.apps(in: category, apps: state.apps, groups: state.groups).count
                return Candidate(id: categoryID(category), title: categoryName(category),
                                 detail: String(format: String(localized: "%lld apps"), Int64(count)),
                                 hue: categoryHue(category), kind: .category(category))
            }
        case .app:
            state.categoryApps.map {
                Candidate(id: $0.id.uuidString, title: $0.name, detail: $0.workingDirectory,
                          hue: QuickSwitcherAppearance.appHue($0), kind: .app($0))
            }
        case .editor, .committing:
            state.actions.map {
                Candidate(id: actionID($0), title: $0.title, detail: $0 != .openInBrowser ? (state.selectedApp?.shellCommand ?? "") : $0.title,
                          hue: $0.hue, kind: .action($0))
            } + state.editors.map {
                Candidate(id: $0.id.uuidString, title: $0.name,
                          detail: controller.isAvailable($0) ? $0.name : String(localized: "Editor app not found"),
                          hue: QuickSwitcherAppearance.automaticColor(for: $0.id).hue, kind: .editor($0))
            }
        }
    }

    private var selectedHue: QuickSwitcherAppearance.Hue {
        candidates.first { $0.id == selectedID }?.hue ?? QuickSwitcherAppearance.neutral
    }

    private var shelf: some View {
        let shape = RoundedRectangle(cornerRadius: Self.shelfRadius, style: .continuous)
        return ZStack {
            QuickSwitcherStage(startOffset: reduceMotion ? 0 : CGFloat((depth - previousDepth).signum()) * 44) {
                row
            }
            .id(depth)
            .transition(.opacity.animation(reduceMotion ? nil : .easeOut(duration: 0.1)))
            if isEmpty { emptyState.transition(.opacity) }
        }
        .frame(height: 184)
        .frame(maxWidth: .infinity)
        .background {
            shape.fill(colorScheme == .dark ? style.ink.opacity(0.045) : style.color(\.card).opacity(0.6))
            shape.strokeBorder(style.ink.opacity(contrast == .increased ? 0.5 : 0.07), lineWidth: 1)
        }
        .clipShape(shape)
    }

    private var row: some View {
        let items = candidates
        let selected = items.firstIndex { $0.id == selectedID } ?? 0
        return ScrollViewReader { proxy in
            GeometryReader { geometry in
                ScrollView(.horizontal) {
                    HStack(spacing: Theme.Space.xs) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            // アプリへの操作とエディタの境目。
                            if index > 0, index == state.actions.count, state.phase != .category, state.phase != .app {
                                Rectangle().fill(style.ink.opacity(contrast == .increased ? 0.6 : 0.14))
                                    .frame(width: 1, height: 96).padding(.horizontal, Theme.Space.xs)
                                    .accessibilityHidden(true)
                            }
                            QuickSwitcherEntrance(delay: QuickSwitcherAppearance.entranceDelay(index: index, selected: selected), isEnabled: !reduceMotion) {
                                tile(item, distance: abs(index - selected))
                            }
                            .id(item.id)
                        }
                        // 操作だけがあるときも、エディタの登録へ進めるようにする。
                        if state.phase == .editor, state.editors.isEmpty, !items.isEmpty { emptyState.padding(.horizontal, Theme.Space.lg) }
                    }
                    .padding(.horizontal, Theme.Space.lg)
                    // 候補が少ないときは棚の中央に寄せる。
                    .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
                }
                .scrollIndicators(.automatic)
                // 棚の端で候補を自然に消し、続きがあることを見せる。
                .mask {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 28)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 28)
                    }
                }
            }
            .onAppear { proxy.scrollTo(selectedID, anchor: .center) }
            .onChange(of: selectedID) { _, id in
                withAnimation(selectionAnimation) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func tile(_ item: Candidate, distance: Int) -> some View {
        let isSelected = item.id == selectedID
        let isHovered = hoveredID == item.id
        let scale = reduceMotion ? (isSelected ? 1.1 : 1) : QuickSwitcherAppearance.magnification(distance: distance) + (isHovered && !isSelected ? 0.06 : 0)
        return Button { select(item) } label: {
            VStack(spacing: Theme.Space.sm) {
                icon(item, isOpen: isSelected)
                    .frame(width: 64, height: 64)
                    .scaleEffect(scale, anchor: .bottom)
                    .shadow(color: item.hue.topColor.opacity(isSelected ? (colorScheme == .dark ? 0.6 : 0.4) : 0), radius: 14, y: 8)
                    .offset(y: isSelected && !reduceMotion ? -4 : 0)
                Text(verbatim: item.title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? style.ink : style.mute)
                    .lineLimit(2).multilineTextAlignment(.center)
                    .frame(height: 32, alignment: .top)
                Capsule().fill(style.accent)
                    .frame(width: isSelected ? 18 : 4, height: 4)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(.horizontal, Theme.Space.sm)
            .padding(.top, 30)
            .padding(.bottom, Theme.Space.sm)
            .frame(width: 112)
            .background {
                if isSelected {
                    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                    shape.fill(style.ink.opacity(0.07))
                        .overlay { shape.strokeBorder(contrast == .increased ? style.accent : style.ink.opacity(0.12), lineWidth: contrast == .increased ? 3 : 1) }
                        // 切り替え中は前の段階の候補も残るので、段階ごとに分ける。
                        .matchedGeometryEffect(id: "selection-\(depth)", in: namespace)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(style.ink.opacity(0.03))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(QuickSwitcherTileButtonStyle())
        .focusable(false)
        .onHover { inside in
            if inside { hoveredID = item.id } else if hoveredID == item.id { hoveredID = nil }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .help(item.detail)
        .accessibilityLabel(Text(verbatim: item.title))
        .accessibilityValue(Text(verbatim: item.detail + " · " + positionDescription(item.id)))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func select(_ item: Candidate) {
        switch item.kind {
        case .category(let category): controller.select(category: category)
        case .app(let app): controller.select(app: app.id)
        case .action(let action): controller.select(action: action)
        case .editor(let editor): controller.select(editor: editor.id)
        }
    }

    @ViewBuilder
    private func icon(_ item: Candidate, isOpen: Bool) -> some View {
        switch item.kind {
        case .category(let category): categoryIcon(category, isOpen: isOpen, size: 60)
        case .app(let app): QuickSwitcherLetterTile(app: app, size: 64)
        case .action(let action): QuickSwitcherSymbolTile(symbol: action.symbol, badge: action.badge, hue: item.hue, size: 64)
        case .editor(let editor):
            Group {
                if editor.icon == nil && controller.icon(for: editor) == nil {
                    QuickSwitcherLetterTile(text: editor.shortLabel, hue: item.hue, size: 64)
                } else {
                    EditorIconView(editor: editor, size: 64, resolvedImage: controller.icon(for: editor), usesResolvedImage: true)
                }
            }
            .opacity(controller.isAvailable(editor) ? 1 : 0.45)
        }
    }

    @ViewBuilder
    private func categoryIcon(_ category: AppListSelection, isOpen: Bool, size: CGFloat) -> some View {
        switch category {
        case .all: QuickSwitcherAllIcon(isOpen: isOpen, size: size)
        case .ungrouped: QuickSwitcherFolder(hue: QuickSwitcherAppearance.neutral, isOpen: isOpen, symbol: "tray", size: size)
        case .group: QuickSwitcherFolder(hue: categoryHue(category), isOpen: isOpen, size: size)
        }
    }

    private func categoryHue(_ category: AppListSelection) -> QuickSwitcherAppearance.Hue {
        switch category {
        case .all: ItemColor.teal.hue
        case .ungrouped: QuickSwitcherAppearance.neutral
        case .group(let id): QuickSwitcherAppearance.groupHue(id, in: state.groups)
        }
    }

    // MARK: - 選択の説明と操作列

    private var selectionDetail: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(selectionTitle).font(.system(size: 20, weight: .semibold)).lineLimit(1)
            Text(selectionDetailText)
                .font(state.phase == .category ? Theme.Typography.body : Theme.Typography.code)
                .foregroundStyle(style.mute).lineLimit(1).truncationMode(.middle)
                .help(selectionDetailText)
        }
        .id(selectedID)
        .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: 6).combined(with: .opacity), removal: .opacity.animation(.easeOut(duration: 0.08))))
        .frame(maxWidth: .infinity, minHeight: 48, maxHeight: 48, alignment: .topLeading)
        .padding(.horizontal, Theme.Space.xs)
        .accessibilityElement(children: .combine)
    }

    private var selectionDetailText: String {
        if state.phase == .category { return candidates.first { $0.id == selectedID }?.detail ?? "" }
        // 起動・停止するときは、対象のコマンドを見せる。
        if let action = state.action, action != .openInBrowser { return state.selectedApp?.shellCommand ?? "" }
        return state.selectedApp?.workingDirectory ?? String(format: String(localized: "%lld apps"), Int64(state.categoryApps.count))
    }

    private var toolbar: some View {
        HStack(spacing: Theme.Space.md) {
            QuickSwitcherActionButton(title: String(localized: "Back"), identifier: "back", symbol: "arrow.up", enabled: state.phase != .category, action: controller.back)
            HStack(spacing: Theme.Space.lg) {
                keyHint(["⇥", "←", "→"], "Select")
                keyHint(["↓"], "Next")
                keyHint(["↑"], "Back")
                keyHint(["esc"], "Close")
            }
            .help(String(localized: "Control-Tab or F6 moves between candidates and controls. Tab moves normally in controls."))
            QuickSwitcherActionButton(title: String(localized: "Settings…"), identifier: "settings", symbol: "gearshape", action: controller.showSettings)
            QuickSwitcherActionButton(title: primaryTitle, identifier: "next",
                                      symbol: primarySymbol, isPrimary: true,
                                      enabled: state.phase == .editor ? controller.canOpen : (state.phase != .app || state.appID != nil), action: controller.advance)
        }
    }

    private var primaryTitle: String {
        guard state.phase == .editor else { return String(localized: "Next") }
        switch state.action {
        case .start, .startAndOpen: return String(localized: "Start App")
        case .stop: return String(localized: "Stop App")
        case .openInBrowser, nil: return String(localized: "Open")
        }
    }
    private var primarySymbol: String {
        guard state.phase == .editor else { return "arrow.down" }
        switch state.action {
        case .start, .startAndOpen: return "play.fill"
        case .stop: return "stop.fill"
        case .openInBrowser, nil: return "arrow.up.forward"
        }
    }

    private func keyHint(_ keys: [String], _ label: LocalizedStringKey) -> some View {
        HStack(spacing: Theme.Space.xs) {
            ForEach(keys, id: \.self) { key in
                Text(verbatim: key)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 5).frame(minWidth: 20, minHeight: 20)
                    .background(style.ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            Text(label).font(Theme.Typography.caption).foregroundStyle(style.mute).padding(.leading, 2)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private var isEmpty: Bool { state.phase == .app ? state.categoryApps.isEmpty : state.phase == .editor && state.editors.isEmpty && state.actions.isEmpty }
    private func positionDescription(_ id: String) -> String {
        let ids = candidates.map(\.id)
        return String(format: String(localized: "%lld of %lld"), Int64((ids.firstIndex(of: id) ?? 0) + 1), Int64(ids.count))
    }
    private var emptyState: some View {
        VStack(spacing: Theme.Space.md) {
            Image(systemName: state.phase == .editor ? "chevron.left.forwardslash.chevron.right" : "square.dashed")
                .font(.system(size: 34, weight: .light)).foregroundStyle(style.mute)
                .accessibilityHidden(true)
            Text(state.phase == .editor ? "No editors registered" : state.apps.isEmpty ? "No apps registered" : "No apps in this group")
                .foregroundStyle(style.mute)
            if state.phase == .editor || state.apps.isEmpty {
                QuickSwitcherActionButton(title: state.phase == .editor ? String(localized: "Manage Editors…") : String(localized: "Manage Apps…"), identifier: "manage", symbol: nil) {
                    controller.manage(state.phase == .editor ? .editors : .apps)
                }
            }
        }
    }
    private var selectedID: String {
        switch state.phase {
        case .category: categoryID(state.category)
        case .app: state.appID?.uuidString ?? ""
        default: state.action.map(actionID) ?? state.editorID?.uuidString ?? ""
        }
    }
    private var selectionTitle: String {
        if state.phase == .editor {
            if let editor = state.selectedEditor, !controller.isAvailable(editor) { return String(localized: "Editor app not found") }
            if let editor = state.selectedEditor, editor.isCommandOnly && editor.effectiveOpenScript == nil { return String(localized: "No command is set for this editor.") }
        }
        // 道筋は上段に出ているので、ここは今選んでいるものだけを大きく出す。
        return candidates.first { $0.id == selectedID }?.title ?? categoryName(state.category)
    }
    private var hint: String {
        if state.mode == .toggle { return String(localized: "Toggle · Return to confirm") }
        let keys = state.holdMask.symbols
        guard state.phase == .editor, controller.canOpen else { return String(format: String(localized: "Hold · Release %@ to cancel"), keys) }
        switch state.action {
        case .start, .startAndOpen: return String(format: String(localized: "Hold · Release %@ to start"), keys)
        case .stop: return String(format: String(localized: "Hold · Release %@ to stop"), keys)
        case .openInBrowser, nil: return String(format: String(localized: "Hold · Release %@ to open"), keys)
        }
    }
    private func categoryName(_ category: AppListSelection) -> String {
        switch category {
        case .all: String(localized: "All Apps")
        case .ungrouped: String(localized: "Ungrouped")
        case .group(let id): state.groups.first { $0.id == id }?.name ?? ""
        }
    }
    private func actionID(_ action: QuickSwitcherAction) -> String { "action-" + action.rawValue }
    private func categoryID(_ category: AppListSelection) -> String {
        switch category { case .all: "all"; case .ungrouped: "ungrouped"; case .group(let id): "group-" + id.uuidString }
    }
}

extension QuickSwitcherAction {
    var title: String {
        switch self {
        case .start: String(localized: "Start App")
        case .startAndOpen: String(localized: "Start and Open in Browser")
        case .openInBrowser: String(localized: "Open in Browser")
        case .stop: String(localized: "Stop App")
        }
    }
    var symbol: String {
        switch self {
        case .start: "play.fill"
        case .stop: "stop.fill"
        case .startAndOpen, .openInBrowser: "globe"
        }
    }
    var badge: String? { self == .startAndOpen ? "play.fill" : nil }
    var hue: ItemColor.Hue {
        switch self {
        case .start: ItemColor.green.hue
        case .stop: ItemColor.red.hue
        case .startAndOpen, .openInBrowser: ItemColor.blue.hue
        }
    }
}

/// 段階の切り替え。新しい段階の候補を、進む向きから滑り込ませる。
private struct QuickSwitcherStage<Content: View>: View {
    @State private var offset: CGFloat
    private let content: Content

    init(startOffset: CGFloat, @ViewBuilder content: () -> Content) {
        _offset = State(initialValue: startOffset)
        self.content = content()
    }
    var body: some View {
        content
            .offset(y: offset)
            .onAppear {
                guard offset != 0 else { return }
                withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) { offset = 0 }
            }
    }
}

/// 候補の登場。選択中の候補から外側へ少しずつ遅らせる。
private struct QuickSwitcherEntrance<Content: View>: View {
    let delay: Double
    let isEnabled: Bool
    @ViewBuilder let content: Content
    @State private var isShown = false

    var body: some View {
        let shown = isShown || !isEnabled
        content
            .scaleEffect(shown ? 1 : 0.7, anchor: .bottom)
            .offset(y: shown ? 0 : 16)
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.72).delay(delay)) { isShown = true }
            }
    }
}

private struct QuickSwitcherTileButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// NSPanelのkey-view loopから確実に到達できるネイティブボタン。見た目だけを自前で描く。
private struct QuickSwitcherActionButton: View {
    let title: String
    let identifier: String
    let symbol: String?
    var isPrimary = false
    var enabled = true
    let action: () -> Void
    var body: some View {
        QuickSwitcherNativeActionButton(title: title, identifier: identifier, symbol: symbol, isPrimary: isPrimary, action: action)
            .disabled(!enabled)
            .help(title)
    }
}
private struct QuickSwitcherNativeActionButton: NSViewRepresentable {
    let title: String
    let identifier: String
    let symbol: String?
    let isPrimary: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    func makeNSView(context: Context) -> QuickNativeButton {
        let button = QuickNativeButton()
        button.isBordered = false
        button.target = button
        button.action = #selector(QuickNativeButton.performAction)
        return button
    }
    func updateNSView(_ button: QuickNativeButton, context: Context) {
        let style = Theme.Style.application(for: colorScheme)
        button.title = title
        button.identifier = NSUserInterfaceItemIdentifier("quick-switcher-" + identifier)
        button.isEnabled = isEnabled
        button.onAction = action
        button.symbolName = symbol
        // 記号だけの丸いボタンと、文字も出すピル型。
        button.showsTitle = isPrimary || symbol == nil
        button.fill = NSColor(isPrimary ? style.accent : style.ink.opacity(0.09))
        button.hoverFill = NSColor(isPrimary ? style.color(\.accentEnd) : style.ink.opacity(0.16))
        button.content = NSColor(isPrimary ? style.onAccent : style.ink)
        button.outline = contrast == .increased ? NSColor(style.ink) : nil
        button.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        button.setAccessibilityLabel(title)
        button.needsDisplay = true
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: QuickNativeButton, context: Context) -> CGSize? {
        nsView.fittingPillSize
    }
}
private final class QuickNativeButton: NSButton {
    var onAction: (() -> Void)?
    var symbolName: String?
    var showsTitle = false
    var fill = NSColor.clear
    var hoverFill = NSColor.clear
    var content = NSColor.labelColor
    var outline: NSColor?
    private var isHovered = false { didSet { needsDisplay = true } }
    private var hoverArea: NSTrackingArea?

    private static let height: CGFloat = 36
    private static let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)

    override var acceptsFirstResponder: Bool { isEnabled }
    @objc func performAction() { onAction?() }

    private var titleSize: NSSize { (title as NSString).size(withAttributes: [.font: Self.titleFont]) }
    var fittingPillSize: CGSize {
        guard showsTitle else { return CGSize(width: Self.height, height: Self.height) }
        return CGSize(width: ceil(titleSize.width) + (symbolName == nil ? 32 : 54), height: Self.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let alpha: CGFloat = isEnabled ? 1 : 0.4
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        let base = isHovered && isEnabled ? hoverFill : fill
        base.withAlphaComponent(base.alphaComponent * alpha * (isHighlighted ? 0.75 : 1)).setFill()
        path.fill()
        if let outline { outline.withAlphaComponent(alpha).setStroke(); path.stroke() }

        let color = content.withAlphaComponent(alpha)
        var symbolRect = NSRect.zero
        let image = symbolName.flatMap {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold).applying(.init(paletteColors: [color])))
        }
        if let image {
            let x = showsTitle ? bounds.maxX - 16 - image.size.width : (bounds.width - image.size.width) / 2
            symbolRect = NSRect(x: x, y: (bounds.height - image.size.height) / 2, width: image.size.width, height: image.size.height)
            image.draw(in: symbolRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if showsTitle {
            let size = titleSize
            let x = image == nil ? (bounds.width - size.width) / 2 : 18
            (title as NSString).draw(at: NSPoint(x: x, y: (bounds.height - size.height) / 2), withAttributes: [.font: Self.titleFont, .foregroundColor: color])
        }
    }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // ツールチップなど、ほかの領域は消さない。
        guard hoverArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
}
