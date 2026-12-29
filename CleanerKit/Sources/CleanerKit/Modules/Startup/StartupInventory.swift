import Darwin
import Foundation

public struct StartupItem: Sendable, Equatable {
    public let job: LaunchdJob
    public let kind: StartupKind
    public let switchState: LaunchdSwitchState
    public let registration: LegacyRegistration
    public let signature: ProgramSignature
    public let signedPath: String?

    public init(
        job: LaunchdJob,
        kind: StartupKind,
        switchState: LaunchdSwitchState,
        registration: LegacyRegistration,
        signature: ProgramSignature,
        signedPath: String?
    ) {
        self.job = job
        self.kind = kind
        self.switchState = switchState
        self.registration = registration
        self.signature = signature
        self.signedPath = signedPath
    }

    public var isOn: Bool {
        switch switchState {
        case .disabled: return false
        case .enabled: return true
        case .unrecorded: return !job.isDisabledInPlist
        }
    }

    public var isLeftover: Bool {
        if job.declaresNothing { return true }
        return signature == .missing
    }
}

/// Own type, so `SMAppService.Status` never crosses an actor boundary.
public enum LegacyRegistration: String, Sendable, Equatable {
    case registered
    case unregistered
    case notAJob
    case requiresApproval
    case unknown
}

/// Finds the startup items that live as files.
public struct StartupInventory: Sendable {
    public struct Directory: Sendable {
        public let url: URL
        public let domain: LaunchdDomain

        public init(url: URL, domain: LaunchdDomain) {
            self.url = url
            self.domain = domain
        }
    }

    public struct Unreadable: Sendable, Equatable {
        public let url: URL
        public let failure: LaunchdJob.ParseFailure

        public init(url: URL, failure: LaunchdJob.ParseFailure) {
            self.url = url
            self.failure = failure
        }
    }

    public struct Result: Sendable {
        public let items: [StartupItem]
        public let unreadable: [Unreadable]

        public init(items: [StartupItem], unreadable: [Unreadable]) {
            self.items = items
            self.unreadable = unreadable
        }
    }

    private let directories: [Directory]
    private let disabled: LaunchdDisabledList
    private let registrationOf: @Sendable (URL) -> LegacyRegistration
    private let signatureOf: @Sendable (URL) -> ProgramSignature

    public init(
        directories: [Directory],
        disabled: LaunchdDisabledList,
        registrationOf: @escaping @Sendable (URL) -> LegacyRegistration = LegacyStatus.registration,
        signatureOf: @escaping @Sendable (URL) -> ProgramSignature = ProgramSignatureProbe.signature
    ) {
        self.directories = directories
        self.disabled = disabled
        self.registrationOf = registrationOf
        self.signatureOf = signatureOf
    }

    public static func defaultDirectories(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemRoot: URL = URL(fileURLWithPath: "/")
    ) -> [Directory] {
        [
            Directory(
                url: homeDirectory.appendingPathComponent("Library/LaunchAgents"),
                domain: .gui
            ),
            Directory(url: systemRoot.appendingPathComponent("Library/LaunchAgents"), domain: .gui),
            Directory(
                url: systemRoot.appendingPathComponent("Library/LaunchDaemons"),
                domain: .system
            ),
        ]
    }

    public func scan(reporting: (URL) -> Void = { _ in }) -> Result {
        var items: [StartupItem] = []
        var unreadable: [Unreadable] = []

        for directory in directories {
            let entries = (try? FileManager.default.contentsOfDirectory(
                at: directory.url,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []

            for url in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where url.pathExtension == "plist" {
                reporting(url)
                switch LaunchdJob.read(at: url, domain: directory.domain) {
                case .failure(let failure):
                    unreadable.append(Unreadable(url: url, failure: failure))
                case .success(let job):
                    items.append(item(for: job))
                }
            }
        }
        return Result(items: items, unreadable: unreadable)
    }

    private func item(for job: LaunchdJob) -> StartupItem {
        let subject = ProgramSignatureProbe.subject(of: job.command)
        let isHelper = subject?.contains("/PrivilegedHelperTools/") ?? false
        return StartupItem(
            job: job,
            kind: job.label.map {
                StartupCatalogue.kind(of: $0, domain: job.domain, isHelper: isHelper)
            } ?? .ordinary,
            switchState: job.label.map { disabled.state(of: $0, in: job.domain) } ?? .unrecorded,
            registration: registrationOf(job.url),
            signature: subject.map { signatureOf(URL(fileURLWithPath: $0)) } ?? .missing,
            signedPath: subject
        )
    }
}
