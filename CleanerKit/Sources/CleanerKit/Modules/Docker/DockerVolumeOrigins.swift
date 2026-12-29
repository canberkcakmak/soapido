import Foundation

public struct DockerVolumeOrigins: Sendable, Equatable {
    public let declaringImageCount: Int
    public let databaseImageCount: Int
    public let engines: [DockerStoredData]
    public let isComplete: Bool

    public var everyDeclarationIsADatabase: Bool {
        isComplete && declaringImageCount > 0 && databaseImageCount == declaringImageCount
    }

    public var engineNames: String {
        engines.map(\.label).joined(separator: " · ")
    }

    public static let none = DockerVolumeOrigins(
        declaringImageCount: 0,
        databaseImageCount: 0,
        engines: [],
        isComplete: false
    )

    public init(
        declaringImageCount: Int,
        databaseImageCount: Int,
        engines: [DockerStoredData],
        isComplete: Bool
    ) {
        self.declaringImageCount = declaringImageCount
        self.databaseImageCount = databaseImageCount
        self.engines = engines
        self.isComplete = isComplete
    }

    public static func measure(
        declarations: [[String]],
        isComplete: Bool = true
    ) -> DockerVolumeOrigins {
        var declaring = 0
        var databases = 0
        var engines: [DockerStoredData] = []

        for destinations in declarations where !destinations.isEmpty {
            declaring += 1
            let contents = destinations.map(DockerStoredData.atDestination)
            guard contents.allSatisfy(\.isDatabase) else { continue }
            databases += 1
            for engine in contents where !engines.contains(engine) { engines.append(engine) }
        }
        return DockerVolumeOrigins(
            declaringImageCount: declaring,
            databaseImageCount: databases,
            engines: engines.sorted { $0.label < $1.label },
            isComplete: isComplete
        )
    }
}
