import Foundation

struct DetachedTool: Equatable {
    enum Role: Equatable {
        case stdioServer
        case companion
        case terminalSession
        case backgroundRun
    }

    let agent: CodingAgent?
    let role: Role

    private static let editorHelpers = ["Cursor Helper", "Windsurf Helper", "Code Helper"]
    private static let companions = ["language_server_macos", "continue-binary"]
    private static let serverWords: Set<String> = ["--stdio", "--server", "app-server", "mcp-server", "mcp"]
    private static let backgroundWords: Set<String> = ["-p", "--print", "--prompt", "exec"]
    private static let claudeDesktopRuntime = "/Application Support/Claude/claude-code/"

    static func recognize(path: String, name: String, arguments: [String]) -> DetachedTool? {
        let agent = CodingAgent.owning(executable: path, arguments: arguments)
        if arguments.contains(where: { $0.hasPrefix("--type=") }), editorHelpers.contains(where: name.hasPrefix) {
            return DetachedTool(agent: agent, role: .companion)
        }
        guard !ExecutablePath.isBundleMain(path) || path.contains(claudeDesktopRuntime) else { return nil }
        if companions.contains(where: name.lowercased().hasPrefix) || path.contains("/.codeium/") {
            return DetachedTool(agent: agent, role: .companion)
        }
        if let agent {
            return DetachedTool(agent: agent, role: role(of: arguments))
        }
        if isModelContextServer(arguments) {
            return DetachedTool(agent: nil, role: .stdioServer)
        }
        return nil
    }

    static func isModelContextServer(_ arguments: [String]) -> Bool {
        arguments.contains { argument in
            argument.lowercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .contains { $0.hasPrefix("mcp") || $0.hasSuffix("mcp") || $0 == "modelcontextprotocol" }
        }
    }

    private static func role(of arguments: [String]) -> Role {
        let words = Set(arguments.dropFirst())
        if words.contains("worker-server") { return .companion }
        if !words.isDisjoint(with: serverWords) { return .stdioServer }
        if !words.isDisjoint(with: backgroundWords) { return .backgroundRun }
        return .terminalSession
    }
}
