import Foundation

public struct PurgeResult: Sendable, Equatable {
    public let freedBytes: Int64

    public var freedAnything: Bool { freedBytes > 0 }
}

public enum MemoryPurgeError: Error, Equatable {
    case refused(exitCode: Int32)
}

extension MemoryPurgeError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .refused(let code): return L("memory.purge.refused", code)
        }
    }
}

/// Asks macOS to drop its file cache, and says what actually came back.
public enum MemoryPurge {
    public static func run(
        purge: @Sendable () async throws -> Int32,
        readSnapshot: @Sendable () throws -> MemorySnapshot = MemorySnapshot.current
    ) async throws -> PurgeResult {
        let before = try readSnapshot()
        let status = try await purge()
        guard status == 0 else {
            // A refusal is an error; zero would read as "ran and freed nothing".
            throw MemoryPurgeError.refused(exitCode: status)
        }
        let after = try readSnapshot()
        return PurgeResult(freedBytes: after.freeBytes - before.freeBytes)
    }
}
