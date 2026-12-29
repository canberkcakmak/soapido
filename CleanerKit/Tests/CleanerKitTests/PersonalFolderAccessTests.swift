import XCTest
@testable import CleanerKit

final class PersonalFolderAccessTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("PersonalFolderAccessTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    func testEveryGatedFolderTheScanMayEnterIsAskedFor() {
        XCTAssertEqual(
            paths(of: access()),
            ["Documents", "Desktop", "Downloads", "Music", "Pictures", "Movies"].map(path)
        )
    }

    func testTheListIsExactlyWhatCountsAsAPersonalFolder() {
        XCTAssertEqual(
            Set(paths(of: access())),
            Set(ProtectedFolders.folders(inHome: home).map(\.path))
        )
    }

    func testAPersonalFolderHoldingABuildTreeIsNotAskedForTwice() throws {
        let derivedData = try makeDirectory("Documents/Builds/DerivedData")
        let folder = try XCTUnwrap(ProtectedFolders.root(containing: derivedData, inHome: home))

        XCTAssertEqual(paths(of: access()).filter { $0 == folder.path }.count, 1)
    }

    func testEveryFolderIsReadExactlyOnce() throws {
        let read = ReadFolders()

        access(read: read.record).request()

        XCTAssertEqual(read.paths, paths(of: access()))
    }

    // MARK: - Helpers

    private func access(read: @escaping PersonalFolderAccess.Read = { _ in }) -> PersonalFolderAccess {
        PersonalFolderAccess(homeDirectory: home, read: read)
    }

    private func paths(of access: PersonalFolderAccess) -> [String] {
        access.folders().map(\.path)
    }

    private func path(_ name: String) -> String {
        home.appendingPathComponent(name).standardized.path
    }

    @discardableResult
    private func makeDirectory(_ relativePath: String) throws -> URL {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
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
