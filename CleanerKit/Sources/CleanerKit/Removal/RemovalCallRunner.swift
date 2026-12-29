import Foundation

public struct RemovalCallRunner: Sendable {
    private let commands: any CommandRunning
    private let resolveDocker: @Sendable () throws -> any DockerTransport

    public init(
        commands: any CommandRunning = CommandRunner(),
        resolveDocker: @escaping @Sendable () throws -> any DockerTransport = {
            DockerSocketTransport(
                socketPath: try DockerEndpointResolver().resolve().socketPath
            )
        }
    ) {
        self.commands = commands
        self.resolveDocker = resolveDocker
    }

    public func perform(_ call: RemovalCall) throws {
        switch call {
        case .command(let command):
            let output = try commands.run(
                executable: command.executable,
                arguments: command.arguments
            )
            guard output.succeeded else {
                throw CommandError.failed(
                    executable: command.executable.path,
                    exitCode: output.exitCode,
                    standardError: output.standardError
                )
            }

        case .docker(let call):
            let response = try resolveDocker().send(call.verb, call.path)
            guard response.isSuccessful else {
                throw DockerTransportError.refused(
                    status: response.status,
                    message: Self.message(from: response)
                )
            }
        }
    }

    public func isUnattached(volume name: String) -> Bool {
        do {
            return try DockerAPI(transport: resolveDocker()).containers(mountingVolume: name).isEmpty
        } catch {
            CleanerLog.removal.error(
                "volume attachment check failed for \(name, privacy: .private): \(error.localizedDescription, privacy: .private)"
            )
            return false
        }
    }

    private static func message(from response: DockerResponse) -> String {
        struct Refusal: Decodable { let message: String }
        guard let refusal = try? JSONDecoder().decode(Refusal.self, from: response.body),
              !refusal.message.isEmpty
        else { return String(response.status) }
        return refusal.message
    }
}
