@testable import CleanerKit
import XCTest

final class DockerMemoryTests: XCTestCase {
    private static let gib: Int64 = 1 << 30

    private struct StubTransport: DockerTransport {
        let handler: @Sendable (String) throws -> DockerResponse

        func get(_ path: String) throws -> DockerResponse { try handler(path) }
        func send(_ verb: DockerCall.Verb, _ path: String) throws -> DockerResponse { try handler(path) }
    }

    private static func ok(_ object: Any) throws -> DockerResponse {
        DockerResponse(status: 200, headers: ["api-version": "1.47"], body: try JSONSerialization.data(withJSONObject: object))
    }

    private static let pong = DockerResponse(status: 200, headers: ["api-version": "1.47"], body: Data("OK".utf8))

    private static func container(_ id: String, state: String = "running") -> [String: Any] {
        ["Id": id, "Names": ["/\(id)"], "Image": "postgres", "ImageID": "sha256:1", "State": state,
         "Status": "Up", "Mounts": [], "Labels": [:]]
    }

    private func read(_ handler: @escaping @Sendable (String) throws -> DockerResponse) throws -> DockerMemory {
        let socket = FileManager.default.temporaryDirectory.appendingPathComponent("docker-\(UUID().uuidString).sock")
        return try DockerMemory.read(
            resolver: DockerEndpointResolver(environment: ["DOCKER_HOST": "unix://\(socket.path)"]),
            makeAPI: { _ in DockerAPI(transport: StubTransport(handler: handler)) }
        )
    }

    func testAContainerCountsWhatItUsesLessItsFileCache() throws {
        let body = #"{"memory_stats":{"usage":1500,"stats":{"inactive_file":300}}}"#
        XCTAssertEqual(try JSONDecoder().decode(DockerContainerMemory.self, from: Data(body.utf8)).usedBytes, 1200)

        let cgroupV1 = #"{"memory_stats":{"usage":1500,"stats":{"total_inactive_file":500}}}"#
        XCTAssertEqual(try JSONDecoder().decode(DockerContainerMemory.self, from: Data(cgroupV1.utf8)).usedBytes, 1000)
    }

    func testAContainerThatStoppedMeanwhileUsesNothing() throws {
        let body = #"{"memory_stats":{}}"#
        XCTAssertEqual(try JSONDecoder().decode(DockerContainerMemory.self, from: Data(body.utf8)).usedBytes, 0)
    }

    func testTheReadingAddsUpTheRunningContainersAndTakesTheAllocationFromInfo() throws {
        let memory = try read { path in
            if path.hasSuffix("/_ping") { return Self.pong }
            if path.hasSuffix("/info") { return try Self.ok(["MemTotal": 8 * Self.gib]) }
            if path.hasSuffix("/containers/json") { return try Self.ok([Self.container("a"), Self.container("b")]) }
            if path.contains("/containers/a/stats") {
                return try Self.ok(["memory_stats": ["usage": 3 * Self.gib, "stats": ["inactive_file": Self.gib]]])
            }
            if path.contains("/containers/b/stats") {
                return DockerResponse(status: 404, headers: [:], body: Data(#"{"message":"gone"}"#.utf8))
            }
            XCTFail("unexpected \(path)")
            return try Self.ok([:])
        }

        XCTAssertEqual(memory, DockerMemory(allocatedBytes: 8 * Self.gib, containersUsedBytes: 2 * Self.gib, runningContainers: 2))
    }

    func testAnAllocationFarAboveUseIsAdvisedDownToTwiceTheUse() {
        let memory = DockerMemory(allocatedBytes: 16 * Self.gib, containersUsedBytes: 4 * Self.gib, runningContainers: 5)
        XCTAssertEqual(memory.advice(heldBytes: nil), [.lowerLimit(toGigabytes: 8)])
    }

    func testAnAllocationNearItsUseIsLeftAlone() {
        let memory = DockerMemory(allocatedBytes: 8_318_644_224, containersUsedBytes: 2_284_548_096, runningContainers: 11)
        XCTAssertEqual(memory.configuredGigabytes, 8)
        XCTAssertEqual(memory.advice(heldBytes: nil), [])
        XCTAssertEqual(
            DockerMemory(allocatedBytes: 8 * Self.gib, containersUsedBytes: 3 * Self.gib, runningContainers: 11).advice(heldBytes: nil),
            []
        )
    }

    func testTheLimitAdviceNeverGoesBelowFourGigabytes() {
        let memory = DockerMemory(allocatedBytes: 12 * Self.gib, containersUsedBytes: Self.gib / 2, runningContainers: 1)
        XCTAssertEqual(memory.advice(heldBytes: nil), [.lowerLimit(toGigabytes: 4)])
    }

    func testAVirtualMachineHoldingFarMoreThanItsContainersIsAdvisedARestart() {
        let memory = DockerMemory(allocatedBytes: 8 * Self.gib, containersUsedBytes: 3 * Self.gib, runningContainers: 11)
        XCTAssertEqual(memory.advice(heldBytes: 9 * Self.gib), [.restart(excessBytes: 6 * Self.gib)])
        XCTAssertEqual(memory.advice(heldBytes: 4 * Self.gib), [], "a gigabyte over is the machine's own overhead")
    }
}
