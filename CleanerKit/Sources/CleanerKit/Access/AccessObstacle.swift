import Foundation

public struct AccessObstacle: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable {
        case privacyControl
        case systemProtected
        case ownership
        case unknown
    }

    public let url: URL
    public let root: URL?
    public let kind: Kind
    public let errnoValue: Int32?

    public var id: String { url.path }

    public init(url: URL, root: URL?, kind: Kind, errnoValue: Int32?) {
        self.url = url
        self.root = root
        self.kind = kind
        self.errnoValue = errnoValue
    }
}
