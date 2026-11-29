import AppKit
import Combine
import SwiftUI

/// アプリとエディタの行の並び替え。つまみ（≡）を動かしている間だけ働く。
/// 行の id は UUID なら何でもよく、名前の App はアプリの一覧で先に作った名残。
///
/// List の `onMove` も macOS のドラッグ＆ドロップも使わない。行にはグループへ移すための `onDrag` があり、
/// `onMove` と併用すると 2 つのドラッグが競合して、最初の 1 回を受け付けないことがあった。
/// ドロップで受ける方法は、ファイルの受け渡しの処理が走って重い。
@MainActor
final class AppRowReorderController: ObservableObject {
    struct Target: Equatable {
        let appID: UUID
        let edge: AppOrdering.Edge
    }

    @Published private(set) var draggedID: UUID?
    @Published private(set) var target: Target?

    private struct Session {
        let appID: UUID
        let sectionIDs: [UUID]
        let start: NSPoint
        weak var table: NSTableView?
        let onMove: (UUID, AppOrdering.Edge, UUID) -> Void
    }

    private var session: Session?
    private var lastEvent: NSEvent?
    private var lastRowsMidY: CGFloat?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var scrollTimer: Timer?
    private let handles = NSHashTable<AppRowHandleView>.weakObjects()

    isolated deinit { finish() }

    func register(_ handle: AppRowHandleView) { handles.add(handle) }

    func begin(with event: NSEvent, from handle: AppRowHandleView) {
        finish()
        guard let table = handle.enclosingTable else { return }
        session = Session(appID: handle.appID, sectionIDs: handle.sectionIDs, start: event.locationInWindow, table: table, onMove: handle.onMove)
        // つまみの行は、スクロールで画面から外れると作り直される。行の寿命に頼らず、離すまでを追う。
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) ?? true } ? event : nil
        }
        for name in [NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish() }
            })
        }
    }

    /// 続けて処理させるなら true。
    private func handle(_ event: NSEvent) -> Bool {
        guard let session else { return true }
        switch event.type {
        case .leftMouseDragged:
            lastEvent = event
            if draggedID == nil {
                // 押しただけの手ぶれでは始めない。
                guard hypot(event.locationInWindow.x - session.start.x, event.locationInWindow.y - session.start.y) >= 4 else { return false }
                draggedID = session.appID
                startAutoscroll()
            }
            updateTarget()
            return false
        case .leftMouseUp:
            let result = draggedID == nil ? nil : target
            finish()
            if let result { session.onMove(session.appID, result.edge, result.appID) }
            return false
        case .keyDown where event.keyCode == 53:
            finish()
            return false
        default:
            return true
        }
    }

    private func updateTarget() {
        guard let session, let event = lastEvent, let table = session.table, event.window === table.window else { return }
        let y = table.convert(event.locationInWindow, from: nil).y
        let rows = handles.allObjects.compactMap { handle -> AppOrdering.RowFrame? in
            guard handle.enclosingTable === table, session.sectionIDs.contains(handle.appID) else { return nil }
            let row = table.row(for: handle)
            guard row >= 0 else { return nil }
            let rect = table.rect(ofRow: row)
            return .init(id: handle.appID, minY: rect.minY, maxY: rect.maxY)
        }
        // 同じ区切りの行が画面から外れるまでスクロールしたら、その向きの端に入れる。
        if rows.isEmpty {
            guard let lastRowsMidY, let end = y > lastRowsMidY ? session.sectionIDs.last : session.sectionIDs.first else { return }
            setTarget(id: end, edge: y > lastRowsMidY ? .after : .before, in: session)
            return
        }
        lastRowsMidY = (rows.map(\.minY).min()! + rows.map(\.maxY).max()!) / 2
        guard let drop = AppOrdering.dropPosition(atY: y, rows: rows) else { return }
        setTarget(id: drop.id, edge: drop.edge, in: session)
    }

    /// 落としても順番が変わらない場所では、線を出さない。
    private func setTarget(id: UUID, edge: AppOrdering.Edge, in session: Session) {
        var next: Target?
        if AppOrdering.move(session.appID, to: edge, of: id, within: session.sectionIDs) != nil {
            next = Target(appID: id, edge: edge)
        }
        if target != next { target = next }
    }

    /// 端に留めている間もスクロールを続ける（動かさないとドラッグのイベントは来ない）。
    private func startAutoscroll() {
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let event = self.lastEvent, self.session?.table?.autoscroll(with: event) == true else { return }
                self.updateTarget()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        scrollTimer = timer
    }

    private func finish() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        scrollTimer?.invalidate()
        scrollTimer = nil
        session = nil
        lastEvent = nil
        lastRowsMidY = nil
        if draggedID != nil { draggedID = nil }
        if target != nil { target = nil }
    }
}

/// 並び替えのつまみ。マウスを自分で受けるので、行のドラッグや List の操作とは競合しない。
struct AppRowHandle: NSViewRepresentable {
    let appID: UUID
    let sectionIDs: [UUID]
    let controller: AppRowReorderController
    let onMove: (_ movedID: UUID, _ edge: AppOrdering.Edge, _ targetID: UUID) -> Void
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> AppRowHandleView { AppRowHandleView() }

    func updateNSView(_ view: AppRowHandleView, context: Context) {
        view.appID = appID
        view.sectionIDs = sectionIDs
        view.onMove = onMove
        view.controller = controller
        let style = Theme.Style.application(for: colorScheme)
        view.color = NSColor(style.faint)
        view.hoverColor = NSColor(style.ink)
        view.toolTip = String(localized: "Drag to reorder")
        controller.register(view)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AppRowHandleView, context: Context) -> CGSize? {
        CGSize(width: 22, height: 28)
    }
}

final class AppRowHandleView: NSView {
    var appID = UUID()
    var sectionIDs: [UUID] = []
    var onMove: (UUID, AppOrdering.Edge, UUID) -> Void = { _, _, _ in }
    weak var controller: AppRowReorderController?
    var color = NSColor.tertiaryLabelColor { didSet { needsDisplay = true } }
    var hoverColor = NSColor.labelColor
    private var isHovered = false { didSet { needsDisplay = true } }
    private var hoverArea: NSTrackingArea?

    var enclosingTable: NSTableView? {
        var view = superview
        while let current = view {
            if let table = current as? NSTableView { return table }
            view = current.superview
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) { controller?.begin(with: event, from: self) }
    // 前面でないウィンドウでも、最初のクリックからつかめるようにする。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    // 同じ操作はメニューの「上へ移動」「下へ移動」でできる。
    override func isAccessibilityElement() -> Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        (isHovered ? hoverColor : color).setFill()
        for offset in [-4.0, 0, 4] {
            NSBezierPath(roundedRect: NSRect(x: bounds.midX - 6, y: bounds.midY + offset - 0.75, width: 12, height: 1.5), xRadius: 0.75, yRadius: 0.75).fill()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hoverArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
}

/// 動かしている行を薄くし、挿入位置に線を出す。
///
/// コントローラーを見るのはこの部品だけ。一覧全体を、動かすたびに描き直さないようにする。
struct AppRowReorderAppearance: ViewModifier {
    let appID: UUID
    @ObservedObject var controller: AppRowReorderController

    func body(content: Content) -> some View {
        let edge = controller.target?.appID == appID ? controller.target?.edge : nil
        content
            .opacity(controller.draggedID == appID ? 0.45 : 1)
            .overlay(alignment: edge == .after ? .bottom : .top) {
                if edge != nil {
                    Capsule()
                        .fill(Theme.accent)
                        .frame(height: 3)
                        .offset(y: edge == .after ? 6 : -6)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}
