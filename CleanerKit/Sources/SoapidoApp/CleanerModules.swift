import CleanerKit
import Foundation

@MainActor
enum CleanerModules {
    static func production(for preferences: Preferences) -> [any Cleaner] {
        ScanModule.allCases
            .filter(preferences.isEnabled)
            .map { make($0, preferences: preferences) }
    }

    private static func make(_ module: ScanModule, preferences: Preferences) -> any Cleaner {
        switch module {
        case .cache:
            return CacheCleaner(
                thresholds: preferences.temporaryThresholds,
                removal: preferences.removalMethod,
                scansProtectedFolders: preferences.scansProtectedFolders,
                scansExternalDisks: preferences.scansExternalDisks
            )
        case .userJunk:
            return UserJunkCleaner(
                sections: preferences.userJunkSections,
                removal: preferences.removalMethod
            )
        case .aiResidue:
            return AIResidueCleaner(removal: preferences.removalMethod)
        case .largeAndDuplicate:
            return LargeAndDuplicateCleaner(
                removal: preferences.removalMethod,
                scansPersonalFolders: preferences.scansProtectedFolders
            )
        case .uninstaller:
            return uninstaller(for: preferences)
        case .docker:
            return DockerCleaner()
        case .browserPrivacy:
            return BrowserPrivacyCleaner(removal: preferences.removalMethod)
        case .projectArtifacts:
            return ProjectArtifactsCleaner(
                removal: preferences.removalMethod,
                scansPersonalFolders: preferences.scansProtectedFolders
            )
        case .startup:
            return StartupCleaner()
        case .security:
            return SecurityCleaner()
        case .memory:
            return MemoryCleaner()
        case .devServers:
            return DevServerCleaner()
        case .aiPermissions:
            return AIPermissionCleaner()
        case .diskMap:
            return DiskMapCleaner(entersProtectedFolders: preferences.scansProtectedFolders)
        }
    }

    private static func uninstaller(for preferences: Preferences) -> UninstallerCleaner {
        let targets = preferences.uninstallTargets
        var remembered: [String: [String]] = [:]
        var otherCopies: [URL] = []
        for target in targets where !FileManager.default.fileExists(atPath: target.path) {
            let identifiers = preferences.rememberedIdentifiers(for: target)
            guard let identifier = identifiers.first,
                  FileManager.default.fileExists(atPath: target.deletingLastPathComponent().path)
            else { continue }
            remembered[PathIdentity.location(target)] = identifiers
            otherCopies += InstalledCopies.elsewhere(answeringTo: identifier, besides: target)
        }
        return UninstallerCleaner(
            targets: targets,
            removal: preferences.removalMethod,
            rememberedIdentifiers: remembered,
            otherCopies: otherCopies
        )
    }
}
