import XCTest
import Combine
@testable import AppPlanter

@MainActor
final class QuickSwitcherActionTests: XCTestCase {
    private let first = EditorApp(name: "One", appPath: "", shortLabel: "1", openScript: "x")
    private let last = EditorApp(name: "Two", appPath: "", shortLabel: "2", openScript: "y")
    private let app = DevApp(name: "A", workingDirectory: "/a", shellCommand: "npm run dev")

    private func editorState(actions: [QuickSwitcherAction] = [.startAndOpen, .start], editors: [EditorApp]? = nil,
                             mode: QuickSwitcherConfiguration.Mode = .toggle) -> QuickSwitcherState {
        var state = QuickSwitcherState()
        state.begin(apps: [app], groups: [], editors: editors ?? [first, last], mode: mode, holdMask: .option)
        _ = state.advance()
        state.setActions(actions)
        _ = state.advance()
        return state
    }

    func testAvailableActions() {
        XCTAssertEqual(QuickSwitcherAction.available(hasCommand: true, isRunning: false, hasURL: true), [.startAndOpen, .start])
        XCTAssertEqual(QuickSwitcherAction.available(hasCommand: false, isRunning: false, hasURL: true), [])
        XCTAssertEqual(QuickSwitcherAction.available(hasCommand: true, isRunning: true, hasURL: true), [.openInBrowser, .stop])
        XCTAssertEqual(QuickSwitcherAction.available(hasCommand: true, isRunning: true, hasURL: false), [.stop])
        XCTAssertEqual(QuickSwitcherAction.available(hasCommand: false, isRunning: true, hasURL: false), [.stop])
    }

    func testEditorIsSelectedFirstAndLeftReachesActions() {
        var state = editorState()
        XCTAssertEqual(state.editorID, first.id)
        XCTAssertNil(state.action)
        state.move(-1)
        XCTAssertEqual(state.action, .start)
        XCTAssertNil(state.editorID)
        state.move(-1)
        XCTAssertEqual(state.action, .startAndOpen)
        state.move(-1)
        XCTAssertEqual(state.editorID, last.id)
        XCTAssertNil(state.action)
        state.move(1)
        XCTAssertEqual(state.action, .startAndOpen)
    }

    func testStopTakesThePlaceOfStartWhenRunning() {
        var state = editorState(actions: [.openInBrowser, .stop], mode: .hold)
        state.move(-1)
        XCTAssertEqual(state.action, .stop)
        XCTAssertEqual(state.released(modifiers: [], canOpen: true), .run(app.id, .stop))
    }

    /// 選んでいる間に停止したら、同じ位置に来た「起動」を実行しない。
    func testStopDoesNotTurnIntoStart() {
        var state = editorState(actions: [.openInBrowser, .stop], mode: .hold)
        state.move(-1)
        state.setActions([.startAndOpen, .start])
        XCTAssertNil(state.action)
        XCTAssertEqual(state.released(modifiers: [], canOpen: false), .cancel)
    }

    func testCommitRunsActionOnce() {
        var state = editorState()
        state.move(-1)
        XCTAssertEqual(state.advance(canOpen: true), .run(app.id, .start))
        XCTAssertEqual(state.advance(canOpen: true), .none)
    }

    func testHoldReleaseRunsSelectedAction() {
        var state = editorState(mode: .hold)
        state.move(-1)
        XCTAssertEqual(state.released(modifiers: [], canOpen: true), .run(app.id, .start))
    }

    func testVanishedActionIsNotReplacedByNeighbor() {
        var state = editorState(mode: .hold)
        state.move(-1)
        state.setActions([.openInBrowser])
        XCTAssertNil(state.action)
        XCTAssertNil(state.editorID)
        XCTAssertEqual(state.advance(canOpen: true), .none)
        XCTAssertEqual(state.released(modifiers: [], canOpen: false), .cancel)
    }

    func testGoingBackForgetsAction() {
        var state = editorState()
        state.move(-1)
        state.back()
        _ = state.advance()
        XCTAssertNil(state.action)
        XCTAssertEqual(state.editorID, first.id)
    }

    func testActionIsNeverPreselectedWithoutEditors() {
        var state = editorState(editors: [])
        XCTAssertNil(state.action)
        XCTAssertEqual(state.advance(canOpen: true), .none)
        state.move(-1)
        XCTAssertEqual(state.action, .start)
    }

    func testCommandChangeCancelsWhenActionIsSelected() {
        var changed = app
        changed.shellCommand = "rm -rf ."
        var state = editorState()
        state.move(-1)
        XCTAssertFalse(state.reconcile(apps: [changed], groups: [], editors: [first, last]))
        // エディタを選んでいるときは、コマンドの変更で閉じない。
        var editing = editorState()
        XCTAssertTrue(editing.reconcile(apps: [changed], groups: [], editors: [first, last]))
    }

    // MARK: - コントローラー

    private final class Runtime {
        var actions: [QuickSwitcherAction] = [.startAndOpen, .start]
        var performed: [(QuickSwitcherAction, DevApp)] = []
        let changes = PassthroughSubject<Void, Never>()
    }

    private func withController(_ body: (QuickSwitcherController, AppRegistryStore, Runtime, _ setFolderValid: (Bool) -> Void) -> Void) {
        let (suite, defaults) = TestDefaults.make("QuickSwitcherAction")
        defer { TestDefaults.tearDown(suiteName: suite, defaults: defaults) }
        let apps = AppRegistryStore(defaults: defaults), groups = GroupRegistryStore(defaults: defaults), editors = EditorRegistryStore(defaults: defaults)
        apps.apps = [app]
        editors.editors = [first, last]
        let runtime = Runtime()
        var folderValid = true
        let controller = QuickSwitcherController(settings: QuickSwitcherSettingsStore(defaults: defaults), shortcuts: NoShortcuts(), presentsPanel: false,
            allowsRegistration: true, validateFolder: { _ in folderValid }, isEditorAvailable: { _ in true },
            openEditor: { _, _, _ in XCTFail("editor must not open") }, reportError: { _ in })
        controller.attach(apps: apps, groups: groups, editors: editors, runtime: QuickSwitcherRuntime(
            actions: { _ in runtime.actions }, perform: { runtime.performed.append(($0, $1)) }, changes: runtime.changes.eraseToAnyPublisher()))
        controller.setTermsAccepted(true)
        controller.invoke(fromShortcut: false)
        controller.advance()
        controller.advance()
        body(controller, apps, runtime) { folderValid = $0 }
        controller.stop()
    }

    func testControllerRunsActionWithLatestApp() {
        withController { controller, apps, runtime, _ in
            controller.move(-1)
            var renamed = app
            renamed.name = "Renamed"
            apps.update(renamed)
            controller.advance()
            controller.advance()
            XCTAssertEqual(runtime.performed.map(\.0), [.start])
            XCTAssertEqual(runtime.performed.first?.1.name, "Renamed")
            XCTAssertEqual(controller.state.phase, .hidden)
        }
    }

    func testControllerDoesNotRunStaleAction() {
        withController { controller, _, runtime, _ in
            controller.move(-1)
            runtime.actions = [.openInBrowser]
            controller.advance()
            XCTAssertTrue(runtime.performed.isEmpty)
            XCTAssertFalse(controller.canOpen)
        }
    }

    func testControllerDoesNotStartInMissingFolder() {
        withController { controller, _, runtime, setFolderValid in
            controller.move(-1)
            setFolderValid(false)
            controller.advance()
            XCTAssertTrue(runtime.performed.isEmpty)
            XCTAssertEqual(controller.state.phase, .hidden)
        }
    }

    /// フォルダが消えていても、起動中のアプリは止められる。
    func testStopWorksWithoutTheFolder() {
        withController { controller, _, runtime, setFolderValid in
            runtime.actions = [.openInBrowser, .stop]
            controller.back()
            controller.advance()
            controller.move(-1)
            setFolderValid(false)
            controller.advance()
            XCTAssertEqual(runtime.performed.map(\.0), [.stop])
        }
    }

    func testRuntimeChangeUpdatesVisibleActions() {
        withController { controller, _, runtime, _ in
            runtime.actions = [.openInBrowser]
            runtime.changes.send()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertEqual(controller.state.actions, [.openInBrowser])
            XCTAssertEqual(controller.state.editorID, first.id)
        }
    }
}

private final class NoShortcuts: QuickShortcutRegistering {
    var activeShortcut: QuickShortcut?
    var onPress: (() -> Void)?
    var onRepeat: (() -> Void)?
    func register(_ shortcut: QuickShortcut?) -> String? { activeShortcut = shortcut; return nil }
}
