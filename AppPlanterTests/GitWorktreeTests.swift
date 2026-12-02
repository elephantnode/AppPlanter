import XCTest
@testable import AppPlanter

final class GitWorktreeTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("GitWorktree-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ text: String, _ path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// `main/` が元のリポジトリ、`wt/feature/` がその worktree。
    private func makeWorktree(head: String = "ref: refs/heads/feature/login\n", relative: Bool = false) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("main/.git/worktrees/feature"), withIntermediateDirectories: true)
        try write(head, "main/.git/worktrees/feature/HEAD")
        let gitdir = relative ? "../../main/.git/worktrees/feature" : root.appendingPathComponent("main/.git/worktrees/feature").path
        try write("gitdir: \(gitdir)\n", "wt/feature/.git")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("wt/feature/src/app"), withIntermediateDirectories: true)
    }

    private func resolved(_ path: String) -> String { AgentAppMatcher.resolvedPath(root.appendingPathComponent(path).path) }

    func testRecognizesAWorktreeFromAnyFolderInside() throws {
        try makeWorktree()
        let info = try XCTUnwrap(GitWorktree.inspect(path: root.appendingPathComponent("wt/feature/src/app").path))
        XCTAssertEqual(AgentAppMatcher.resolvedPath(info.worktreeDirectory), resolved("wt/feature"))
        XCTAssertEqual(AgentAppMatcher.resolvedPath(info.mainDirectory), resolved("main"))
        XCTAssertEqual(info.branch, "feature/login")
    }

    func testRelativeGitDir() throws {
        try makeWorktree(relative: true)
        let info = try XCTUnwrap(GitWorktree.inspect(path: root.appendingPathComponent("wt/feature").path))
        XCTAssertEqual(AgentAppMatcher.resolvedPath(info.mainDirectory), resolved("main"))
    }

    func testDetachedHeadHasNoBranch() throws {
        try makeWorktree(head: "3f2a9c0d1e\n")
        let info = try XCTUnwrap(GitWorktree.inspect(path: root.appendingPathComponent("wt/feature").path))
        XCTAssertNil(info.branch)
        XCTAssertEqual(GitWorktree.derivedName(appName: "web", info: info), "web (feature)")
    }

    func testNormalRepositoryIsNotAWorktree() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("plain/.git"), withIntermediateDirectories: true)
        XCTAssertNil(GitWorktree.inspect(path: root.appendingPathComponent("plain").path))
    }

    func testSubmoduleIsNotAWorktree() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("main/.git/modules/lib"), withIntermediateDirectories: true)
        try write("gitdir: \(root.appendingPathComponent("main/.git/modules/lib").path)\n", "main/lib/.git")
        XCTAssertNil(GitWorktree.inspect(path: root.appendingPathComponent("main/lib").path))
    }

    func testBrokenOrMissingDotGit() throws {
        try write("not a gitdir line\n", "broken/.git")
        XCTAssertNil(GitWorktree.inspect(path: root.appendingPathComponent("broken").path))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("nothing"), withIntermediateDirectories: true)
        XCTAssertNil(GitWorktree.inspect(path: root.appendingPathComponent("nothing").path))
    }

    func testDerivedName() {
        let info = GitWorktree.Info(worktreeDirectory: "/w/feature", mainDirectory: "/main", branch: "feature/login")
        XCTAssertEqual(GitWorktree.derivedName(appName: "web", info: info), "web (feature/login)")
    }

    func testFreePort() {
        let ports = [PortInfo(port: 3001, pid: 1, processGroupID: 1, processName: "x", commandLine: nil),
                     PortInfo(port: 3002, pid: 2, processGroupID: 2, processName: "x", commandLine: nil)]
        XCTAssertEqual(AgentPortConflict.freePort(after: 3000, ports: ports), 3003)
        XCTAssertNil(AgentPortConflict.freePort(after: nil, ports: ports))
    }
}

@MainActor
final class AgentWorktreeDraftTests: XCTestCase {

    private let original = DevApp(name: "web", workingDirectory: "/work/web", shellCommand: "npm run dev", localURL: "http://localhost:3000")
    private let info = GitWorktree.Info(worktreeDirectory: "/work/web-login", mainDirectory: "/work/web", branch: "login")

    func testBuildsFromTheOriginalApp() throws {
        let draft = try AgentWorktreeDraft.make(original: original, info: info, groupName: "Shop", port: nil, requester: "claude-code")
        XCTAssertEqual(draft.name, "web (login)")
        XCTAssertEqual(draft.workingDirectory, "/work/web-login")
        XCTAssertEqual(draft.shellCommand, "npm run dev")
        XCTAssertNil(draft.localURL)
        XCTAssertEqual(draft.groupName, "Shop")
        XCTAssertEqual(draft.requester, "claude-code")
    }

    func testPortGoesInFrontOfTheCommand() throws {
        let draft = try AgentWorktreeDraft.make(original: original, info: info, groupName: nil, port: 3001, requester: "a")
        XCTAssertEqual(draft.shellCommand, "PORT=3001 npm run dev")
        XCTAssertThrowsError(try AgentWorktreeDraft.make(original: original, info: info, groupName: nil, port: 70_000, requester: "a"))
    }
}

final class AgentWorktreeFindTests: XCTestCase {

    func testFindAppForPathReportsTheWorktree() throws {
        let app = DevApp(name: "web", workingDirectory: "/work/web", shellCommand: "npm run dev")
        let snapshot = AgentSnapshot(
            apps: [AgentSnapshot.App(app: app, groupName: nil, isRunning: true, pid: 10, lastOutcome: nil, url: nil,
                                     detectedURL: "http://localhost:3000", domains: [], usesHTTPS: false, logFile: nil, runStart: nil)],
            hosts: .empty, hostsFileStatus: .inSync, appVersion: "1.5.0",
            accessEnabled: true, logAccessEnabled: false, termsAccepted: true
        )
        let worktree = AgentRequestHandler.worktreeOf(
            path: "/work/web-login/src", snapshot: snapshot,
            ports: { [PortInfo(port: 3001, pid: 1, processGroupID: 1, processName: "x", commandLine: nil)] },
            inspect: { _ in GitWorktree.Info(worktreeDirectory: "/work/web-login", mainDirectory: "/work/web", branch: "login") }
        )
        XCTAssertEqual(worktree?.appName, "web")
        XCTAssertEqual(worktree?.branch, "login")
        XCTAssertEqual(worktree?.suggestedPort, 3002)
        XCTAssertNil(AgentRequestHandler.worktreeOf(path: "/elsewhere", snapshot: snapshot, ports: { [] }, inspect: { _ in nil }))
    }
}
