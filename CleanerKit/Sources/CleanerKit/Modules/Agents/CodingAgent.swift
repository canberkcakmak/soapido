import Foundation

public enum CodingAgent: Equatable, Sendable {
    case claudeCode
    case codex
    case gemini
    case cursor
    case copilot
    case windsurf
    case continueDev
    case vsCode
    case other(String)

    public var title: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .gemini: return "Gemini CLI"
        case .cursor: return "Cursor"
        case .copilot: return "GitHub Copilot"
        case .windsurf: return "Windsurf"
        case .continueDev: return "Continue"
        case .vsCode: return "VS Code"
        case .other(let name): return name
        }
    }

    var sessionProcessNames: [String] {
        switch self {
        case .claudeCode: return ["claude"]
        case .codex: return ["codex"]
        case .cursor: return ["cursor", "cursor-agent"]
        case .copilot: return ["copilot"]
        case .gemini, .windsurf, .continueDev, .vsCode, .other: return []
        }
    }

    static let claudeVersionsFolder = "/.local/share/claude/versions/"

    private static let named: [CodingAgent] = [
        .claudeCode, .codex, .gemini, .cursor, .copilot, .windsurf, .continueDev, .vsCode,
    ]

    func isSession(_ process: RunningProcess) -> Bool {
        if self == .claudeCode, process.path.contains(Self.claudeVersionsFolder) { return true }
        let name = process.name.lowercased()
        return sessionProcessNames.contains { name == $0 || name.hasPrefix($0 + ".") }
    }

    static func session(of process: RunningProcess) -> CodingAgent? {
        named.first { $0.isSession(process) }
    }

    static func owning(executable path: String, arguments: [String] = []) -> CodingAgent? {
        let name = (path as NSString).lastPathComponent.lowercased()
        let line = arguments.joined(separator: " ")
        if name == "claude" || name == "claude.exe" || path.contains(claudeVersionsFolder) { return .claudeCode }
        if path.contains("/Claude.app/") { return .other("Claude") }
        if name == "codex" || path.contains("/Codex.app/") || line.contains("@openai/codex") { return .codex }
        if path.contains("/ChatGPT.app/") { return .other("ChatGPT") }
        if name == "cursor-agent" || path.contains("/Cursor.app/") || line.contains("cursor-agent") { return .cursor }
        if name.hasPrefix("language_server_macos") || path.contains("/.codeium/") || path.contains("/Windsurf.app/") {
            return .windsurf
        }
        if name.hasPrefix("copilot") || path.contains("/GitHub Copilot for Xcode.app/") || line.contains("@github/copilot") {
            return .copilot
        }
        if line.contains("/bin/gemini") || line.contains("@google/gemini-cli") { return .gemini }
        if name == "continue-binary" { return .continueDev }
        if path.contains("/Visual Studio Code.app/") { return .vsCode }
        return nil
    }

    public static func title(forExecutable path: String) -> String? {
        owning(executable: path)?.title
    }

    static func attributed(by environment: [String: String]) -> CodingAgent? {
        let declared = environment["AI_AGENT"] ?? ""
        if environment["CLAUDECODE"] != nil || environment["CLAUDE_CODE_MESSAGING_SOCKET"] != nil
            || declared.hasPrefix("claude-code") {
            return .claudeCode
        }
        if ["CODEX_SANDBOX", "CODEX_THREAD_ID", "CODEX_CI"].contains(where: { environment[$0] != nil }) {
            return .codex
        }
        if environment["GEMINI_CLI"] != nil { return .gemini }
        if environment["CURSOR_AGENT"] != nil { return .cursor }
        if ["COPILOT_MODEL", "COPILOT_ALLOW_ALL"].contains(where: { environment[$0] != nil })
            || declared.hasPrefix("github-copilot") {
            return .copilot
        }
        if let name = declared.split(separator: "_").first, !name.isEmpty { return .other(String(name)) }
        return nil
    }
}
