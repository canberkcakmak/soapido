import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class PersonalFolderAnswerTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("PersonalFolderAnswerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    func testSayingYesRecordsTheAnswerAndHasMacOSAskStraightAway() async throws {
        let preferences = Preferences(defaults: InMemoryDefaults())
        let read = ReadFolders()

        let asking = try XCTUnwrap(
            PersonalFolderAnswer.record(true, in: preferences, requesting: access(read))
        )
        await asking.value

        XCTAssertTrue(preferences.scansProtectedFolders)
        XCTAssertFalse(preferences.isPersonalFoldersQuestionOpen)
        XCTAssertEqual(read.paths, ProtectedFolders.folders(inHome: home).map(\.path))
    }

    func testSayingNoRecordsTheAnswerAndAsksMacOSNothing() async {
        let preferences = Preferences(defaults: InMemoryDefaults())
        let read = ReadFolders()

        let asking = PersonalFolderAnswer.record(false, in: preferences, requesting: access(read))
        await Task.yield()

        XCTAssertNil(asking)
        XCTAssertFalse(preferences.scansProtectedFolders)
        XCTAssertFalse(preferences.isPersonalFoldersQuestionOpen)
        XCTAssertEqual(read.paths, [])
    }

    private func access(_ read: ReadFolders) -> PersonalFolderAccess {
        PersonalFolderAccess(homeDirectory: home, read: read.record)
    }
}

private final class ReadFolders: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    func record(_ url: URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
    }

    var paths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return urls.map(\.path)
    }
}
