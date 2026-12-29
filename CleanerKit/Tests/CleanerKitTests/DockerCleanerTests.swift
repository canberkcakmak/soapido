import XCTest
@testable import CleanerKit

final class DockerCleanerTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DockerCleanerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    // MARK: - Live daemon

    private static let anonymousVolume = String(repeating: "b7470769", count: 8)

    private func diskUsage(
        images: [[String: Any]]? = nil,
        containers: [[String: Any]]? = nil,
        volumes: [[String: Any]]? = nil,
        buildCache: [[String: Any]]? = nil
    ) -> [String: Any] {
        [
            "LayersSize": 23_624_161_482,
            "Images": images ?? [
                [
                    "Id": "sha256:built",
                    "RepoTags": ["online-shop-app:latest"],
                    "Size": 1_067_409_400,
                    "SharedSize": 559_640_576,
                    "Containers": 1,
                    "Labels": [
                        "com.docker.compose.project": "online-shop",
                        "com.docker.compose.service": "app",
                    ],
                ],
                [
                    "Id": "sha256:pulled",
                    "RepoTags": ["public.ecr.aws/supabase/postgres:17.6.1.139"],
                    "Size": 1_755_555_415,
                    "SharedSize": 9_310_208,
                    "Containers": 0,
                ],
                [
                    "Id": "sha256:bare",
                    "RepoTags": ["mysql:8", "mysql:8.4"],
                    "Size": 1_100_616_319,
                    "SharedSize": 0,
                    "Containers": 0,
                ],
                [
                    "Id": "sha256:running",
                    "RepoTags": ["mariadb:10.11"],
                    "Size": 432_159_936,
                    "SharedSize": 0,
                    "Containers": 1,
                ],
            ],
            "Containers": containers ?? Self.containers(),
            "Volumes": volumes ?? [
                [
                    "Name": Self.anonymousVolume,
                    "Labels": ["com.docker.volume.anonymous": ""],
                    "Mountpoint": "/var/lib/docker/volumes/\(Self.anonymousVolume)/_data",
                    "UsageData": ["Size": 226_506_733, "RefCount": 0],
                ],
                [
                    "Name": "webshop_dbdata",
                    "Labels": ["com.docker.compose.project": "webshop"],
                    "UsageData": ["Size": 218_322_046, "RefCount": 0],
                ],
                [
                    "Name": "webshop_composer_cache",
                    "UsageData": ["Size": 13_763_170, "RefCount": 0],
                ],
                [
                    "Name": "attached_data",
                    "UsageData": ["Size": 303_171_268, "RefCount": 1],
                ],
            ],
            "BuildCache": buildCache ?? [
                ["ID": "a", "Type": "regular", "Size": 1_965_473_283, "InUse": false, "Shared": true],
                ["ID": "b", "Type": "regular", "Size": 492_482_873, "InUse": false, "Shared": false],
            ],
        ]
    }

    private static func containers(oneshotMounts: [[String: Any]] = []) -> [[String: Any]] {
        [
            [
                "Id": "sha256:oneshot",
                "Names": ["/online-shop-app-1"],
                "Image": "online-shop-app",
                "ImageID": "sha256:built",
                "State": "exited",
                "Status": "Exited (0) 12 hours ago",
                "SizeRw": 12_288,
                "Mounts": oneshotMounts,
            ],
            [
                "Id": "sha256:database",
                "Names": ["/online-shop-db-1"],
                "Image": "mariadb:10.11",
                "ImageID": "sha256:running",
                "State": "running",
                "Status": "Up 4 days (healthy)",
                "SizeRw": 28_672,
                "Mounts": [
                    [
                        "Type": "volume",
                        "Name": "attached_data",
                        "Destination": "/var/lib/mysql",
                    ]
                ],
            ],
        ]
    }

    private static let declarations: [String: [String]] = [
        "sha256:built": [],
        "sha256:pulled": ["/var/lib/postgresql/data"],
        "sha256:bare": ["/var/lib/mysql"],
        "sha256:running": ["/var/lib/mysql"],
    ]

    private struct StubTransport: DockerTransport {
        let handler: @Sendable (String) throws -> DockerResponse

        func get(_ path: String) throws -> DockerResponse { try handler(path) }
        func send(_ verb: DockerCall.Verb, _ path: String) throws -> DockerResponse {
            try handler(path)
        }
    }

    private static func ok(_ object: Any) -> DockerResponse {
        DockerResponse(
            status: 200,
            headers: ["content-type": "application/json"],
            body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        )
    }

    private func transport(
        usage: [String: Any]? = nil,
        declarations: [String: [String]]? = nil,
        pings: Bool = true
    ) -> StubTransport {
        let usageBody = Self.ok(usage ?? diskUsage()).body
        let declared = declarations ?? Self.declarations
        let configurations: [String: Data] = declared.mapValues { destinations in
            let volumes = Dictionary(
                uniqueKeysWithValues: destinations.map { ($0, [String: Any]()) }
            )
            return Self.ok(["Config": ["Volumes": volumes]]).body
        }

        return StubTransport { path in
            if path == "/_ping" {
                guard pings else {
                    throw DockerTransportError.connectionFailed(path: path, errnoValue: ECONNREFUSED)
                }
                return DockerResponse(
                    status: 200,
                    headers: ["api-version": "1.51", "server": "Docker/28.3.2 (linux)"],
                    body: Data("OK".utf8)
                )
            }
            if path.hasSuffix("/system/df") {
                return DockerResponse(status: 200, headers: [:], body: usageBody)
            }
            if path.hasSuffix("/json"),
               let id = Self.imageID(in: path),
               let body = configurations[id] {
                return DockerResponse(status: 200, headers: [:], body: body)
            }
            throw DockerTransportError.refused(status: 404, message: path)
        }
    }

    private static func imageID(in path: String) -> String? {
        let parts = path.split(separator: "/")
        guard parts.count >= 2, parts.last == "json" else { return nil }
        return String(parts[parts.count - 2])
    }

    @discardableResult
    private func makeDiskImage(logicalBytes: UInt64 = 994_662_416_384) throws -> URL {
        let url = home.appendingPathComponent(DockerDiskImageLocator.relativePaths[0])
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: logicalBytes)
        try handle.close()
        return url
    }

    private func makeCleaner(
        transport: StubTransport? = nil,
        applicationURL: URL? = URL(fileURLWithPath: "/Applications/Docker.app")
    ) -> DockerCleaner {
        let stub = transport ?? self.transport()
        return DockerCleaner(
            catalogue: DockerCatalogue(home: home),
            resolver: DockerEndpointResolver(home: home, environment: [:]),
            makeAPI: { _ in DockerAPI(transport: stub) },
            findApplication: { applicationURL }
        )
    }

    private func scan() async -> ScanResult {
        await makeCleaner().scan()
    }

    private func item(_ id: String, in result: ScanResult) throws -> CleanupItem {
        try XCTUnwrap(result.items.first { $0.id == id }, id)
    }

    // MARK: - Availability

    func testTheModuleIsAvailableWhenTheDaemonAnswers() async {
        let availability = await makeCleaner().probe()

        XCTAssertEqual(availability, .available)
    }

    func testADaemonThatIsOffIsReportedWithWhatItIsStillOccupying() async throws {
        let url = try makeDiskImage()
        let allocated = try FileMeasurement.facts(of: url).allocatedBytes

        let availability = await makeCleaner(transport: transport(pings: false)).probe()

        guard case .unavailable(let reason) = availability else {
            return XCTFail("a stopped daemon was not reported as unavailable")
        }
        XCTAssertTrue(
            reason.contains(DockerCatalogue.bytes(allocated)),
            "the reason does not carry the measured size: \(reason)"
        )
    }

    func testAMacWithNoDockerIsNotDescribedAsAStoppedDocker() async {
        let stopped = await makeCleaner(transport: transport(pings: false)).probe()
        let absent = await makeCleaner(
            transport: transport(pings: false),
            applicationURL: nil
        ).probe()

        guard case .unavailable(let stoppedReason) = stopped,
              case .unavailable(let absentReason) = absent
        else { return XCTFail("neither state was reported as unavailable") }
        XCTAssertNotEqual(stoppedReason, absentReason)
    }

    // MARK: - Volumes

    func testAnUnattachedNamedVolumeIsLockedAndCheckedAgainBeforeItGoes() async throws {
        let result = await scan()
        let volume = try item("docker.volume.webshop_dbdata", in: result)

        XCTAssertEqual(volume.risk, .locked)
        XCTAssertEqual(volume.reversibility, .none)
        XCTAssertEqual(volume.unmetPreconditions, [])
        XCTAssertEqual(volume.preconditions.map(\.check), [.dockerVolumeUnattached(name: "webshop_dbdata")])
        XCTAssertEqual(RemovalPlanner.action(for: volume), .run(label: L("plan.action.run.docker")))
        XCTAssertEqual(volume.reclaimableBytes, 218_322_046)
    }

    func testAVolumeWithNoLabelIsNoCheaperThanTheLabelledOneBesideIt() async throws {
        let result = await scan()
        let unlabelled = try item("docker.volume.webshop_composer_cache", in: result)
        let labelled = try item("docker.volume.webshop_dbdata", in: result)

        XCTAssertEqual(unlabelled.risk, labelled.risk)
        XCTAssertEqual(unlabelled.risk, .locked)
        XCTAssertNotNil(unlabelled.warning)
    }

    func testAVolumeAContainerIsHoldingOffersNothing() async throws {
        let result = await scan()
        let volume = try item("docker.volume.attached_data", in: result)

        XCTAssertEqual(volume.risk, .info)
        XCTAssertNotNil(volume.method.notRemovableReason)
        XCTAssertNil(volume.reclaimableBytes)
    }

    func testTheSentenceAboutAnonymousVolumesGoesAwayWhenAnImageCouldNotBeRead() async throws {
        let complete = await scan()
        let partial = await makeCleaner(
            transport: transport(declarations: ["sha256:built": []])
        ).scan()

        let withClaim = try item(Self.orphansID, in: complete)
        let withoutClaim = try item(Self.orphansID, in: partial)

        XCTAssertNotEqual(withClaim.warning, withoutClaim.warning)
        XCTAssertEqual(partial.failures.count, 1)
    }

    // MARK: - Anonymous volumes nothing holds

    private static let orphansID = "docker.volumes.orphaned-anonymous"
    private static let unlabelledOrphan = String(repeating: "c3", count: 32)
    private static let heldByStoppedContainer = String(repeating: "d4", count: 32)
    private static let unmeasured = String(repeating: "e5", count: 32)

    private func orphanUsage() -> [String: Any] {
        let anonymous = ["com.docker.volume.anonymous": ""]
        return diskUsage(
            containers: Self.containers(oneshotMounts: [
                ["Type": "volume", "Name": Self.heldByStoppedContainer, "Destination": "/data"]
            ]),
            volumes: [
                [
                    "Name": Self.anonymousVolume,
                    "Labels": anonymous,
                    "UsageData": ["Size": 226_506_733, "RefCount": 0],
                ],
                [
                    "Name": Self.unlabelledOrphan,
                    "Labels": ["com.docker.compose.project": "online-shop"],
                    "UsageData": ["Size": 52_428_800, "RefCount": 0],
                ],
                [
                    "Name": Self.heldByStoppedContainer,
                    "Labels": anonymous,
                    "UsageData": ["Size": 4_096, "RefCount": 1],
                ],
                [
                    "Name": Self.unmeasured,
                    "Labels": anonymous,
                    "UsageData": ["Size": -1, "RefCount": 0],
                ],
                [
                    "Name": "webshop_dbdata",
                    "Labels": ["com.docker.compose.project": "webshop"],
                    "UsageData": ["Size": 218_322_046, "RefCount": 0],
                ],
                ["Name": "attached_data", "UsageData": ["Size": 303_171_268, "RefCount": 1]],
            ]
        )
    }

    private func orphanScan() async -> ScanResult {
        await makeCleaner(transport: transport(usage: orphanUsage())).scan()
    }

    private func targets(of item: CleanupItem) -> [CallTarget] {
        guard case .calls(let targets) = item.method else {
            XCTFail("\(item.id) does not carry single calls: \(item.method)")
            return []
        }
        return targets
    }

    func testAnonymousVolumesNothingHoldsAreOneLockedRow() async throws {
        let result = await orphanScan()
        let orphans = try item(Self.orphansID, in: result)
        let targets = targets(of: orphans)

        XCTAssertEqual(orphans.title, L("docker.volume.orphans.title", 2))
        XCTAssertTrue(orphans.title.contains("2"), orphans.title)
        XCTAssertEqual(orphans.risk, .locked)
        XCTAssertEqual(orphans.reversibility, .none)
        XCTAssertNotNil(orphans.warning)
        XCTAssertTrue(RemovalPlanner.willExecute(orphans))
        XCTAssertEqual(
            targets.map(\.call),
            [Self.anonymousVolume, Self.unlabelledOrphan].map {
                RemovalCall.docker(DockerCall(
                    verb: .delete,
                    path: "/volumes/\($0)",
                    label: "DELETE /volumes/\($0.prefix(12))"
                ))
            }
        )
        XCTAssertNil(result.items.first { $0.id == "docker.volume.\(Self.anonymousVolume)" })
        XCTAssertNil(result.items.first { $0.id == "docker.volume.\(Self.unlabelledOrphan)" })
    }

    func testTheRowSaysWhichProjectsLabelledAnyOfItsVolumes() async throws {
        let orphans = try item(Self.orphansID, in: await orphanScan())

        XCTAssertTrue(try XCTUnwrap(orphans.warning).contains("online-shop"))
    }

    func testNamedAttachedAndUnmeasuredVolumesKeepTheirOwnRows() async throws {
        let result = await orphanScan()
        let named = try item("docker.volume.webshop_dbdata", in: result)
        let running = try item("docker.volume.attached_data", in: result)
        let stopped = try item("docker.volume.\(Self.heldByStoppedContainer)", in: result)
        let unmeasured = try item("docker.volume.\(Self.unmeasured)", in: result)

        XCTAssertEqual(named.risk, .locked)
        XCTAssertEqual(named.unmetPreconditions, [])
        XCTAssertEqual(named.reclaimableBytes, 218_322_046)
        for held in [running, stopped, unmeasured] {
            XCTAssertEqual(held.risk, .info, held.id)
            XCTAssertNotNil(held.method.notRemovableReason, held.id)
        }
        XCTAssertEqual(unmeasured.method.notRemovableReason, L("docker.volume.reason.unmeasured"))
        XCTAssertNil(unmeasured.reclaimableBytes)
    }

    func testTheRowIsPricedAtTheSumOfItsVolumes() async throws {
        let orphans = try item(Self.orphansID, in: await orphanScan())
        let plan = RemovalPlanner.plan(items: [orphans], selectedIDs: [orphans.id], volumeURL: home)

        XCTAssertEqual(orphans.reclaimableBytes, 226_506_733 + 52_428_800)
        XCTAssertEqual(orphans.logicalBytes, orphans.reclaimableBytes)
        XCTAssertEqual(targets(of: orphans).map(\.estimatedBytes), [226_506_733, 52_428_800])
        XCTAssertEqual(plan.estimatedBytes.bytes, 226_506_733 + 52_428_800)
        XCTAssertTrue(plan.requiresTypedConfirmation)
        XCTAssertEqual(plan.pathCount, 2)
    }

    func testThereIsNoRowForAnonymousVolumesWhenNoneIsFree() async throws {
        let held = await makeCleaner(transport: transport(usage: diskUsage(volumes: [
            ["Name": "webshop_dbdata", "UsageData": ["Size": 218_322_046, "RefCount": 0]],
            ["Name": "attached_data", "UsageData": ["Size": 303_171_268, "RefCount": 1]],
        ]))).scan()
        let empty = await makeCleaner(transport: transport(usage: diskUsage(volumes: []))).scan()

        XCTAssertNil(held.items.first { $0.id == Self.orphansID })
        XCTAssertNil(empty.items.first { $0.id == Self.orphansID })
        XCTAssertNotNil(empty.items.first { $0.id == "docker.volumes.none" })
    }

    // MARK: - Removing them

    private final class DaemonAtRemoval: DockerTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [String] = []
        private let mounted: Set<String>
        private let refused: Set<String>
        private let answers: Bool

        init(mounted: Set<String> = [], refused: Set<String> = [], answers: Bool = true) {
            self.mounted = mounted
            self.refused = refused
            self.answers = answers
        }

        var sent: [String] { lock.withLock { recorded } }

        func get(_ path: String) throws -> DockerResponse {
            guard answers else {
                throw DockerTransportError.connectionFailed(path: path, errnoValue: ECONNREFUSED)
            }
            guard let volume = Self.volume(queriedIn: path) else {
                throw DockerTransportError.refused(status: 400, message: path)
            }
            let containers: [[String: Any]] = mounted.contains(volume)
                ? [["Id": "sha256:newcomer", "Names": ["/newcomer"], "State": "created"]]
                : []
            return DockerCleanerTests.ok(containers)
        }

        func send(_ verb: DockerCall.Verb, _ path: String) throws -> DockerResponse {
            lock.withLock { recorded.append("\(verb.rawValue) \(path)") }
            if refused.contains(where: { path == "/volumes/\($0)" }) {
                return DockerResponse(
                    status: 409,
                    headers: [:],
                    body: Data(#"{"message":"volume is in use"}"#.utf8)
                )
            }
            return DockerResponse(status: 204, headers: [:], body: Data())
        }

        private static func volume(queriedIn path: String) -> String? {
            guard let components = URLComponents(string: "http://docker\(path)"),
                  components.path == "/containers/json",
                  components.queryItems?.first(where: { $0.name == "all" })?.value == "1",
                  let filters = components.queryItems?.first(where: { $0.name == "filters" })?.value,
                  let decoded = try? JSONDecoder().decode([String: [String]].self, from: Data(filters.utf8)),
                  let names = decoded["volume"], names.count == 1
            else { return nil }
            return names[0]
        }
    }

    private func removeOrphans(through daemon: DaemonAtRemoval) async throws -> (RemovalRunResult, [RemovalRecord]) {
        try await remove(Self.orphansID, through: daemon)
    }

    private func remove(
        _ id: String,
        through daemon: DaemonAtRemoval
    ) async throws -> (RemovalRunResult, [RemovalRecord]) {
        let row = try item(id, in: await orphanScan())
        let log = RemovalLog(directory: home.appendingPathComponent("log"))
        let result = RemovalRunner(
            log: log,
            calls: RemovalCallRunner(resolveDocker: { daemon })
        ).run(plan: RemovalPlanner.plan(items: [row], selectedIDs: [row.id], volumeURL: home))
        return (result, log.history().flatMap(\.records))
    }

    func testANamedVolumeGoesOnlyWhileNothingMountsIt() async throws {
        let free = DaemonAtRemoval()
        let (removed, records) = try await remove("docker.volume.webshop_dbdata", through: free)
        XCTAssertEqual(free.sent, ["DELETE /volumes/webshop_dbdata"])
        XCTAssertEqual(removed.removedCount, 1)
        XCTAssertEqual(records.map(\.allocatedBytes), [218_322_046])

        let taken = DaemonAtRemoval(mounted: ["webshop_dbdata"])
        let (skipped, _) = try await remove("docker.volume.webshop_dbdata", through: taken)
        XCTAssertEqual(taken.sent, [])
        XCTAssertEqual(skipped.skippedCount, 1)
    }

    func testEachVolumeIsDeletedOnItsOwnAndLoggedWithItsOwnSize() async throws {
        let daemon = DaemonAtRemoval()

        let (result, records) = try await removeOrphans(through: daemon)

        XCTAssertEqual(daemon.sent, [
            "DELETE /volumes/\(Self.anonymousVolume)",
            "DELETE /volumes/\(Self.unlabelledOrphan)",
        ])
        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.removedCount, 2)
        XCTAssertEqual(records.map(\.allocatedBytes).sorted(), [52_428_800, 226_506_733])
        XCTAssertEqual(
            Set(records.map(\.path)),
            Set([Self.anonymousVolume, Self.unlabelledOrphan].map {
                L("docker.volume.anonymous.title", String($0.prefix(12)))
            })
        )
    }

    func testAVolumeAttachedSinceTheScanIsSkippedAndTheOthersGo() async throws {
        let daemon = DaemonAtRemoval(mounted: [Self.unlabelledOrphan])

        let (result, records) = try await removeOrphans(through: daemon)

        XCTAssertEqual(daemon.sent, ["DELETE /volumes/\(Self.anonymousVolume)"])
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertEqual(records.map(\.allocatedBytes), [226_506_733])
    }

    func testNothingIsDeletedWhenTheDaemonCannotBeAskedFirst() async throws {
        let daemon = DaemonAtRemoval(answers: false)

        let (result, records) = try await removeOrphans(through: daemon)

        XCTAssertEqual(daemon.sent, [])
        XCTAssertEqual(result.skippedCount, 2)
        XCTAssertEqual(records, [])
    }

    func testARefusalCostsOnlyTheVolumeItWasAbout() async throws {
        let daemon = DaemonAtRemoval(refused: [Self.anonymousVolume])

        let (result, records) = try await removeOrphans(through: daemon)

        XCTAssertEqual(result.failedCount, 1)
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(records.map(\.allocatedBytes), [52_428_800])
        let failure = try XCTUnwrap(result.items.first?.attempts.compactMap { attempt -> String? in
            guard case .failed(let reason) = attempt.outcome else { return nil }
            return reason
        }.first)
        XCTAssertTrue(failure.contains("volume is in use"), failure)
    }

    // MARK: - Images

    func testAnImageBuiltHereCostsMoreThanOneThatCanBeDownloadedAgain() async throws {
        let result = await scan()

        XCTAssertEqual(try item("docker.image.sha256-built", in: result).risk, .locked)
        XCTAssertEqual(try item("docker.image.sha256-pulled", in: result).risk, .off)
    }

    func testAnImageWhoseNameSaysNothingIsTreatedAsIfItCouldNotBeDownloadedAgain() async throws {
        let image = try item("docker.image.sha256-bare", in: await scan())

        XCTAssertEqual(image.risk, .locked)
        XCTAssertEqual(image.evidence, .weak)
    }

    func testTwoTagsOnOneImageAreOneRow() async throws {
        let result = await scan()
        let rows = result.items.filter { $0.groupID == DockerGroup.images }

        XCTAssertEqual(rows.filter { $0.id.contains("sha256-bare") }.count, 1)
        XCTAssertTrue(
            try XCTUnwrap(rows.first { $0.id == "docker.image.sha256-bare" }?.warning)
                .contains("mysql:8.4")
        )
    }

    func testAnImageARunningContainerIsOnIsNotOffered() async throws {
        let image = try item("docker.image.sha256-running", in: await scan())

        XCTAssertEqual(image.risk, .info)
        XCTAssertNil(image.reclaimableBytes)
    }

    func testAnImageIsPricedAtWhatItAloneHolds() async throws {
        let image = try item("docker.image.sha256-built", in: await scan())

        XCTAssertEqual(image.logicalBytes, 1_067_409_400)
        XCTAssertEqual(image.reclaimableBytes, 507_768_824)
    }

    func testTheContainerHoldingAnImageSaysSoAndTheOthersDoNot() async throws {
        let result = await scan()
        let holder = try item("docker.container.sha256-oneshot", in: result)
        let running = try item("docker.container.sha256-database", in: result)

        XCTAssertEqual(holder.risk, .off)
        XCTAssertEqual(holder.reclaimableBytes, 12_288)
        XCTAssertEqual(running.risk, .info)
        XCTAssertNotEqual(holder.warning, running.warning)
    }

    // MARK: - Build cache

    func testTheBuildCacheIsPricedAtWhatIsNotSharedWithImageLayers() async throws {
        let cache = try item("docker.build-cache", in: await scan())

        XCTAssertEqual(cache.logicalBytes, 2_457_956_156)
        XCTAssertEqual(cache.reclaimableBytes, 492_482_873)
        XCTAssertEqual(cache.risk, .off)
        XCTAssertNotNil(cache.warning)
    }

    func testARecordABuildIsUsingIsNotPartOfWhatAPruneWouldFree() async throws {
        let busy = transport(
            usage: diskUsage(buildCache: [
                ["ID": "a", "Type": "regular", "Size": 400, "InUse": false, "Shared": false],
                ["ID": "b", "Type": "regular", "Size": 600, "InUse": true, "Shared": false],
            ])
        )

        let cache = try item("docker.build-cache", in: await makeCleaner(transport: busy).scan())

        XCTAssertEqual(cache.logicalBytes, 1_000)
        XCTAssertEqual(cache.reclaimableBytes, 400)
    }

    // MARK: - The disk image

    func testTheDiskImageIsStattedAndNeverPresentedAsAGain() async throws {
        let url = try makeDiskImage()
        let facts = try FileMeasurement.facts(of: url)

        let row = try item("docker.disk-image", in: await scan())

        XCTAssertEqual(row.risk, .info)
        XCTAssertEqual(row.logicalBytes, facts.logicalBytes)
        XCTAssertNil(row.reclaimableBytes)
        XCTAssertLessThan(facts.allocatedBytes, facts.logicalBytes)
        XCTAssertEqual(row.path, url)
    }

    func testAMissingDiskImageIsARowRatherThanASilence() async throws {
        let row = try item("docker.disk-image", in: await scan())

        XCTAssertEqual(row.risk, .info)
        XCTAssertNotNil(row.warning)
    }

    // MARK: - Module total

    func testADaemonThatWillNotAnswerLeavesAFailureRatherThanAnEmptyList() async throws {
        try makeDiskImage()
        let refusing = StubTransport { path in
            if path == "/_ping" {
                return DockerResponse(status: 200, headers: ["api-version": "1.51"], body: Data())
            }
            throw DockerTransportError.refused(status: 500, message: "boom")
        }

        let result = await makeCleaner(transport: refusing).scan()

        XCTAssertEqual(result.failures.count, 1)
        XCTAssertFalse(result.items.isEmpty)
        XCTAssertNotNil(result.items.first { $0.id == "docker.disk-image" })
    }

    func testADaemonWithNothingInItStillSaysSoUnderEveryHeading() async throws {
        let empty = transport(
            usage: diskUsage(images: [], containers: [], volumes: [], buildCache: []),
            declarations: [:]
        )

        let result = await makeCleaner(transport: empty).scan()
        let groups = Set(result.items.compactMap(\.groupID))

        for group in [
            DockerGroup.images, DockerGroup.containers, DockerGroup.volumes, DockerGroup.buildCache,
        ] {
            XCTAssertTrue(groups.contains(group), group)
        }
    }

    func testEveryRemovableRowIsRemovedThroughTheDaemonAndNoneThroughAPath() async {
        let result = await scan()

        XCTAssertFalse(result.items.isEmpty)
        for item in result.items {
            switch item.method {
            case .docker:
                XCTAssertTrue(item.risk.isSelectable, item.id)
                XCTAssertNil(item.path, item.id)
            case .calls(let targets):
                XCTAssertTrue(item.risk.isSelectable, item.id)
                XCTAssertNil(item.path, item.id)
                for target in targets {
                    guard case .docker = target.call else {
                        return XCTFail("\(item.id) carries a call that does not go to Docker")
                    }
                }
            case .notRemovable:
                XCTAssertFalse(RemovalPlanner.willExecute(item), item.id)
            default:
                XCTFail("\(item.id) carries a method this module must not use")
            }
        }
        XCTAssertTrue(result.items.contains { RemovalPlanner.willExecute($0) })
    }

    func testEverySelectableRowCarriesItsWarning() async {
        let result = await scan()

        for item in result.items where item.risk.requiresWarning {
            XCTAssertNotNil(item.warning, item.id)
        }
    }

    func testNoRowPromisesMoreThanItHolds() async {
        let result = await scan()

        for item in result.items {
            guard let reclaimable = item.reclaimableBytes else { continue }
            XCTAssertLessThanOrEqual(reclaimable, item.logicalBytes, item.id)
            XCTAssertEqual(item.dimension, .disk, item.id)
        }
    }

    func testEveryHeadingTheModuleProducesHasATitle() async {
        let result = await scan()

        for group in Set(result.items.compactMap(\.groupID)) {
            XCTAssertNotEqual(CleanupGroups.title(for: group), group)
        }
    }

    func testTheHeadingsNamedInAdvanceAreTheOnesThatCanCarryAnAction() async {
        let cleaner = makeCleaner()
        let result = await cleaner.scan()
        let actionable = Set(
            result.items.filter { $0.risk.isSelectable }.compactMap(\.groupID)
        )

        XCTAssertEqual(Set(cleaner.plannedGroupIDs), actionable)
    }
}
