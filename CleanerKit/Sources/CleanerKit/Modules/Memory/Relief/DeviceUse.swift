import Foundation

public struct DeviceUse: Sendable {
    let simulator: @Sendable (_ deviceFolder: URL) -> Date?
    let android: @Sendable (_ emulator: AndroidEmulator) -> Date?

    public static let live = DeviceUse(
        simulator: { SimulatorUse.lastUsed(deviceFolder: $0) },
        android: { AndroidUse.lastTouched($0) }
    )
}

enum SimulatorUse {
    private static let records = [
        "data/Library/FrontBoard/applicationState.db",
        "data/Library/FrontBoard/applicationState.db-wal",
    ]

    static func lastUsed(deviceFolder: URL) -> Date? {
        records.compactMap { record in
            let file = deviceFolder.appendingPathComponent(record)
            return try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }.max()
    }
}

enum AndroidUse {
    private static let patience: TimeInterval = 6

    static func lastTouched(
        _ emulator: AndroidEmulator,
        runner: any CommandRunning = CommandRunner(timeLimit: patience),
        now: Date = Date()
    ) -> Date? {
        do {
            let output = try runner.run(
                executable: emulator.adb, arguments: ["-s", emulator.serial, "shell", "dumpsys", "power"]
            )
            guard output.succeeded else { return nil }
            return millisecondsSinceTouch(in: String(decoding: output.standardOutput, as: UTF8.self))
                .map { now.addingTimeInterval(-TimeInterval($0) / 1000) }
        } catch {
            CleanerLog.memory.notice("\(emulator.serial, privacy: .public) did not say when it was last used: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    static func millisecondsSinceTouch(in report: String) -> Int64? {
        report.split(whereSeparator: \.isNewline).compactMap { line -> Int64? in
            guard line.localizedCaseInsensitiveContains("lastUserActivityTime"),
                  let end = line.range(of: " ms ago)")?.lowerBound,
                  let open = line[..<end].lastIndex(of: "(")
            else { return nil }
            return Int64(line[line.index(after: open)..<end])
        }.min()
    }
}
