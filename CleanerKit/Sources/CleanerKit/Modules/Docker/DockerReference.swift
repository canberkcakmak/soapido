import Foundation

public struct DockerReference: Sendable, Equatable {
    public let text: String
    public let registryHost: String?
    public let repository: String
    public let tag: String?

    public static let untagged = "<none>:<none>"

    public var namesARegistry: Bool { registryHost != nil }
    public var isUntagged: Bool { text == Self.untagged || repository == "<none>" }

    public var shortName: String {
        repository.split(separator: "/").last.map(String.init) ?? repository
    }

    public static func parse(_ text: String) -> DockerReference {
        var remainder = Substring(text)
        var host: String?

        if let slash = remainder.firstIndex(of: "/") {
            let head = remainder[remainder.startIndex..<slash]
            // Docker's own rule: the first component is a registry if it has a dot or a port, or is
            // localhost.
            if head.contains(".") || head.contains(":") || head == "localhost" {
                host = String(head)
                remainder = remainder[remainder.index(after: slash)...]
            }
        }

        var tag: String?
        if let colon = remainder.lastIndex(of: ":"),
           !remainder[remainder.index(after: colon)...].contains("/") {
            tag = String(remainder[remainder.index(after: colon)...])
            remainder = remainder[remainder.startIndex..<colon]
        }

        return DockerReference(
            text: text,
            registryHost: host,
            repository: String(remainder),
            tag: tag
        )
    }

    public init(text: String, registryHost: String?, repository: String, tag: String?) {
        self.text = text
        self.registryHost = registryHost
        self.repository = repository
        self.tag = tag
    }
}
