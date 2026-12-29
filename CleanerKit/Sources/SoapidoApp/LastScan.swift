import CleanerKit
import Foundation

struct LastScan: Codable, Equatable {
    let finishedAt: Date
    let safe: EstimateTotal
    let waiting: EstimateTotal
    var largest: [Category]?

    struct Category: Codable, Equatable, Identifiable {
        let id: String
        let moduleID: String
        let title: String
        let size: EstimateTotal
    }

    static let freshness: TimeInterval = 12 * 60 * 60

    func isFresh(at now: Date = Date()) -> Bool { now.timeIntervalSince(finishedAt) < Self.freshness }

    private static let key = "scan.last"

    static func load(from defaults: UserDefaults) -> LastScan? {
        guard let data = defaults.data(forKey: key) else { return nil }
        do {
            return try JSONDecoder().decode(LastScan.self, from: data)
        } catch {
            CleanerLog.app.error("last scan unreadable: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    func save(to defaults: UserDefaults) {
        do {
            defaults.set(try JSONEncoder().encode(self), forKey: Self.key)
        } catch {
            CleanerLog.app.error("last scan not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}

enum RelativeAge {
    static func text(for date: Date, now: Date = Date()) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: min(date, now), relativeTo: now)
    }
}

extension CleanerStore {
    var foundCategories: [LastScan.Category] {
        biggestCategories(limit: 5).map {
            .init(id: $0.id, moduleID: $0.moduleID, title: $0.title, size: $0.totalBytes)
        }
    }

    var largestCategories: [LastScan.Category] {
        let found = foundCategories
        return found.isEmpty && !hasScanned ? lastScan?.largest ?? [] : found
    }
}
