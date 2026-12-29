import Foundation
import SQLite3

public struct BrowserDataCounter: Sendable {
    public init() {}

    public func rowCount(of table: String, in url: URL) -> Int? {
        ReadOnlySQLite.rowCount(of: table, in: url)
    }

    public func binaryCookieCount(in url: URL) -> Int? {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return nil }
        return BinaryCookieFile.cookieCount(in: data)
    }
}

enum ReadOnlySQLite {
    /// Opened `mode=ro` and never `immutable=1`.
    static func rowCount(of table: String, in url: URL) -> Int? {
        guard isPlainIdentifier(table) else { return nil }

        var handle: OpaquePointer?
        let opened = sqlite3_open_v2(
            "file:\(uriPath(of: url))?mode=ro",
            &handle,
            SQLITE_OPEN_READONLY | SQLITE_OPEN_URI,
            nil
        )
        // A failed open still allocates the handle, and leaking it leaks the error string with it.
        guard opened == SQLITE_OK, let handle else {
            sqlite3_close_v2(handle)
            return nil
        }
        defer { sqlite3_close_v2(handle) }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(
            handle,
            "SELECT count(*) FROM \"\(table)\"",
            -1,
            &statement,
            nil
        ) == SQLITE_OK else {
            sqlite3_finalize(statement)
            return nil
        }
        defer { sqlite3_finalize(statement) }

        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return Int(sqlite3_column_int64(statement, 0))
    }

    static func isPlainIdentifier(_ table: String) -> Bool {
        !table.isEmpty && table.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    static func uriPath(of url: URL) -> String {
        url.path
            .replacingOccurrences(of: "%", with: "%25")
            .replacingOccurrences(of: "?", with: "%3f")
            .replacingOccurrences(of: "#", with: "%23")
    }
}

enum BinaryCookieFile {
    static let magic = Array("cook".utf8)
    static let pageTag: UInt32 = 0x0000_0100

    static func cookieCount(in data: Data) -> Int? {
        let bytes = [UInt8](data)
        guard bytes.count >= 8, Array(bytes[0..<4]) == magic else { return nil }
        guard let pageCount = bigEndian(bytes, at: 4).map(Int.init), pageCount >= 0 else {
            return nil
        }

        var sizes: [Int] = []
        sizes.reserveCapacity(pageCount)
        for index in 0..<pageCount {
            guard let size = bigEndian(bytes, at: 8 + index * 4) else { return nil }
            sizes.append(Int(size))
        }

        var offset = 8 + pageCount * 4
        var total = 0
        for size in sizes {
            guard size >= 8, offset >= 0, offset + size <= bytes.count else { return nil }
            guard bigEndian(bytes, at: offset) == pageTag else { return nil }
            guard let count = littleEndian(bytes, at: offset + 4) else { return nil }
            total += Int(count)
            offset += size
        }
        return total
    }

    private static func bigEndian(_ bytes: [UInt8], at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        return (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }

    private static func littleEndian(_ bytes: [UInt8], at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        return (UInt32(bytes[offset + 3]) << 24) | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 1]) << 8) | UInt32(bytes[offset])
    }
}
