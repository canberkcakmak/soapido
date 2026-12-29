import Foundation

public enum TrafficMonitorError: Error, LocalizedError {
    case nettopFailed(status: Int32, output: String)

    public var errorDescription: String? {
        switch self {
        case .nettopFailed(let status, let output):
            return L("network.nettop_failed", status, output)
        }
    }
}

public final class TrafficMonitor: @unchecked Sendable {
    public static let readingInterval: TimeInterval = 5
    public static let firstInterval: TimeInterval = 1

    private let queue = DispatchQueue(label: "com.canberkcakmak.soapido.traffic")
    private let lock = NSLock()
    private let wake = DispatchSemaphore(value: 0)
    private let onSample: @Sendable ([ProcessTraffic], Date) -> Void
    private let onFailure: @Sendable (Error) -> Void
    private var generation = 0
    private var current: Process?

    public init(
        onSample: @escaping @Sendable ([ProcessTraffic], Date) -> Void,
        onFailure: @escaping @Sendable (Error) -> Void
    ) {
        self.onSample = onSample
        self.onFailure = onFailure
    }

    public func start() {
        let run = lock.withLock {
            generation += 1
            return generation
        }
        queue.async { [weak self] in
            var interval = Self.firstInterval
            while let monitor = self, monitor.isCurrent(run) {
                let started = Date()
                guard autoreleasepool(invoking: { monitor.readOnce(run) }) else { return }
                monitor.rest(for: interval - Date().timeIntervalSince(started))
                interval = Self.readingInterval
            }
        }
    }

    public func stop() {
        lock.withLock {
            generation += 1
            if current?.isRunning == true { current?.terminate() }
        }
        wake.signal()
    }

    deinit {
        stop()
    }

    private func isCurrent(_ run: Int) -> Bool {
        lock.withLock { generation == run }
    }

    private func rest(for seconds: TimeInterval) {
        guard seconds > 0 else { return }
        _ = wake.wait(timeout: .now() + seconds)
    }

    private func readOnce(_ run: Int) -> Bool {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        // `-n`: no DNS lookups, and addresses stay parseable.
        process.arguments = ["-L", "1", "-n", "-x", "-t", "external", "-J", "bytes_in,bytes_out"]
        process.standardOutput = output
        process.standardError = output
        do {
            try process.run()
        } catch {
            fail(with: error, in: run)
            return false
        }
        let stillWanted = lock.withLock {
            current = process
            return generation == run
        }
        guard stillWanted else {
            process.terminate()
            return false
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard isCurrent(run) else { return false }
        let text = String(decoding: data, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            fail(with: TrafficMonitorError.nettopFailed(status: process.terminationStatus, output: String(text.suffix(200))), in: run)
            return false
        }
        onSample(TrafficSampleParser.parse(text.split(separator: "\n").map(String.init)), Date())
        return true
    }

    private func fail(with error: Error, in run: Int) {
        guard isCurrent(run) else { return }
        CleanerLog.app.error("nettop failed: \(error.localizedDescription, privacy: .public)")
        onFailure(error)
    }
}
