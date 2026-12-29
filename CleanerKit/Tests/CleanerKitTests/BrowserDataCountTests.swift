import Foundation
import SQLite3
import XCTest
@testable import CleanerKit

enum SQLiteFixture {
    static func write(table: String, rows: Int, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { sqlite3_close_v2(handle) }

        var statements = "CREATE TABLE \(table) (value TEXT);"
        for index in 0..<rows { statements += "INSERT INTO \(table) VALUES ('\(index)');" }
        guard sqlite3_exec(handle, statements, nil, nil, nil) == SQLITE_OK else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}

final class BrowserDataCountTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("BrowserDataCountTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - SQLite

    func testTheRowCountComesOutOfTheDatabase() throws {
        let url = directory.appendingPathComponent("Login Data")
        try SQLiteFixture.write(table: "logins", rows: 160, to: url)

        XCTAssertEqual(BrowserDataCounter().rowCount(of: "logins", in: url), 160)
    }

    func testAPathWithURIPunctuationInItStillOpens() throws {
        let url = directory.appendingPathComponent("Cookies?#100%")
        try SQLiteFixture.write(table: "cookies", rows: 3, to: url)

        XCTAssertEqual(BrowserDataCounter().rowCount(of: "cookies", in: url), 3)
    }

    func testAFileThatIsNotADatabaseCountsNothingRatherThanZero() throws {
        let url = directory.appendingPathComponent("Login Data")
        try Data(repeating: 9, count: 64).write(to: url)

        XCTAssertNil(BrowserDataCounter().rowCount(of: "logins", in: url))
        XCTAssertNil(BrowserDataCounter().rowCount(of: "logins", in: directory.appendingPathComponent("gone")))
    }

    func testATableNameThatIsNotAPlainIdentifierIsRefused() throws {
        let url = directory.appendingPathComponent("Login Data")
        try SQLiteFixture.write(table: "logins", rows: 1, to: url)

        XCTAssertNil(BrowserDataCounter().rowCount(of: "logins\"; DROP TABLE logins; --", in: url))
        XCTAssertNil(BrowserDataCounter().rowCount(of: "", in: url))
        XCTAssertEqual(BrowserDataCounter().rowCount(of: "logins", in: url), 1)
    }

    // MARK: - Safari's cookie jar

    private func makeJar(pages: [Int], magic: String = "cook") -> Data {
        var header = Data(magic.utf8)
        header.append(contentsOf: bigEndian(UInt32(pages.count)))

        var bodies: [Data] = []
        for count in pages {
            var page = Data(bigEndian(0x0000_0100))
            page.append(contentsOf: littleEndian(UInt32(count)))
            page.append(Data(repeating: 0, count: 16))
            bodies.append(page)
        }
        for body in bodies { header.append(contentsOf: bigEndian(UInt32(body.count))) }
        for body in bodies { header.append(body) }
        return header
    }

    private func bigEndian(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24 & 0xff), UInt8(value >> 16 & 0xff), UInt8(value >> 8 & 0xff), UInt8(value & 0xff)]
    }

    private func littleEndian(_ value: UInt32) -> [UInt8] {
        bigEndian(value).reversed()
    }

    func testTheCookiesInEveryPageAreCounted() throws {
        let url = directory.appendingPathComponent("Cookies.binarycookies")
        try makeJar(pages: [40, 2, 45]).write(to: url)

        XCTAssertEqual(BrowserDataCounter().binaryCookieCount(in: url), 87)
    }

    func testAJarWithoutTheMagicIsNotCounted() throws {
        let url = directory.appendingPathComponent("Cookies.binarycookies")
        try makeJar(pages: [3], magic: "junk").write(to: url)

        XCTAssertNil(BrowserDataCounter().binaryCookieCount(in: url))
    }

    func testATruncatedJarIsNotCounted() throws {
        let url = directory.appendingPathComponent("Cookies.binarycookies")
        let whole = makeJar(pages: [40, 2, 45])
        try whole.prefix(whole.count - 8).write(to: url)

        XCTAssertNil(BrowserDataCounter().binaryCookieCount(in: url))
    }

    func testAnEmptyJarCountsNoCookiesRatherThanFailing() throws {
        let url = directory.appendingPathComponent("Cookies.binarycookies")
        try makeJar(pages: []).write(to: url)

        XCTAssertEqual(BrowserDataCounter().binaryCookieCount(in: url), 0)
    }
}
