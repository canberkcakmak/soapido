import Foundation
import SQLite3

public struct TCCGrant: Sendable, Equatable {
    public let service: String
    public let client: String
    public let clientIsPath: Bool
    public let authValue: Int

    public init(service: String, client: String, clientIsPath: Bool, authValue: Int) {
        self.service = service
        self.client = client
        self.clientIsPath = clientIsPath
        self.authValue = authValue
    }

    public var isAllowed: Bool { authValue >= 2 }
    public var isRefused: Bool { authValue == 0 }
}

public enum TCCDatabase {
    public enum Failure: Error {
        case cannotOpen
    }

    public static var userDatabaseURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
    }

    public static func grants(at url: URL = userDatabaseURL) throws -> [TCCGrant] {
        var handle: OpaquePointer?
        // `immutable=1` skips the lock and the journal, so reading never waits on macOS.
        let uri = "file:\(url.path)?immutable=1"
        guard sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            throw Failure.cannotOpen
        }
        defer { sqlite3_close(handle) }

        var statement: OpaquePointer?
        let query = "select service, client, client_type, auth_value from access"
        guard sqlite3_prepare_v2(handle, query, -1, &statement, nil) == SQLITE_OK else {
            throw Failure.cannotOpen
        }
        defer { sqlite3_finalize(statement) }

        var grants: [TCCGrant] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let service = sqlite3_column_text(statement, 0),
                  let client = sqlite3_column_text(statement, 1)
            else { continue }
            grants.append(
                TCCGrant(
                    service: String(cString: service),
                    client: String(cString: client),
                    clientIsPath: sqlite3_column_int(statement, 2) == 1,
                    authValue: Int(sqlite3_column_int(statement, 3))
                )
            )
        }
        return grants
    }
}
