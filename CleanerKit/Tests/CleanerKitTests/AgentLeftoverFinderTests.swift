import Darwin
import XCTest
@testable import CleanerKit

final class AgentLeftoverFinderTests: XCTestCase {
    private let reference = Date(timeIntervalSince1970: 1_800_000_000)
    private let chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    private let helper = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper"
    private let crashpad = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/chrome_crashpad_handler"

    private func process(
        _ pid: pid_t,
        parent: pid_t = 1,
        path: String = "/opt/homebrew/bin/node",
        minutesAgo: Double = 3 * 24 * 60,
        bytes: Int64 = 10_000_000,
        terminal: Bool = false
    ) -> RunningProcess {
        RunningProcess(
            pid: pid,
            name: (path as NSString).lastPathComponent,
            path: path,
            footprintBytes: bytes,
            startTime: reference.timeIntervalSince1970 - minutesAgo * 60,
            canSignal: true,
            hasTerminal: terminal,
            parentPID: parent
        )
    }

    private func find(
        _ processes: [RunningProcess],
        launches: [pid_t: ProcessLaunch],
        ports: [pid_t: [UInt16]] = [:]
    ) -> [AgentLeftover] {
        AgentLeftoverFinder(
            processes: processes,
            readLaunch: { launches[$0] ?? ProcessLaunch() },
            listeningPorts: { ports[$0] ?? [] },
            now: reference,
            ownPID: 99_999
        ).leftovers()
    }

    private func claudeEnvironment(owner: pid_t) -> [String: String] {
        ["CLAUDECODE": "1", "CLAUDE_CODE_MESSAGING_SOCKET": "/tmp/cc-socks/\(owner).sock"]
    }

    func testAHungScreenshotBrowserIsOfferedWithItsWholeTree() {
        let root = process(72_761, path: chrome, bytes: 126_000_000)
        let found = find(
            [
                root,
                process(72_767, parent: 72_761, path: helper, bytes: 50_000_000),
                process(60_484, parent: 72_761, path: helper, bytes: 20_000_000),
                process(72_763, path: crashpad, bytes: 3_000_000),
            ],
            launches: [72_761: ProcessLaunch(arguments: [
                chrome, "--headless=new", "--screenshot=/tmp/np_load.png", "http://127.0.0.1:8901/",
            ])]
        )

        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.reason, .hungCapture)
        XCTAssertEqual(found.first?.isBrowser, true)
        XCTAssertEqual(Set(found.first?.pids ?? []), [72_761, 72_767, 60_484])
        XCTAssertEqual(found.first?.footprintBytes, 196_000_000)
    }

    func testThePersonsOwnBrowserIsNeverOffered() {
        let found = find(
            [process(710, path: chrome), process(1_107, path: crashpad)],
            launches: [710: ProcessLaunch(arguments: [chrome])]
        )

        XCTAssertTrue(found.isEmpty)
    }

    func testAServerWhoseClaudeSessionEndedIsOffered() {
        let found = find(
            [process(90_751, path: "/Library/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python")],
            launches: [90_751: ProcessLaunch(
                arguments: ["Python", "tools/serve.py", "8901"],
                environment: claudeEnvironment(owner: 3_172)
            )]
        )

        XCTAssertEqual(found.first?.reason, .ownerEnded)
        XCTAssertEqual(found.first?.agent, .claudeCode)
        XCTAssertEqual(found.first?.commandSummary, "tools/serve.py 8901")
    }

    func testAServerWhoseClaudeSessionIsStillOpenIsLeftAlone() {
        let found = find(
            [
                process(12_868, parent: 700, path: "/opt/homebrew/bin/claude.exe", minutesAgo: 5 * 24 * 60),
                process(69_582),
            ],
            launches: [69_582: ProcessLaunch(
                arguments: ["node", "tools/serve.mjs", "dist", "8771"],
                environment: claudeEnvironment(owner: 12_868)
            )]
        )

        XCTAssertTrue(found.isEmpty)
    }

    func testAnOwnerPidTakenByANewerProcessCountsAsEnded() {
        let found = find(
            [
                process(3_172, parent: 700, path: "/opt/homebrew/bin/claude.exe", minutesAgo: 10),
                process(90_751),
            ],
            launches: [90_751: ProcessLaunch(arguments: ["node", "serve.mjs"], environment: claudeEnvironment(owner: 3_172))]
        )

        XCTAssertEqual(found.first?.reason, .ownerEnded)
    }

    func testAnApplicationAnAgentOpenedIsNeverOffered() {
        let found = find(
            [process(66_913, path: "/Applications/Docker.app/Contents/MacOS/com.docker.backend")],
            launches: [66_913: ProcessLaunch(arguments: ["com.docker.backend"], environment: claudeEnvironment(owner: 1_732))]
        )

        XCTAssertTrue(found.isEmpty)
    }

    func testAnAutomationBrowserGoesWithItsDriver() {
        let profile = "--user-data-dir=/Users/x/Library/Caches/ms-playwright-mcp/mcp-chrome-fec24a1"
        let browser = ProcessLaunch(arguments: [chrome, "--remote-debugging-pipe", profile])
        let driver = ProcessLaunch(arguments: ["node", "/x/.bin/playwright-mcp"], environment: claudeEnvironment(owner: 15_341))

        let inUse = find(
            [
                process(15_341, parent: 700, path: "/opt/homebrew/bin/claude.exe", minutesAgo: 10 * 24 * 60),
                process(15_414, parent: 15_341),
                process(34_908, parent: 15_414, path: chrome),
            ],
            launches: [15_414: driver, 34_908: browser]
        )
        XCTAssertTrue(inUse.isEmpty)

        let orphaned = find(
            [process(15_414), process(34_908, parent: 15_414, path: chrome)],
            launches: [15_414: driver, 34_908: browser]
        )
        XCTAssertEqual(orphaned.count, 1)
        XCTAssertEqual(orphaned.first?.root.pid, 15_414)
        XCTAssertEqual(Set(orphaned.first?.pids ?? []), [15_414, 34_908])
    }

    func testAFreshOrphanIsNotYetALeftover() {
        let headless = ProcessLaunch(arguments: [chrome, "--headless=new", "--remote-debugging-port=9713"])

        XCTAssertTrue(find([process(31_950, path: chrome, minutesAgo: 20)], launches: [31_950: headless]).isEmpty)
        XCTAssertEqual(
            find([process(31_950, path: chrome, minutesAgo: 40)], launches: [31_950: headless]).first?.reason,
            .driverEnded
        )
    }

    func testAVisibleBrowserOnAKeptProfileIsNotOffered() {
        let found = find(
            [process(5_000, path: chrome)],
            launches: [5_000: ProcessLaunch(arguments: [chrome, "--remote-debugging-port=9222", "--user-data-dir=/Users/x/chrome-debug"])]
        )

        XCTAssertTrue(found.isEmpty)
    }

    func testACodexLeftoverWaitsForEveryCodexSessionToEnd() {
        let launch = ProcessLaunch(arguments: ["node", "server.js"], environment: ["CODEX_THREAD_ID": "t1"])

        let running = find([process(800, parent: 700, path: "/opt/homebrew/bin/codex"), process(801)], launches: [801: launch])
        XCTAssertTrue(running.isEmpty)

        let ended = find([process(801)], launches: [801: launch])
        XCTAssertEqual(ended.first?.agent, .codex)
    }

    func testAnAgentWhoseSessionsCannotBeSeenGetsTheLongWait() {
        let launch = ProcessLaunch(arguments: ["node", "server.js"], environment: ["GEMINI_CLI": "1"])

        XCTAssertTrue(find([process(900, minutesAgo: 120)], launches: [900: launch]).isEmpty)
        XCTAssertEqual(find([process(900, minutesAgo: 13 * 60)], launches: [900: launch]).first?.agent, .gemini)
    }

    func testAnOrphanedModelContextServerIsOffered() {
        let launch = ProcessLaunch(arguments: ["node", "/x/.bin/xcodebuildmcp", "mcp"])

        XCTAssertEqual(find([process(26_213, minutesAgo: 60)], launches: [26_213: launch]).first?.reason, .clientGone)
        XCTAssertTrue(find([process(26_213, minutesAgo: 10)], launches: [26_213: launch]).isEmpty)
        XCTAssertTrue(find([process(26_213, parent: 26_198)], launches: [26_213: launch]).isEmpty)
        XCTAssertTrue(find([process(26_213)], launches: [26_213: launch], ports: [26_213: [3_000]]).isEmpty)
    }

    func testAnAgentCommandLineLeftWithoutATerminalIsOffered() {
        let codex = "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/codex/codex"
        let launch = ProcessLaunch(arguments: [codex])

        XCTAssertEqual(find([process(700, path: codex, minutesAgo: 60)], launches: [700: launch]).first?.agent, .codex)
        XCTAssertTrue(find([process(700, path: codex, terminal: true)], launches: [700: launch]).isEmpty)
    }

    func testAnAgentRunOnPurposeInTheBackgroundGetsTheLongWait() {
        let launch = ProcessLaunch(arguments: ["codex", "exec", "fix the tests"])

        XCTAssertTrue(find([process(700, path: "/opt/homebrew/bin/codex", minutesAgo: 120)], launches: [700: launch]).isEmpty)
        XCTAssertEqual(
            find([process(700, path: "/opt/homebrew/bin/codex", minutesAgo: 13 * 60)], launches: [700: launch]).first?.reason,
            .clientGone
        )
    }

    func testAnOrphanedEditorHelperIsOfferedButNeverTheEditor() {
        let helperPath = "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper (Plugin).app/Contents/MacOS/Cursor Helper (Plugin)"
        let helper = find(
            [process(4_000, path: helperPath)],
            launches: [4_000: ProcessLaunch(arguments: ["Cursor Helper (Plugin)", "--type=utility"])]
        )
        XCTAssertEqual(helper.first?.agent, .cursor)

        let editor = find(
            [process(3_999, path: "/Applications/Cursor.app/Contents/MacOS/Cursor")],
            launches: [3_999: ProcessLaunch(arguments: ["Cursor"])]
        )
        XCTAssertTrue(editor.isEmpty)
    }

    func testAnAgentsAppOrExtensionIsNeverOffered() {
        let found = find(
            [
                process(500, path: "/Applications/Claude.app/Contents/MacOS/Claude"),
                process(501, path: "/Applications/GitHub Copilot for Xcode.app/Contents/PlugIns/Copilot.appex/Contents/MacOS/Copilot"),
            ],
            launches: [500: ProcessLaunch(arguments: ["Claude"]), 501: ProcessLaunch(arguments: ["Copilot"])]
        )

        XCTAssertTrue(found.isEmpty)
    }

    func testClaudesDesktopCommandLineIsStillRecognised() {
        let path = "/Users/x/Library/Application Support/Claude/claude-code/2.1.280/claude.app/Contents/MacOS/claude"
        let found = find([process(502, path: path)], launches: [502: ProcessLaunch(arguments: ["claude"])])

        XCTAssertEqual(found.first?.agent, .claudeCode)
    }

    func testEachToolIsRecognisedByItsOwnProcess() {
        let cases: [(path: String, arguments: [String], agent: CodingAgent)] = [
            ("/opt/homebrew/bin/node", ["node", "/opt/homebrew/lib/node_modules/@google/gemini-cli/bin/gemini"], .gemini),
            ("/Users/x/.continue/index/continue-binary", ["continue-binary"], .continueDev),
            ("/opt/homebrew/bin/copilot", ["copilot", "--server", "--stdio"], .copilot),
            ("/Users/x/.codeium/windsurf/bin/language_server_macos_arm", ["language_server_macos_arm"], .windsurf),
            ("/Users/x/.local/bin/cursor-agent", ["cursor-agent", "worker-server"], .cursor),
            ("/Users/x/.local/bin/claude", ["claude"], .claudeCode),
        ]
        for (path, arguments, agent) in cases {
            let found = find([process(600, path: path)], launches: [600: ProcessLaunch(arguments: arguments)])
            XCTAssertEqual(found.first?.agent, agent, path)
        }
    }

    func testAnOrphanedSessionDoesNotCountAsAnOwner() {
        let found = find(
            [process(800, path: "/opt/homebrew/bin/codex"), process(801)],
            launches: [
                800: ProcessLaunch(arguments: ["codex"]),
                801: ProcessLaunch(arguments: ["node", "server.js"], environment: ["CODEX_THREAD_ID": "t1"]),
            ]
        )

        XCTAssertEqual(Set(found.map(\.root.pid)), [800, 801])
    }

    func testTheOwnerPidIsReadFromTheSessionSocket() {
        XCTAssertEqual(AgentLeftoverFinder.claudeOwnerPID(["CLAUDE_CODE_MESSAGING_SOCKET": "/tmp/cc-socks/3172.sock"]), 3_172)
        XCTAssertNil(AgentLeftoverFinder.claudeOwnerPID(["CLAUDE_CODE_MESSAGING_SOCKET": "/tmp/cc-socks/x"]))
        XCTAssertNil(AgentLeftoverFinder.claudeOwnerPID([:]))
    }

    func testTheModuleListsALeftoverOnceAndUnderItsOwnGroup() async throws {
        let server = process(90_751)
        let launch = ProcessLaunch(arguments: ["node", "http-server", "8901"], environment: claudeEnvironment(owner: 3_172))
        let cleaner = DevServerCleaner(
            readProcesses: { [server] },
            listeningPorts: { _ in [8_901] },
            readLaunch: { _ in launch },
            now: { [reference] in reference }
        )

        let items = await cleaner.scan().items

        XCTAssertEqual(items.map(\.id), ["leftover.90751"])
        XCTAssertEqual(items.first?.groupID, ServerGroup.agentLeftovers)
        XCTAssertEqual(items.first?.risk, .off)
    }
}
