import XCTest
@testable import CleanerKit

final class DockerTransportTests: XCTestCase {
    private func response(_ text: String) throws -> DockerResponse {
        try DockerHTTPResponseParser.parse(Data(text.utf8))
    }

    func testAChunkedBodyIsPutBackTogether() throws {
        let parsed = try response(
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\n\r\n"
                + "5\r\n{\"a\":\r\n2\r\n1}\r\n0\r\n\r\n"
        )

        XCTAssertEqual(parsed.status, 200)
        XCTAssertEqual(String(decoding: parsed.body, as: UTF8.self), "{\"a\":1}")
    }

    func testAChunkExtensionAfterTheLengthIsIgnored() throws {
        let parsed = try response(
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3;name=value\r\nabc\r\n0\r\n\r\n"
        )

        XCTAssertEqual(String(decoding: parsed.body, as: UTF8.self), "abc")
    }

    func testABodyWithALengthStopsAtThatLength() throws {
        let parsed = try response("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nOK and then some")

        XCTAssertEqual(String(decoding: parsed.body, as: UTF8.self), "OK")
    }

    func testHeadersAreReadWhateverTheirCase() throws {
        let parsed = try response("HTTP/1.1 200 OK\r\nApi-Version: 1.51\r\nContent-Length: 2\r\n\r\nOK")

        XCTAssertEqual(parsed.header("api-version"), "1.51")
        XCTAssertEqual(parsed.header("API-VERSION"), "1.51")
    }

    func testARefusalKeepsItsStatus() throws {
        let parsed = try response(
            "HTTP/1.1 404 Not Found\r\nContent-Length: 2\r\n\r\n{}"
        )

        XCTAssertFalse(parsed.isSuccessful)
        XCTAssertEqual(parsed.status, 404)
    }

    func testAResponseThatNeverFinishedItsHeaderIsAnError() {
        XCTAssertThrowsError(try response("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n")) { error in
            XCTAssertEqual(error as? DockerTransportError, .malformedResponse(.noHeaderEnd))
        }
    }

    func testAChunkLengthThatIsNotHexadecimalIsAnError() {
        XCTAssertThrowsError(
            try response("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\nab\r\n0\r\n\r\n")
        ) { error in
            XCTAssertEqual(error as? DockerTransportError, .malformedResponse(.chunkLength))
        }
    }

    func testAChunkThatPromisesMoreThanItDeliversIsAnError() {
        XCTAssertThrowsError(
            try response("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n20\r\nab\r\n")
        ) { error in
            XCTAssertEqual(error as? DockerTransportError, .malformedResponse(.chunkTruncated))
        }
    }
}

final class DockerEndpointResolverTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DockerEndpointTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func writeConfig(currentContext: String) throws {
        let url = home.appendingPathComponent(".docker/config.json")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("{\"currentContext\": \"\(currentContext)\"}".utf8).write(to: url)
    }

    private func writeContext(name: String, host: String, folder: String = "0f1e2d") throws {
        let directory = home.appendingPathComponent(".docker/contexts/meta/\(folder)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let meta = """
        {"Name":"\(name)","Endpoints":{"docker":{"Host":"\(host)","SkipTLSVerify":false}}}
        """
        try Data(meta.utf8).write(to: directory.appendingPathComponent("meta.json"))
    }

    private func resolve(_ environment: [String: String] = [:]) throws -> DockerEndpoint {
        try DockerEndpointResolver(home: home, environment: environment).resolve()
    }

    func testTheActiveContextSuppliesTheSocketPath() throws {
        try writeConfig(currentContext: "desktop-linux")
        try writeContext(name: "other", host: "unix:///wrong.sock", folder: "aaa")
        try writeContext(name: "desktop-linux", host: "unix:///right.sock", folder: "bbb")

        let endpoint = try resolve()

        XCTAssertEqual(endpoint.socketPath, "/right.sock")
        XCTAssertEqual(endpoint.source, .context("desktop-linux"))
    }

    func testTheEnvironmentOutranksTheContext() throws {
        try writeConfig(currentContext: "desktop-linux")
        try writeContext(name: "desktop-linux", host: "unix:///context.sock")

        let endpoint = try resolve(["DOCKER_HOST": "unix:///environment.sock"])

        XCTAssertEqual(endpoint.socketPath, "/environment.sock")
        XCTAssertEqual(endpoint.source, .environment)
    }

    func testADaemonOnAnotherMachineIsRefusedRatherThanReplacedWithTheLocalOne() throws {
        XCTAssertThrowsError(try resolve(["DOCKER_HOST": "tcp://10.0.0.2:2375"])) { error in
            XCTAssertEqual(
                error as? DockerEndpointError,
                .unsupportedHost("tcp://10.0.0.2:2375")
            )
        }
    }

    func testAContextNamedInTheConfigButDescribedNowhereFallsBackToTheUsualPath() throws {
        try writeConfig(currentContext: "missing")

        let endpoint = try resolve()

        XCTAssertEqual(endpoint.socketPath, DockerEndpointResolver.conventionalSocketPath)
        XCTAssertEqual(endpoint.source, .conventional)
    }

    func testWithNoConfigAtAllTheUsualPathIsUsed() throws {
        let endpoint = try resolve()

        XCTAssertEqual(endpoint.socketPath, DockerEndpointResolver.conventionalSocketPath)
        XCTAssertEqual(endpoint.source, .conventional)
    }
}
