import Foundation

public struct RemovalCommand: Sendable, Equatable {
    public let executable: URL
    public let arguments: [String]

    public init(executable: URL, arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
    }

    public var label: String {
        ([executable.lastPathComponent] + arguments).joined(separator: " ")
    }
}

public struct DockerCall: Sendable, Equatable {
    public enum Verb: String, Sendable, Equatable {
        case delete = "DELETE"
        case post = "POST"
    }

    public let verb: Verb
    public let path: String
    public let label: String

    public init(verb: Verb, path: String, label: String) {
        self.verb = verb
        self.path = path
        self.label = label
    }
}

public enum RemovalCall: Sendable, Equatable {
    case command(RemovalCommand)
    case docker(DockerCall)

    public var label: String {
        switch self {
        case .command(let command): return command.label
        case .docker(let call): return call.label
        }
    }

    var actionLabel: String {
        switch self {
        case .command: return L("plan.action.run.command")
        case .docker: return L("plan.action.run.docker")
        }
    }
}

public struct CallTarget: Sendable, Equatable {
    public let call: RemovalCall
    public let title: String
    public let estimatedBytes: Int64?
    public let preconditions: [Precondition]

    public init(
        call: RemovalCall,
        title: String,
        estimatedBytes: Int64?,
        preconditions: [Precondition] = []
    ) {
        self.call = call
        self.title = title
        self.estimatedBytes = estimatedBytes
        self.preconditions = preconditions
    }
}
