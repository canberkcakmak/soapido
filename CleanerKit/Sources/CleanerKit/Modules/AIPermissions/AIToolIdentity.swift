import Foundation

public enum AIToolIdentity {
    private static let known: [(fragment: String, name: String)] = [
        ("com.anthropic.claude-code", "Claude Code"),
        ("com.anthropic.claudefordesktop", "Claude"),
        ("com.anthropic.claude", "Claude"),
        ("/.local/share/claude/", "Claude Code"),
        ("/claude-", "Claude Code"),
        ("com.todesktop.230313mzl4w4u92", "Cursor"),
        ("/.cursor/", "Cursor"),
        ("com.exafunction.windsurf", "Windsurf"),
        ("/.codeium/", "Windsurf"),
        ("com.github.CopilotForXcode", "GitHub Copilot for Xcode"),
        ("com.openai.chat", "ChatGPT"),
        ("com.electron.ollama", "Ollama"),
        ("ai.elementlabs.lmstudio", "LM Studio"),
        ("com.google.antigravity", "Antigravity"),
    ]

    public static func name(for client: String) -> String? {
        known.first { client.contains($0.fragment) }?.name
    }

    public static func isInsideAgentScratch(_ client: String) -> Bool {
        client.hasPrefix("/private/tmp/claude-") || client.hasPrefix("/tmp/claude-")
    }

    public static func serviceName(_ service: String) -> String {
        switch service {
        case "kTCCServiceSystemPolicyAllFiles": return L("permission.service.full_disk")
        case "kTCCServiceSystemPolicyDocumentsFolder": return L("permission.service.documents")
        case "kTCCServiceSystemPolicyDesktopFolder": return L("permission.service.desktop")
        case "kTCCServiceSystemPolicyDownloadsFolder": return L("permission.service.downloads")
        case "kTCCServiceSystemPolicyAppData": return L("permission.service.app_data")
        case "kTCCServiceSystemPolicyRemovableVolumes": return L("permission.service.removable")
        case "kTCCServiceSystemPolicyNetworkVolumes": return L("permission.service.network_volumes")
        case "kTCCServiceAppleEvents": return L("permission.service.apple_events")
        case "kTCCServiceMediaLibrary": return L("permission.service.media")
        case "kTCCServiceCamera": return L("permission.service.camera")
        case "kTCCServiceMicrophone": return L("permission.service.microphone")
        case "kTCCServiceScreenCapture": return L("permission.service.screen")
        case "kTCCServiceAccessibility": return L("permission.service.accessibility")
        case "kTCCServiceListenEvent": return L("permission.service.input_monitoring")
        case "kTCCServiceFileProviderDomain": return L("permission.service.cloud_files")
        case "kTCCServiceAddressBook": return L("permission.service.contacts")
        case "kTCCServiceCalendar": return L("permission.service.calendar")
        case "kTCCServiceReminders": return L("permission.service.reminders")
        case "kTCCServicePhotos": return L("permission.service.photos")
        default: return service
        }
    }
}
