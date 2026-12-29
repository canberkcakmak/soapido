import Foundation

public enum FinderTrashError: Error, Equatable {
    /// macOS did not let this app send Finder the request (-1743).
    case notAllowed
    /// Finder asked for an administrator's password and nobody gave it (-128).
    case cancelled
    case failed(detail: String)
}

extension FinderTrashError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notAllowed: return L("finder_trash.error.not_allowed")
        case .cancelled: return L("finder_trash.error.cancelled")
        case .failed(let detail): return L("finder_trash.error.failed", detail)
        }
    }
}

/// Moves an item to the Trash by asking Finder to move it.
public struct FinderTrash: Sendable {
    static let osascript = URL(fileURLWithPath: "/usr/bin/osascript")

    /// Passed as an argument, so a bundle name can never be read as AppleScript.
    static let scriptLines = [
        "on run argv",
        "set bundleAlias to (POSIX file (item 1 of argv)) as alias",
        "with timeout of 600 seconds",
        "tell application \"Finder\" to set movedItem to delete bundleAlias",
        "end timeout",
        "tell application \"Finder\" to return POSIX path of (movedItem as alias)",
        "end run",
    ]

    private let commands: any CommandRunning

    public init(commands: any CommandRunning = CommandRunner()) {
        self.commands = commands
    }

    public func move(_ url: URL) throws -> URL? {
        let output = try commands.run(
            executable: Self.osascript,
            arguments: Self.scriptLines.flatMap { ["-e", $0] } + [url.path]
        )
        guard output.succeeded else {
            throw Self.error(from: output.standardError)
        }
        let path = String(decoding: output.standardOutput, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : URL(fileURLWithPath: path)
    }

    static func error(from standardError: String) -> FinderTrashError {
        let detail = standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        switch code(in: detail) {
        case -1743: return .notAllowed
        case -128: return .cancelled
        default: return .failed(detail: detail)
        }
    }

    static func code(in line: String) -> Int? {
        guard line.hasSuffix(")"),
              let open = line.range(of: "(", options: .backwards)
        else { return nil }
        return Int(line[open.upperBound..<line.index(before: line.endIndex)])
    }
}
