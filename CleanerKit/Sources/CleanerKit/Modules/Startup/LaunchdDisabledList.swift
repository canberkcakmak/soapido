import Darwin
import Foundation

public enum LaunchdSwitchState: Sendable, Equatable {
    /// launchd has no opinion recorded: the job runs if its plist says so.
    case unrecorded
    case enabled
    case disabled

    public var isOn: Bool { self != .disabled }
}

public enum LaunchdDisabledListError: Error, Equatable {
    case unreadable(path: String, errnoValue: Int32?)
    case malformed(path: String)
}

extension LaunchdDisabledListError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unreadable(let path, _): return L("startup.disabled_list.unreadable", path)
        case .malformed(let path): return L("startup.disabled_list.malformed", path)
        }
    }
}

public struct LaunchdDisabledList: Sendable {
    private let entries: [LaunchdDomain: [String: Bool]]

    public init(entries: [LaunchdDomain: [String: Bool]]) {
        self.entries = entries
    }

    public func state(of label: String, in domain: LaunchdDomain) -> LaunchdSwitchState {
        guard let recorded = entries[domain]?[label] else { return .unrecorded }
        return recorded ? .disabled : .enabled
    }

    public func labels(in domain: LaunchdDomain) -> [String] {
        (entries[domain] ?? [:]).keys.sorted()
    }

    public static func directory(root: URL = URL(fileURLWithPath: "/")) -> URL {
        root.appendingPathComponent("var/db/com.apple.xpc.launchd")
    }

    public static func url(
        for domain: LaunchdDomain,
        userID: uid_t,
        root: URL = URL(fileURLWithPath: "/")
    ) -> URL {
        let directory = Self.directory(root: root)
        switch domain {
        case .gui: return directory.appendingPathComponent("disabled.\(userID).plist")
        case .system: return directory.appendingPathComponent("disabled.plist")
        }
    }

    public static func read(
        userID: uid_t = getuid(),
        root: URL = URL(fileURLWithPath: "/")
    ) -> (list: LaunchdDisabledList, failures: [LaunchdDisabledListError]) {
        var entries: [LaunchdDomain: [String: Bool]] = [:]
        var failures: [LaunchdDisabledListError] = []

        for domain in LaunchdDomain.allCases {
            let url = Self.url(for: domain, userID: userID, root: root)
            guard FileManager.default.fileExists(atPath: url.path) else {
                entries[domain] = [:]
                continue
            }
            do {
                let data = try Data(contentsOf: url)
                let parsed = try PropertyListSerialization.propertyList(
                    from: data,
                    options: [],
                    format: nil
                )
                guard let table = parsed as? [String: Bool] else {
                    failures.append(.malformed(path: url.path))
                    continue
                }
                entries[domain] = table
            } catch {
                failures.append(
                    .unreadable(path: url.path, errnoValue: (error as NSError).posixCode)
                )
            }
        }
        return (LaunchdDisabledList(entries: entries), failures)
    }
}
