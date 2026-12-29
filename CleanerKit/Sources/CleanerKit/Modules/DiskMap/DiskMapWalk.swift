import Foundation

public struct DiskMapWalk: Sendable {
    public struct Limits: Sendable, Equatable {
        public var maximumDepth: Int
        public var maximumChildren: Int
        public var compactionThreshold: Int
        public var publishInterval: TimeInterval

        public init(
            maximumDepth: Int = 8,
            maximumChildren: Int = 24,
            compactionThreshold: Int = 192,
            publishInterval: TimeInterval = 0.4
        ) {
            self.maximumDepth = maximumDepth
            self.maximumChildren = maximumChildren
            self.compactionThreshold = max(compactionThreshold, maximumChildren)
            self.publishInterval = publishInterval
        }
    }

    static let packageExtensions: Set<String> = [
        "framework", "xcframework", "dsym", "kext", "bundle", "appex", "plugin",
    ]

    public let root: URL
    public let entersProtectedFolders: Bool
    public let limits: Limits
    let home: URL

    public init(
        root: URL,
        entersProtectedFolders: Bool = false,
        limits: Limits = Limits(),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.root = root
        self.entersProtectedFolders = entersProtectedFolders
        self.limits = limits
        self.home = homeDirectory
    }

    public func run(
        isCancelled: @escaping @Sendable () -> Bool = { false },
        publish: (DiskMapTree) -> Void = { _ in }
    ) -> DiskMapTree {
        DiskMapWalker(walk: self).run(isCancelled: isCancelled, publish: publish)
    }
}

private final class DiskMapWalker {
    private struct Frame {
        let url: URL
        let name: String
        let depth: Int
        let start: DeduplicatingSizer.Mark
        let kind: DiskMapNode.Kind
        let keepsChildren: Bool
        var entries: [URL]
        var index: Int = 0
        var children: [DiskMapNode] = []
        var restBytes: Int64 = 0
        var restCount: Int = 0
        var omissions: [DiskMapOmission] = []
    }

    private let walk: DiskMapWalk
    private var sizer = DeduplicatingSizer()
    private var stack: [Frame] = []
    private var refusedDirectories = 0

    init(walk: DiskMapWalk) {
        self.walk = walk
    }

    func run(
        isCancelled: @escaping @Sendable () -> Bool,
        publish: (DiskMapTree) -> Void
    ) -> DiskMapTree {
        sizer.beginSection()

        guard let facts = try? FileMeasurement.facts(of: walk.root) else {
            return refusedTree()
        }
        guard facts.isDirectory else {
            sizer.add(url: walk.root)
            return tree(
                root: DiskMapNode(
                    url: walk.root,
                    name: displayName(of: walk.root),
                    allocatedBytes: sizer.totalAllocatedBytes,
                    kind: .file
                ),
                isComplete: true,
                currentURL: nil
            )
        }

        let start = sizer.mark
        sizer.add(url: walk.root)
        switch entries(of: walk.root) {
        case .entries(let entries):
            stack = [
                Frame(
                    url: walk.root,
                    name: displayName(of: walk.root),
                    depth: 0,
                    start: start,
                    kind: .directory,
                    keepsChildren: walk.limits.maximumDepth > 0,
                    entries: entries
                )
            ]
        case .refused:
            return refusedTree()
        }

        var finished: DiskMapNode?
        var steps = 0
        var lastPublish = DispatchTime.now().uptimeNanoseconds
        var stopped = false

        while !stack.isEmpty {
            if isCancelled() { stopped = true; break }

            let top = stack.count - 1
            if stack[top].index >= stack[top].entries.count {
                let closed = close(frame: stack.removeLast(), isComplete: true)
                if let parent = stack.indices.last {
                    append(closed, to: parent)
                } else {
                    finished = closed
                }
                continue
            }

            autoreleasepool {
                let child = stack[top].entries[stack[top].index]
                stack[top].index += 1
                step(into: child)
            }

            steps += 1
            // The clock is read every so often: once per entry would dominate the walk.
            if steps % 512 == 0 {
                let now = DispatchTime.now().uptimeNanoseconds
                if Double(now - lastPublish) / 1_000_000_000 >= walk.limits.publishInterval {
                    lastPublish = now
                    publish(
                        tree(root: provisionalRoot(), isComplete: false, currentURL: stack.last?.url)
                    )
                }
            }
        }

        return tree(
            root: finished ?? provisionalRoot(),
            isComplete: !stopped,
            currentURL: nil
        )
    }

    // MARK: - One entry

    private func step(into child: URL) {
        let top = stack.count - 1
        guard mayEnter(child) else {
            hoist([DiskMapOmission(url: child, reason: .privacyChoice)], to: top)
            return
        }

        let values = try? child.resourceValues(
            forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        )
        let isSymbolicLink = values?.isSymbolicLink ?? false
        let isDirectory = !isSymbolicLink && (values?.isDirectory ?? false)

        let start = sizer.mark
        guard isDirectory else {
            sizer.add(url: child)
            let bytes = sizer.section(since: start).allocatedBytes
            guard bytes > 0 else {
                if stack[top].keepsChildren { stack[top].restCount += 1 }
                return
            }
            append(
                DiskMapNode(
                    url: child,
                    name: child.lastPathComponent,
                    allocatedBytes: bytes,
                    kind: .file
                ),
                to: top
            )
            return
        }

        let isPackage = (values?.isPackage ?? false)
            || DiskMapWalk.packageExtensions.contains(child.pathExtension.lowercased())
        let depth = stack[top].depth + 1
        let keepsChildren = !isPackage && depth < walk.limits.maximumDepth

        switch entries(of: child) {
        case .entries(let entries):
            sizer.add(url: child)
            stack.append(
                Frame(
                    url: child,
                    name: child.lastPathComponent,
                    depth: depth,
                    start: start,
                    kind: isPackage ? .package : (keepsChildren ? .directory : .folded),
                    keepsChildren: keepsChildren,
                    entries: entries
                )
            )
        case .refused(let code):
            refusedDirectories += 1
            hoist([DiskMapOmission(url: child, reason: .denied(errnoValue: code))], to: top)
        }
    }

    private func mayEnter(_ url: URL) -> Bool {
        DiskMapAdmission.mayEnter(
            url,
            fromRoot: walk.root,
            home: walk.home,
            entersProtectedFolders: walk.entersProtectedFolders
        )
    }

    private enum Listing {
        case entries([URL])
        case refused(errnoValue: Int32?)
    }

    private func entries(of url: URL) -> Listing {
        do {
            return .entries(
                try FileManager.default.contentsOfDirectory(
                    at: url,
                    // Prefetched, so the type comes with the listing and needs no stat per entry.
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey],
                    options: []
                )
            )
        } catch {
            CleanerLog.measurement.error(
                "map listing failed at \(url.path, privacy: .private): \(error.localizedDescription, privacy: .private)"
            )
            return .refused(errnoValue: Self.posixCode(of: error))
        }
    }

    // MARK: - Levels

    private func append(_ node: DiskMapNode, to index: Int) {
        guard stack[index].keepsChildren else {
            hoist(node.omissions, to: index)
            return
        }
        stack[index].children.append(node)
        compactIfNeeded(&stack[index])
    }

    private static let hoistedOmissionLimit = 64

    private func hoist(_ omissions: [DiskMapOmission], to index: Int) {
        hoist(omissions, into: &stack[index])
    }

    private func hoist(_ omissions: [DiskMapOmission], into frame: inout Frame) {
        guard !omissions.isEmpty else { return }
        let room = Self.hoistedOmissionLimit - frame.omissions.count
        guard room > 0 else { return }
        frame.omissions.append(contentsOf: omissions.prefix(room))
    }

    private func compactIfNeeded(_ frame: inout Frame) {
        guard frame.children.count > walk.limits.compactionThreshold else { return }
        compact(&frame)
    }

    private func compact(_ frame: inout Frame) {
        guard frame.children.count > walk.limits.maximumChildren else { return }
        frame.children.sort { $0.allocatedBytes > $1.allocatedBytes }
        for node in frame.children.dropFirst(walk.limits.maximumChildren) {
            frame.restBytes += node.allocatedBytes
            frame.restCount += entriesStoodFor(by: node)
            hoist(node.omissions, into: &frame)
        }
        frame.children.removeLast(frame.children.count - walk.limits.maximumChildren)
    }

    private func entriesStoodFor(by node: DiskMapNode) -> Int {
        if case .rest(let items) = node.kind { return items }
        return 1
    }

    private func close(frame: Frame, isComplete: Bool) -> DiskMapNode {
        var frame = frame
        compact(&frame)
        var children = frame.children
        if frame.restCount > 0 {
            children.append(
                DiskMapNode(
                    url: nil,
                    name: frame.url.path,
                    allocatedBytes: frame.restBytes,
                    kind: .rest(items: frame.restCount)
                )
            )
        }
        children.sort { $0.allocatedBytes > $1.allocatedBytes }
        return DiskMapNode(
            url: frame.url,
            name: frame.name,
            allocatedBytes: sizer.section(since: frame.start).allocatedBytes,
            kind: frame.kind,
            children: children,
            omissions: frame.omissions,
            isComplete: isComplete
        )
    }

    private func provisionalRoot() -> DiskMapNode {
        var node: DiskMapNode?
        for frame in stack.reversed() {
            var open = frame
            if let node, open.keepsChildren { open.children.append(node) }
            node = close(frame: open, isComplete: false)
        }
        return node ?? DiskMapNode(
            url: walk.root,
            name: displayName(of: walk.root),
            allocatedBytes: 0,
            kind: .directory,
            isComplete: false
        )
    }

    // MARK: - Results

    private func tree(root node: DiskMapNode, isComplete: Bool, currentURL: URL?) -> DiskMapTree {
        DiskMapTree(
            root: node,
            rootURL: walk.root,
            isComplete: isComplete,
            currentURL: currentURL,
            filesCounted: sizer.countedFiles,
            countedOnceFiles: sizer.duplicateIdentityFiles + sizer.duplicateCloneFiles,
            datalessFiles: sizer.datalessFiles,
            unreadableCount: sizer.unreadableFiles + refusedDirectories,
            omissions: omissions(under: node),
            measuredAt: Date()
        )
    }

    private func refusedTree() -> DiskMapTree {
        let omission = DiskMapOmission(
            url: walk.root,
            reason: .denied(errnoValue: DirectoryReadability.denialCode(of: walk.root))
        )
        refusedDirectories += 1
        return DiskMapTree(
            root: DiskMapNode(
                url: walk.root,
                name: displayName(of: walk.root),
                allocatedBytes: 0,
                kind: .folded,
                omissions: [omission]
            ),
            rootURL: walk.root,
            isComplete: true,
            unreadableCount: refusedDirectories,
            omissions: [omission]
        )
    }

    private func omissions(under node: DiskMapNode) -> [DiskMapOmission] {
        var gathered: [DiskMapOmission] = []
        var pending = [node]
        let limit = DeduplicatingSizer.recordedFailureLimit
        while let next = pending.popLast(), gathered.count < limit {
            gathered.append(contentsOf: next.omissions)
            pending.append(contentsOf: next.children)
        }
        for entry in sizer.unreadableEntries where gathered.count < limit {
            gathered.append(DiskMapOmission(url: entry.url, reason: .denied(errnoValue: entry.errnoValue)))
        }
        return gathered
    }

    private func displayName(of url: URL) -> String {
        url.path == "/" ? url.path : url.lastPathComponent
    }

    /// Foundation wraps the POSIX failure; the errno is on the underlying error.
    private static func posixCode(of error: Error) -> Int32? {
        let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
        guard let underlying, underlying.domain == NSPOSIXErrorDomain else { return nil }
        return Int32(underlying.code)
    }
}
