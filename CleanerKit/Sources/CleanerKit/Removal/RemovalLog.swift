import Foundation

public struct RemovalRecord: Codable, Sendable, Equatable {
    public let path: String
    public let logicalBytes: Int64
    public let allocatedBytes: Int64
    public let unreadableFiles: Int
    public let cloneStatusUnknownFiles: Int
    public let evidence: EvidenceLevel
    public let method: String
    public let trashedURL: URL?
    /// Whole seconds: the log stores ISO-8601 without a fraction, so a finer value breaks equality.
    public let timestamp: Date

    public init(
        path: String,
        logicalBytes: Int64,
        allocatedBytes: Int64,
        unreadableFiles: Int,
        cloneStatusUnknownFiles: Int,
        evidence: EvidenceLevel,
        method: String,
        trashedURL: URL?,
        timestamp: Date
    ) {
        self.path = path
        self.logicalBytes = logicalBytes
        self.allocatedBytes = allocatedBytes
        self.unreadableFiles = unreadableFiles
        self.cloneStatusUnknownFiles = cloneStatusUnknownFiles
        self.evidence = evidence
        self.method = method
        self.trashedURL = trashedURL
        self.timestamp = Date(timeIntervalSince1970: timestamp.timeIntervalSince1970.rounded(.down))
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        path = try container.decode(String.self, forKey: .path)
        logicalBytes = try container.decode(Int64.self, forKey: .logicalBytes)
        allocatedBytes = try container.decode(Int64.self, forKey: .allocatedBytes)
        unreadableFiles = try container.decodeIfPresent(Int.self, forKey: .unreadableFiles) ?? 0
        cloneStatusUnknownFiles = try container.decodeIfPresent(
            Int.self, forKey: .cloneStatusUnknownFiles
        ) ?? 0
        evidence = try container.decode(EvidenceLevel.self, forKey: .evidence)
        method = try container.decode(String.self, forKey: .method)
        trashedURL = try container.decodeIfPresent(URL.self, forKey: .trashedURL)
        timestamp = try container.decode(Date.self, forKey: .timestamp)
    }

    public static let callMethod = "call"

    public var isApplicationBundle: Bool {
        method != Self.callMethod && path.hasSuffix(".app")
    }
}

extension EvidenceLevel: Codable {}

public final class RemovalLog: @unchecked Sendable {
    private let directory: URL
    private static let appendLock = NSLock()

    init(directory: URL) {
        self.directory = directory
    }

    public static let `default`: RemovalLog = {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.canberkcakmak.soapido/removals")
        return RemovalLog(directory: base)
    }()

    public func append(_ record: RemovalRecord) throws {
        RemovalLog.appendLock.lock()
        defer { RemovalLog.appendLock.unlock() }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var existing: [RemovalRecord]
        do {
            existing = try records(on: record.timestamp)
        } catch is DecodingError {
            try quarantineDayFile(for: record.timestamp)
            existing = []
        }
        existing.append(record)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(existing).write(to: fileURL(for: record.timestamp), options: .atomic)
    }

    public func records(on date: Date) throws -> [RemovalRecord] {
        let url = fileURL(for: date)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([RemovalRecord].self, from: Data(contentsOf: url))
    }

    public func history(limitDays: Int = 90) -> [RemovalDay] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let formatter = Self.dayFormatter
        let days: [RemovalDay] = names.compactMap { name in
            guard name.hasSuffix(".json"), name.count == "yyyy-MM-dd.json".count,
                  let date = formatter.date(from: String(name.dropLast(5)))
            else { return nil }
            do {
                let records = try records(on: date)
                return records.isEmpty ? nil : RemovalDay(date: date, records: records)
            } catch {
                CleanerLog.removal.error(
                    "removal log day \(name, privacy: .public) unreadable: \(error.localizedDescription, privacy: .private)"
                )
                return nil
            }
        }
        return Array(days.sorted { $0.date > $1.date }.prefix(limitDays))
    }

    public func totals(now: Date = Date(), calendar: Calendar = .current) -> RemovalTotals {
        RemovalTotals(days: history(limitDays: .max), now: now, calendar: calendar)
    }

    /// Deliberately misses the "yyyy-MM-dd.json" pattern, so the damaged file is not read again.
    private func quarantineDayFile(for date: Date) throws {
        let kept = directory.appendingPathComponent(
            "\(dayString(for: date)).corrupt-\(UUID().uuidString).json"
        )
        try FileManager.default.moveItem(at: fileURL(for: date), to: kept)
        CleanerLog.removal.error(
            "removal log day file unreadable, kept aside at \(kept.path, privacy: .private)"
        )
    }

    private func fileURL(for date: Date) -> URL {
        directory.appendingPathComponent("\(dayString(for: date)).json")
    }

    private func dayString(for date: Date) -> String {
        Self.dayFormatter.string(from: date)
    }

    /// One formatter for writing and reading the name, so calendar and time zone always match.
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone.current
        return formatter
    }()
}

public struct RemovalTotals: Sendable, Equatable {
    public let bytes: Int64
    public let itemCount: Int
    public let applicationCount: Int
    public let bytesThisMonth: Int64
    public let firstRemoval: Date?

    public static let empty = RemovalTotals(days: [], now: Date(), calendar: .current)

    public init(days: [RemovalDay], now: Date, calendar: Calendar) {
        let records = days.flatMap(\.records)
        bytes = records.reduce(0) { $0 + $1.allocatedBytes }
        itemCount = records.count
        applicationCount = records.filter(\.isApplicationBundle).count
        bytesThisMonth = records
            .filter { calendar.isDate($0.timestamp, equalTo: now, toGranularity: .month) }
            .reduce(0) { $0 + $1.allocatedBytes }
        firstRemoval = records.map(\.timestamp).min()
    }

    public var isEmpty: Bool { itemCount == 0 }
}

public struct RemovalDay: Sendable, Identifiable, Equatable {
    public let date: Date
    public let records: [RemovalRecord]

    public init(date: Date, records: [RemovalRecord]) {
        self.date = date
        self.records = records
    }

    public var id: TimeInterval { date.timeIntervalSince1970 }

    public var allocatedBytes: Int64 {
        records.reduce(0) { $0 + $1.allocatedBytes }
    }

    public var recoverable: [RemovalRecord] {
        records.filter { record in
            guard let url = record.trashedURL else { return false }
            return FileManager.default.fileExists(atPath: url.path)
        }
    }
}
