import Foundation

struct BrowserLayout {
    let browser: BrowserDescriptor
    let profiles: [BrowserProfile]

    /// A SQLite database is several files: the write-ahead log and shared memory go with it.
    static let databaseSidecars = ["-journal", "-wal", "-shm", "-lock"]

    static func database(_ url: URL) -> [URL] {
        [url] + databaseSidecars.map { URL(fileURLWithPath: url.path + $0) }
    }

    func paths(for kind: BrowserDataKind) -> [URL] {
        switch browser.engine {
        case .chromium: return chromium(kind)
        case .webKit: return webKit(kind)
        case .gecko: return gecko(kind)
        }
    }

    func countable(_ kind: BrowserDataKind) -> [(url: URL, table: String)] {
        switch (browser.engine, kind) {
        case (.chromium, .cookies):
            return profiles.map { ($0.supportURL.appendingPathComponent("Cookies"), "cookies") }
        case (.chromium, .passwords):
            return profiles.map { ($0.supportURL.appendingPathComponent("Login Data"), "logins") }
        case (.gecko, .cookies):
            return profiles.map {
                ($0.supportURL.appendingPathComponent("cookies.sqlite"), "moz_cookies")
            }
        default:
            return []
        }
    }

    // MARK: - Chromium

    private func chromium(_ kind: BrowserDataKind) -> [URL] {
        let root = browser.supportDirectory
        switch kind {
        case .httpCache:
            return inCaches("Cache", "Code Cache")
                + inProfiles(
                    "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache", "GrShaderCache",
                    "ShaderCache", "blob_storage"
                )
                + [
                    root.appendingPathComponent("GrShaderCache"),
                    root.appendingPathComponent("ShaderCache"),
                    root.appendingPathComponent("GraphiteDawnCache"),
                    root.appendingPathComponent("GPUPersistentCache"),
                ]
        case .serviceWorkers:
            return inProfiles("Service Worker")
        case .icons:
            return inProfileDatabases("Favicons")
        case .cookies:
            return inProfileDatabases("Cookies")
        case .history:
            return inProfileDatabases("History", "Top Sites", "Shortcuts", "Network Action Predictor")
                + inProfiles("Visited Links", "History Provider Cache")
        case .bounceTracking:
            return inProfileDatabases("DIPS")
        case .siteStorage:
            return inProfiles("Local Storage", "IndexedDB", "File System", "WebStorage", "databases")
        case .sessions:
            return inProfiles("Sessions", "Session Storage")
        case .passwords:
            return inProfileDatabases("Login Data", "Login Data For Account")
        case .autofill:
            return inProfileDatabases("Web Data", "Account Web Data")
                + inProfiles("AutofillStrikeDatabase")
        case .bookmarks:
            return inProfiles("Bookmarks", "Bookmarks.bak")
        case .settings:
            return inProfiles("Preferences", "Secure Preferences")
                + [root.appendingPathComponent("Local State")]
        case .extensions:
            return inProfiles(
                "Extensions", "Local Extension Settings", "Extension State", "Extension Rules",
                "Extension Scripts"
            ) + inProfileDatabases("Extension Cookies")
        case .wallet:
            guard browser.carriesCryptoWallet else { return [] }
            return inProfiles("BraveWallet")
        case .onDeviceModel:
            guard browser.carriesOnDeviceModel else { return [] }
            return [
                root.appendingPathComponent("OptGuideOnDeviceModel"),
                root.appendingPathComponent("OptGuideOnDeviceClassifierModel"),
            ]
        case .trackingProtection:
            return []
        }
    }

    // MARK: - Safari

    private func webKit(_ kind: BrowserDataKind) -> [URL] {
        let library = browser.supportDirectory
        let caches = browser.cacheDirectory
        guard let container = browser.containerDirectory else { return [] }
        let websiteData = container.appendingPathComponent("WebKit/WebsiteData")

        switch kind {
        case .httpCache:
            return [
                caches.appendingPathComponent("WebKit/NetworkCache"),
                caches.appendingPathComponent("com.apple.Safari"),
                container.appendingPathComponent("HTTPStorages/com.apple.Safari"),
            ]
        case .serviceWorkers:
            return [
                caches.appendingPathComponent("WebKit/CacheStorage"),
                websiteData.appendingPathComponent("ServiceWorkers"),
            ]
        case .icons:
            return [
                library.appendingPathComponent("Favicon Cache"),
                library.appendingPathComponent("Touch Icons Cache"),
                library.appendingPathComponent("Template Icons"),
                library.appendingPathComponent("Link Presentation Icons"),
                library.appendingPathComponent("Metadata Cache"),
            ]
        case .cookies:
            return [container.appendingPathComponent("Cookies/Cookies.binarycookies")]
        case .history:
            return Self.database(library.appendingPathComponent("History.db"))
                + [library.appendingPathComponent("HistoryIndex.sq3")]
        case .siteStorage:
            return [
                websiteData.appendingPathComponent("LocalStorage"),
                websiteData.appendingPathComponent("IndexedDB"),
                library.appendingPathComponent("LocalStorage"),
                library.appendingPathComponent("Databases"),
            ]
        case .sessions:
            return [
                library.appendingPathComponent("RecentlyClosedTabs.plist"),
                library.appendingPathComponent("LastSession.plist"),
            ] + Self.database(library.appendingPathComponent("SafariTabs.db"))
        case .autofill:
            return [library.appendingPathComponent("Form Values")]
                + Self.database(library.appendingPathComponent("AutoFillCorrections.db"))
                + Self.database(library.appendingPathComponent("CloudAutoFillCorrections.db"))
        case .bookmarks:
            return [
                library.appendingPathComponent("Bookmarks.plist"),
                library.appendingPathComponent("AutomaticBookmarksBackup.html"),
            ]
        case .settings:
            return Self.database(library.appendingPathComponent("PerSitePreferences.db"))
                + [
                    library.appendingPathComponent("SitesAllowedToAutoplay.plist"),
                    library.appendingPathComponent("PerSiteZoomPreferences.plist"),
                ]
        case .trackingProtection:
            return [websiteData.appendingPathComponent("ResourceLoadStatistics")]
        case .bounceTracking, .passwords, .extensions, .wallet, .onDeviceModel:
            return []
        }
    }

    // MARK: - Firefox

    private func gecko(_ kind: BrowserDataKind) -> [URL] {
        switch kind {
        case .httpCache:
            return profiles.flatMap {
                [$0.cacheURL.appendingPathComponent("cache2"),
                 $0.cacheURL.appendingPathComponent("startupCache"),
                 $0.supportURL.appendingPathComponent("startupCache")]
            }
        case .icons:
            return inProfileDatabases("favicons.sqlite")
        case .cookies:
            return inProfileDatabases("cookies.sqlite")
        case .history:
            return inProfileDatabases("places.sqlite")
        case .siteStorage:
            return inProfiles("storage", "ls-archive.sqlite")
                + inProfileDatabases("webappsstore.sqlite")
        case .sessions:
            return inProfiles(
                "sessionstore-backups", "sessionstore.jsonlz4", "recovery.jsonlz4"
            )
        case .passwords:
            return inProfiles("logins.json", "logins-backup.json")
                + inProfileDatabases("key4.db")
        case .autofill:
            return inProfileDatabases("formhistory.sqlite")
                + inProfiles("autofill-profiles.json")
        case .settings:
            return inProfiles("prefs.js")
                + inProfileDatabases("permissions.sqlite", "content-prefs.sqlite")
        case .extensions:
            return inProfiles(
                "extensions", "extension-store", "extension-settings.json",
                "extension-preferences.json"
            )
        case .serviceWorkers, .bounceTracking, .bookmarks, .wallet, .onDeviceModel,
             .trackingProtection:
            // Firefox keeps service workers, cache storage and local storage together under `storage`.
            return []
        }
    }

    // MARK: - Path helpers

    private func inProfiles(_ names: String...) -> [URL] {
        profiles.flatMap { profile in names.map(profile.supportURL.appendingPathComponent) }
    }

    private func inProfileDatabases(_ names: String...) -> [URL] {
        profiles.flatMap { profile in
            names.flatMap { Self.database(profile.supportURL.appendingPathComponent($0)) }
        }
    }

    private func inCaches(_ names: String...) -> [URL] {
        profiles.flatMap { profile in names.map(profile.cacheURL.appendingPathComponent) }
    }
}
