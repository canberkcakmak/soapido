import CleanerKit
import Foundation

protocol TrafficSource: AnyObject, Sendable {
    func start()
    func stop()
}

extension TrafficMonitor: TrafficSource {}

@MainActor
@Observable
final class NetworkModel {
    typealias MakeSource = (
        _ onSample: @escaping @Sendable ([ProcessTraffic], Date) -> Void,
        _ onFailure: @escaping @Sendable (Error) -> Void
    ) -> any TrafficSource

    struct Destination: Identifiable, Hashable {
        let id: String
        var bytesIn: Int64 = 0
        var bytesOut: Int64 = 0
        var rateIn: Double = 0
        var rateOut: Double = 0
        var connections = 0
        var endpoints: [Endpoint] = []

        var bytes: Int64 { bytesIn + bytesOut }
    }

    struct Endpoint: Identifiable, Hashable {
        let address: String
        let port: UInt16
        var bytesIn: Int64 = 0
        var bytesOut: Int64 = 0
        var connections = 0

        var id: String { "\(address)|\(port)" }
        var bytes: Int64 { bytesIn + bytesOut }
    }

    struct Application: Identifiable {
        let id: String
        let name: String
        let bundlePath: String?
        let aiTool: String?
        let isSystem: Bool
        var bytesIn: Int64 = 0
        var bytesOut: Int64 = 0
        var rateIn: Double = 0
        var rateOut: Double = 0
        var destinations: [Destination] = []

        var aiChip: String? {
            aiTool.map { $0 == name ? L("network.ai") : $0 }
        }

        var openBytes: Int64 { destinations.reduce(0) { $0 + $1.bytes } }
    }

    static let historyLength = 40

    private(set) var applications: [Application] = []
    private(set) var rateIn: Double = 0
    private(set) var rateOut: Double = 0
    private(set) var inHistory: [Double] = []
    private(set) var outHistory: [Double] = []
    private(set) var hasSample = false
    private(set) var failure: String?

    private let makeSource: MakeSource
    private let executablePath: (pid_t) -> String
    private var monitor: (any TrafficSource)?
    private var watchers = 0
    private var owners: NetworkOwners?
    private var previousFlows: [String: (bytesIn: Int64, bytesOut: Int64)] = [:]
    private var previousDate: Date?
    /// Keyed by pid and name, because pids are reused.
    private var identities: [String: Identity] = [:]
    private var ownerNames: [String: String] = [:]
    private var order: [String] = []

    fileprivate struct Identity {
        let id: String
        let name: String
        let bundlePath: String?
        let aiTool: String?
        let isSystem: Bool
    }

    init(
        makeSource: @escaping MakeSource = { TrafficMonitor(onSample: $0, onFailure: $1) },
        executablePath: @escaping (pid_t) -> String = { ProcessList.resolvePath(for: $0) }
    ) {
        self.makeSource = makeSource
        self.executablePath = executablePath
    }

    func startWatching() {
        watchers += 1
        guard monitor == nil else { return }
        failure = nil
        let monitor = makeSource(
            { [weak self] sample, date in
                Task { @MainActor in self?.apply(sample, at: date) }
            },
            { [weak self] error in
                Task { @MainActor in self?.failure = L("network.failed", error.localizedDescription) }
            }
        )
        self.monitor = monitor
        // Readings wait for the owner table; one read without it names every company unknown.
        Task.detached(priority: .userInitiated) { [weak self] in
            let owners = NetworkOwners.loadShipped()
            await self?.adopt(owners, starting: monitor)
        }
    }

    func stopWatching() {
        guard watchers > 0 else { return }
        watchers -= 1
        guard watchers == 0 else { return }
        monitor?.stop()
        monitor = nil
        owners = nil
        ownerNames = [:]
        previousFlows = [:]
        previousDate = nil
        identities = [:]
        order = []
        applications = []
        rateIn = 0
        rateOut = 0
        inHistory = []
        outHistory = []
        hasSample = false
    }

    private func adopt(_ owners: NetworkOwners?, starting monitor: any TrafficSource) {
        guard self.monitor === monitor else { return }
        self.owners = owners
        monitor.start()
    }

    private typealias FlowTotals = [String: (bytesIn: Int64, bytesOut: Int64)]

    private func apply(_ sample: [ProcessTraffic], at date: Date) {
        guard monitor != nil else { return }
        let elapsed = previousDate.map { date.timeIntervalSince($0) }
        var grouped: [String: Application] = [:]
        var flowTotals: FlowTotals = [:]

        for process in sample where process.bytesIn > 0 || process.bytesOut > 0 {
            let identity = identity(of: process)
            var application = grouped[identity.id] ?? Application(identity)
            add(process, to: &application, elapsed: elapsed, recording: &flowTotals)
            grouped[identity.id] = application
        }

        previousFlows = flowTotals
        previousDate = date
        let addresses = Set(sample.flatMap { $0.flows.map(\.remoteAddress) })
        ownerNames = ownerNames.filter { addresses.contains($0.key) }
        let live = Set(sample.map(Self.identityKey))
        identities = identities.filter { live.contains($0.key) }
        applications = keepingOrder(of: grouped)
        // The first reading has totals but no rates.
        guard let elapsed, elapsed > 0 else { return }
        updateTotals()
        hasSample = true
    }

    private func add(
        _ process: ProcessTraffic,
        to application: inout Application,
        elapsed: TimeInterval?,
        recording totals: inout FlowTotals
    ) {
        application.bytesIn += process.bytesIn
        application.bytesOut += process.bytesOut
        for flow in process.flows {
            let key = "\(process.pid)|\(flow.localPort)|\(flow.remoteAddress)|\(flow.remotePort)"
            totals[key] = (flow.bytesIn, flow.bytesOut)
            add(flow, key: key, to: &application, elapsed: elapsed)
        }
        application.rateIn = application.destinations.reduce(0) { $0 + $1.rateIn }
        application.rateOut = application.destinations.reduce(0) { $0 + $1.rateOut }
    }

    private func add(_ flow: TrafficFlow, key: String, to application: inout Application, elapsed: TimeInterval?) {
        let company = ownerName(of: flow.remoteAddress)
        let index = application.destinations.firstIndex { $0.id == company } ?? {
            application.destinations.append(Destination(id: company))
            return application.destinations.count - 1
        }()
        application.destinations[index].bytesIn += flow.bytesIn
        application.destinations[index].bytesOut += flow.bytesOut
        application.destinations[index].connections += 1
        add(flow, to: &application.destinations[index])
        guard let elapsed else { return }
        let before = previousFlows[key] ?? (0, 0)
        application.destinations[index].rateIn += Self.rate(from: before.bytesIn, to: flow.bytesIn, over: elapsed)
        application.destinations[index].rateOut += Self.rate(from: before.bytesOut, to: flow.bytesOut, over: elapsed)
    }

    private func add(_ flow: TrafficFlow, to destination: inout Destination) {
        let index = destination.endpoints.firstIndex {
            $0.address == flow.remoteAddress && $0.port == flow.remotePort
        } ?? {
            destination.endpoints.append(Endpoint(address: flow.remoteAddress, port: flow.remotePort))
            return destination.endpoints.count - 1
        }()
        destination.endpoints[index].bytesIn += flow.bytesIn
        destination.endpoints[index].bytesOut += flow.bytesOut
        destination.endpoints[index].connections += 1
    }

    private func keepingOrder(of grouped: [String: Application]) -> [Application] {
        let newcomers = grouped.values
            .filter { !order.contains($0.id) }
            .sorted { $0.bytesIn + $0.bytesOut > $1.bytesIn + $1.bytesOut }
            .map(\.id)
        order = order.filter { grouped[$0] != nil } + newcomers
        return order.compactMap { id in
            guard var application = grouped[id] else { return nil }
            application.destinations.sort { $0.bytes > $1.bytes }
            for index in application.destinations.indices {
                application.destinations[index].endpoints.sort { $0.bytes > $1.bytes }
            }
            return application
        }
    }

    private func updateTotals() {
        let measuredIn = applications.reduce(0) { $0 + $1.rateIn }
        let measuredOut = applications.reduce(0) { $0 + $1.rateOut }
        rateIn = inHistory.isEmpty ? measuredIn : rateIn + (measuredIn - rateIn) * Self.easing
        rateOut = outHistory.isEmpty ? measuredOut : rateOut + (measuredOut - rateOut) * Self.easing
        inHistory = Array((inHistory + [rateIn]).suffix(Self.historyLength))
        outHistory = Array((outHistory + [rateOut]).suffix(Self.historyLength))
    }

    private static let easing = 0.4

    private static func rate(from before: Int64, to after: Int64, over seconds: TimeInterval) -> Double {
        guard seconds > 0 else { return 0 }
        return Double(max(after - before, 0)) / seconds
    }

    private func ownerName(of address: String) -> String {
        if let known = ownerNames[address] { return known }
        guard let owners else { return L("network.owner.unknown") }
        let name: String
        switch owners.owner(of: address) {
        case .organization(let asn, let registered): name = NetworkOwners.displayName(asn: asn, registered: registered)
        case .localNetwork: name = L("network.owner.local")
        case .unknown: name = L("network.owner.unknown")
        }
        ownerNames[address] = name
        return name
    }

    private func identity(of process: ProcessTraffic) -> Identity {
        let key = Self.identityKey(process)
        if let known = identities[key] { return known }
        let path = executablePath(process.pid)
        let identity: Identity
        if let bundlePath = ExecutablePath.outermostBundle(path) {
            identity = Identity(
                id: bundlePath,
                name: Self.bundleName(at: bundlePath),
                bundlePath: bundlePath.hasSuffix(".app") ? bundlePath : nil,
                aiTool: CodingAgent.title(forExecutable: path),
                isSystem: bundlePath.hasPrefix("/System/")
            )
        } else if ExecutablePath.isAndroidEmulator(path) {
            identity = Identity(
                id: "android", name: L("memory.family.android"), bundlePath: nil, aiTool: nil, isSystem: false
            )
        } else if let tool = CodingAgent.title(forExecutable: path.isEmpty ? process.shortName : path) {
            identity = Identity(id: "tool:" + tool, name: tool, bundlePath: nil, aiTool: tool, isSystem: false)
        } else if ExecutablePath.isSystem(path) {
            identity = Identity(id: "system", name: L("network.app.system"), bundlePath: nil, aiTool: nil, isSystem: true)
        } else {
            let name = path.isEmpty ? process.shortName : (path as NSString).lastPathComponent
            identity = Identity(id: "name:" + name, name: name, bundlePath: nil, aiTool: nil, isSystem: false)
        }
        identities[key] = identity
        return identity
    }

    private static func identityKey(_ process: ProcessTraffic) -> String {
        "\(process.pid)|\(process.shortName)"
    }

    private static func bundleName(at path: String) -> String {
        let info = Bundle(path: path)?.infoDictionary
        if let name = (info?["CFBundleDisplayName"] ?? info?["CFBundleName"]) as? String, !name.isEmpty {
            return name
        }
        return ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}

private extension NetworkModel.Application {
    init(_ identity: NetworkModel.Identity) {
        self.init(
            id: identity.id,
            name: identity.name,
            bundlePath: identity.bundlePath,
            aiTool: identity.aiTool,
            isSystem: identity.isSystem
        )
    }
}
