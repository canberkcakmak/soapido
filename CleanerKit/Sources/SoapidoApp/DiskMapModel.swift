import CleanerKit
import Foundation

@MainActor
@Observable
final class DiskMapModel {
    private(set) var roots: [DiskMapRoot]
    private(set) var rootID: String
    private(set) var tree: DiskMapTree?
    private(set) var isWalking = false
    private(set) var focus: [String] = []
    private(set) var selectedID: String?

    private let survey: DiskMapSurvey
    private let home: URL

    init(
        survey: DiskMapSurvey = .shared,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        roots: [DiskMapRoot]? = nil
    ) {
        self.survey = survey
        self.home = homeDirectory
        let offered = roots ?? DiskMapRoots.offered(homeDirectory: homeDirectory)
        self.roots = offered
        self.rootID = offered.first?.id ?? PathIdentity.canonical(homeDirectory)
        read()
    }

    var root: DiskMapRoot? {
        roots.first { $0.id == rootID }
    }

    var focused: (node: DiskMapNode, names: [String])? {
        tree?.resolving(focus)
    }

    var selectedNode: DiskMapNode? {
        guard let selectedID, let focused else { return nil }
        return focused.node.children.first { $0.id == selectedID }
    }

    private(set) var trashed: Set<String> = []
    private(set) var trashNote: TrashNote?

    enum TrashNote: Equatable {
        case gone(name: String)
        case refused(reason: String)
    }

    func isTrashed(_ node: DiskMapNode) -> Bool {
        guard let url = node.url else { return false }
        return trashed.contains(PathIdentity.canonical(url))
    }

    func canTrash(_ node: DiskMapNode) -> Bool {
        guard let url = node.url, let root, !isTrashed(node) else { return false }
        let rootPath = PathIdentity.canonical(root.url)
        let path = PathIdentity.canonical(url)
        return path != rootPath && path.hasPrefix(rootPath + "/")
    }

    func trash(_ node: DiskMapNode) {
        guard canTrash(node), let url = node.url else { return }
        do {
            _ = try Remover.remove(url: url, method: .trash, evidence: .certain)
            trashed.insert(PathIdentity.canonical(url))
            trashNote = .gone(name: node.name)
            selectedID = nil
        } catch {
            trashNote = .refused(reason: error.localizedDescription)
        }
    }

    // MARK: - Roots

    func select(_ root: DiskMapRoot) {
        guard root.id != rootID else { return }
        rootID = root.id
        focus = []
        selectedID = nil
        read()
    }

    func adopt(chosen url: URL) {
        let root = DiskMapRoot(
            url: url,
            name: FileManager.default.displayName(atPath: url.path),
            kind: .chosen
        )
        if !roots.contains(where: { $0.id == root.id }) {
            roots.append(root)
        }
        rootID = root.id
        focus = []
        selectedID = nil
        read()
    }

    // MARK: - Walking

    var canStart: Bool { root != nil && !isWalking }

    func startsOnAppearing(entersProtectedFolders: Bool) -> Bool {
        guard let root, tree == nil, !isWalking else { return false }
        return !root.isGated || entersProtectedFolders
    }

    func start(entersProtectedFolders: Bool) {
        guard let root, !isWalking else { return }
        trashed = []
        trashNote = nil
        survey.start(
            DiskMapWalk(
                root: root.url,
                entersProtectedFolders: entersProtectedFolders,
                homeDirectory: home
            )
        )
        read()
    }

    func stop() {
        survey.stop()
    }

    func read() {
        isWalking = survey.walkingRoot != nil
        guard let root else {
            tree = nil
            return
        }
        let reading = survey.map(of: root.url)
        if reading?.measuredAt != tree?.measuredAt { tree = reading }
    }

    // MARK: - Moving about

    func enter(_ node: DiskMapNode) {
        guard node.isEnterable, let focused else { return }
        focus = focused.names + [node.name]
        selectedID = nil
    }

    func open(_ node: DiskMapNode) {
        if node.isEnterable {
            enter(node)
        } else {
            select(node)
        }
    }

    func select(_ node: DiskMapNode) {
        selectedID = selectedID == node.id ? nil : node.id
    }

    func jump(toDepth depth: Int) {
        guard depth >= 0, depth < focus.count else { return }
        focus = Array(focus.prefix(depth))
        selectedID = nil
    }
}
