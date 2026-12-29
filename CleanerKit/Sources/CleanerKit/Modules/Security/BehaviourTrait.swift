import Foundation

public enum BehaviourTrait: String, Sendable, Equatable, CaseIterable {
    case unsigned
    case writableLocation
    case script
    case obfuscatedArguments
    case networkDestination
    case recentlyAppeared
    case noMatchingApplication
    case hiddenDirectory

    public var weight: Int {
        switch self {
        case .unsigned, .obfuscatedArguments: return 3
        case .writableLocation, .networkDestination, .hiddenDirectory: return 2
        case .script, .recentlyAppeared, .noMatchingApplication: return 1
        }
    }

    public var label: String {
        switch self {
        case .unsigned: return L("security.trait.unsigned")
        case .writableLocation: return L("security.trait.writable_location")
        case .script: return L("security.trait.script")
        case .obfuscatedArguments: return L("security.trait.obfuscated_arguments")
        case .networkDestination: return L("security.trait.network_destination")
        case .recentlyAppeared: return L("security.trait.recently_appeared")
        case .noMatchingApplication: return L("security.trait.no_matching_application")
        case .hiddenDirectory: return L("security.trait.hidden_directory")
        }
    }
}

public struct BehaviourAssessment: Sendable, Equatable {
    public let traits: [BehaviourTrait]

    public init(traits: [BehaviourTrait]) {
        self.traits = BehaviourTrait.allCases.filter(traits.contains)
    }

    public var score: Int { traits.reduce(0) { $0 + $1.weight } }

    public static let suspicionThreshold = 6
    public static let traitsRequiredForSuspicion = 3

    public var isSuspicious: Bool {
        traits.count >= Self.traitsRequiredForSuspicion && score >= Self.suspicionThreshold
    }
}

public struct BehaviourAssessor: Sendable {
    private let applicationPaths: [String]
    private let now: Date

    public init(applications: [URL], now: Date) {
        self.applicationPaths = applications.map { PathIdentity.canonical($0) }
        self.now = now
    }

    public func assess(_ record: PersistenceRecord) -> BehaviourAssessment {
        var traits: [BehaviourTrait] = []

        switch record.item.signature {
        case .unsigned, .adHoc, .broken:
            traits.append(.unsigned)
        case .script:
            traits.append(.script)
        case .apple, .identified, .gated, .missing, .unreadable:
            break
        }

        if record.writability.isWritable { traits.append(.writableLocation) }

        let arguments = Array(record.item.job.command.dropFirst())
        if CommandInspection.hidesWhatItSays(arguments) { traits.append(.obfuscatedArguments) }
        if CommandInspection.namesANetworkDestination(arguments) {
            traits.append(.networkDestination)
        }

        if SecurityCatalogue.isRecent(record.item.job.firstSeen, now: now) {
            traits.append(.recentlyAppeared)
        }

        if let program = record.programPath {
            if !isAccountedForByAnApplication(program) { traits.append(.noMatchingApplication) }
            if CommandInspection.isInAHiddenDirectory(program) { traits.append(.hiddenDirectory) }
        }

        return BehaviourAssessment(traits: traits)
    }

    private func isAccountedForByAnApplication(_ program: String) -> Bool {
        let path = PathIdentity.canonical(URL(fileURLWithPath: program))
        return applicationPaths.contains { path.hasPrefix($0 + "/") }
    }
}

public enum CommandInspection {
    private static let decoders = ["base64", "openssl enc", "eval", "xxd -r", "uudecode"]
    private static let pipesIntoAShell = ["| sh", "|sh", "| bash", "|bash", "| zsh", "|zsh"]
    private static let base64Alphabet = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
    private static let blobLength = 24

    public static func hidesWhatItSays(_ arguments: [String]) -> Bool {
        let line = arguments.joined(separator: " ")
        if decoders.contains(where: line.contains) { return true }
        if pipesIntoAShell.contains(where: line.contains) { return true }
        return arguments.contains(where: isAnEncodedBlob)
    }

    static func isAnEncodedBlob(_ argument: String) -> Bool {
        guard argument.count >= blobLength, argument.allSatisfy(base64Alphabet.contains) else {
            return false
        }
        return argument.contains(where: \.isUppercase)
            && argument.contains(where: \.isLowercase)
            && argument.contains(where: \.isNumber)
    }

    public static func namesANetworkDestination(_ arguments: [String]) -> Bool {
        arguments.contains { argument in
            argument.contains("://") || containsAnAddress(argument)
        }
    }

    /// Four numbers under 256, matched as a whole token so version strings are not read as addresses.
    static func containsAnAddress(_ argument: String) -> Bool {
        argument
            .split(whereSeparator: { $0 == "/" || $0 == "=" || $0 == "," || $0 == " " || $0 == ":" })
            .contains { token in
                let octets = token.split(separator: ".", omittingEmptySubsequences: false)
                guard octets.count == 4 else { return false }
                return octets.allSatisfy { octet in
                    !octet.isEmpty && octet.allSatisfy(\.isNumber) && (Int(octet) ?? 256) < 256
                }
            }
    }

    public static func isInAHiddenDirectory(_ program: String) -> Bool {
        URL(fileURLWithPath: program)
            .deletingLastPathComponent()
            .pathComponents
            .contains { $0.count > 1 && $0.hasPrefix(".") }
    }
}
