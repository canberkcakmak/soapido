import Darwin
import Foundation

public struct TrafficFlow: Equatable, Sendable {
    public let localPort: UInt16
    public let remoteAddress: String
    public let remotePort: UInt16
    public let bytesIn: Int64
    public let bytesOut: Int64
}

public struct ProcessTraffic: Equatable, Sendable {
    public let pid: pid_t
    public let shortName: String
    public let bytesIn: Int64
    public let bytesOut: Int64
    public let flows: [TrafficFlow]
}

/// Parses `nettop -x -J bytes_in,bytes_out`: a process line (`name.pid,in,out,`), then one line per socket.
public enum TrafficSampleParser {
    public static let header = ",bytes_in,bytes_out,"

    public static func parse(_ lines: [String]) -> [ProcessTraffic] {
        var processes: [ProcessTraffic] = []
        var current: (pid: pid_t, name: String, bytesIn: Int64, bytesOut: Int64)?
        var flows: [TrafficFlow] = []

        func finish() {
            if let current {
                processes.append(ProcessTraffic(
                    pid: current.pid, shortName: current.name,
                    bytesIn: current.bytesIn, bytesOut: current.bytesOut, flows: flows
                ))
            }
            flows = []
        }

        for line in lines where line != header && !line.isEmpty {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 3 else { continue }
            if let flow = flow(fields) {
                flows.append(flow)
            } else if isSocketLine(fields[0]) {
                continue
            } else if let process = process(fields) {
                finish()
                current = process
            }
        }
        finish()
        return processes
    }

    private static func isSocketLine(_ field: String) -> Bool {
        field.contains("<->")
    }

    private static func process(_ fields: [String]) -> (pid: pid_t, name: String, bytesIn: Int64, bytesOut: Int64)? {
        let label = fields[0]
        guard let dot = label.lastIndex(of: "."), let pid = pid_t(label[label.index(after: dot)...]) else { return nil }
        return (pid, String(label[..<dot]), Int64(fields[1]) ?? 0, Int64(fields[2]) ?? 0)
    }

    private static func flow(_ fields: [String]) -> TrafficFlow? {
        let label = fields[0]
        guard isSocketLine(label), let arrow = label.range(of: "<->") else { return nil }
        let isV6 = label.split(separator: " ").first?.hasSuffix("6") ?? false
        let local = String(label[..<arrow.lowerBound])
        guard let (address, port) = endpoint(String(label[arrow.upperBound...]), isV6: isV6),
              address != "*",
              let bytesIn = Int64(fields[1]), let bytesOut = Int64(fields[2])
        else { return nil }
        return TrafficFlow(
            localPort: endpoint(local, isV6: isV6)?.port ?? 0,
            remoteAddress: address, remotePort: port, bytesIn: bytesIn, bytesOut: bytesOut
        )
    }

    private static func endpoint(_ text: String, isV6: Bool) -> (address: String, port: UInt16)? {
        guard let separator = isV6 ? text.lastIndex(of: ".") : text.lastIndex(of: ":"),
              let port = UInt16(text[text.index(after: separator)...])
        else { return nil }
        return (String(text[..<separator]), port)
    }
}
