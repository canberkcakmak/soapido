import Foundation
import XCTest
@testable import CleanerKit

final class BrowserRemovalGuardTests: XCTestCase {
    private var directory: URL!
    private var log: RemovalLog!
    private var trashed: [URL] = []

    private var runningBundlePath: String {
        (ProcessList.resolvePath(for: getpid()) as NSString).deletingLastPathComponent
    }

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("BrowserRemovalGuardTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        log = RemovalLog(directory: directory.appendingPathComponent("log"))
    }

    override func tearDownWithError() throws {
        for url in trashed { try? FileManager.default.removeItem(at: url) }
        trashed = []
        try? FileManager.default.removeItem(at: directory)
    }

    func testAProcessInsideTheBundleCountsAsTheApplicationRunning() {
        XCTAssertTrue(RunningApplications.isRunning(bundlePath: runningBundlePath))
        XCTAssertFalse(
            RunningApplications.isRunning(bundlePath: "/Applications/Not Installed.app")
        )
    }

    func testAPrefixThatIsNotAWholePathComponentDoesNotMatch() {
        XCTAssertFalse(RunningApplications.isRunning(bundlePath: runningBundlePath + "-other"))
    }

    private func plan(for file: URL, claimingSatisfied: Bool, bundlePath: String) -> RemovalPlan {
        RemovalPlan(
            entries: [
                PlannedRemoval(
                    itemID: "browser.test.cookies",
                    groupID: nil,
                    title: "Cookies",
                    paths: [file],
                    action: .trash,
                    estimatedBytes: 1,
                    isPartialMeasurement: false,
                    evidence: .certain,
                    risk: .off,
                    reversibility: .trash,
                    warning: nil,
                    preconditions: [
                        Precondition(
                            statement: "closed",
                            isSatisfied: claimingSatisfied,
                            check: .applicationNotRunning(bundlePath: bundlePath)
                        )
                    ]
                )
            ],
            volumeURL: directory,
            createdAt: Date()
        )
    }

    func testARunningApplicationStopsTheRemovalEvenWhenThePlanSaidOtherwise() throws {
        let file = directory.appendingPathComponent("Cookies")
        try Data(repeating: 1, count: 64).write(to: file)

        let result = RemovalRunner(log: log)
            .run(plan: plan(for: file, claimingSatisfied: true, bundlePath: runningBundlePath))
        trashed = result.trashURLs

        XCTAssertEqual(result.removedCount, 0)
        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testAClosedApplicationLetsTheRemovalThrough() throws {
        let file = directory.appendingPathComponent("Cookies")
        try Data(repeating: 1, count: 64).write(to: file)

        let result = RemovalRunner(log: log).run(
            plan: plan(
                for: file,
                claimingSatisfied: true,
                bundlePath: "/Applications/Not Installed.app"
            )
        )
        trashed = result.trashURLs

        XCTAssertEqual(result.removedCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
