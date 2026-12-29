import Foundation

public enum AssessmentState: Sendable, Equatable {
    case enabled
    case disabled
    case unknown(detail: String)
}

public struct ProtectionComponent: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case signatures
        case remediator
        case removalTool
    }

    public let kind: Kind
    public let isInstalled: Bool
    public let version: String?
    public let updatedAt: Date?

    public init(kind: Kind, isInstalled: Bool, version: String?, updatedAt: Date?) {
        self.kind = kind
        self.isInstalled = isInstalled
        self.version = version
        self.updatedAt = updatedAt
    }
}

public struct SystemProtectionReport: Sendable, Equatable {
    public let assessment: AssessmentState
    public let components: [ProtectionComponent]

    public init(assessment: AssessmentState, components: [ProtectionComponent]) {
        self.assessment = assessment
        self.components = components
    }
}

public struct SystemProtectionInventory: Sendable {
    public static let spctlExecutable = URL(fileURLWithPath: "/usr/sbin/spctl")
    static let coreServices = "Library/Apple/System/Library/CoreServices"

    private let runner: any CommandRunning
    private let systemRoot: URL

    public init(
        runner: any CommandRunning = CommandRunner(),
        systemRoot: URL = URL(fileURLWithPath: "/")
    ) {
        self.runner = runner
        self.systemRoot = systemRoot
    }

    public func read() -> SystemProtectionReport {
        SystemProtectionReport(assessment: assessment(), components: components())
    }

    /// There is no public API for this; `spctl --status` is the only way to read it.
    func assessment() -> AssessmentState {
        let output: CommandOutput
        do {
            output = try runner.run(executable: Self.spctlExecutable, arguments: ["--status"])
        } catch {
            return .unknown(detail: error.localizedDescription)
        }
        let text = (String(decoding: output.standardOutput, as: UTF8.self) + output.standardError)
            .lowercased()
        if text.contains("assessments enabled") { return .enabled }
        if text.contains("assessments disabled") { return .disabled }
        return .unknown(
            detail: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? L("security.gatekeeper.no_answer")
                : text.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    func components() -> [ProtectionComponent] {
        [
            component(kind: .signatures, bundle: "XProtect.bundle"),
            component(kind: .remediator, bundle: "XProtect.app"),
            component(kind: .removalTool, bundle: "MRT.app"),
        ]
    }

    private func component(kind: ProtectionComponent.Kind, bundle: String) -> ProtectionComponent {
        let plist = systemRoot
            .appendingPathComponent(Self.coreServices)
            .appendingPathComponent(bundle)
            .appendingPathComponent("Contents/Info.plist")
        guard FileManager.default.fileExists(atPath: plist.path) else {
            return ProtectionComponent(kind: kind, isInstalled: false, version: nil, updatedAt: nil)
        }
        return ProtectionComponent(
            kind: kind,
            isInstalled: true,
            version: Self.version(in: plist),
            updatedAt: FileDates.modificationDate(of: plist)
        )
    }

    static func version(in plist: URL) -> String? {
        guard let data = try? Data(contentsOf: plist),
              let parsed = try? PropertyListSerialization.propertyList(
                  from: data,
                  options: [],
                  format: nil
              ) as? [String: Any]
        else { return nil }
        let version = parsed["CFBundleShortVersionString"] as? String
            ?? parsed["CFBundleVersion"] as? String
        return version.flatMap { $0.isEmpty ? nil : $0 }
    }
}
