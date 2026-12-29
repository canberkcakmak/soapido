import Foundation

public struct Leftover: Sendable, Equatable {
    public let url: URL
    public let identifier: String
    public let kind: ResidueKind
    public let makerStillInstalled: String?

    public init(url: URL, identifier: String, kind: ResidueKind, makerStillInstalled: String?) {
        self.url = url
        self.identifier = identifier
        self.kind = kind
        self.makerStillInstalled = makerStillInstalled
    }
}

public struct LeftoverInventory: Sendable {
    static let systemPrefixes = ["com.apple.", "group.com.apple."]

    private let catalogue: UninstallerCatalogue

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        catalogue: UninstallerCatalogue? = nil
    ) {
        self.catalogue = catalogue ?? UninstallerCatalogue(homeDirectory: homeDirectory)
    }

    /// Needs a complete application index; a partial one would report owned data as orphaned.
    public func leftovers(
        notClaimedBy installed: InstalledApplications,
        reporting: (URL) -> Void = { _ in }
    ) -> [Leftover] {
        guard installed.isComplete else { return [] }

        var found: [Leftover] = []
        for slot in catalogue.sweptDirectories {
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: slot.directory,
                includingPropertiesForKeys: nil,
                options: []
            ) else { continue }

            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let identifier = Self.identifier(in: entry.lastPathComponent)
                guard let identifier, !Self.isSystem(identifier) else { continue }
                guard installed.claimant(of: identifier) == nil else { continue }
                reporting(entry)
                found.append(
                    Leftover(
                        url: entry,
                        identifier: identifier,
                        kind: slot.kind,
                        makerStillInstalled: installed.sibling(ofMaker: identifier)?.name
                    )
                )
            }
        }
        return found
    }

    static func identifier(in name: String) -> String? {
        var trimmed = name
        for suffix in [".binarycookies", ".savedState", ".plist"] where trimmed.hasSuffix(suffix) {
            trimmed = String(trimmed.dropLast(suffix.count))
        }
        guard !trimmed.hasPrefix("."), !trimmed.contains(" ") else { return nil }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        return trimmed
    }

    static func isSystem(_ identifier: String) -> Bool {
        systemPrefixes.contains { identifier.hasPrefix($0) }
    }
}
