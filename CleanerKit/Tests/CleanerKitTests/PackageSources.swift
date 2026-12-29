import Foundation
import XCTest

enum PackageSources {
    static func files() throws -> [(path: String, source: String)] {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources")
        guard let files = FileManager.default.enumerator(atPath: sources.path) else {
            throw XCTSkip("no source tree at \(sources.path)")
        }

        var contents: [(path: String, source: String)] = []
        for case let path as String in files where path.hasSuffix(".swift") {
            contents.append((
                path,
                try String(contentsOf: sources.appendingPathComponent(path), encoding: .utf8)
            ))
        }
        return contents
    }
}
