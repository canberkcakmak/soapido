import Darwin
import XCTest
@testable import CleanerKit

final class DevServerCleanerTests: XCTestCase {
    private let reference = Date(timeIntervalSince1970: 1_800_000_000)

    private func process(
        pid: pid_t,
        name: String = "node",
        startedHoursAgo: Double = 48,
        hasTerminal: Bool = false,
        canSignal: Bool = true
    ) -> RunningProcess {
        RunningProcess(
            pid: pid,
            name: name,
            path: "/usr/local/bin/\(name)",
            footprintBytes: 60_000_000,
            startTime: reference.timeIntervalSince1970 - startedHoursAgo * 3_600,
            canSignal: canSignal,
            hasTerminal: hasTerminal
        )
    }

    private func makeCleaner(
        processes: [RunningProcess],
        ports: [pid_t: [UInt16]] = [:],
        arguments: [pid_t: [String]] = [:]
    ) -> DevServerCleaner {
        DevServerCleaner(
            readProcesses: { processes },
            listeningPorts: { ports[$0] ?? [] },
            readLaunch: { ProcessLaunch(arguments: arguments[$0] ?? []) },
            now: { [reference] in reference }
        )
    }

    private func item(_ id: String, in items: [CleanupItem]) throws -> CleanupItem {
        try XCTUnwrap(items.first { $0.id == id }, id)
    }

    func testAServerHoldingAPortWithNoTerminalIsListed() async throws {
        let cleaner = makeCleaner(
            processes: [process(pid: 4_181)],
            ports: [4_181: [4_181]],
            arguments: [4_181: ["node", "/x/node_modules/.bin/vite", "preview", "--port", "4181"]]
        )

        let row = try await item("server.4181", in: cleaner.scan().items)

        XCTAssertEqual(row.risk, .off)
        XCTAssertEqual(row.method, .signal(pid: 4_181, startTime: process(pid: 4_181).startTime))
        XCTAssertEqual(row.reversibility, .none)
        XCTAssertNotNil(row.warning)
    }

    func testAServerStartedFromAnOpenTerminalIsNotListed() async throws {
        let cleaner = makeCleaner(
            processes: [process(pid: 4_181, hasTerminal: true)],
            ports: [4_181: [4_181]],
            arguments: [4_181: ["node", "vite", "preview"]]
        )

        let items = await cleaner.scan().items
        XCTAssertNil(items.first { $0.id == "server.4181" })
    }

    func testAServerStartedThisMorningIsNotListed() async throws {
        let cleaner = makeCleaner(
            processes: [process(pid: 4_181, startedHoursAgo: 1)],
            ports: [4_181: [4_181]],
            arguments: [4_181: ["node", "vite", "preview"]]
        )

        let items = await cleaner.scan().items
        XCTAssertNil(items.first { $0.id == "server.4181" })
    }

    func testAnAgentsOwnServerIsNotListedEvenThoughItMatches() async throws {
        let cleaner = makeCleaner(
            processes: [process(pid: 900), process(pid: 901)],
            ports: [900: [7_777], 901: [7_778]],
            arguments: [
                900: ["node", "/Users/x/.npm/_npx/abc/node_modules/.bin/playwright-mcp"],
                901: ["node", "/Users/x/.npm/_npx/abc/node_modules/.bin/mcp-server-mobile"],
            ]
        )

        let items = await cleaner.scan().items
        XCTAssertTrue(items.filter { $0.id.hasPrefix("server.") }.isEmpty, "\(items.map(\.id))")
    }

    func testAHeadlessBrowserLeftRunningIsListed() async throws {
        let cleaner = makeCleaner(
            processes: [process(pid: 42_285, name: "com.apple.WebKit.WebContent")],
            ports: [42_285: [51_000]],
            arguments: [42_285: ["/Users/x/Library/Caches/ms-playwright/webkit-2336/pw_run.sh", "--headless"]]
        )

        let items = await cleaner.scan().items
        XCTAssertNotNil(try? item("server.42285", in: items))
    }

    func testAProcessHoldingNoPortIsNotListed() async throws {
        let cleaner = makeCleaner(
            processes: [process(pid: 500, name: "Sublime Text")],
            arguments: [500: ["/Applications/Sublime Text.app/Contents/MacOS/sublime_text"]]
        )

        let items = await cleaner.scan().items
        XCTAssertTrue(items.filter { $0.id.hasPrefix("server.") }.isEmpty)
    }

    func testTheAppNeverListsItself() async throws {
        let cleaner = makeCleaner(
            processes: [process(pid: getpid(), name: "Soapido")],
            ports: [getpid(): [4_000]],
            arguments: [getpid(): ["node", "vite", "dev"]]
        )

        let items = await cleaner.scan().items
        XCTAssertTrue(items.filter { $0.id.hasPrefix("server.") }.isEmpty)
    }
}
