import Foundation

struct ArtifactRule: Sendable {
    let name: String
    let markers: [String]
    var mustContain: String?

    private static let javascript = ["package.json"]
    private static let gradle = ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]
    private static let python = ["pyproject.toml", "requirements.txt", "setup.py", "Pipfile"]

    static let all: [ArtifactRule] = [
        ArtifactRule(name: "node_modules", markers: javascript),
        ArtifactRule(name: ".next", markers: javascript),
        ArtifactRule(name: ".nuxt", markers: javascript),
        ArtifactRule(name: ".turbo", markers: javascript),
        ArtifactRule(name: ".parcel-cache", markers: javascript),
        ArtifactRule(name: ".svelte-kit", markers: javascript),
        ArtifactRule(name: "target", markers: ["Cargo.toml", "pom.xml"]),
        ArtifactRule(name: "build", markers: gradle + ["pubspec.yaml"]),
        ArtifactRule(name: ".gradle", markers: gradle),
        ArtifactRule(name: ".dart_tool", markers: ["pubspec.yaml"]),
        ArtifactRule(name: ".venv", markers: python, mustContain: "pyvenv.cfg"),
        ArtifactRule(name: "venv", markers: python, mustContain: "pyvenv.cfg"),
        ArtifactRule(name: ".pytest_cache", markers: python),
        ArtifactRule(name: ".mypy_cache", markers: python),
        ArtifactRule(name: ".ruff_cache", markers: python),
        ArtifactRule(name: ".tox", markers: python),
        ArtifactRule(name: ".nox", markers: python),
        ArtifactRule(name: "vendor", markers: ["composer.lock"]),
        ArtifactRule(name: "Pods", markers: ["Podfile.lock"]),
        ArtifactRule(name: ".build", markers: ["Package.swift"]),
    ]

    static let names = Set(all.map(\.name))
    static let markers = Set(all.flatMap(\.markers))

    static func matches(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        guard names.contains(name) else { return false }
        let project = url.deletingLastPathComponent()
        func holds(_ folder: URL, _ file: String) -> Bool {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path)
        }
        return all.contains { rule in
            rule.name == name
                && rule.markers.contains { holds(project, $0) }
                && (rule.mustContain.map { holds(url, $0) } ?? true)
        }
    }
}

public struct FoundProject: Sendable, Equatable {
    public let url: URL
    public let artifacts: [URL]
    public let lastActivity: Date
}

/// Walks the folders people keep their code in for projects whose rebuildable folders can go.
public struct ProjectFinder: Sendable {
    public static let maximumDepth = 6
    public static let maximumDirectories = 60_000

    static let activityFiles = [
        "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb", "Cargo.lock",
        "Podfile.lock", "composer.lock", "Package.resolved", "poetry.lock", "pubspec.lock",
        ".git/index", ".git/HEAD", ".git/FETCH_HEAD",
    ]

    private let roots: [URL]
    private let excluded: Set<String>

    public init(roots: [URL], excluding: [URL]) {
        self.roots = roots
        self.excluded = Set(excluding.map(PathIdentity.canonical))
    }

    public func projects(cutoff: Date) -> [FoundProject] {
        var found: [FoundProject] = []
        var visited = 0
        var queue: [(url: URL, depth: Int)] = roots.map { ($0, 0) }
        var next = 0
        var seen = Set<String>()

        while next < queue.count, visited < Self.maximumDirectories {
            let (directory, depth) = queue[next]
            next += 1
            autoreleasepool {
                let identity = PathIdentity.canonical(directory)
                guard seen.insert(identity).inserted, !excluded.contains(identity) else { return }
                visited += 1

                let children = Self.subdirectoriesAndFiles(of: directory)
                let names = Set(children.map(\.url.lastPathComponent))
                let builds = Self.xcodeBuildFolders(among: children)
                if !builds.isEmpty || !names.isDisjoint(with: ArtifactRule.markers),
                   let project = project(at: directory, names: names, builds: builds, cutoff: cutoff) {
                    found.append(project)
                }
                guard depth < Self.maximumDepth else { return }
                let buildPaths = Set(builds.map(\.path))
                for child in children where child.isDirectory {
                    let name = child.url.lastPathComponent
                    guard !name.hasPrefix("."), !ArtifactRule.names.contains(name),
                          !buildPaths.contains(child.url.path) else { continue }
                    var folder = child.url
                    folder.removeAllCachedResourceValues()
                    queue.append((folder, depth + 1))
                }
            }
        }
        return found
    }

    private static func xcodeBuildFolders(among children: [(url: URL, isDirectory: Bool)]) -> [URL] {
        children.filter(\.isDirectory).map(\.url).flatMap { child -> [URL] in
            if XcodeBuildFolder.lastUse(of: child) != nil { return [child] }
            guard ArtifactRule.names.contains(child.lastPathComponent), !ArtifactRule.matches(child) else { return [] }
            return subdirectoriesAndFiles(of: child)
                .filter { $0.isDirectory && XcodeBuildFolder.lastUse(of: $0.url) != nil }
                .map(\.url)
        }
    }

    private func project(at directory: URL, names: Set<String>, builds: [URL], cutoff: Date) -> FoundProject? {
        let ruled = ArtifactRule.all.compactMap { rule -> URL? in
            guard names.contains(rule.name), !names.isDisjoint(with: rule.markers) else { return nil }
            let url = directory.appendingPathComponent(rule.name)
            guard Self.isRealDirectory(url) else { return nil }
            if let required = rule.mustContain,
               !FileManager.default.fileExists(atPath: url.appendingPathComponent(required).path) {
                return nil
            }
            return url
        }
        let ruledPaths = Set(ruled.map(\.path))
        let artifacts = ruled + builds.filter { !ruledPaths.contains($0.path) }
        guard !artifacts.isEmpty else { return nil }
        let witnesses = [directory] + artifacts
            + (Array(ArtifactRule.markers) + Self.activityFiles).map { directory.appendingPathComponent($0) }
        let dates = witnesses.compactMap(Self.modificationDate) + builds.compactMap(XcodeBuildFolder.lastUse)
        let witnessed = dates.max() ?? .distantPast
        let lastActivity = witnessed >= cutoff
            ? witnessed
            : max(witnessed, Self.newestSourceChange(in: directory, cutoff: cutoff))
        return FoundProject(url: directory, artifacts: artifacts, lastActivity: lastActivity)
    }

    static let maximumSourceEntries = 50_000

    static func newestSourceChange(in directory: URL, cutoff: Date) -> Date {
        let key = URLResourceKey.contentModificationDateKey
        var newest = Date.distantPast
        var count = 0
        PooledWalk.visit(directory, keys: [key, .isDirectoryKey], options: [.skipsPackageDescendants]) { url in
            count += 1
            guard count <= maximumSourceEntries else {
                newest = Date()
                return .stop
            }
            let name = url.lastPathComponent
            if name == ".git" || ArtifactRule.names.contains(name) || XcodeBuildFolder.lastUse(of: url) != nil {
                return .skipContents
            }
            if let modified = (try? url.resourceValues(forKeys: [key]))?.contentModificationDate, modified > newest {
                newest = modified
            }
            return newest >= cutoff ? .stop : .onward
        }
        return newest
    }

    private static func subdirectoriesAndFiles(of directory: URL) -> [(url: URL, isDirectory: Bool)] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        let children = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: []
        )) ?? []
        return children.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true
            else { return nil }
            return (url, values.isDirectory == true && values.isPackage != true)
        }
    }

    private static func isRealDirectory(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink != true
    }

    private static func modificationDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
}
