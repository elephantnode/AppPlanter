import XCTest
import AppKit
@testable import AppPlanter

@MainActor
final class QuickSwitcherStateTests: XCTestCase {
    private let group = AppGroup(name: "Work", showsInMenuBar: false)
    private let empty = AppGroup(name: "Empty")
    private let editor = EditorApp(name: "Command", appPath: "", shortLabel: "C", openScript: "example .")
    private func fixture(mode: QuickSwitcherConfiguration.Mode = .toggle, mask: QuickShortcut.Modifiers = .option) -> QuickSwitcherState {
        var state = QuickSwitcherState()
        state.begin(apps: [DevApp(name: "Same", workingDirectory: "/one", shellCommand: "", groupID: group.id, showsInMenuBar: false),
                           DevApp(name: "Same", workingDirectory: "/two", shellCommand: "", groupID: UUID())],
                    groups: [group, empty], editors: [editor], mode: mode, holdMask: mask)
        return state
    }
    func testCategoriesKeepEmptyAndHiddenGroupsAndUnknownMembership() {
        let state = fixture()
        XCTAssertEqual(state.categories, [.all, .group(group.id), .group(empty.id), .ungrouped])
        XCTAssertEqual(state.categoryApps.count, 2)
        XCTAssertEqual(AppListGrouping.apps(in: .ungrouped, apps: state.apps, groups: state.groups).first?.workingDirectory, "/two")
    }
    func testNoGroupsStillUsesThreeLevels() {
        var state = QuickSwitcherState()
        state.begin(apps: [DevApp(name: "A", workingDirectory: "/a", shellCommand: "")], groups: [], editors: [editor], mode: .toggle, holdMask: [])
        XCTAssertEqual(state.categories, [.all, .ungrouped])
        XCTAssertEqual(state.phase, .category)
        XCTAssertEqual(state.advance(), .none)
        XCTAssertEqual(state.phase, .app)
        _ = state.advance()
        XCTAssertEqual(state.phase, .editor)
    }
    func testCycleBothDirectionsAndInitialInputDoesNotAdvance() {
        var state = fixture()
        XCTAssertEqual(state.category, .all)
        state.move(-1)
        XCTAssertEqual(state.category, .ungrouped)
        state.move(1)
        XCTAssertEqual(state.category, .all)
    }
    func testSelectionRestoredWhenReturningToSameParent() {
        var state = fixture()
        _ = state.advance(); state.move(1)
        let selected = state.appID
        _ = state.advance()
        let selectedEditor = state.editorID
        state.back(); _ = state.advance()
        XCTAssertEqual(state.editorID, selectedEditor)
        state.back(); state.back(); _ = state.advance()
        XCTAssertEqual(state.appID, selected)
    }
    func testParentChangeInvalidatesChildren() {
        var state = fixture()
        _ = state.advance(); _ = state.advance()
        state.back(); state.move(1)
        XCTAssertNil(state.editorID)
        state.back(); state.move(1)
        XCTAssertNil(state.appID)
        XCTAssertNil(state.editorID)
    }
    func testEmptyCategoryCanBeEnteredAndBackedOut() {
        var state = fixture()
        state.select(category: .group(empty.id)); _ = state.advance()
        XCTAssertNil(state.appID)
        XCTAssertEqual(state.advance(), .none)
        XCTAssertEqual(state.phase, .app)
        state.move(1); state.back()
        XCTAssertEqual(state.phase, .category)
    }
    func testOneItemCyclesAndEmptyEditorCannotCommit() {
        var state = fixture()
        state.select(category: .group(group.id)); _ = state.advance()
        let id = state.appID; state.move(1); state.move(-1)
        XCTAssertEqual(state.appID, id)
        _ = state.advance(); XCTAssertEqual(state.advance(canOpen: false), .none)
    }
    func testHoldDoesNotEndWhileMaskRemainsIncludingShiftRelease() {
        var state = fixture(mode: .hold, mask: [.option, .shift])
        XCTAssertEqual(state.holdMask, .option)
        XCTAssertEqual(state.released(modifiers: [.option, .shift], canOpen: true), .none)
        XCTAssertEqual(state.released(modifiers: .option, canOpen: true), .none)
        XCTAssertEqual(state.phase, .category)
    }
    func testHoldCategoryAndAppReleaseCancel() {
        for advance in [false, true] {
            var state = fixture(mode: .hold)
            if advance { _ = state.advance() }
            XCTAssertEqual(state.released(modifiers: [], canOpen: true), .cancel)
            XCTAssertEqual(state.phase, .hidden)
        }
    }
    func testHoldRequiresAllModifiers() {
        var state = fixture(mode: .hold, mask: [.control, .option])
        _ = state.advance(); _ = state.advance()
        XCTAssertEqual(state.released(modifiers: [.control, .option], canOpen: true), .none)
        XCTAssertEqual(state.released(modifiers: .option, canOpen: true), .open(state.appID!, state.editorID!))
    }
    func testHoldInvalidEditorReleaseCancels() {
        var state = fixture(mode: .hold)
        _ = state.advance(); _ = state.advance()
        XCTAssertEqual(state.released(modifiers: [], canOpen: false), .cancel)
    }
    func testReturnReleaseAndRepeatCanCommitOnlyOnce() {
        var state = fixture(mode: .hold)
        _ = state.advance(); _ = state.advance()
        XCTAssertEqual(state.advance(canOpen: true), .open(state.appID!, state.editorID!))
        XCTAssertEqual(state.released(modifiers: [], canOpen: true), .none)
        XCTAssertEqual(state.advance(canOpen: true), .none)
        XCTAssertEqual(state.phase, .committing)
    }
    func testToggleIgnoresModifierRelease() {
        var state = fixture()
        _ = state.advance(); _ = state.advance()
        XCTAssertEqual(state.released(modifiers: [], canOpen: true), .none)
        XCTAssertEqual(state.phase, .editor)
    }
    func testRenameAndReorderKeepIDSelection() {
        var state = fixture()
        _ = state.advance(); _ = state.advance()
        let id = state.appID
        var apps = Array(state.apps.reversed()); apps[1].name = "Renamed"
        XCTAssertTrue(state.reconcile(apps: apps, groups: state.groups.reversed(), editors: state.editors))
        XCTAssertEqual(state.appID, id)
        XCTAssertEqual(state.selectedApp?.name, "Renamed")
    }
    func testDeletionOrTargetChangeCancelsInsteadOfSelectingNeighbor() {
        for change in 0..<4 {
            var state = fixture()
            _ = state.advance(); _ = state.advance()
            var apps = state.apps; var editors = state.editors
            switch change {
            case 0: apps.removeFirst()
            case 1: apps[0].groupID = empty.id
            case 2: apps[0].workingDirectory = "/different"
            default: editors[0].openScript = "different ."
            }
            XCTAssertFalse(state.reconcile(apps: apps, groups: state.groups, editors: editors))
            XCTAssertEqual(state.phase, .hidden)
        }
    }
    func testSelectedGroupDeletionCancels() {
        var state = fixture(); state.select(category: .group(group.id))
        XCTAssertFalse(state.reconcile(apps: state.apps, groups: [], editors: state.editors))
    }
    func testEverySessionResetsAndHasNewIdentity() {
        var state = fixture(); let old = state.sessionID
        state.move(1); state.end()
        state.begin(apps: state.apps, groups: state.groups, editors: state.editors, mode: .toggle, holdMask: [])
        XCTAssertEqual(state.category, .all)
        XCTAssertNotEqual(state.sessionID, old)
    }
}

@MainActor
private final class FakeQuickShortcuts: QuickShortcutRegistering {
    var activeShortcut: QuickShortcut?
    var onPress: (() -> Void)?
    var onRepeat: (() -> Void)?
    var rejectsNew = false
    var registrations = 0
    func register(_ shortcut: QuickShortcut?) -> String? {
        if rejectsNew && shortcut != nil && shortcut != activeShortcut { return "Registration failed" }
        if shortcut != activeShortcut { registrations += 1 }
        activeShortcut = shortcut
        return nil
    }
}

@MainActor
final class QuickSwitcherControllerTests: XCTestCase {
    private var suite: (suiteName: String, defaults: UserDefaults)!
    private var appStore: AppRegistryStore!
    private var groupStore: GroupRegistryStore!
    private var editorStore: EditorRegistryStore!
    private var settings: QuickSwitcherSettingsStore!
    private var shortcuts: FakeQuickShortcuts!
    private var controller: QuickSwitcherController!
    private var opened: [(DevApp, EditorApp)] = []
    private var errors: [String] = []
    private var foldersValid = true
    private var editorInstalled = true
    private var delayedError: (@MainActor (String) -> Void)?

    override func setUp() {
        suite = TestDefaults.make("QuickSwitcher")
        appStore = AppRegistryStore(defaults: suite.defaults)
        groupStore = GroupRegistryStore(defaults: suite.defaults)
        editorStore = EditorRegistryStore(defaults: suite.defaults)
        settings = QuickSwitcherSettingsStore(defaults: suite.defaults)
        shortcuts = FakeQuickShortcuts()
        controller = QuickSwitcherController(settings: settings, shortcuts: shortcuts, presentsPanel: false, allowsRegistration: true,
            validateFolder: { [unowned self] _ in foldersValid }, isEditorAvailable: { [unowned self] _ in editorInstalled },
            openEditor: { [unowned self] app, editor, failure in opened.append((app, editor)); delayedError = failure },
            reportError: { [unowned self] in errors.append($0) })
        appStore.apps = [DevApp(name: "Test", workingDirectory: "/test", shellCommand: "never run this")]
        editorStore.editors = [EditorApp(name: "Test Editor", appPath: "/test.app", shortLabel: "T")]
        controller.attach(apps: appStore, groups: groupStore, editors: editorStore)
        controller.setTermsAccepted(true)
    }
    override func tearDown() {
        controller.stop(); controller = nil
        TestDefaults.tearDown(suiteName: suite.suiteName, defaults: suite.defaults)
    }
    private func reachEditor(fromShortcut: Bool = false) {
        controller.invoke(fromShortcut: fromShortcut); controller.advance(); controller.advance()
    }
    func testTermsGateSuppressesRegistrationAndOpening() {
        controller.setTermsAccepted(false)
        XCTAssertNil(shortcuts.activeShortcut)
        controller.invoke(fromShortcut: true)
        XCTAssertEqual(controller.state.phase, .hidden)
        XCTAssertTrue(opened.isEmpty)
    }
    func testSuccessfulCommitUsesLatestRenamedObjectsOnlyOnce() {
        reachEditor()
        var app = appStore.apps[0]; app.name = "Latest"; appStore.update(app)
        controller.advance(); controller.advance()
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(opened.first?.0.name, "Latest")
        XCTAssertEqual(opened.first?.1.id, editorStore.editors[0].id)
        XCTAssertEqual(controller.state.phase, .hidden)
    }
    func testInvalidFolderClosesWithoutCallingOpener() {
        reachEditor(); foldersValid = false; controller.advance()
        XCTAssertEqual(opened.count, 0)
        XCTAssertEqual(errors.count, 1)
    }
    func testMissingEditorAndEmptyCommandCannotOpen() {
        editorInstalled = false; reachEditor(); controller.advance()
        XCTAssertTrue(opened.isEmpty)
        controller.cancel()
        editorInstalled = true
        editorStore.editors = [EditorApp(name: "Empty", appPath: "", shortLabel: "E")]
        reachEditor(); XCTAssertFalse(controller.canOpen)
    }
    func testLateErrorRemainsVisibleAfterPanelCloses() {
        reachEditor(); controller.advance()
        delayedError?("Later failure")
        XCTAssertEqual(controller.state.phase, .hidden)
        XCTAssertEqual(errors, ["Later failure"])
    }
    func testHoldReleaseAfterReturnDoesNotOpenAgain() {
        var value = settings.configuration; value.mode = .hold; controller.updateConfiguration(value)
        reachEditor(fromShortcut: true)
        let session = controller.state.sessionID
        controller.advance(); controller.modifiersChanged([], session: session)
        XCTAssertEqual(opened.count, 1)
    }
    func testMenuUsesToggleEvenWhenConfiguredForHold() {
        var value = settings.configuration; value.mode = .hold; controller.updateConfiguration(value)
        reachEditor()
        XCTAssertEqual(controller.state.mode, .toggle)
        controller.modifiersChanged([], session: controller.state.sessionID)
        XCTAssertEqual(controller.state.phase, .editor)
    }
    func testDeletingSelectedAppCancelsAndStaleReleaseDoesNothing() {
        reachEditor(); let old = controller.state.sessionID
        appStore.apps = []
        XCTAssertEqual(controller.state.phase, .hidden)
        controller.modifiersChanged([], session: old)
        XCTAssertTrue(opened.isEmpty)
    }
    func testStaleSessionCannotCancelNewPanel() {
        controller.invoke(fromShortcut: false); let old = controller.state.sessionID
        controller.cancel(); controller.invoke(fromShortcut: false)
        controller.cancel(session: old)
        controller.modifiersChanged([], session: old)
        XCTAssertEqual(controller.state.phase, .category)
    }
    func testRegistrationFailurePreservesStoredAndEffectiveShortcut() {
        let original = settings.configuration
        shortcuts.rejectsNew = true
        var value = original; value.shortcut = QuickShortcut(keyCode: 40, modifiers: [.control, .option])
        controller.updateConfiguration(value)
        XCTAssertEqual(settings.configuration, original)
        XCTAssertEqual(shortcuts.activeShortcut, original.shortcut)
        XCTAssertNotNil(controller.registrationNotice)
    }
    func testRecordingSuppressesOpeningAndCancellationRestoresShortcut() {
        controller.beginRecording()
        XCTAssertNil(shortcuts.activeShortcut)
        shortcuts.onPress?()
        XCTAssertEqual(controller.state.phase, .hidden)
        controller.finishRecording()
        XCTAssertEqual(shortcuts.activeShortcut, settings.configuration.shortcut)
    }
    func testRepeatedEnableAndStopDoNotMultiplyRegistrations() {
        let count = shortcuts.registrations
        for _ in 0..<100 { controller.setTermsAccepted(true) }
        XCTAssertEqual(shortcuts.registrations, count)
        controller.stop(); controller.stop()
        XCTAssertNil(shortcuts.activeShortcut)
    }
    func testImportedMissingAndMergePreferencesPreserveCurrentConfiguration() {
        var value = settings.configuration; value.mode = .hold; controller.updateConfiguration(value)
        controller.applyImportedPreferences(nil)
        controller.applyImportedPreferences(.init(showWindowAtLaunch: false, notifyOnCrash: true, notifyOnStart: true))
        XCTAssertEqual(settings.configuration, value)
        XCTAssertEqual(shortcuts.activeShortcut, value.shortcut)
    }
    func testImportedConfigurationRegistrationFailurePreservesCurrentConfiguration() {
        let original = settings.configuration
        var value = original; value.shortcut = .init(keyCode: 40, modifiers: [.control, .option])
        shortcuts.rejectsNew = true
        controller.applyImportedPreferences(.init(showWindowAtLaunch: false, notifyOnCrash: true, notifyOnStart: true, quickSwitcher: value))
        XCTAssertEqual(settings.configuration, original)
        XCTAssertEqual(shortcuts.activeShortcut, original.shortcut)
    }
    private func key(_ code: UInt16, flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1, windowNumber: 0,
                         context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: repeatKey, keyCode: code)!
    }
    func testNavigationKeysAndRepeatDoNotSkipLevels() {
        controller.invoke(fromShortcut: false)
        let session = controller.state.sessionID
        XCTAssertTrue(controller.handleKey(key(48, flags: .shift), session: session))
        XCTAssertEqual(controller.state.category, .ungrouped)
        XCTAssertTrue(controller.handleKey(key(124), session: session))
        XCTAssertEqual(controller.state.category, .all)
        XCTAssertTrue(controller.handleKey(key(125), session: session))
        XCTAssertEqual(controller.state.phase, .app)
        XCTAssertTrue(controller.handleKey(key(125, repeatKey: true), session: session))
        XCTAssertEqual(controller.state.phase, .app)
        XCTAssertTrue(controller.handleKey(key(36), session: session))
        XCTAssertEqual(controller.state.phase, .editor)
        XCTAssertTrue(controller.handleKey(key(125), session: session))
        XCTAssertTrue(opened.isEmpty)
        XCTAssertTrue(controller.handleKey(key(126), session: session))
        XCTAssertEqual(controller.state.phase, .app)
        XCTAssertTrue(controller.handleKey(key(53), session: session))
        XCTAssertEqual(controller.state.phase, .hidden)
    }
    func testHoldNormalizesModifiersWithoutSwallowingOtherCommands() {
        var config = settings.configuration; config.mode = .hold; controller.updateConfiguration(config)
        controller.invoke(fromShortcut: true)
        let session = controller.state.sessionID
        XCTAssertTrue(controller.handleKey(key(125, flags: .option), session: session))
        XCTAssertEqual(controller.state.phase, .app)
        XCTAssertFalse(controller.handleKey(key(18, flags: [.command, .option]), session: session))
        _ = controller.handleKey(key(36, flags: .option), session: session)
        controller.modifiersChanged(.option, session: session)
        XCTAssertTrue(opened.isEmpty)
        controller.modifiersChanged([], session: session)
        XCTAssertEqual(opened.count, 1)
    }
    func testOneHundredSessionsDoNotRetainOldSelectionOrRegisterAgain() {
        let count = shortcuts.registrations
        for _ in 0..<100 {
            reachEditor(); controller.cancel()
            XCTAssertEqual(controller.state.phase, .hidden)
        }
        XCTAssertEqual(shortcuts.registrations, count)
        XCTAssertTrue(opened.isEmpty)
    }
    func testShortcutRepeatMovesOnlyWhileSessionIsVisible() {
        shortcuts.onPress?()
        XCTAssertEqual(controller.state.category, .all)
        shortcuts.onRepeat?()
        XCTAssertEqual(controller.state.category, .ungrouped)
        controller.cancel()
        shortcuts.onRepeat?()
        XCTAssertEqual(controller.state.phase, .hidden)
        shortcuts.onPress?()
        XCTAssertEqual(controller.state.phase, .category)
        XCTAssertEqual(controller.state.category, .all)
    }
    func testLateShortcutRepeatAfterCommitDoesNotReopenPanel() {
        reachEditor(fromShortcut: true)
        controller.advance()
        shortcuts.onRepeat?()
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(controller.state.phase, .hidden)
    }
    func testDisabledShortcutRejectsStaleCallbackAndMenuStillWorks() {
        var value = settings.configuration; value.enabled = false
        controller.updateConfiguration(value)
        controller.invoke(fromShortcut: true)
        XCTAssertEqual(controller.state.phase, .hidden)
        controller.invoke(fromShortcut: false)
        XCTAssertEqual(controller.state.phase, .category)
    }
    func testStopCannotRegisterOrOpenFromDelayedCallbacks() {
        let latePress = shortcuts.onPress
        let lateRepeat = shortcuts.onRepeat
        controller.stop()
        controller.setTermsAccepted(true)
        controller.updateConfiguration(.initial)
        latePress?(); lateRepeat?()
        XCTAssertNil(shortcuts.activeShortcut)
        XCTAssertNil(shortcuts.onPress)
        XCTAssertNil(shortcuts.onRepeat)
        XCTAssertEqual(controller.state.phase, .hidden)
    }
    func testHoldPresentationFailsClosedWhenInputStateIsUnknownOrReleased() {
        XCTAssertFalse(QuickSwitcherController.isHoldActive(mask: .option, modifiers: nil))
        XCTAssertFalse(QuickSwitcherController.isHoldActive(mask: .option, modifiers: []))
        XCTAssertFalse(QuickSwitcherController.isHoldActive(mask: [.control, .option], modifiers: .option))
        XCTAssertFalse(QuickSwitcherController.isHoldActive(mask: .shift, modifiers: .shift))
        XCTAssertTrue(QuickSwitcherController.isHoldActive(mask: [.option, .shift], modifiers: .option))
        XCTAssertTrue(QuickSwitcherController.isHoldActive(mask: [.control, .option], modifiers: [.control, .option, .shift]))
    }
    func testFolderValidationRejectsFileAndMissingPath() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("file"); try Data().write(to: file)
        XCTAssertTrue(QuickSwitcherController.folderIsAccessible(root.path))
        XCTAssertFalse(QuickSwitcherController.folderIsAccessible(file.path))
        XCTAssertFalse(QuickSwitcherController.folderIsAccessible(root.appendingPathComponent("missing").path))
        XCTAssertFalse(QuickSwitcherController.folderIsAccessible(""))
    }
}

@MainActor
final class QuickSwitcherSettingsTests: XCTestCase {
    func testShortcutKeyReleaseResetsRepeatWithoutDrivingHold() {
        var presses = QuickShortcutPressState()
        XCTAssertFalse(presses.press())
        XCTAssertTrue(presses.press())
        presses.release()
        XCTAssertFalse(presses.isDown)
        XCTAssertFalse(presses.press())
    }
    func testShortcutDisplayUsesReadableSpecialKeyNames() {
        XCTAssertEqual(QuickShortcut.initial.displayName, "⌥Tab")
        XCTAssertEqual(QuickShortcut(keyCode: 122, modifiers: [.control, .option]).displayName, "⌃⌥F1")
    }
    func testConfigurationRoundTripsAndClearIsDistinctFromDefault() throws {
        let suite = TestDefaults.make("QuickSwitcherSettings")
        defer { TestDefaults.tearDown(suiteName: suite.suiteName, defaults: suite.defaults) }
        let store = QuickSwitcherSettingsStore(defaults: suite.defaults)
        var config = store.configuration; config.shortcut = nil; config.mode = .hold; config.enabled = false
        store.save(config)
        XCTAssertEqual(QuickSwitcherSettingsStore(defaults: suite.defaults).configuration, config)
        store.save(.initial)
        XCTAssertEqual(QuickSwitcherSettingsStore(defaults: suite.defaults).configuration, .initial)
    }
    func testCorruptStoredConfigurationDoesNotOverwriteBytesOrRegisterDefault() {
        let suite = TestDefaults.make("QuickSwitcherCorrupt")
        defer { TestDefaults.tearDown(suiteName: suite.suiteName, defaults: suite.defaults) }
        let bytes = Data("broken".utf8); suite.defaults.set(bytes, forKey: QuickSwitcherSettingsStore.key)
        let store = QuickSwitcherSettingsStore(defaults: suite.defaults)
        XCTAssertFalse(store.configuration.enabled)
        XCTAssertNotNil(store.notice)
        XCTAssertEqual(suite.defaults.data(forKey: QuickSwitcherSettingsStore.key), bytes)
    }
    func testReservedAndInvalidAssignmentsRejected() {
        for shortcut in [QuickShortcut(keyCode: 48, modifiers: .command), .init(keyCode: 49, modifiers: [.control, .option]),
                         .init(keyCode: 53, modifiers: .option), .init(keyCode: 97, modifiers: .option),
                         .init(keyCode: 40, modifiers: .shift), .init(keyCode: 40, modifiers: []),
                         .init(keyCode: 255, modifiers: .option), .init(keyCode: 40, modifiers: .init(rawValue: 32))] {
            XCTAssertNotNil(shortcut.validationError)
        }
        XCTAssertNil(QuickShortcut.initial.validationError)
        XCTAssertNil(QuickShortcut(keyCode: 40, modifiers: [.control, .option, .shift]).validationError)
    }
    func testBackupNewConfigurationAndOldSchemaRoundTrip() throws {
        for schema in [1, 2] {
            var config = QuickSwitcherConfiguration.initial; config.mode = .hold
            let archive = SettingsArchive(schemaVersion: schema, exportedAt: Date(), appVersion: "test", apps: [], groups: [], editors: [], preferredTerminal: nil,
                preferences: .init(showWindowAtLaunch: false, notifyOnCrash: true, notifyOnStart: true, quickSwitcher: config))
            let decoded = try SettingsBackup.decode(SettingsBackup.encode(archive))
            XCTAssertEqual(decoded.preferences.quickSwitcher, config)
            XCTAssertNil(SettingsBackup.apply(decoded, to: .init(), mode: .merge).preferences)
            XCTAssertEqual(SettingsBackup.apply(decoded, to: .init(), mode: .replace).preferences?.quickSwitcher, config)
        }
    }
    func testOldBackupLacksSwitcherAndInvalidNewSettingsDoNotBreakApps() throws {
        let base: [String: Any] = ["schemaVersion": 2, "apps": [], "preferences": ["notifyOnCrash": true]]
        let old = try SettingsBackup.decode(JSONSerialization.data(withJSONObject: base))
        XCTAssertNil(old.preferences.quickSwitcher)
        XCTAssertFalse(old.preferences.quickSwitcherWasInvalid)
        for bad: Any in ["wrong type", ["enabled": true, "mode": "future"], ["enabled": true, "mode": "hold", "shortcut": ["keyCode": 255, "modifiers": ["rawValue": 2]]]] {
            var object = base
            object["preferences"] = ["quickSwitcher": bad]
            let decoded = try SettingsBackup.decode(JSONSerialization.data(withJSONObject: object))
            XCTAssertTrue(decoded.preferences.quickSwitcherWasInvalid)
            XCTAssertNil(decoded.preferences.quickSwitcher)
            XCTAssertEqual(decoded.apps, [])
        }
    }
}
