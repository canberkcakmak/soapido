import Foundation

public enum BrowserDataKind: String, Sendable, CaseIterable {
    case httpCache
    case serviceWorkers
    case icons
    case cookies
    case history
    case bounceTracking
    case siteStorage
    case sessions
    case passwords
    case autofill
    case bookmarks
    case settings
    case extensions
    case wallet
    case onDeviceModel
    case trackingProtection

    public var title: String {
        switch self {
        case .httpCache: return L("browser.kind.http_cache.title")
        case .serviceWorkers: return L("browser.kind.service_workers.title")
        case .icons: return L("browser.kind.icons.title")
        case .cookies: return L("browser.kind.cookies.title")
        case .history: return L("browser.kind.history.title")
        case .bounceTracking: return L("browser.kind.bounce_tracking.title")
        case .siteStorage: return L("browser.kind.site_storage.title")
        case .sessions: return L("browser.kind.sessions.title")
        case .passwords: return L("browser.kind.passwords.title")
        case .autofill: return L("browser.kind.autofill.title")
        case .bookmarks: return L("browser.kind.bookmarks.title")
        case .settings: return L("browser.kind.settings.title")
        case .extensions: return L("browser.kind.extensions.title")
        case .wallet: return L("browser.kind.wallet.title")
        case .onDeviceModel: return L("browser.kind.on_device_model.title")
        case .trackingProtection: return L("browser.kind.tracking_protection.title")
        }
    }

    public func risk(engine: BrowserEngine) -> RiskTier {
        switch self {
        case .httpCache, .serviceWorkers, .icons:
            return .on
        case .cookies, .bounceTracking, .siteStorage, .sessions, .onDeviceModel,
             .trackingProtection:
            return .off
        case .history:
            return engine == .chromium ? .off : .locked
        case .passwords, .autofill, .bookmarks, .settings, .extensions, .wallet:
            return .locked
        }
    }

    public func warning(engine: BrowserEngine) -> String? {
        switch self {
        case .httpCache, .serviceWorkers, .icons:
            return nil
        case .cookies:
            return L("browser.warning.cookies")
        case .history:
            switch engine {
            case .chromium: return L("browser.warning.history")
            case .webKit: return L("browser.warning.history.safari")
            case .gecko: return L("browser.warning.history.firefox")
            }
        case .bounceTracking:
            return L("browser.warning.bounce_tracking")
        case .siteStorage:
            return L("browser.warning.site_storage")
        case .sessions:
            return L("browser.warning.sessions")
        case .passwords:
            return L("browser.warning.passwords")
        case .autofill:
            return L("browser.warning.autofill")
        case .bookmarks:
            return L("browser.warning.bookmarks")
        case .settings:
            return L("browser.warning.settings")
        case .extensions:
            return L("browser.warning.extensions")
        case .wallet:
            return L("browser.warning.wallet")
        case .onDeviceModel:
            return L("browser.warning.on_device_model")
        case .trackingProtection:
            return L("browser.warning.tracking_protection")
        }
    }
}
