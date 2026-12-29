import os
import XCTest
@testable import CleanerKit

final class NetworkTrafficTests: XCTestCase {
    private static let owners = NetworkOwners.loadShipped()

    private func owner(_ address: String) throws -> NetworkOwners.Owner {
        try XCTUnwrap(Self.owners, "network-owners.bin ships with the library").owner(of: address)
    }

    func testAnAddressIsNamedAfterWhoeverRunsIt() throws {
        XCTAssertEqual(try owner("160.79.104.10"), .organization(asn: 399_358, registered: "ANTHROPIC"))
        XCTAssertEqual(try owner("17.57.156.39"), .organization(asn: 714, registered: "APPLE-ENGINEERING"))
        XCTAssertEqual(try owner("2001:4860:4860::8888"), .organization(asn: 15_169, registered: "GOOGLE"))
        XCTAssertEqual(try owner("::ffff:160.79.104.10"), .organization(asn: 399_358, registered: "ANTHROPIC"))
    }

    func testThisNetworkIsNotLookedUp() throws {
        for address in [
            "192.168.1.13", "10.0.0.4", "100.101.102.103", "224.0.0.251", "239.255.255.250", "255.255.255.255",
            "fe80::1cc7:c3a8:5a9a:bc95%en0", "fd7c:d8c4:3292:40ce:cc9:8020:22ae:bd98", "ff02::fb",
        ] {
            XCTAssertEqual(try owner(address), .localNetwork, address)
        }
        XCTAssertEqual(try owner("not an address"), .unknown)
    }

    func testARegistryEntryReadsAsTheCompany() {
        XCTAssertEqual(NetworkOwners.displayName(asn: 396_982, registered: "GOOGLE-CLOUD-PLATFORM"), "Google")
        XCTAssertEqual(NetworkOwners.displayName(asn: 8075, registered: "MICROSOFT-CORP-MSN-AS-BLOCK"), "Microsoft")
        XCTAssertEqual(NetworkOwners.displayName(asn: 396_918, registered: "APPLE-BANK-FOR-SAVINGS"), "APPLE-BANK-FOR-SAVINGS")
        XCTAssertEqual(NetworkOwners.displayName(asn: 38_803, registered: "GTELECOM-AS-AP Gtelecom Pty Ltd"), "Gtelecom Pty Ltd")
    }

    func testASampleIsReadIntoProcessesAndTheirConnections() {
        let sample = TrafficSampleParser.parse([
            ",bytes_in,bytes_out,",
            "apsd.371,4344849,732317,",
            "tcp4 192.168.1.13:64883<->17.57.146.22:5223,4344849,732317,",
            "symptomsd.503,0,0,",
            "tcp6 *.52108<->*.*,,,",
            "Microsoft Outlo.689,3846336,2809159,",
            "tcp4 192.168.1.13:65488<->40.99.157.34:443,1394223,1052152,",
            "tcp6 fe80::1822:4b45:14b9:3010%en0.51647<->fe80::1cc7:c3a8:5a9a:bc95%en0.49153,42718,13230,",
            "udp4 *:59204<->*:*,0,10331,",
            "quic6 fe80::f821:50ff:fed7:55e1%awdl0.56197<->fe80::487c:65ff:fefb:85ef%awdl0.5353,120,80,",
        ])

        XCTAssertEqual(sample.map(\.pid), [371, 503, 689])
        XCTAssertEqual(sample[2].shortName, "Microsoft Outlo")
        XCTAssertEqual(sample[2].bytesOut, 2_809_159)
        XCTAssertEqual(sample[0].flows, [
            TrafficFlow(localPort: 64_883, remoteAddress: "17.57.146.22", remotePort: 5223, bytesIn: 4_344_849, bytesOut: 732_317),
        ])
        XCTAssertTrue(sample[1].flows.isEmpty)
        XCTAssertEqual(sample[2].flows.map(\.remoteAddress), [
            "40.99.157.34", "fe80::1cc7:c3a8:5a9a:bc95%en0", "fe80::487c:65ff:fefb:85ef%awdl0",
        ])
        XCTAssertEqual(sample[2].flows[1].remotePort, 49_153)
    }

    func testWhatStaysInsideThisMacIsNotRead() throws {
        let read = expectation(description: "one reading")
        read.assertForOverFulfill = false
        let sample = OSAllocatedUnfairLock<[ProcessTraffic]>(initialState: [])
        let monitor = TrafficMonitor(
            onSample: { processes, _ in
                sample.withLock { $0 = processes }
                read.fulfill()
            },
            onFailure: { XCTFail($0.localizedDescription) }
        )
        monitor.start()
        wait(for: [read], timeout: 60)
        monitor.stop()

        let addresses = sample.withLock { $0 }.flatMap(\.flows).map(\.remoteAddress)
        XCTAssertEqual(addresses.filter { $0.hasPrefix("127.") || $0 == "::1" }, [])
    }

    func testAnApplicationIsKnownAsAnAIToolByItsExecutable() {
        XCTAssertEqual(CodingAgent.title(forExecutable: "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe"), "Claude Code")
        XCTAssertEqual(CodingAgent.title(forExecutable: "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper.app/Contents/MacOS/Cursor Helper"), "Cursor")
        XCTAssertNil(CodingAgent.title(forExecutable: "/Applications/Safari.app/Contents/MacOS/Safari"))
    }

    func testAWellKnownPortIsNamed() {
        XCTAssertEqual(NetworkService.name(forPort: 443), "HTTPS")
        XCTAssertEqual(NetworkService.name(forPort: 53), "DNS")
        XCTAssertEqual(NetworkService.name(forPort: 3480), "STUN")
        XCTAssertNil(NetworkService.name(forPort: 50123))
    }

    func testANativeClaudeInstallIsRecognisedByItsFolder() {
        let process = RunningProcess(
            pid: 1, name: "2.1.9", path: "/Users/x/.local/share/claude/versions/2.1.9",
            footprintBytes: nil, startTime: 0, canSignal: true
        )

        XCTAssertTrue(CodingAgent.claudeCode.isSession(process))
        XCTAssertEqual(CodingAgent.session(of: process), .claudeCode)
        XCTAssertEqual(CodingAgent.title(forExecutable: process.path), "Claude Code")
    }
}
