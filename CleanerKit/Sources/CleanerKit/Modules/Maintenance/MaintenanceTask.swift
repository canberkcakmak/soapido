import Foundation

public enum MaintenanceTask: String, CaseIterable, Sendable, Identifiable, Codable {
    case dnsCache = "dns-cache"
    case launchServices = "launch-services"
    case quickLook = "quick-look"
    case brokenPreferences = "broken-preferences"
    case networkStores = "network-stores"
    case spotlightIndex = "spotlight-index"
    case fontCache = "font-cache"

    public var id: String { rawValue }

    public var needsAdministrator: Bool {
        switch self {
        case .dnsCache, .spotlightIndex: return true
        case .launchServices, .quickLook, .brokenPreferences, .networkStores, .fontCache: return false
        }
    }

    public var isSelectedByDefault: Bool {
        switch self {
        case .spotlightIndex, .fontCache, .launchServices, .networkStores: return false
        case .dnsCache, .quickLook, .brokenPreferences: return true
        }
    }

    public var title: String {
        switch self {
        case .dnsCache: return L("maintenance.dns.title")
        case .launchServices: return L("maintenance.launch_services.title")
        case .quickLook: return L("maintenance.quick_look.title")
        case .brokenPreferences: return L("maintenance.preferences.title")
        case .networkStores: return L("maintenance.network_stores.title")
        case .spotlightIndex: return L("maintenance.spotlight.title")
        case .fontCache: return L("maintenance.fonts.title")
        }
    }

    public var summary: String {
        switch self {
        case .dnsCache: return L("maintenance.dns.summary")
        case .launchServices: return L("maintenance.launch_services.summary")
        case .quickLook: return L("maintenance.quick_look.summary")
        case .brokenPreferences: return L("maintenance.preferences.summary")
        case .networkStores: return L("maintenance.network_stores.summary")
        case .spotlightIndex: return L("maintenance.spotlight.summary")
        case .fontCache: return L("maintenance.fonts.summary")
        }
    }

    public var symbolName: String {
        switch self {
        case .dnsCache: return "network"
        case .launchServices: return "app.badge"
        case .quickLook: return "eye"
        case .brokenPreferences: return "doc.badge.gearshape"
        case .networkStores: return "externaldrive.connected.to.line.below"
        case .spotlightIndex: return "magnifyingglass"
        case .fontCache: return "textformat"
        }
    }

    var administratorCommand: String? {
        switch self {
        case .dnsCache: return "/usr/bin/dscacheutil -flushcache && /usr/bin/killall -HUP mDNSResponder"
        case .spotlightIndex: return "/usr/bin/mdutil -E / > /dev/null"
        case .launchServices, .quickLook, .brokenPreferences, .networkStores, .fontCache: return nil
        }
    }
}

public enum MaintenanceOutcome: Equatable, Sendable, Codable {
    case done(String?)
    case skipped(String)
    case failed(String)
}
