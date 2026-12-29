import Foundation

public enum ResidueMatch: Sendable, Equatable {
    case identifier(String)
    case partition(identifier: String, inside: String)
    case productInsideMakerFolder(product: String, maker: String)
    case productName(String)
    case dotDirectory(String)

    public var identifier: String? {
        switch self {
        case .identifier(let identifier), .partition(let identifier, _): return identifier
        case .productInsideMakerFolder, .productName, .dotDirectory: return nil
        }
    }

    public var evidence: EvidenceLevel {
        switch self {
        case .identifier, .partition: return .certain
        case .productInsideMakerFolder: return .strong
        case .productName, .dotDirectory: return .nameOnly
        }
    }
}

public struct ResidueFinding: Sendable, Equatable {
    public let url: URL
    public let kind: ResidueKind
    public let match: ResidueMatch

    public init(url: URL, kind: ResidueKind, match: ResidueMatch) {
        self.url = url
        self.kind = kind
        self.match = match
    }

    public var evidence: EvidenceLevel { match.evidence }
}

public struct SharedFolder: Sendable, Equatable {
    public let url: URL
    public let otherEntries: [String]

    public init(url: URL, otherEntries: [String]) {
        self.url = url
        self.otherEntries = otherEntries
    }
}

public struct SharedIdentifier: Sendable, Equatable {
    public let url: URL
    public let otherApplications: [URL]

    public init(url: URL, otherApplications: [URL]) {
        self.url = url
        self.otherApplications = otherApplications
    }
}

public struct GroupContainerUse: Sendable, Equatable {
    public let group: String
    public let url: URL
    public let otherApplications: [String]

    public init(group: String, url: URL, otherApplications: [String]) {
        self.group = group
        self.url = url
        self.otherApplications = otherApplications
    }
}

public struct TargetResidue: Sendable {
    public let findings: [ResidueFinding]
    public let sharedFolders: [SharedFolder]
    public let groupContainers: [GroupContainerUse]
    public let containers: [URL]
    public let claimedElsewhere: [URL]
    public let gated: [URL]
    public let sharedIdentifiers: [SharedIdentifier]

    public init(
        findings: [ResidueFinding],
        sharedFolders: [SharedFolder],
        groupContainers: [GroupContainerUse],
        containers: [URL],
        claimedElsewhere: [URL] = [],
        gated: [URL] = [],
        sharedIdentifiers: [SharedIdentifier] = []
    ) {
        self.findings = findings
        self.sharedFolders = sharedFolders
        self.groupContainers = groupContainers
        self.containers = containers
        self.claimedElsewhere = claimedElsewhere
        self.gated = gated
        self.sharedIdentifiers = sharedIdentifiers
    }
}

/// Finds what one application has written outside its own bundle.
public struct ResidueInventory: Sendable {
    private let catalogue: UninstallerCatalogue
    private let home: URL
    private let claimed: Set<String>

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        catalogue: UninstallerCatalogue? = nil,
        claimedByOtherModules: [URL] = []
    ) {
        self.home = homeDirectory
        self.catalogue = catalogue ?? UninstallerCatalogue(homeDirectory: homeDirectory)
        self.claimed = Set(claimedByOtherModules.map(PathIdentity.canonical))
    }

    public func residue(of application: ApplicationBundle, among installed: InstalledApplications) -> TargetResidue {
        var findings: [ResidueFinding] = []
        var deferred: [URL] = []
        var gated: [URL] = []
        var sharedIdentifiers: [SharedIdentifier] = []
        var seen: Set<String> = []
        let ownPath = PathIdentity.canonical(application.url)

        func add(_ finding: ResidueFinding) {
            let canonical = PathIdentity.canonical(finding.url)
            guard seen.insert(canonical).inserted else { return }
            if claimed.contains(canonical) {
                deferred.append(finding.url)
                return
            }
            if PrivacyGate.isGated(finding.url) {
                gated.append(finding.url)
                return
            }
            // A copy named "Foo 2.app" shares Foo's identifier; removing it must not take the kept copy's
            // data.
            if let identifier = finding.match.identifier {
                let others = installed.applications
                    .filter { PathIdentity.canonical($0.url) != ownPath && $0.claims(identifier: identifier) }
                    .map(\.url)
                    .sorted { $0.path < $1.path }
                if !others.isEmpty {
                    sharedIdentifiers.append(SharedIdentifier(url: finding.url, otherApplications: others))
                    return
                }
            }
            findings.append(finding)
        }

        for identifier in application.identifiers {
            for slot in catalogue.identifierSlots {
                let url = slot.url(for: identifier)
                guard exists(url) else { continue }
                add(ResidueFinding(url: url, kind: slot.kind, match: .identifier(identifier)))
            }
            for url in byHostPreferences(of: identifier) {
                add(ResidueFinding(url: url, kind: .preferences, match: .identifier(identifier)))
            }
        }

        let (named, shared) = namedMatches(for: application)
        for finding in named { add(finding) }
        for finding in partitionMatches(for: application) { add(finding) }
        for url in dotDirectories(for: application) {
            add(ResidueFinding(
                url: url,
                kind: .data,
                match: .dotDirectory(url.lastPathComponent)
            ))
        }

        return TargetResidue(
            findings: findings,
            sharedFolders: shared,
            groupContainers: groupContainers(of: application, among: installed),
            containers: application.identifiers
                .map(catalogue.containerURL(for:))
                .filter(exists),
            claimedElsewhere: deferred,
            gated: gated,
            sharedIdentifiers: sharedIdentifiers
        )
    }

    // MARK: - Folders named after a maker or a product

    func namedMatches(for application: ApplicationBundle) -> ([ResidueFinding], [SharedFolder]) {
        var findings: [ResidueFinding] = []
        var shared: [SharedFolder] = []
        let products = application.productTokens
        guard !products.isEmpty else { return ([], []) }

        for slot in catalogue.namedSlots {
            for entry in children(of: slot.directory) {
                let name = NameToken.normalise(entry.lastPathComponent)
                if let maker = application.vendorToken, name == maker {
                    let (matched, others) = childrenOfMakerFolder(entry, of: application)
                    findings += matched.map {
                        ResidueFinding(
                            url: $0,
                            kind: slot.kind,
                            match: .productInsideMakerFolder(
                                product: $0.lastPathComponent,
                                maker: entry.lastPathComponent
                            )
                        )
                    }
                    if !others.isEmpty {
                        shared.append(SharedFolder(url: entry, otherEntries: others))
                    }
                    continue
                }
                guard products.contains(name) else { continue }
                findings.append(
                    ResidueFinding(
                        url: entry,
                        kind: slot.kind,
                        match: .productName(entry.lastPathComponent)
                    )
                )
            }
        }
        return (findings, shared)
    }

    private func childrenOfMakerFolder(
        _ folder: URL,
        of application: ApplicationBundle
    ) -> (matched: [URL], others: [String]) {
        var matched: [URL] = []
        var others: [String] = []
        for child in children(of: folder) {
            let name = child.lastPathComponent
            let normalised = NameToken.normalise(name)
            let isOwn = application.claims(identifier: name)
                || application.productTokens.contains(normalised)
                || application.productTokens.contains { NameToken.isVersioned(name, of: $0) }
            if isOwn {
                matched.append(child)
            } else {
                others.append(name)
            }
        }
        return (matched, others)
    }

    // MARK: - Folders partitioned by bundle identifier

    func partitionMatches(for application: ApplicationBundle) -> [ResidueFinding] {
        var findings: [ResidueFinding] = []
        let identifiers = Set(application.identifiers)
        for slot in catalogue.namedSlots {
            for parent in children(of: slot.directory) {
                guard !identifiers.contains(parent.lastPathComponent) else { continue }
                for child in children(of: parent) where identifiers.contains(child.lastPathComponent) {
                    findings.append(
                        ResidueFinding(
                            url: child,
                            kind: slot.kind,
                            match: .partition(
                                identifier: child.lastPathComponent,
                                inside: parent.lastPathComponent
                            )
                        )
                    )
                }
            }
        }
        return findings
    }

    // MARK: - Dot-directories

    func dotDirectories(for application: ApplicationBundle) -> [URL] {
        let products = application.productTokens
        guard !products.isEmpty else { return [] }
        return catalogue.dotDirectories().filter { url in
            let name = NameToken.normalise(String(url.lastPathComponent.dropFirst()))
            return products.contains(name)
        }
    }

    // MARK: - Group containers

    func groupContainers(
        of application: ApplicationBundle,
        among installed: InstalledApplications
    ) -> [GroupContainerUse] {
        application.appGroups.map { group in
            GroupContainerUse(
                group: group,
                url: catalogue.groupContainerURL(for: group),
                otherApplications: installed.users(ofGroup: group)
                    .filter { PathIdentity.canonical($0.url) != PathIdentity.canonical(application.url) }
                    .map(\.name)
                    .sorted()
            )
        }
    }

    // MARK: - Reading

    private func byHostPreferences(of identifier: String) -> [URL] {
        children(of: catalogue.byHostPreferences).filter {
            $0.lastPathComponent.hasPrefix(identifier + ".") && $0.pathExtension == "plist"
        }
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private func children(of directory: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: []
        ))?.sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
    }
}
