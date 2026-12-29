import CryptoKit
import Foundation

public struct SessionOffer: Sendable {
    struct Finished: Equatable, Sendable {
        let url: URL
        let project: String?
        let allocatedBytes: Int64
    }

    private enum Name: Equatable {
        case identifier(String)
        case number(String)
    }

    private static let numbered = "s"
    private static let numberLength = 12

    let agent: CodingAgent
    let settledFor: TimeInterval
    let settledWhenOver: TimeInterval
    let transcripts: URL

    func finished(in root: URL, live: LiveProcesses?, now: Date = Date()) -> [Finished] {
        let folders = Self.folders(in: root)
        guard !folders.isEmpty else { return [] }
        let open = live?.identifiers(of: agent) ?? []
        let openNumbers = Set(open.map(Self.number(of:)))
        let numbersHold = folders.contains { folder in
            guard case .number(let number) = folder.name else { return false }
            return openNumbers.contains(number)
        }
        let projects = folders.contains { $0.project == nil } ? numberedProjects() : [:]

        return folders.compactMap { folder in
            let isOver: Bool
            var project = folder.project
            switch folder.name {
            case .identifier(let identifier):
                guard !open.contains(identifier) else { return nil }
                isOver = live != nil
            case .number(let number):
                guard !openNumbers.contains(number) else { return nil }
                isOver = numbersHold
                project = projects[number]
            }
            guard live?.worksInside(PathIdentity.canonical(folder.url)) != true else { return nil }
            var cutoff = now.addingTimeInterval(-(isOver ? settledWhenOver : settledFor))
            if let since = live?.unidentifiedSince(of: agent) { cutoff = min(cutoff, since) }
            guard let bytes = Self.settledBytes(under: folder.url, cutoff: cutoff) else { return nil }
            return Finished(url: folder.url, project: project, allocatedBytes: bytes)
        }
    }

    static func isStillOver(_ folder: URL, agent: CodingAgent, live: LiveProcesses?) -> Bool {
        guard let live, let name = name(of: folder) else { return false }
        let open = live.identifiers(of: agent)
        switch name {
        case .identifier(let identifier): guard !open.contains(identifier) else { return false }
        case .number(let number): guard !open.contains(where: { Self.number(of: $0) == number }) else { return false }
        }
        return !live.worksInside(PathIdentity.canonical(folder))
    }

    // MARK: - Names

    private static func name(of folder: URL) -> Name? {
        let name = folder.lastPathComponent
        if folder.deletingLastPathComponent().lastPathComponent == numbered {
            return name.count == numberLength && name.allSatisfy(\.isNumber) ? .number(name) : nil
        }
        return UUID(uuidString: name) == nil ? nil : .identifier(name)
    }

    static func number(of identifier: String) -> String {
        let head = SHA256.hash(data: Data(identifier.utf8)).prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        let digits = String(head % 1_000_000_000_000)
        return String(repeating: "0", count: numberLength - digits.count) + digits
    }

    private func numberedProjects() -> [String: String] {
        var projects: [String: String] = [:]
        for project in Self.children(of: transcripts) {
            for transcript in Self.children(of: project) where transcript.pathExtension == "jsonl" {
                let identifier = transcript.deletingPathExtension().lastPathComponent
                projects[Self.number(of: identifier)] = project.lastPathComponent
            }
        }
        return projects
    }

    // MARK: - Folders

    private static func folders(in root: URL) -> [(url: URL, name: Name, project: String?)] {
        children(of: root).flatMap { parent in
            children(of: parent).compactMap { folder in
                guard let name = name(of: folder) else { return nil }
                guard case .identifier = name else { return (folder, name, nil) }
                return (folder, name, parent.lastPathComponent)
            }
        }
    }

    private static func children(of url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
    }

    private static func settledBytes(under url: URL, cutoff: Date) -> Int64? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .totalFileAllocatedSizeKey]
        var bytes: Int64 = 0
        func isSettled(_ entry: URL) -> Bool {
            let values = try? entry.resourceValues(forKeys: keys)
            bytes += Int64(values?.totalFileAllocatedSize ?? 0)
            return (values?.contentModificationDate ?? .distantPast) <= cutoff
        }
        guard isSettled(url) else { return nil }
        var isUntouched = true
        PooledWalk.visit(url, keys: Array(keys)) { entry in
            isUntouched = isSettled(entry)
            return isUntouched ? .onward : .stop
        }
        return isUntouched ? bytes : nil
    }
}

enum ProjectSpelling {
    private static let shelves = ["Documents", "Desktop", "Downloads", "Developer", "Projects"]

    static func title(_ spelling: String, home: URL) -> String? {
        let homeSpelling = String(home.path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        guard spelling.hasPrefix(homeSpelling + "-") else { return nil }
        let place = String(spelling.dropFirst(homeSpelling.count + 1))
        let shelf = shelves.first { place.hasPrefix($0 + "-") }
        return shelf.map { String(place.dropFirst($0.count + 1)) } ?? place
    }
}
