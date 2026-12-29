@testable import CleanerKit
import Foundation
@testable import SoapidoApp

extension StagedMachine {
    static func cacheRows(home: URL) -> [CleanupItem] {
        let removal = RemovalPreference.trash
        let catalogue = Dictionary(
            uniqueKeysWithValues: CacheCatalogue(homeDirectory: home, removal: removal)
                .locations()
                .map { ($0.id, $0) }
        )
        func catalogued(_ id: String, _ bytes: Int64? = nil) -> CleanupItem {
            guard let location = catalogue[id] else {
                preconditionFailure("CacheCatalogue has no \(id) any more; the staged rows are out of date")
            }
            return StagedRow.from(location, bytes: bytes)
        }

        let derivedData = DerivedDataRoot(
            url: home.appendingPathComponent("Library/Developer/Xcode/DerivedData"),
            source: .xcodeDefault
        )
        let xcode: [CleanupItem] = [
            StagedRow.from(CleanupLocation(
                id: "cache.deriveddata.\(PathIdentity.slug(PathIdentity.canonical(derivedData.url)))",
                groupID: CacheGroup.xcode,
                title: derivedData.title,
                url: derivedData.url,
                sizing: .measured,
                evidence: .certain,
                risk: .on,
                method: removal.method,
                reversibility: removal.reversibility
            ), bytes: 14_620 * mega),
            catalogued("cache.xcode.device-support", 5_810 * mega),
            catalogued("cache.xcode.products", 940 * mega),
            catalogued("cache.xcode.previews", 2_370 * mega),
            catalogued("cache.xcode.archives", 3_180 * mega),
            catalogued("cache.xcode.device-logs", 214 * mega),
        ]

        let simulators: [CleanupItem] = [
            simulatorRuntime(identifier: "com.apple.CoreSimulator.SimRuntime.iOS-18-5", name: "iOS 18.5", bytes: 8_620 * mega),
            unavailableDevice(udid: "6F0A2C1E-5B7D-4E93-9A61-2D8C4F7B1E05", name: "iPhone 15 Pro", bytes: 1_430 * mega, home: home),
            unavailableDevice(udid: "B83D9E47-0C25-4A6F-8E1B-7F92D3C6A058", name: "iPad Air 11-inch (M2)", bytes: 860 * mega, home: home),
        ]

        let packageManagers: [CleanupItem] = [
            catalogued("cache.package.npm-cacache", 3_420 * mega),
            catalogued("cache.package.npm-npx", 412 * mega),
            catalogued("cache.package.cocoapods", 708 * mega),
            catalogued("cache.package.gradle-wrapper", 634 * mega),
            catalogued("cache.package.bun", 318 * mega),
            catalogued("cache.package.cargo-registry-cache", 476 * mega),
            catalogued("cache.package.gradle-caches", 2_180 * mega),
            catalogued("cache.package.pnpm-store", 1_270 * mega),
        ]

        let caches = home.appendingPathComponent("Library/Caches")
        let systemCaches: [CleanupItem] = [
            cacheChild(caches.appendingPathComponent("Homebrew"), bytes: 1_840 * mega, warning: L("cache.child.unknown.warning")),
            cacheChild(caches.appendingPathComponent("Google"), bytes: 1_120 * mega, warning: L("cache.child.unknown.warning")),
            cacheChild(caches.appendingPathComponent("pip"), bytes: 962 * mega, warning: L("cache.child.unknown.warning")),
            cacheChild(caches.appendingPathComponent("Yarn"), bytes: 541 * mega, warning: L("cache.child.unknown.warning")),
            cacheChild(caches.appendingPathComponent("com.apple.Safari"), bytes: 383 * mega, warning: L("cache.child.unknown.warning")),
            cacheChild(caches.appendingPathComponent("ms-playwright"), bytes: 848 * mega, warning: L("cache.child.refetched.warning")),
            StagedRow.from(CleanupLocation(
                id: "cache.caches.\(PathIdentity.slug("ms-playwright")).superseded",
                groupID: CacheGroup.systemCaches,
                title: L("cache.child.superseded.title", "ms-playwright"),
                url: nil,
                sizing: .measured,
                evidence: .strong,
                risk: .off,
                method: removal.method,
                reversibility: removal.reversibility,
                warning: L("cache.child.superseded.warning"),
                removalPaths: ["chromium-1179", "firefox-1488", "webkit-2182"].map {
                    caches.appendingPathComponent("ms-playwright/\($0)")
                }
            ), bytes: 518 * mega),
            catalogued("cache.system.logs", 637 * mega),
        ]

        let temporary = StagedRow.from(staleTemporaryLocation(entries: 128), bytes: 924 * mega)

        let notes: [CleanupItem] = catalogue.values
            .filter { $0.groupID == CacheGroup.notes }
            .sorted { $0.id < $1.id }
            .map { StagedRow.from($0) }
            + [StagedRow.note(
                id: "cache.note.ai",
                groupID: CacheGroup.notes,
                title: L("cache.note.ai.title", 4),
                reason: L("cache.note.ai.reason"),
                warning: L("cache.note.ai.warning")
            )]

        return xcode + simulators + packageManagers + systemCaches + [temporary] + notes
    }

    private static func simulatorRuntime(identifier: String, name: String, bytes: Int64) -> CleanupItem {
        StagedRow.from(CleanupLocation(
            id: "cache.simulator.runtime.\(identifier)",
            groupID: CacheGroup.simulator,
            title: L("cache.runtime.title", name),
            url: URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Images/\(identifier).dmg"),
            sizing: .reported(logicalBytes: bytes, reclaimableBytes: bytes),
            evidence: .strong,
            risk: .off,
            method: .command(RemovalCommand(
                executable: SimulatorInventory.xcrun,
                arguments: ["simctl", "runtime", "delete", "--keep-asset", identifier]
            )),
            reversibility: .none,
            warning: L("cache.runtime.warning"),
            showsWhenMissing: true
        ))
    }

    private static func unavailableDevice(udid: String, name: String, bytes: Int64, home: URL) -> CleanupItem {
        StagedRow.from(CleanupLocation(
            id: "cache.simulator.device.default.\(udid)",
            groupID: CacheGroup.simulator,
            title: L("cache.device.unavailable.title", name, L("simulator.set.default")),
            url: home.appendingPathComponent("Library/Developer/CoreSimulator/Devices/\(udid)/data"),
            sizing: .measured,
            evidence: .certain,
            risk: .on,
            method: .command(RemovalCommand(
                executable: SimulatorInventory.xcrun,
                arguments: ["simctl", "delete", udid]
            )),
            reversibility: .none,
            warning: L("cache.device.unavailable.warning"),
            preconditions: [Precondition(statement: L("cache.device.precondition"), isSatisfied: true)],
            showsWhenMissing: true
        ), bytes: bytes)
    }

    private static func cacheChild(_ url: URL, bytes: Int64, warning: String) -> CleanupItem {
        let name = url.lastPathComponent
        return StagedRow.from(CleanupLocation(
            id: "cache.caches.\(PathIdentity.slug(name))",
            groupID: CacheGroup.systemCaches,
            title: name,
            url: url,
            sizing: .measured,
            evidence: .strong,
            risk: .off,
            method: RemovalPreference.trash.method,
            reversibility: RemovalPreference.trash.reversibility,
            warning: warning
        ), bytes: bytes)
    }

    private static func staleTemporaryLocation(entries count: Int) -> CleanupLocation {
        let thresholds = TemporaryThresholds.default
        let directory = URL(fileURLWithPath: "/private/tmp")
        return CleanupLocation(
            id: "cache.temp.stale.\(PathIdentity.slug(PathIdentity.canonical(directory)))",
            groupID: CacheGroup.temporary,
            title: L(
                "cache.temp.stale.title",
                directory.lastPathComponent,
                DurationText.days(thresholds.staleAge),
                count
            ),
            url: directory,
            sizing: .measured,
            evidence: .strong,
            risk: .off,
            method: RemovalPreference.trash.method,
            reversibility: RemovalPreference.trash.reversibility,
            warning: L("cache.temp.stale.warning", DurationText.days(thresholds.staleAge)),
            preconditions: [
                Precondition(
                    statement: L("cache.temp.stale.precondition", DurationText.days(thresholds.staleAge)),
                    isSatisfied: true,
                    check: .untouchedFor(seconds: thresholds.staleAge)
                ),
            ],
            removalPaths: (1...count).map { directory.appendingPathComponent("staged-\($0)") }
        )
    }

    // MARK: - Trash and backups

    static func userJunkRows(home: URL) -> [CleanupItem] {
        let removal = RemovalPreference.trash
        let trash = home.appendingPathComponent(".Trash")
        let backups = home.appendingPathComponent("Library/Application Support/MobileSync/Backup")
        let firmware = home.appendingPathComponent("Library/iTunes/iPhone Software Updates")
        let downloads = home.appendingPathComponent("Downloads")
        let mail = UserJunkCatalogue(homeDirectory: home).locations()

        return [
            StagedRow.from(CleanupLocation(
                id: "junk.trash.\(PathIdentity.slug(PathIdentity.canonical(trash)))",
                groupID: JunkGroup.trash,
                title: L("junk.trash.home.title"),
                url: trash,
                sizing: .measured,
                evidence: .certain,
                risk: .off,
                method: .permanent,
                reversibility: .none,
                warning: L("junk.trash.warning"),
                removalPaths: ["Screen Recording 2026-09-14.mov", "old-export", "Archive.zip"].map {
                    trash.appendingPathComponent($0)
                }
            ), bytes: 4_370 * mega),
            StagedRow.from(CleanupLocation(
                id: "junk.backup.00008140-001A2D3C0E78801C",
                groupID: JunkGroup.deviceBackups,
                title: L("junk.backup.title", "iPhone", "iPhone 16 Pro · " + DateText.day(StagedMachine.date(daysAgo: 19))),
                url: backups.appendingPathComponent("00008140-001A2D3C0E78801C"),
                sizing: .measured,
                evidence: .certain,
                risk: .locked,
                method: removal.method,
                reversibility: removal.reversibility,
                warning: L("junk.backup.warning.encrypted"),
                preconditions: [Precondition(statement: L("junk.backup.precondition"), isSatisfied: true)]
            ), bytes: 11_240 * mega),
            StagedRow.from(CleanupLocation(
                id: "junk.firmware.\(PathIdentity.slug(PathIdentity.canonical(firmware)))",
                groupID: JunkGroup.firmware,
                title: L("junk.firmware.title", "iPhone", "26.0.1"),
                url: firmware.appendingPathComponent("iPhone17,1_26.0.1_23A355_Restore.ipsw"),
                sizing: .measured,
                evidence: .certain,
                risk: .off,
                method: removal.method,
                reversibility: removal.reversibility,
                warning: L("junk.firmware.warning")
            ), bytes: 7_900 * mega),
            StagedRow.from(CleanupLocation(
                id: "junk.installer.\(PathIdentity.slug(PathIdentity.canonical(downloads.appendingPathComponent("Docker.dmg"))))",
                groupID: JunkGroup.installers,
                title: "Docker.dmg",
                url: downloads.appendingPathComponent("Docker.dmg"),
                sizing: .measured,
                evidence: .strong,
                risk: .off,
                method: removal.method,
                reversibility: removal.reversibility,
                warning: L("junk.installer.warning")
            ), bytes: 571 * mega),
            StagedRow.from(CleanupLocation(
                id: "junk.installer.\(PathIdentity.slug(PathIdentity.canonical(downloads.appendingPathComponent("python-3.13.7-macos11.pkg"))))",
                groupID: JunkGroup.installers,
                title: "python-3.13.7-macos11.pkg",
                url: downloads.appendingPathComponent("python-3.13.7-macos11.pkg"),
                sizing: .measured,
                evidence: .strong,
                risk: .off,
                method: removal.method,
                reversibility: removal.reversibility,
                warning: L("junk.installer.warning")
            ), bytes: 72 * mega),
        ] + mail.map { location in
            StagedRow.from(location, bytes: location.id == "junk.mail.downloads" ? 364 * mega : nil)
        }
    }

    // MARK: - AI

    static func aiRows(home: URL) -> [CleanupItem] {
        let tools = Dictionary(
            uniqueKeysWithValues: AIResidueCatalogue(homeDirectory: home).tools().map { ($0.id, $0.name) }
        )
        func row(
            _ toolID: String,
            _ kind: AIDirectoryKind,
            _ relativePath: String,
            _ bytes: Int64,
            ownerIsGone: Bool = false,
            evidence: EvidenceLevel = .certain
        ) -> CleanupItem {
            guard let name = tools[toolID] else {
                preconditionFailure("AIResidueCatalogue has no tool \(toolID) any more; the staged rows are out of date")
            }
            let path = relativePath.hasPrefix("/")
                ? URL(fileURLWithPath: relativePath)
                : home.appendingPathComponent(relativePath)
            let removal = RemovalPreference.trash
            return StagedRow.from(CleanupLocation(
                id: "ai.\(toolID).\(kind.rawValue)",
                groupID: ownerIsGone ? AIGroup.residue : kind.groupID,
                title: kind.title(toolName: name),
                url: path,
                sizing: .measured,
                evidence: evidence,
                risk: kind.risk(ownerIsGone: ownerIsGone),
                method: kind == .record ? .trash : removal.method,
                reversibility: kind == .record ? .trash : removal.reversibility,
                warning: kind.warning(toolName: name, ownerIsGone: ownerIsGone),
                removalPaths: [path]
            ), bytes: bytes)
        }

        return [
            row("ollama", .modelWeights, ".ollama/models", 9_340 * mega),
            row("huggingface", .modelWeights, ".cache/huggingface/hub", 6_120 * mega),
            row("whisper", .modelWeights, ".cache/whisper", 1_620 * mega),
            row("claude-code", .workspace, "/private/tmp/claude-501", 3_810 * mega, evidence: .strong),
            row("cursor", .cache, "Library/Application Support/Cursor/Cache", 1_180 * mega),
            row("cursor", .payload, ".cursor/extensions", 842 * mega),
            row("claude-code", .payload, ".local/share/claude/versions", 612 * mega),
            row("copilot-cli", .payload, ".copilot/pkg/universal", 356 * mega),
            row("claude-code", .cache, ".claude/cache", 186 * mega),
            row("codex-cli", .cache, ".codex/log", 94 * mega),
            row("claude-code", .record, ".claude/projects", 312 * mega),
            row("cursor", .record, "Library/Application Support/Cursor/User/workspaceStorage", 408 * mega),
            row("codex-cli", .record, ".codex/sessions", 47 * mega),
            row("windsurf", .cache, "Library/Application Support/Windsurf/Cache", 734 * mega, ownerIsGone: true),
            row("windsurf", .payload, ".windsurf/extensions", 521 * mega, ownerIsGone: true),
            row("windsurf", .record, ".codeium/windsurf/cascade", 63 * mega, ownerIsGone: true),
            StagedRow.note(
                id: "ai.note.scope",
                groupID: AIGroup.notes,
                title: L("ai.note.scope.title"),
                reason: L("ai.note.scope.reason"),
                warning: L("ai.note.scope.warning")
            ),
            StagedRow.note(
                id: "ai.note.residue",
                groupID: AIGroup.notes,
                title: L("ai.note.residue.title"),
                reason: L("ai.note.residue.reason"),
                warning: L(
                    "ai.note.residue.warning",
                    HomeRelativePath.isolated("/Applications  ·  ~/Applications  ·  ~/.local/bin  ·  /opt/homebrew/bin  ·  /usr/local/bin")
                )
            ),
            StagedRow.note(
                id: "ai.note.running",
                groupID: AIGroup.notes,
                title: L("ai.note.running.title"),
                reason: L("ai.note.running.reason"),
                warning: L("ai.note.running.warning")
            ),
        ]
    }

    // MARK: - Project artifacts

    static func projectRows(home: URL) -> [CleanupItem] {
        let projects: [(path: String, artifacts: [String], days: Double, bytes: Int64)] = [
            ("Developer/rust-cli", ["target"], 41, 3_120 * mega),
            ("Developer/ml-notebooks", [".venv"], 26, 2_310 * mega),
            ("Developer/weather-app", ["node_modules", ".next"], 23, 1_940 * mega),
            ("Developer/api-server", ["node_modules", "dist"], 12, 873 * mega),
            ("Developer/landing-page", ["node_modules"], 9, 641 * mega),
        ]
        let removal = RemovalPreference.trash
        return projects.map { project in
            let url = home.appendingPathComponent(project.path)
            return StagedRow.from(CleanupLocation(
                id: "project.\(PathIdentity.slug(PathIdentity.canonical(url)))",
                groupID: ProjectGroup.stale,
                title: HomeRelativePath.display(of: url, in: home),
                url: url,
                sizing: .measured,
                evidence: .strong,
                risk: .off,
                method: removal.method,
                reversibility: removal.reversibility,
                warning: L(
                    "project.warning",
                    project.artifacts.joined(separator: ", "),
                    DurationText.days(project.days * 86_400)
                ),
                removalPaths: project.artifacts.map { url.appendingPathComponent($0) }
            ), bytes: project.bytes)
        } + [
            StagedRow.note(
                id: "project.note.active",
                groupID: ProjectGroup.notes,
                title: L("project.active.title", 4),
                reason: L("project.active.title", 4),
                warning: L("project.active.warning", DurationText.days(ProjectArtifactsCleaner.settledFor))
            ),
        ]
    }

    // MARK: - Docker

    static func dockerRows(home: URL) -> [CleanupItem] {
        let docker = DockerCleaner(home: home, environment: [:])
        let images: [DockerImageEntry] = [
            image("8b6e4f1c9a2d", "weather-api:latest", bytes: 1_212 * mega, origin: .builtHere(project: "weather-app", service: "api")),
            image("3f2a9c7d5e10", "postgres:16", bytes: 438 * mega, origin: .fromRegistry(host: "docker.io")),
            image("c4d1e8b2a693", "node:22-alpine", bytes: 162 * mega, origin: .fromRegistry(host: "docker.io")),
            image("7a90b3e5f241", "redis:7", bytes: 139 * mega, origin: .fromRegistry(host: "docker.io")),
            image("e15c62a0d7b8", "<none>:<none>", bytes: 864 * mega, origin: .unstated),
        ]
        let records = [
            DockerBuildCacheRecord(id: "build-1", bytes: 2_140 * mega, isInUse: false, isShared: false),
            DockerBuildCacheRecord(id: "build-2", bytes: 1_260 * mega, isInUse: false, isShared: true),
        ]
        return images.map { StagedRow.from(docker.imageLocation(for: $0)) }
            + [StagedRow.from(docker.buildCacheLocation(for: records))]
            + [
                StagedRow.note(
                    id: "docker.note.inside-image",
                    groupID: DockerGroup.notes,
                    title: L("docker.note.inside_image.title"),
                    reason: L("docker.note.reason"),
                    warning: L("docker.note.inside_image.warning")
                ),
            ]
    }

    private static func image(_ id: String, _ reference: String, bytes: Int64, origin: DockerImageOrigin) -> DockerImageEntry {
        let parsed = DockerReference.parse(reference)
        return DockerImageEntry(
            id: "sha256:" + id + String(repeating: "0", count: 52),
            reference: parsed,
            tags: parsed.isUntagged ? [] : [reference],
            bytes: bytes,
            uniqueBytes: bytes,
            use: .unused,
            origin: origin
        )
    }

    // MARK: - Browser privacy

    static func browserRows(home: URL) -> [CleanupItem] {
        func row(
            _ browserID: String,
            _ groupID: String,
            _ engine: BrowserEngine,
            _ kind: BrowserDataKind,
            _ bytes: Int64,
            title: String? = nil,
            application: String
        ) -> CleanupItem {
            let path = home.appendingPathComponent("Library/Application Support/\(browserID)/\(kind.rawValue)")
            return StagedRow.from(CleanupLocation(
                id: "browser.\(browserID).\(kind.rawValue)",
                groupID: groupID,
                title: title ?? kind.title,
                url: path,
                sizing: .measured,
                evidence: .certain,
                risk: kind.risk(engine: engine),
                method: RemovalPreference.trash.method,
                reversibility: RemovalPreference.trash.reversibility,
                warning: kind.warning(engine: engine),
                preconditions: [
                    Precondition(
                        statement: L("browser.precondition.closed", CleanupGroups.title(for: groupID)),
                        isSatisfied: true,
                        check: .applicationNotRunning(bundlePath: application)
                    ),
                ],
                removalPaths: [path]
            ), bytes: bytes)
        }
        let chrome = "/Applications/Google Chrome.app"
        let safari = "/Applications/Safari.app"
        return [
            row("chrome", BrowserGroup.chrome, .chromium, .httpCache, 1_420 * mega, application: chrome),
            row("chrome", BrowserGroup.chrome, .chromium, .serviceWorkers, 612 * mega, application: chrome),
            row("chrome", BrowserGroup.chrome, .chromium, .icons, 48 * mega, application: chrome),
            row(
                "chrome", BrowserGroup.chrome, .chromium, .cookies, 31 * mega,
                title: L("browser.title.with_count", BrowserDataKind.cookies.title, L("browser.count.cookies", 1_284)),
                application: chrome
            ),
            row("chrome", BrowserGroup.chrome, .chromium, .history, 214 * mega, application: chrome),
            row("chrome", BrowserGroup.chrome, .chromium, .siteStorage, 377 * mega, application: chrome),
            row("safari", BrowserGroup.safari, .webKit, .httpCache, 523 * mega, application: safari),
            row("safari", BrowserGroup.safari, .webKit, .icons, 27 * mega, application: safari),
            row(
                "safari", BrowserGroup.safari, .webKit, .cookies, 9 * mega,
                title: L("browser.title.with_count", BrowserDataKind.cookies.title, L("browser.count.cookies", 642)),
                application: safari
            ),
            row("safari", BrowserGroup.safari, .webKit, .history, 96 * mega, application: safari),
        ]
    }

    // MARK: - Big files and copies

    static func largeFileRows(home: URL) -> [CleanupItem] {
        func row(_ id: String, _ group: String, _ title: String, _ relativePath: String, _ bytes: Int64, warning: String) -> CleanupItem {
            let url = home.appendingPathComponent(relativePath)
            return StagedRow.from(CleanupLocation(
                id: id,
                groupID: group,
                title: title,
                url: url,
                sizing: .measured,
                evidence: .certain,
                risk: .off,
                method: RemovalPreference.trash.method,
                reversibility: RemovalPreference.trash.reversibility,
                warning: warning
            ), bytes: bytes)
        }
        return [
            row(
                "large.duplicate.vacation", LargeFileGroup.duplicates,
                L("large.duplicate.title", "IMG_4821.MOV", 2), "Downloads/IMG_4821.MOV", 1_310 * mega,
                warning: L("large.duplicate.warning", HomeRelativePath.display(of: home.appendingPathComponent("Movies/IMG_4821.MOV"), in: home))
            ),
            row(
                "large.largest.recording", LargeFileGroup.largest,
                "Screen Recording 2026-07-02.mov", "Movies/Screen Recording 2026-07-02.mov", 4_820 * mega,
                warning: L("large.largest.warning")
            ),
            row(
                "large.largest.dataset", LargeFileGroup.largest,
                "city-dataset-2025.parquet", "Developer/ml-notebooks/data/city-dataset-2025.parquet", 2_160 * mega,
                warning: L("large.largest.warning")
            ),
        ]
    }
}
