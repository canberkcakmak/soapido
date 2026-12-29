import Darwin
import Foundation

public struct InstalledApplications: Sendable {
    public let applications: [ApplicationBundle]
    public let refusedDirectories: [URL]

    public var isComplete: Bool { refusedDirectories.isEmpty }

    public init(applications: [ApplicationBundle], refusedDirectories: [URL] = []) {
        self.applications = applications
        self.refusedDirectories = refusedDirectories
    }

    public static func scan(
        directories: [URL],
        readsSignatures: Bool = true,
        reporting: (URL) -> Void = { _ in }
    ) -> InstalledApplications {
        var applications: [ApplicationBundle] = []
        var refused: [URL] = []
        var seen: Set<String> = []

        for directory in directories {
            for url in bundles(in: directory, depth: 0, refused: &refused) {
                guard seen.insert(PathIdentity.canonical(url)).inserted else { continue }
                reporting(url)
                applications.append(
                    ApplicationBundleReader.read(url, readsSignature: readsSignatures)
                )
            }
        }
        return InstalledApplications(applications: applications, refusedDirectories: refused)
    }

    public func claimant(of identifier: String) -> ApplicationBundle? {
        applications.first { $0.claims(identifier: identifier) }
    }

    public func sibling(ofMaker identifier: String) -> ApplicationBundle? {
        guard let prefix = Self.makerPrefix(of: identifier) else { return nil }
        return applications.first { application in
            application.identifiers.contains { Self.makerPrefix(of: $0) == prefix }
        }
    }

    public func users(ofGroup group: String) -> [ApplicationBundle] {
        applications.filter { $0.appGroups.contains(group) }
    }

    public func including(_ others: [ApplicationBundle]) -> InstalledApplications {
        let known = Set(applications.map { PathIdentity.canonical($0.url) })
        return InstalledApplications(
            applications: applications
                + others.filter { !known.contains(PathIdentity.canonical($0.url)) },
            refusedDirectories: refusedDirectories
        )
    }

    public func application(at url: URL) -> ApplicationBundle? {
        let canonical = PathIdentity.canonical(url)
        return applications.first { PathIdentity.canonical($0.url) == canonical }
    }

    static func makerPrefix(of identifier: String) -> String? {
        let parts = identifier.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        return parts[0].lowercased() + "." + parts[1].lowercased()
    }

    private static func bundles(
        in directory: URL,
        depth: Int,
        refused: inout [URL]
    ) -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        } catch {
            refused.append(directory)
            return []
        }

        var found: [URL] = []
        for url in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if url.pathExtension == "app" {
                found.append(url)
                continue
            }
            guard depth < 1, isDirectory(url) else { continue }
            found.append(contentsOf: bundles(in: url, depth: depth + 1, refused: &refused))
        }
        return found
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { return false }
        return (status.st_mode & S_IFMT) == S_IFDIR
    }
}
