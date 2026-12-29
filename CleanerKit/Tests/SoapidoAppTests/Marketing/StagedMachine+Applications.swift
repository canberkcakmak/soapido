@testable import CleanerKit
import Foundation
@testable import SoapidoApp

extension StagedMachine {
    static let chosenApplication = URL(fileURLWithPath: "/Applications/Xcode.app")

    static let installedApplications: [ApplicationBundle] = [
        ("Keynote", "com.apple.iWork.Keynote"),
        ("Numbers", "com.apple.iWork.Numbers"),
        ("Pages", "com.apple.iWork.Pages"),
        ("Safari", "com.apple.Safari"),
        ("TestFlight", "com.apple.TestFlight"),
        ("Xcode", "com.apple.dt.Xcode"),
    ].map { name, identifier in
        ApplicationBundle(
            url: URL(fileURLWithPath: "/Applications/\(name).app"),
            name: name,
            bundleID: identifier
        )
    }

    static func uninstallerRows(home: URL) -> [CleanupItem] {
        let target = chosenApplication
        let name = "Xcode"
        let identifier = "com.apple.dt.Xcode"
        let removal = RemovalPreference.trash
        let library = home.appendingPathComponent("Library")

        let bundle = StagedRow.from(CleanupLocation(
            id: "uninstall.bundle.\(PathIdentity.slug(PathIdentity.canonical(target)))",
            groupID: UninstallGroup.application,
            title: L("uninstall.bundle.title", name),
            url: target,
            sizing: .measured,
            evidence: .certain,
            risk: .on,
            method: .finderTrash,
            reversibility: .trash,
            warning: L("uninstall.bundle.warning") + " " + L("uninstall.bundle.warning.finder"),
            preconditions: [
                Precondition(
                    statement: L("uninstall.bundle.precondition", name),
                    isSatisfied: true,
                    check: .nothingRunningUnder(url: target)
                ),
            ]
        ), bytes: 11_870 * mega, owner: target)

        let residue: [(path: String, kind: ResidueKind, bytes: Int64)] = [
            ("Caches/\(identifier)", .cache, 1_214 * mega),
            ("HTTPStorages/\(identifier)", .cache, 21 * mega),
            ("WebKit/\(identifier)", .data, 8 * mega),
            ("Saved Application State/\(identifier).savedState", .savedState, 3 * mega),
            ("Preferences/\(identifier).plist", .preferences, 412_000),
        ]
        let residueRows = residue.map { entry in
            let url = library.appendingPathComponent(entry.path)
            return StagedRow.from(CleanupLocation(
                id: "uninstall.residue.\(PathIdentity.slug(PathIdentity.canonical(url)))",
                groupID: UninstallGroup.application,
                title: HomeRelativePath.display(of: url, in: home),
                url: url,
                sizing: .measured,
                evidence: .certain,
                risk: .on,
                method: removal.method,
                reversibility: removal.reversibility,
                warning: residueSentence(entry.kind)
            ), bytes: entry.bytes, owner: target)
        }

        let permissions = StagedRow.note(
            id: "uninstall.tcc.\(PathIdentity.slug(identifier))",
            groupID: UninstallGroup.system,
            title: L("uninstall.tcc.title"),
            reason: L("uninstall.tcc.reason"),
            warning: L("uninstall.tcc.warning", "tccutil reset All \(identifier)")
        ).withOwner(target)

        let leftovers: [(path: String, identifier: String, bytes: Int64)] = [
            ("Application Support/com.microsoft.teams2", "com.microsoft.teams2", 612 * mega),
            ("Application Support/com.evernote.Evernote", "com.evernote.Evernote", 389 * mega),
            ("HTTPStorages/com.skype.skype", "com.skype.skype", 214 * mega),
            ("Application Support/com.adobe.Reader", "com.adobe.Reader", 96 * mega),
            ("WebKit/org.videolan.vlc", "org.videolan.vlc", 41 * mega),
            ("HTTPStorages/com.getdropbox.dropbox", "com.getdropbox.dropbox", 12 * mega),
        ]
        let leftoverRows = leftovers.map { entry in
            let url = library.appendingPathComponent(entry.path)
            return StagedRow.from(CleanupLocation(
                id: "uninstall.leftover.\(PathIdentity.slug(PathIdentity.canonical(url)))",
                groupID: UninstallGroup.leftovers,
                title: HomeRelativePath.display(of: url, in: home),
                url: url,
                sizing: .measured,
                evidence: .strong,
                risk: .off,
                method: removal.method,
                reversibility: removal.reversibility,
                warning: L("uninstall.leftover.warning", entry.identifier)
            ), bytes: entry.bytes)
        }

        let ownedByCaches = UninstallerCatalogue(homeDirectory: home).ownedByTheCacheModule
            .map { HomeRelativePath.display(of: $0, in: home) }
            .joined(separator: " · ")
        let notes = [
            StagedRow.note(
                id: ApplicationColumn.cachesNoteID,
                groupID: UninstallGroup.notes,
                title: L("uninstall.note.caches.title"),
                reason: L("uninstall.note.caches.reason"),
                warning: L("uninstall.note.caches.warning", ownedByCaches)
            ),
            StagedRow.note(
                id: "uninstall.note.preferences",
                groupID: UninstallGroup.notes,
                title: L("uninstall.note.preferences.title"),
                reason: L("uninstall.note.preferences.reason"),
                warning: L("uninstall.note.preferences.warning")
            ),
            StagedRow.note(
                id: "uninstall.note.bundle-contents",
                groupID: UninstallGroup.notes,
                title: L("uninstall.note.bundle_contents.title"),
                reason: L("uninstall.note.bundle_contents.reason"),
                warning: L("uninstall.note.bundle_contents.warning")
            ),
        ]

        return [bundle] + residueRows + [permissions] + leftoverRows + notes
    }

    private static func residueSentence(_ kind: ResidueKind) -> String {
        switch kind {
        case .data: return L("uninstall.residue.data")
        case .cache: return L("uninstall.residue.cache")
        case .preferences: return L("uninstall.residue.preferences")
        case .savedState: return L("uninstall.residue.saved_state")
        }
    }
}
