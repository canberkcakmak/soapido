import Darwin
import Foundation

public struct AIResidueCatalogue: Sendable {
    private let home: URL
    private let cacheDirectory: URL
    private let environment: [String: String]
    private let temporaryDirectory: URL

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        temporaryDirectory: URL = URL(fileURLWithPath: "/private/tmp")
    ) {
        self.home = homeDirectory
        self.environment = environment
        self.temporaryDirectory = temporaryDirectory
        if let override = environment["XDG_CACHE_HOME"], override.hasPrefix("/") {
            self.cacheDirectory = URL(fileURLWithPath: override)
        } else {
            self.cacheDirectory = homeDirectory.appendingPathComponent(".cache")
        }
    }

    public var xdgCacheDirectory: URL { cacheDirectory }

    private var isCacheRelocated: Bool { !cacheDirectory.path.hasPrefix(home.path + "/") }

    private var xdgRelative: String {
        isCacheRelocated ? cacheDirectory.path : String(cacheDirectory.path.dropFirst(home.path.count + 1))
    }

    private func launcher(_ name: String) -> InstalledVersions {
        InstalledVersions(launcher: home.appendingPathComponent(".local/bin/\(name)"))
    }

    static let modelStoreVariables = [
        "HF_HOME", "HUGGINGFACE_HUB_CACHE", "TRANSFORMERS_CACHE",
        "TORCH_HOME", "OLLAMA_MODELS",
    ]

    public func tools() -> [AITool] {
        agents() + assistants() + modelStores()
    }

    // MARK: - Command-line agents

    private func agents() -> [AITool] {
        [
            AITool(
                id: "claude-code",
                name: "Claude Code",
                presence: .executable(["claude"]),
                homes: [
                    AIToolHome(
                        ".claude",
                        .markers(["settings.json", "projects", "history.jsonl"]),
                        [
                            AIToolDirectory("projects", .record, protecting: ["*/memory"]),
                            AIToolDirectory("file-history", .record),
                            AIToolDirectory("history.jsonl", .record),
                            AIToolDirectory("sessions", .record),
                            AIToolDirectory("tasks", .record),
                            AIToolDirectory("skills", .record),
                            AIToolDirectory("plugins", .record),
                            AIToolDirectory("cache", .cache),
                            AIToolDirectory("paste-cache", .cache),
                            AIToolDirectory("image-cache", .cache),
                            AIToolDirectory("shell-snapshots", .cache, readBySessionsOf: .claudeCode),
                            AIToolDirectory("statusbar", .cache),
                            AIToolDirectory("debug", .cache),
                            AIToolDirectory("telemetry", .cache),
                        ]
                    ),
                    AIToolHome(
                        ".local/share/claude",
                        .markers(["versions", "ClaudeCode.app"]),
                        [AIToolDirectory("versions", .payload, versions: launcher("claude"))]
                    ),
                    AIToolHome(
                        "Library/Caches/claude-cli-nodejs",
                        .pathIsIdentity,
                        [AIToolDirectory("", .cache)]
                    ),
                    AIToolHome(
                        temporaryDirectory.appendingPathComponent("claude-\(getuid())").path,
                        .pathIsIdentity,
                        [
                            AIToolDirectory(
                                "",
                                .workspace,
                                sessions: SessionOffer(
                                    agent: .claudeCode,
                                    settledFor: 24 * 3_600,
                                    settledWhenOver: 3_600,
                                    transcripts: home.appendingPathComponent(".claude/projects")
                                )
                            ),
                            AIToolDirectory("bash-edit-diff", .cache),
                        ],
                        isAbsolute: true
                    ),
                ]
            ),
            AITool(
                id: "codex-cli",
                name: "Codex CLI",
                presence: .executable(["codex"]),
                homes: [
                    AIToolHome(
                        ".codex",
                        .markers(["config.toml", "auth.json", "sessions"]),
                        [
                            AIToolDirectory("sessions", .record),
                            AIToolDirectory("history.jsonl", .record),
                            AIToolDirectory("log", .cache),
                            AIToolDirectory(".tmp/bundled-marketplaces", .cache),
                            AIToolDirectory(".tmp/marketplaces/.staging", .cache),
                        ]
                    ),
                ]
            ),
            AITool(
                id: "cursor-agent",
                name: "Cursor Agent",
                presence: .executable(["cursor-agent"]),
                homes: [
                    AIToolHome(
                        ".local/share/cursor-agent",
                        .markers(["versions"]),
                        [AIToolDirectory("versions", .payload, versions: launcher("cursor-agent"))]
                    ),
                ]
            ),
            AITool(
                id: "copilot-cli",
                name: "GitHub Copilot CLI",
                presence: .executable(["copilot"]),
                homes: [
                    AIToolHome(
                        ".copilot",
                        .markers(["pkg", "config.json"]),
                        [AIToolDirectory(
                            "pkg/universal",
                            .payload,
                            versions: InstalledVersions(
                                launcher: home.appendingPathComponent(".local/bin/copilot"),
                                heldBySessionsOf: .copilot
                            )
                        )]
                    ),
                ]
            ),
            AITool(
                id: "gemini-cli",
                name: "Gemini CLI",
                presence: .executable(["gemini"]),
                homes: [
                    AIToolHome(
                        ".gemini",
                        .markers(["oauth_creds.json", "google_accounts.json", "tmp"]),
                        [
                            AIToolDirectory("tmp", .record),
                            AIToolDirectory("sessions", .record),
                        ]
                    ),
                ]
            ),
            AITool(
                id: "mcp-servers",
                name: L("ai.tool.mcp"),
                presence: .undecidable,
                homes: [
                    AIToolHome(
                        "Library/Caches/ms-playwright-mcp",
                        .pathIsIdentity,
                        [AIToolDirectory("", .cache)]
                    ),
                    AIToolHome(
                        "\(xdgRelative)/chrome-devtools-mcp",
                        .pathIsIdentity,
                        Self.electronCaches.map {
                            AIToolDirectory("chrome-profile/Default/\($0.path)", $0.kind)
                        },
                        isAbsolute: isCacheRelocated
                    ),
                    AIToolHome(
                        ".playwright-mcp",
                        .pathIsIdentity,
                        [AIToolDirectory("", .record)]
                    ),
                ]
            ),
        ]
    }

    // MARK: - Desktop assistants and editors

    private func assistants() -> [AITool] {
        [
            AITool(
                id: "claude-desktop",
                name: "Claude",
                presence: .application(
                    names: ["Claude"],
                    bundleIDs: ["com.anthropic.claudefordesktop"]
                ),
                homes: [
                    AIToolHome(
                        "Library/Application Support/Claude",
                        .markers(["Preferences", "Local Storage", "vm_bundles"]),
                        [
                            AIToolDirectory("vm_bundles", .payload),
                            AIToolDirectory("claude-code", .payload, versions: InstalledVersions()),
                            AIToolDirectory("claude-code-vm", .payload, versions: InstalledVersions()),
                            AIToolDirectory("local-agent-mode-sessions", .record),
                            AIToolDirectory("claude-code-sessions", .record),
                        ] + Self.electronCaches
                    ),
                ] + Self.bundleCaches(["com.anthropic.claudefordesktop"])
            ),
            editor(
                id: "cursor",
                name: "Cursor",
                applicationNames: ["Cursor"],
                bundleIDs: ["com.todesktop.230313mzl4w4u92"],
                supportDirectory: "Library/Application Support/Cursor",
                dotDirectory: ".cursor",
                extraDotDirectories: [AIToolDirectory("ai-tracking", .record)]
            ),
            editor(
                id: "antigravity",
                name: "Antigravity",
                applicationNames: ["Antigravity"],
                bundleIDs: ["com.google.antigravity"],
                supportDirectory: "Library/Application Support/Antigravity",
                dotDirectory: ".antigravity",
                sidecar: AIToolHome(
                    ".gemini/antigravity",
                    .markers(["user_settings.pb", "installation_id"]),
                    [
                        AIToolDirectory("conversations", .record),
                        AIToolDirectory("brain", .record),
                        AIToolDirectory("knowledge", .record),
                        AIToolDirectory("code_tracker", .record),
                        AIToolDirectory("implicit", .record),
                        AIToolDirectory("context_state", .cache),
                    ]
                )
            ),
            editor(
                id: "windsurf",
                name: "Windsurf",
                applicationNames: ["Windsurf"],
                bundleIDs: ["com.exafunction.windsurf"],
                supportDirectory: "Library/Application Support/Windsurf",
                dotDirectory: ".windsurf",
                sidecar: AIToolHome(
                    ".codeium/windsurf",
                    .markers(["user_settings.pb", "installation_id"]),
                    [
                        AIToolDirectory("cascade", .record),
                        AIToolDirectory("memories", .record),
                        AIToolDirectory("brain", .record),
                        AIToolDirectory("codemaps", .record),
                        AIToolDirectory("code_tracker", .record),
                        AIToolDirectory("context_state", .cache),
                        AIToolDirectory("database", .cache),
                    ]
                )
            ),
            AITool(
                id: "copilot-xcode",
                name: "GitHub Copilot for Xcode",
                presence: .application(
                    names: ["GitHub Copilot for Xcode"],
                    bundleIDs: ["com.github.CopilotForXcode"]
                ),
                homes: Self.bundleCaches([
                    "com.github.CopilotForXcode",
                    "com.github.CopilotForXcode.ExtensionService",
                ])
            ),
        ]
    }

    private func editor(
        id: String,
        name: String,
        applicationNames: [String],
        bundleIDs: [String],
        supportDirectory: String,
        dotDirectory: String,
        extraDotDirectories: [AIToolDirectory] = [],
        sidecar: AIToolHome? = nil
    ) -> AITool {
        var homes: [AIToolHome] = [
            AIToolHome(
                supportDirectory,
                .markers(["User", "Preferences"]),
                [
                    AIToolDirectory("CachedExtensionVSIXs", .payload),
                    // Not recoverable: the editor's file history and the assistant's conversations.
                    AIToolDirectory("User/History", .record),
                    AIToolDirectory("User/workspaceStorage", .record),
                ] + Self.electronCaches
            ),
            AIToolHome(
                dotDirectory,
                .markers(["extensions", "argv.json"]),
                [AIToolDirectory("extensions", .payload)] + extraDotDirectories
            ),
        ]
        if let sidecar { homes.append(sidecar) }
        homes.append(contentsOf: Self.bundleCaches(bundleIDs))
        return AITool(
            id: id,
            name: name,
            presence: .application(names: applicationNames, bundleIDs: bundleIDs),
            homes: homes
        )
    }

    private static let electronCaches: [AIToolDirectory] = [
        AIToolDirectory("Cache", .cache),
        AIToolDirectory("Code Cache", .cache),
        AIToolDirectory("CachedData", .cache),
        AIToolDirectory("CachedProfilesData", .cache),
        AIToolDirectory("CachedConfigurations", .cache),
        AIToolDirectory("GPUCache", .cache),
        AIToolDirectory("DawnWebGPUCache", .cache),
        AIToolDirectory("DawnGraphiteCache", .cache),
        AIToolDirectory("Service Worker/CacheStorage", .cache),
        AIToolDirectory("logs", .cache),
        AIToolDirectory("fcache", .cache),
    ]

    /// macOS names both folders after the bundle identifier.
    private static func bundleCaches(_ identifiers: [String]) -> [AIToolHome] {
        identifiers.flatMap { identifier in
            [identifier, identifier + ".ShipIt"].map { name in
                AIToolHome(
                    "Library/Caches/\(name)",
                    .pathIsIdentity,
                    [AIToolDirectory("", .cache)]
                )
            }
        }
    }

    // MARK: - Model stores

    private func modelStores() -> [AITool] {
        func cacheHome(_ name: String, _ ownership: HomeOwnership) -> AIToolHome {
            AIToolHome(
                "\(xdgRelative)/\(name)",
                ownership,
                [AIToolDirectory("", .modelWeights)],
                isAbsolute: isCacheRelocated
            )
        }

        var tools: [AITool] = [
            AITool(
                id: "ollama",
                name: "Ollama",
                presence: ToolPresenceRule(
                    applicationNames: ["Ollama"],
                    bundleIDs: ["com.electron.ollama"],
                    executables: ["ollama"]
                ),
                homes: [
                    AIToolHome(
                        ".ollama",
                        .markers(["models", "id_ed25519"]),
                        [AIToolDirectory("models", .modelWeights)]
                    ),
                ]
            ),
            AITool(
                id: "lm-studio",
                name: "LM Studio",
                presence: .application(
                    names: ["LM Studio"],
                    bundleIDs: ["ai.elementlabs.lmstudio"]
                ),
                homes: [
                    AIToolHome(
                        ".lmstudio",
                        .markers(["models", ".internal"]),
                        [AIToolDirectory("models", .modelWeights)]
                    ),
                    cacheHome("lm-studio", .pathIsIdentity),
                ]
            ),
            AITool(
                id: "gpt4all",
                name: "GPT4All",
                presence: .application(names: ["GPT4All"], bundleIDs: ["io.nomic-ai.gpt4all"]),
                homes: [
                    AIToolHome(
                        "Library/Application Support/nomic.ai/GPT4All",
                        .pathIsIdentity,
                        [AIToolDirectory("", .modelWeights)]
                    ),
                ]
            ),
            AITool(
                id: "huggingface",
                name: "Hugging Face",
                presence: .undecidable,
                homes: [cacheHome("huggingface", .markers(["hub", "token", "datasets", "modules"]))]
            ),
            AITool(
                id: "pytorch",
                name: "PyTorch",
                presence: .undecidable,
                homes: [
                    cacheHome("torch", .markers(["hub", "checkpoints"])),
                    AIToolHome(
                        ".torch",
                        .markers(["models", "iopath_cache"]),
                        [AIToolDirectory("models", .modelWeights)]
                    ),
                ]
            ),
            AITool(
                id: "whisper",
                name: "Whisper",
                presence: .undecidable,
                homes: [cacheHome("whisper", .pathIsIdentity)]
            ),
            AITool(
                id: "llama-cpp",
                name: "llama.cpp",
                presence: .undecidable,
                homes: [cacheHome("llama.cpp", .pathIsIdentity)]
            ),
            AITool(
                id: "keras",
                name: "Keras",
                presence: .undecidable,
                homes: [
                    AIToolHome(
                        ".keras",
                        .markers(["models", "keras.json"]),
                        [AIToolDirectory("models", .modelWeights)]
                    ),
                ]
            ),
            AITool(
                id: "modelscope",
                name: "ModelScope",
                presence: .undecidable,
                homes: [cacheHome("modelscope", .pathIsIdentity)]
            ),
            AITool(
                id: "kagglehub",
                name: "Kaggle Hub",
                presence: .undecidable,
                homes: [cacheHome("kagglehub", .pathIsIdentity)]
            ),
            AITool(
                id: "rembg",
                name: "rembg",
                presence: .undecidable,
                homes: [AIToolHome(".u2net", .pathIsIdentity, [AIToolDirectory("", .modelWeights)])]
            ),
            AITool(
                id: "insightface",
                name: "InsightFace",
                presence: .undecidable,
                homes: [
                    AIToolHome(
                        ".insightface",
                        .pathIsIdentity,
                        [AIToolDirectory("models", .modelWeights)]
                    ),
                ]
            ),
            AITool(
                id: "easyocr",
                name: "EasyOCR",
                presence: .undecidable,
                homes: [
                    AIToolHome(".EasyOCR", .pathIsIdentity, [AIToolDirectory("model", .modelWeights)]),
                ]
            ),
            AITool(
                id: "paddleocr",
                name: "PaddleOCR",
                presence: .undecidable,
                homes: [AIToolHome(".paddleocr", .pathIsIdentity, [AIToolDirectory("", .modelWeights)])]
            ),
        ]
        tools.append(contentsOf: declaredStores())
        return tools
    }

    private func declaredStores() -> [AITool] {
        Self.modelStoreVariables.compactMap { variable in
            guard let value = environment[variable], value.hasPrefix("/") else { return nil }
            return AITool(
                id: "declared-\(variable.lowercased())",
                name: L("ai.tool.declared", variable),
                presence: .undecidable,
                homes: [
                    AIToolHome(
                        value,
                        .pathIsIdentity,
                        [AIToolDirectory("", .modelWeights)],
                        isAbsolute: true
                    ),
                ]
            )
        }
    }

    public var modelStoreLocationCount: Int {
        modelStores().reduce(0) { count, tool in
            count + tool.homes.reduce(0) { $0 + $1.directories.filter { $0.kind == .modelWeights }.count }
        }
    }

    // MARK: - What other modules must leave alone

    public static func claimedPaths(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [URL] {
        let catalogue = AIResidueCatalogue(homeDirectory: homeDirectory, environment: environment)
        return catalogue.tools().flatMap { tool in
            tool.homes.map { $0.url(relativeTo: homeDirectory) }
        }
    }
}
