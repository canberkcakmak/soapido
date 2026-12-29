import Darwin
import Foundation

public enum NetworkCountersError: Error {
    case interfaceListFailed(errno: Int32)
}

extension NetworkCountersError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .interfaceListFailed(let errno):
            return L("error.network.interfaces", errno)
        }
    }
}

public struct InterfaceCounters: Equatable, Sendable {
    public let receivedBytes: UInt64
    public let sentBytes: UInt64

    public init(receivedBytes: UInt64, sentBytes: UInt64) {
        self.receivedBytes = receivedBytes
        self.sentBytes = sentBytes
    }
}

public struct NetworkVolume: Equatable, Sendable {
    public let receivedBytes: Int64
    public let sentBytes: Int64

    public init(receivedBytes: Int64, sentBytes: Int64) {
        self.receivedBytes = receivedBytes
        self.sentBytes = sentBytes
    }
}

public struct NetworkCounters: Equatable, Sendable {
    public let interfaces: [String: InterfaceCounters]

    public init(interfaces: [String: InterfaceCounters]) {
        self.interfaces = interfaces
    }

    public static func current() throws -> NetworkCounters {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else {
            throw NetworkCountersError.interfaceListFailed(errno: errno)
        }
        defer { freeifaddrs(list) }

        var interfaces: [String: InterfaceCounters] = [:]
        var cursor = list
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            // Only the link-level entry carries the counters.
            guard entry.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  let raw = entry.pointee.ifa_data else { continue }
            let data = raw.assumingMemoryBound(to: if_data.self).pointee
            guard carriesItsOwnTraffic(type: data.ifi_type, flags: entry.pointee.ifa_flags) else {
                continue
            }
            interfaces[String(cString: entry.pointee.ifa_name)] = InterfaceCounters(
                receivedBytes: UInt64(data.ifi_ibytes),
                sentBytes: UInt64(data.ifi_obytes)
            )
        }
        return NetworkCounters(interfaces: interfaces)
    }

    public func bytesCarried(since earlier: NetworkCounters) -> NetworkVolume {
        var received: Int64 = 0
        var sent: Int64 = 0
        for (name, counters) in interfaces {
            guard let mark = earlier.interfaces[name] else { continue }
            received += Self.advance(from: mark.receivedBytes, to: counters.receivedBytes)
            sent += Self.advance(from: mark.sentBytes, to: counters.sentBytes)
        }
        return NetworkVolume(receivedBytes: received, sentBytes: sent)
    }

    static func carriesItsOwnTraffic(type: UInt8, flags: UInt32) -> Bool {
        if type == UInt8(IFT_LOOP) { return false }
        if type == UInt8(IFT_BRIDGE) { return false }
        if flags & UInt32(IFF_POINTOPOINT) != 0 { return false }
        return true
    }

    private static let counterWidth: UInt64 = 1 << 32

    static func advance(from earlier: UInt64, to current: UInt64) -> Int64 {
        if current >= earlier { return Int64(current - earlier) }
        guard earlier < counterWidth else { return 0 }
        return Int64(counterWidth - earlier + current)
    }
}
