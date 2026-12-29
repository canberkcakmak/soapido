import Foundation

public enum StartupGroup {
    public static let session = "startup.group.session"
    public static let machine = "startup.group.machine"
    public static let scheduled = "startup.group.scheduled"
    public static let leftovers = "startup.group.leftovers"
    public static let notes = "startup.group.notes"
}

public enum StartupKind: Sendable, Equatable {
    case criticalSystem
    case securityOrNetwork
    case privilegedHelper
    case updater
    case driverHelper
    case developerTool
    case ordinary
}

public enum StartupCatalogue {
    static let criticalLabels: Set<String> = [
        "com.apple.Dock.agent",
        "com.apple.Finder",
        "com.apple.dock.extra",
        "com.apple.loginwindow",
        "com.apple.SystemUIServer.agent",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui.agent",
        "com.apple.tccd",
        "com.apple.securityd",
        "com.apple.trustd",
        "com.apple.opendirectoryd",
        "com.apple.WindowServer",
        "com.apple.coreservicesd",
        "com.apple.mds",
        "com.apple.cfprefsd.xpc.agent",
        "com.apple.UserEventAgent-Aqua",
    ]

    static let securityPrefixes: [String] = [
        "com.kaspersky",
        "com.crowdstrike",
        "com.sophos",
        "com.malwarebytes",
        "com.eset",
        "com.bitdefender",
        "com.mcafee",
        "com.norton",
        "io.tailscale",
        "com.wireguard",
        "com.nordvpn",
        "com.expressvpn",
        "org.openvpn",
        "com.cloudflare.cloudflared",
        "com.cloudflare.warp",
        "com.paloaltonetworks",
        "com.cisco.anyconnect",
        "com.f5",
        "com.jamf",
    ]

    static let updaterPrefixes: [String] = [
        "com.google.keystone",
        "com.google.GoogleUpdater",
        "com.microsoft.autoupdate",
        "com.microsoft.update",
        "us.zoom.updater",
        "com.adobe.acc.installer",
        "org.sparkle-project",
    ]

    static let driverPrefixes: [String] = [
        "com.displaylink",
        "com.samsung",
        "io.macfuse",
        "com.wacom",
        "com.logitech",
        "com.elgato",
        "com.razer",
    ]

    static let developerPrefixes: [String] = [
        "com.docker",
        "com.github.Copilot",
        "com.github.copilot",
        "com.jetbrains",
        "com.microsoft.VSCode",
        "com.anthropic",
        "com.openai",
        "com.google.android",
        "org.gnu",
        "com.hashicorp",
        "com.vagrantup",
        "homebrew.mxcl",
        "com.postmanlabs",
        "com.ollama",
        "dev.warp",
        "com.cursor",
    ]

    public static func kind(of label: String, domain: LaunchdDomain, isHelper: Bool) -> StartupKind {
        if criticalLabels.contains(label) { return .criticalSystem }
        if matches(label, securityPrefixes) { return .securityOrNetwork }
        if isHelper || domain == .system { return .privilegedHelper }
        if matches(label, updaterPrefixes) { return .updater }
        if matches(label, driverPrefixes) { return .driverHelper }
        if matches(label, developerPrefixes) { return .developerTool }
        return .ordinary
    }

    /// Prefix matching on whole components only: `com.applesauce.agent` is not `com.apple`.
    static func matches(_ label: String, _ prefixes: [String]) -> Bool {
        prefixes.contains { label == $0 || label.hasPrefix($0 + ".") }
    }

    public static func isAppleOwned(_ label: String) -> Bool {
        label == "com.apple" || label.hasPrefix("com.apple.")
    }
}
