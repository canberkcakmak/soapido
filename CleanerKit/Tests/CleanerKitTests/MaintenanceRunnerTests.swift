import XCTest
@testable import CleanerKit

private final class RecordingRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [(String, [String])] = []
    private let answer: @Sendable (URL, [String]) -> CommandOutput

    init(answer: @escaping @Sendable (URL, [String]) -> CommandOutput) {
        self.answer = answer
    }

    func run(executable: URL, arguments: [String]) throws -> CommandOutput {
        lock.lock()
        calls.append((executable.lastPathComponent, arguments))
        lock.unlock()
        return answer(executable, arguments)
    }

    var executables: [String] {
        lock.lock()
        defer { lock.unlock() }
        return calls.map(\.0)
    }
}

private func output(_ text: String = "", error: String = "", exit: Int32 = 0) -> CommandOutput {
    CommandOutput(standardOutput: Data(text.utf8), standardError: error, exitCode: exit)
}

private final class Outcomes: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [MaintenanceTask: MaintenanceOutcome] = [:]
    private var order: [MaintenanceTask] = []

    func record(_ task: MaintenanceTask, _ outcome: MaintenanceOutcome) {
        lock.lock()
        defer { lock.unlock() }
        stored[task] = outcome
        order.append(task)
    }

    var all: [MaintenanceTask: MaintenanceOutcome] { lock.lock(); defer { lock.unlock() }; return stored }
    var finishedOrder: [MaintenanceTask] { lock.lock(); defer { lock.unlock() }; return order }
}

final class MaintenanceRunnerTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MaintenanceRunnerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("Library/Preferences"),
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func run(
        _ tasks: [MaintenanceTask],
        runner: RecordingRunner,
        trash: @escaping @Sendable (URL) throws -> Void = { _ in },
        networkStoresOff: Bool = false
    ) -> Outcomes {
        let outcomes = Outcomes()
        MaintenanceRunner(
            commands: runner,
            preferences: BrokenPreferences(homeDirectory: home),
            trash: trash,
            readsNetworkStoresSetting: { networkStoresOff }
        ).run(tasks, starting: { _ in }, finished: { outcomes.record($0, $1) })
        return outcomes
    }

    func testOnlyTheLightTasksAreSelectedByDefault() {
        XCTAssertEqual(
            Set(MaintenanceTask.allCases.filter(\.isSelectedByDefault)),
            [.dnsCache, .quickLook, .brokenPreferences]
        )
    }

    func testAdministratorTasksShareOnePromptAndRunFirst() {
        let runner = RecordingRunner { executable, _ in
            executable.lastPathComponent == "osascript" ? output("dns-cache\nspotlight-index\n") : output()
        }

        let outcomes = run([.quickLook, .spotlightIndex, .dnsCache], runner: runner)

        XCTAssertEqual(runner.executables.filter { $0 == "osascript" }.count, 1)
        XCTAssertEqual(runner.executables.first, "osascript")
        XCTAssertEqual(outcomes.all[.dnsCache], .done(nil))
        if case .done = outcomes.all[.spotlightIndex] {} else { XCTFail("spotlight not done") }
        XCTAssertEqual(outcomes.all[.quickLook], .done(nil))
    }

    func testOnlyTheTaskThatEchoedItsNameIsCountedAsDone() {
        let runner = RecordingRunner { _, _ in output("dns-cache\n") }

        let outcomes = run([.dnsCache, .spotlightIndex], runner: runner)

        XCTAssertEqual(outcomes.all[.dnsCache], .done(nil))
        if case .failed = outcomes.all[.spotlightIndex] {} else { XCTFail("spotlight should have failed") }
    }

    func testCancellingThePasswordPromptSkipsRatherThanFails() {
        let runner = RecordingRunner { _, _ in output(error: "execution error: User canceled. (-128)", exit: 1) }

        let outcomes = run([.dnsCache], runner: runner)

        XCTAssertEqual(outcomes.all[.dnsCache], .skipped(L("maintenance.outcome.no_admin")))
    }

    func testTheElevatedScriptIsFixedTextWithOneMarkerPerTask() {
        let script = MaintenanceRunner.elevatedScript(for: [.dnsCache, .spotlightIndex])

        XCTAssertTrue(script.hasSuffix("with administrator privileges"))
        XCTAssertTrue(script.contains("&& echo dns-cache"))
        XCTAssertTrue(script.contains("&& echo spotlight-index"))
        XCTAssertTrue(script.contains("/usr/bin/mdutil -E /"))
    }

    func testAFailingCommandIsReportedWithItsError() {
        let runner = RecordingRunner { _, _ in output(error: "boom", exit: 3) }

        let outcomes = run([.quickLook], runner: runner)

        guard case .failed(let reason) = outcomes.all[.quickLook] else { return XCTFail("expected a failure") }
        XCTAssertTrue(reason.contains("boom"))
    }

    func testANetworkSettingAlreadyOffIsNotWrittenAgain() {
        let runner = RecordingRunner { _, _ in output() }

        let outcomes = run([.networkStores], runner: runner, networkStoresOff: true)

        XCTAssertEqual(outcomes.all[.networkStores], .skipped(L("maintenance.network_stores.already")))
        XCTAssertTrue(runner.executables.isEmpty)
    }

    // MARK: - Broken preferences

    private func write(_ name: String, _ contents: Data, age: TimeInterval = 3_600) throws {
        let url = home.appendingPathComponent("Library/Preferences/\(name)")
        try contents.write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -age)],
            ofItemAtPath: url.path
        )
    }

    func testOnlyUnreadableSettledThirdPartyPreferencesAreFound() throws {
        let valid = try PropertyListSerialization.data(fromPropertyList: ["a": 1], format: .binary, options: 0)
        let garbage = Data("not a property list <<<".utf8)
        try write("com.example.good.plist", valid)
        try write("com.example.broken.plist", garbage)
        try write("com.apple.broken.plist", garbage)
        try write("com.example.saving.plist", garbage, age: 5)
        try write("com.example.empty.plist", Data())

        let found = BrokenPreferences(homeDirectory: home).find().map(\.lastPathComponent)

        XCTAssertEqual(found, ["com.example.broken.plist"])
    }

    func testBrokenPreferencesGoToTheTrashAndAreNamed() throws {
        try write("com.example.broken.plist", Data("<<<".utf8))
        let trashed = Outcomes()
        let runner = RecordingRunner { _, _ in output() }

        let outcomes = run([.brokenPreferences], runner: runner, trash: { url in
            trashed.record(.brokenPreferences, .done(url.lastPathComponent))
        })

        XCTAssertEqual(trashed.all[.brokenPreferences], .done("com.example.broken.plist"))
        XCTAssertEqual(
            outcomes.all[.brokenPreferences],
            .done(L("maintenance.preferences.moved", "com.example.broken"))
        )
    }
}
