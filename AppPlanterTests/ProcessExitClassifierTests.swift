import XCTest
@testable import AppPlanter

final class ProcessExitClassifierTests: XCTestCase {

    func testCleanExitIsStopped() {
        XCTAssertEqual(ProcessExitClassifier.classify(exitCode: 0, stopRequested: false), .stopped)
    }

    func testRequestedStopWithSIGTERMExitCodeIsStopped() {
        // next start は SIGTERM を受けると 143 で終わる
        XCTAssertEqual(ProcessExitClassifier.classify(exitCode: 143, stopRequested: true), .stopped)
    }

    func testRequestedStopWithSignalStatusIsStopped() {
        // zsh 自身がシグナルで死んだ場合、terminationStatus はシグナル番号になる
        XCTAssertEqual(ProcessExitClassifier.classify(exitCode: SIGTERM, stopRequested: true), .stopped)
    }

    func testUnrequestedNonZeroExitIsCrash() {
        XCTAssertEqual(ProcessExitClassifier.classify(exitCode: 1, stopRequested: false), .crashed(exitCode: 1))
    }

    func testUnrequestedSIGTERMExitIsCrash() {
        // Stop を押していないのに SIGTERM で終わった（外部から kill された）場合はクラッシュ扱いのまま
        XCTAssertEqual(ProcessExitClassifier.classify(exitCode: 143, stopRequested: false), .crashed(exitCode: 143))
    }
}
