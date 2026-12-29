import Foundation

public struct BrowserPrivacyCleaner: Cleaner {
    public let id = "browser-privacy"
    public var title: String { L("browser.module.title") }
    public let dimension = ResourceDimension.disk

    public let removal: RemovalPreference

    private let catalogue: BrowserCatalogue
    private let inventory: BrowserProfileInventory
    private let counter: BrowserDataCounter
    private let isRunning: @Sendable (String) -> Bool

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        applicationDirectories: [URL]? = nil,
        removal: RemovalPreference = .trash,
        counter: BrowserDataCounter = BrowserDataCounter(),
        isRunning: @escaping @Sendable (String) -> Bool = RunningApplications.isRunning(bundlePath:)
    ) {
        self.catalogue = BrowserCatalogue(
            homeDirectory: homeDirectory,
            applicationDirectories: applicationDirectories
        )
        self.inventory = BrowserProfileInventory()
        self.removal = removal
        self.counter = counter
        self.isRunning = isRunning
    }

    public var plannedGroupIDs: [String] {
        catalogue.present().map(\.descriptor.groupID)
    }

    public func probe() async -> Availability { .available }

    public func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        var measurer = LocationMeasurer()
        var items: [CleanupItem] = []

        for browser in catalogue.present() {
            reporting(ScanProgress(
                subject: browser.descriptor.supportDirectory.path,
                itemsFound: items.count
            ))
            items.append(contentsOf: rows(for: browser, reporting: reporting, measurer: &measurer))
        }

        items = measurer.correctingSharedBytes(in: items)

        if let note = measurer.externalLinkNote(
            id: "browser.note.external-links",
            groupID: BrowserGroup.notes
        ) {
            items.append(note)
        }
        if let note = measurer.sharedCloneNote(
            id: "browser.note.shared-clones",
            groupID: BrowserGroup.notes
        ) {
            items.append(note)
        }
        if let note = measurer.sharedBetweenRowsNote(
            id: "browser.note.shared-rows",
            groupID: BrowserGroup.notes
        ) {
            items.append(note)
        }
        items.append(otherApplicationsNote())

        return ScanResult(
            items: items,
            unreadablePaths: measurer.unreadablePaths,
            unreadableFileCount: measurer.unreadableFileCount,
            failures: []
        )
    }

    // MARK: - One browser

    private func rows(
        for browser: InstalledBrowser,
        reporting: @escaping @Sendable (ScanProgress) -> Void,
        measurer: inout LocationMeasurer
    ) -> [CleanupItem] {
        let descriptor = browser.descriptor
        var rows: [CleanupItem] = []

        if let denied = deniedRoot(of: descriptor) {
            // Keeps the errno: a privacy denial and a permission-bit denial are explained differently.
            measurer.recordUnreadable(root: denied.url, errnoValue: denied.code)
            return [permissionRow(for: descriptor)]
        }

        let running = browser.applicationURL.map { isRunning($0.path) } ?? false
        if running { rows.append(runningRow(for: descriptor)) }
        if browser.applicationURL == nil { rows.append(uninstalledRow(for: descriptor)) }

        let profiles = inventory.profiles(of: descriptor)
        let layout = BrowserLayout(browser: descriptor, profiles: profiles)
        var removable = 0

        for kind in BrowserDataKind.allCases {
            let paths = layout.paths(for: kind).filter {
                FileManager.default.fileExists(atPath: $0.path)
            }
            guard !paths.isEmpty else { continue }
            reporting(ScanProgress(subject: paths[0].path, itemsFound: rows.count))
            guard let item = measurer.item(
                for: location(
                    kind: kind,
                    browser: browser,
                    layout: layout,
                    paths: paths,
                    isRunning: running
                )
            ) else { continue }
            rows.append(item)
            removable += 1
        }

        if descriptor.engine == .webKit { rows.append(keychainPasswordsRow(for: descriptor)) }
        if profiles.count > 1 { rows.append(profilesRow(for: descriptor, profiles: profiles)) }
        if removable == 0 { rows.append(emptyRow(for: descriptor)) }
        return rows
    }

    private func deniedRoot(of browser: BrowserDescriptor) -> (url: URL, code: Int32)? {
        let roots = [browser.supportDirectory, browser.containerDirectory].compactMap { $0 }
        for root in roots where FileManager.default.fileExists(atPath: root.path) {
            guard let code = DirectoryReadability.denialCode(of: root) else { continue }
            return (root, code)
        }
        return nil
    }

    // MARK: - One kind of data

    private func location(
        kind: BrowserDataKind,
        browser: InstalledBrowser,
        layout: BrowserLayout,
        paths: [URL],
        isRunning: Bool
    ) -> CleanupLocation {
        let engine = browser.descriptor.engine
        return CleanupLocation(
            id: "browser.\(browser.descriptor.id).\(kind.rawValue)",
            groupID: browser.descriptor.groupID,
            title: title(of: kind, layout: layout, engine: engine),
            url: paths.first,
            sizing: .measured,
            evidence: .certain,
            risk: kind.risk(engine: engine),
            method: removal.method,
            reversibility: removal.reversibility,
            warning: kind.warning(engine: engine),
            preconditions: preconditions(for: browser, isRunning: isRunning),
            removalPaths: paths
        )
    }

    private func title(
        of kind: BrowserDataKind,
        layout: BrowserLayout,
        engine: BrowserEngine
    ) -> String {
        switch kind {
        case .cookies:
            guard let count = count(of: kind, layout: layout, engine: engine) else {
                return kind.title
            }
            return L("browser.title.with_count", kind.title, L("browser.count.cookies", count))
        case .passwords:
            guard let count = count(of: kind, layout: layout, engine: engine) else {
                return kind.title
            }
            return L("browser.title.with_count", kind.title, L("browser.count.passwords", count))
        default:
            return kind.title
        }
    }

    private func count(
        of kind: BrowserDataKind,
        layout: BrowserLayout,
        engine: BrowserEngine
    ) -> Int? {
        if engine == .webKit, kind == .cookies {
            guard let jar = layout.paths(for: .cookies).first else { return nil }
            return counter.binaryCookieCount(in: jar)
        }

        let sources = layout.countable(kind)
        guard !sources.isEmpty else { return nil }

        var total = 0
        for source in sources {
            guard FileManager.default.fileExists(atPath: source.url.path) else { continue }
            guard let count = counter.rowCount(of: source.table, in: source.url) else { return nil }
            total += count
        }
        return total
    }

    private func preconditions(for browser: InstalledBrowser, isRunning: Bool) -> [Precondition] {
        guard let application = browser.applicationURL else { return [] }
        return [
            Precondition(
                statement: L(
                    "browser.precondition.closed",
                    CleanupGroups.title(for: browser.descriptor.groupID)
                ),
                isSatisfied: !isRunning,
                check: .applicationNotRunning(bundlePath: application.path)
            )
        ]
    }

    // MARK: - Rows that are not data

    private func runningRow(for browser: BrowserDescriptor) -> CleanupItem {
        let name = CleanupGroups.title(for: browser.groupID)
        return note(
            id: "browser.\(browser.id).running",
            groupID: browser.groupID,
            title: L("browser.running.title", name),
            warning: L("browser.running.warning", name),
            reason: L("browser.running.reason")
        )
    }

    private func permissionRow(for browser: BrowserDescriptor) -> CleanupItem {
        note(
            id: "browser.\(browser.id).permission",
            groupID: browser.groupID,
            title: L("browser.permission.title", CleanupGroups.title(for: browser.groupID)),
            warning: L("browser.permission.warning"),
            reason: L("browser.permission.reason")
        )
    }

    private func uninstalledRow(for browser: BrowserDescriptor) -> CleanupItem {
        note(
            id: "browser.\(browser.id).uninstalled",
            groupID: browser.groupID,
            title: L("browser.uninstalled.title", CleanupGroups.title(for: browser.groupID)),
            warning: L("browser.uninstalled.warning"),
            reason: L("browser.uninstalled.reason")
        )
    }

    private func keychainPasswordsRow(for browser: BrowserDescriptor) -> CleanupItem {
        note(
            id: "browser.\(browser.id).passwords-elsewhere",
            groupID: browser.groupID,
            title: BrowserDataKind.passwords.title,
            warning: L("browser.warning.passwords.keychain"),
            reason: L("browser.reason.elsewhere")
        )
    }

    private func profilesRow(for browser: BrowserDescriptor, profiles: [BrowserProfile]) -> CleanupItem {
        note(
            id: "browser.\(browser.id).profiles",
            groupID: browser.groupID,
            title: L("browser.count.profiles", profiles.count),
            warning: L("browser.profiles.warning", profiles.map(\.name).joined(separator: " · ")),
            reason: L("browser.profiles.reason")
        )
    }

    private func emptyRow(for browser: BrowserDescriptor) -> CleanupItem {
        note(
            id: "browser.\(browser.id).empty",
            groupID: browser.groupID,
            title: L("browser.empty.title", CleanupGroups.title(for: browser.groupID)),
            warning: L("browser.empty.warning"),
            reason: L("browser.empty.reason")
        )
    }

    private func otherApplicationsNote() -> CleanupItem {
        note(
            id: "browser.note.other-applications",
            groupID: BrowserGroup.notes,
            title: L("browser.note.other_apps.title"),
            warning: L("browser.note.other_apps.warning"),
            reason: L("browser.note.other_apps.reason")
        )
    }

    private func note(
        id: String,
        groupID: String,
        title: String,
        warning: String,
        reason: String
    ) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: groupID,
            title: title,
            path: nil,
            dimension: .disk,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: reason),
            reversibility: .none,
            warning: warning,
            preconditions: []
        )
    }
}
