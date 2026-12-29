import XCTest
@testable import CleanerKit

final class DockerReferenceTests: XCTestCase {
    func testAHostWithADotIsARegistry() {
        let reference = DockerReference.parse("public.ecr.aws/supabase/postgres:17.6.1.139")

        XCTAssertEqual(reference.registryHost, "public.ecr.aws")
        XCTAssertEqual(reference.repository, "supabase/postgres")
        XCTAssertEqual(reference.tag, "17.6.1.139")
    }

    func testAHostWithAPortIsARegistry() {
        let reference = DockerReference.parse("localhost:5000/app:v1")

        XCTAssertEqual(reference.registryHost, "localhost:5000")
        XCTAssertEqual(reference.tag, "v1")
    }

    func testAUserNamespaceIsNotARegistry() {
        let reference = DockerReference.parse("imresamu/postgis:17-3.5")

        XCTAssertNil(reference.registryHost)
        XCTAssertEqual(reference.repository, "imresamu/postgis")
    }

    func testABareNameNamesNoRegistry() {
        let reference = DockerReference.parse("webshop-php:latest")

        XCTAssertFalse(reference.namesARegistry)
        XCTAssertEqual(reference.repository, "webshop-php")
        XCTAssertEqual(reference.shortName, "webshop-php")
    }

    func testTheDaemonsPlaceholderIsReadAsUntagged() {
        XCTAssertTrue(DockerReference.parse(DockerReference.untagged).isUntagged)
        XCTAssertFalse(DockerReference.parse("alpine:latest").isUntagged)
    }
}

final class DockerStoredDataTests: XCTestCase {
    func testTheKnownDataDirectoriesAreNamed() {
        XCTAssertEqual(DockerStoredData.atDestination("/var/lib/mysql"), .mysql)
        XCTAssertEqual(DockerStoredData.atDestination("/var/lib/postgresql/data"), .postgresql)
        XCTAssertEqual(DockerStoredData.atDestination("/data/db"), .mongodb)
        XCTAssertTrue(DockerStoredData.atDestination("/var/opt/mssql").isDatabase)
    }

    func testASubdirectoryOfADataDirectoryCounts() {
        XCTAssertEqual(DockerStoredData.atDestination("/var/lib/postgresql/data/pgdata"), .postgresql)
    }

    func testAnUnknownDestinationIsNotDressedUpAsADatabase() {
        let contents = DockerStoredData.atDestination("/root/.composer")

        XCTAssertEqual(contents, .other("/root/.composer"))
        XCTAssertFalse(contents.isDatabase)
    }

    func testATrailingSlashDoesNotHideTheDirectory() {
        XCTAssertEqual(DockerStoredData.atDestination("/var/lib/mysql/"), .mysql)
    }
}

final class DockerVolumeInventoryTests: XCTestCase {
    private func volume(
        _ name: String,
        labels: [String: String] = [:],
        bytes: Int64? = 1_000,
        referenceCount: Int? = 0
    ) -> DockerVolumeUsage {
        DockerVolumeUsage(
            name: name,
            labels: labels,
            bytes: bytes,
            referenceCount: referenceCount
        )
    }

    private func container(
        _ name: String,
        state: String = "running",
        mounts: [DockerMount] = [],
        labels: [String: String] = [:]
    ) -> DockerContainerUsage {
        DockerContainerUsage(
            id: "c-\(name)",
            names: ["/\(name)"],
            imageReference: "mariadb:10.11",
            imageID: "sha256:image",
            state: state,
            status: "Up 4 days",
            writableBytes: 0,
            mounts: mounts,
            labels: labels
        )
    }

    private let anonymousName = String(repeating: "a1b2c3d4", count: 8)

    func testAnUnlabelledVolumeIsOwnedByTheProjectItsNameSharesAPrefixWith() {
        let entries = DockerVolumeInventory.entries(
            volumes: [
                volume("webshop_dbdata", labels: ["com.docker.compose.project": "webshop"]),
                volume("webshop_composer_cache"),
            ],
            containers: []
        )

        XCTAssertEqual(entries.first { $0.name == "webshop_dbdata" }?.owner, .project("webshop"))
        XCTAssertEqual(
            entries.first { $0.name == "webshop_composer_cache" }?.owner,
            .inferredProject("webshop")
        )
    }

    func testADigestIsNeverReadAsAProjectPrefix() {
        let entries = DockerVolumeInventory.entries(
            volumes: [
                volume("proj_data", labels: ["com.docker.compose.project": "proj"]),
                volume(anonymousName, labels: ["com.docker.volume.anonymous": ""]),
            ],
            containers: []
        )

        XCTAssertEqual(entries.first { $0.name == anonymousName }?.owner, .unknown)
    }

    func testAVolumeWithNoRelationToAnyProjectIsOwnedByNobody() {
        let entries = DockerVolumeInventory.entries(
            volumes: [volume("stray_cache")],
            containers: []
        )

        XCTAssertEqual(entries.first?.owner, .unknown)
    }

    func testAnAnonymousVolumeIsRecognisedByItsLabelOrByItsName() {
        let entries = DockerVolumeInventory.entries(
            volumes: [
                volume("labelled", labels: ["com.docker.volume.anonymous": ""]),
                volume(anonymousName),
                volume("webshop_dbdata"),
            ],
            containers: []
        )

        XCTAssertEqual(entries.first { $0.name == "labelled" }?.isAnonymous, true)
        XCTAssertEqual(entries.first { $0.name == anonymousName }?.isAnonymous, true)
        XCTAssertEqual(entries.first { $0.name == "webshop_dbdata" }?.isAnonymous, false)
    }

    func testAMountedVolumeIsNamedByWhereItIsMounted() {
        let entries = DockerVolumeInventory.entries(
            volumes: [volume(anonymousName, referenceCount: 1)],
            containers: [
                container(
                    "online-shop-db-1",
                    mounts: [
                        DockerMount(type: "volume", name: anonymousName, destination: "/var/lib/mysql")
                    ]
                )
            ]
        )

        let entry = entries.first
        XCTAssertEqual(entry?.contents, .mysql)
        XCTAssertEqual(
            entry?.attachment,
            .container(
                name: "online-shop-db-1",
                image: "mariadb:10.11",
                destination: "/var/lib/mysql",
                isRunning: true
            )
        )
    }

    func testABindMountIsNotAVolumeAttachment() {
        let entries = DockerVolumeInventory.entries(
            volumes: [volume("data")],
            containers: [
                container("app", mounts: [DockerMount(type: "bind", name: nil, destination: "/app")])
            ]
        )

        XCTAssertEqual(entries.first?.attachment, .unattached)
    }

    func testAReferenceWithNoContainerBehindItIsNotCalledUnattached() {
        let entries = DockerVolumeInventory.entries(
            volumes: [volume("held", referenceCount: 1)],
            containers: []
        )

        XCTAssertEqual(entries.first?.attachment, .referencedElsewhere(count: 1))
        XCTAssertTrue(entries.first?.attachment.isAttached == true)
    }

    func testARunningContainerOutranksAStoppedOneOnTheSameVolume() {
        let mount = DockerMount(type: "volume", name: "shared", destination: "/var/lib/mysql")
        let entries = DockerVolumeInventory.entries(
            volumes: [volume("shared", referenceCount: 2)],
            containers: [
                container("old", state: "exited", mounts: [mount]),
                container("current", state: "running", mounts: [mount]),
            ]
        )

        guard case .container(let name, _, _, let isRunning) = entries.first?.attachment else {
            return XCTFail("the volume did not appear attached to a container")
        }
        XCTAssertEqual(name, "current")
        XCTAssertTrue(isRunning)
    }
}

final class DockerImageInventoryTests: XCTestCase {
    private func image(
        id: String = "sha256:one",
        tags: [String] = ["online-shop-app:latest"],
        bytes: Int64 = 1_000,
        sharedBytes: Int64 = 0,
        containerCount: Int = 0,
        labels: [String: String] = [:]
    ) -> DockerImageUsage {
        DockerImageUsage(
            id: id,
            repoTags: tags,
            bytes: bytes,
            sharedBytes: sharedBytes,
            containerCount: containerCount,
            labels: labels
        )
    }

    private func container(
        _ name: String,
        imageID: String = "sha256:one",
        state: String
    ) -> DockerContainerUsage {
        DockerContainerUsage(
            id: "c-\(name)",
            names: ["/\(name)"],
            imageReference: "online-shop-app",
            imageID: imageID,
            state: state,
            status: state == "running" ? "Up 4 days" : "Exited (0) 12 hours ago",
            writableBytes: 12_288
        )
    }

    func testAnImageHeldOnlyByAStoppedContainerSaysSo() {
        let entries = DockerImageInventory.entries(
            images: [image(containerCount: 1)],
            containers: [container("online-shop-app-1", state: "exited")]
        )

        XCTAssertEqual(
            entries.first?.use,
            .heldByStoppedContainer(name: "online-shop-app-1")
        )
        XCTAssertTrue(entries.first?.use.isPruned == true)
    }

    func testARunningContainerOutranksAStoppedOne() {
        let entries = DockerImageInventory.entries(
            images: [image(containerCount: 2)],
            containers: [
                container("old", state: "exited"),
                container("live", state: "running"),
            ]
        )

        XCTAssertEqual(entries.first?.use, .runningContainer(name: "live"))
        XCTAssertFalse(entries.first?.use.isPruned == true)
    }

    func testAContainerRunningADifferentImageDoesNotProtectThisOne() {
        let entries = DockerImageInventory.entries(
            images: [image(id: "sha256:one")],
            containers: [container("other", imageID: "sha256:two", state: "running")]
        )

        XCTAssertEqual(entries.first?.use, .unused)
    }

    func testWhatOneImageAloneHoldsLeavesOutTheLayersItShares() {
        let entries = DockerImageInventory.entries(
            images: [image(bytes: 1_067_409_400, sharedBytes: 559_640_576)],
            containers: []
        )

        XCTAssertEqual(entries.first?.bytes, 1_067_409_400)
        XCTAssertEqual(entries.first?.uniqueBytes, 507_768_824)
        XCTAssertTrue(entries.first?.sharesLayers == true)
    }

    func testComposeSaysWhichProjectBuiltTheImageHere() {
        let entries = DockerImageInventory.entries(
            images: [
                image(labels: [
                    "com.docker.compose.project": "online-shop",
                    "com.docker.compose.service": "app",
                ])
            ],
            containers: []
        )

        XCTAssertEqual(
            entries.first?.origin,
            .builtHere(project: "online-shop", service: "app")
        )
    }

    func testAReferenceWithARegistrySaysWhereItCameFrom() {
        let entries = DockerImageInventory.entries(
            images: [image(tags: ["public.ecr.aws/supabase/postgres:17.6.1.139"])],
            containers: []
        )

        XCTAssertEqual(entries.first?.origin, .fromRegistry(host: "public.ecr.aws"))
    }

    func testABareNameWithNoBuildLabelsStatesNothing() {
        let entries = DockerImageInventory.entries(
            images: [image(tags: ["kabirgah-test:latest"])],
            containers: []
        )

        XCTAssertEqual(entries.first?.origin, .unstated)
    }
}

final class DockerVolumeOriginsTests: XCTestCase {
    func testEveryDeclarationBeingADatabaseIsStatedAsSuch() {
        let origins = DockerVolumeOrigins.measure(
            declarations: [
                ["/var/lib/mysql"],
                ["/var/lib/postgresql/data"],
                [],
                [],
            ]
        )

        XCTAssertEqual(origins.declaringImageCount, 2)
        XCTAssertEqual(origins.databaseImageCount, 2)
        XCTAssertTrue(origins.everyDeclarationIsADatabase)
        XCTAssertEqual(origins.engines, [.mysql, .postgresql])
    }

    func testOneImageDeclaringSomethingElseWithdrawsTheClaim() {
        let origins = DockerVolumeOrigins.measure(
            declarations: [["/var/lib/mysql"], ["/var/cache/nginx"]]
        )

        XCTAssertEqual(origins.declaringImageCount, 2)
        XCTAssertEqual(origins.databaseImageCount, 1)
        XCTAssertFalse(origins.everyDeclarationIsADatabase)
    }

    func testAnIncompleteReadingMakesNoClaimAboutAllOfThem() {
        let origins = DockerVolumeOrigins.measure(
            declarations: [["/var/lib/mysql"]],
            isComplete: false
        )

        XCTAssertEqual(origins.databaseImageCount, 1)
        XCTAssertFalse(origins.everyDeclarationIsADatabase)
    }

    func testNoImageDeclaringAnythingIsNotAClaimEither() {
        XCTAssertFalse(DockerVolumeOrigins.measure(declarations: [[], []]).everyDeclarationIsADatabase)
    }
}
