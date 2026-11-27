import SwiftUI
import AppKit

/// グローバル監視を使わず、キーを受け取る間だけ自分のイベントを処理する。
@MainActor
final class QuickSwitcherPanel: NSPanel, NSWindowDelegate {
    var onKey: ((NSEvent) -> Bool)?
    var onFlags: ((NSEvent.ModifierFlags) -> Void)?
    var onCancel: (() -> Void)?
    private var monitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var previousApplication: NSRunningApplication?
    private weak var previousWindow: NSWindow?
    private var presenting = false
    private var closing = false
    private(set) var presentationID: UUID?
    var isMonitoringInput: Bool { monitor != nil || activationObserver != nil }

    isolated deinit { removeSessionObservers() }

    /// 影と、アイコンの膨らみを描く余白を含む大きさ。
    static let contentSize = NSSize(width: 748, height: 484)

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(origin: .zero, size: Self.contentSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        // 本体と操作列の 2 つの面が浮くので、影は面ごとに SwiftUI で描く。
        hasShadow = false
        delegate = self
        setAccessibilityLabel(String(localized: "Quick Switcher"))
    }

    func present(_ root: AnyView) {
        dismiss(restoringFocus: false)
        previousApplication = NSWorkspace.shared.frontmostApplication
        previousWindow = NSApp.keyWindow
        let host = QuickSwitcherHostingView(rootView: root)
        contentView = host
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        let width = min(Self.contentSize.width, visible.width - 40)
        let height = min(Self.contentSize.height, visible.height - 40)
        setFrame(NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height), display: false)
        presenting = true
        let presentationID = UUID()
        self.presentationID = presentationID
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.presenting, self.presentationID == presentationID else { return false }
                if event.type == .keyDown || event.type == .flagsChanged {
                    guard (event.window === self || event.window == nil), self.isKeyWindow else { return false }
                    if event.type == .flagsChanged { self.onFlags?(event.modifierFlags); return false }
                    return self.onKey?(event) == true
                }
                if event.window !== self { self.onCancel?() }
                return false
            }
            return consumed ? nil : event
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            let activated = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, self.presenting, self.presentationID == presentationID,
                      let activated, activated != ProcessInfo.processInfo.processIdentifier else { return }
                self.onCancel?()
            }
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        alphaValue = reduceMotion ? 1 : 0
        makeKeyAndOrderFront(nil)
        makeFirstResponder(host)
        // キー入力は表示の直後から受け取る。見た目だけをなめらかに出す。
        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Theme.Motion.feedbackDuration
                animator().alphaValue = 1
            }
        }
    }

    func dismiss(restoringFocus: Bool) {
        let ownedFocus = isKeyWindow
        presenting = false
        presentationID = nil
        closing = true
        removeSessionObservers()
        orderOut(nil)
        contentView = nil
        closing = false
        if restoringFocus && ownedFocus {
            if previousApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                previousWindow?.makeKeyAndOrderFront(nil)
            } else {
                previousApplication?.activate()
            }
        }
        previousApplication = nil
        previousWindow = nil
    }

    private func removeSessionObservers() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        guard presenting, !closing, !isKeyWindow else { return }
        onCancel?()
    }

    var isCandidateFocused: Bool {
        firstResponder === contentView
    }

    func focusCandidates() { makeFirstResponder(contentView) }
    func focusControls(backward: Bool) {
        guard let contentView else { return }
        func collect(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(collect) }
        let order = ["back", "next", "settings", "manage"]
        let buttons = collect(contentView).compactMap { $0 as? NSButton }.filter {
            $0.isEnabled && $0.identifier?.rawValue.hasPrefix("quick-switcher-") == true
        }.sorted {
            (order.firstIndex(of: $0.identifier!.rawValue.replacingOccurrences(of: "quick-switcher-", with: "")) ?? 0)
            < (order.firstIndex(of: $1.identifier!.rawValue.replacingOccurrences(of: "quick-switcher-", with: "")) ?? 0)
        }
        guard !buttons.isEmpty else { return }
        autorecalculatesKeyViewLoop = false
        contentView.nextKeyView = buttons.first
        for index in buttons.indices { buttons[index].nextKeyView = index + 1 < buttons.count ? buttons[index + 1] : contentView }
        if firstResponder === contentView {
            makeFirstResponder(backward ? buttons.last : buttons.first)
        } else if let index = buttons.firstIndex(where: { $0 === firstResponder }) {
            let next = index + (backward ? -1 : 1)
            makeFirstResponder(buttons.indices.contains(next) ? buttons[next] : contentView)
        } else {
            makeFirstResponder(backward ? buttons.last : buttons.first)
        }
    }
}

private final class QuickSwitcherHostingView: NSHostingView<AnyView> {
    override var acceptsFirstResponder: Bool { true }
}
