import Foundation
import XCTest
@testable import CleanerKit

final class AccessProbeTests: XCTestCase {
    private let path = UnreadablePath(
        url: URL(fileURLWithPath: "/tmp/soapido-access/blocked"),
        root: URL(fileURLWithPath: "/tmp/soapido-access"),
        errnoValue: EPERM
    )

    func testMissingPathProducesNoObstacle() {
        let probe = AccessProbe(
            fileSystem: Self.fileSystem(inspect: .failure(errnoValue: ENOENT)),
            currentUserID: 501
        )

        XCTAssertNil(probe.classify(path))
    }

    func testDeniedStatIsSystemProtectedNeverPrivacyControl() {
        let probe = AccessProbe(
            fileSystem: Self.fileSystem(inspect: .failure(errnoValue: EPERM)),
            currentUserID: 501
        )

        XCTAssertEqual(probe.classify(path)?.kind, .systemProtected)
    }

    func testOwnedAndModeReadableButDeniedIsPrivacyControl() {
        let probe = AccessProbe(
            fileSystem: Self.fileSystem(
                inspect: .facts(Self.facts(userID: 501, mode: 0o700)),
                read: EPERM
            ),
            currentUserID: 501
        )

        XCTAssertEqual(probe.classify(path)?.kind, .privacyControl)
    }

    func testForeignOwnedDirectoryIsAnOwnershipProblem() {
        let probe = AccessProbe(
            fileSystem: Self.fileSystem(
                inspect: .facts(Self.facts(userID: 0, mode: 0o711)),
                read: EACCES
            ),
            currentUserID: 501
        )

        XCTAssertEqual(probe.classify(path)?.kind, .ownership)
    }

    func testOwnedDirectoryWithoutAReadBitIsAnOwnershipProblem() {
        let probe = AccessProbe(
            fileSystem: Self.fileSystem(
                inspect: .facts(Self.facts(userID: 501, mode: 0o300)),
                read: EACCES
            ),
            currentUserID: 501
        )

        XCTAssertEqual(probe.classify(path)?.kind, .ownership)
    }

    func testRestrictedFlagIsSystemProtectedEvenWhenTheModeAllowsRead() {
        let probe = AccessProbe(
            fileSystem: Self.fileSystem(
                inspect: .facts(Self.facts(userID: 501, mode: 0o755, flags: UInt32(SF_RESTRICTED))),
                read: EPERM
            ),
            currentUserID: 501
        )

        XCTAssertEqual(probe.classify(path)?.kind, .systemProtected)
    }

    func testPathReadableOnTheSecondLookIsDropped() {
        let probe = AccessProbe(
            fileSystem: Self.fileSystem(
                inspect: .facts(Self.facts(userID: 501, mode: 0o755)),
                read: nil
            ),
            currentUserID: 501
        )

        XCTAssertNil(probe.classify(path))
    }

    func testAnUnexpectedReadErrnoClaimsNothing() {
        let probe = AccessProbe(
            fileSystem: Self.fileSystem(
                inspect: .facts(Self.facts(userID: 501, mode: 0o755)),
                read: EIO
            ),
            currentUserID: 501
        )

        XCTAssertEqual(probe.classify(path)?.kind, .unknown)
    }

    func testFullDiskAccessIsClaimedOnlyForAPrivacyDenialWithThePermissionMissing() {
        let statuses: [FullDiskAccessStatus] = [.granted, .notGranted, .undetermined]

        for kind in AccessObstacle.Kind.allCases {
            for status in statuses {
                let report = AccessReport(
                    fullDiskAccess: status,
                    codeSignature: .unsigned,
                    obstacles: [
                        AccessObstacle(url: path.url, root: path.root, kind: kind, errnoValue: EPERM)
                    ],
                    unreadableFileCount: 1,
                    isTruncated: false
                )
                let shouldHelp = kind == .privacyControl && status == .notGranted

                XCTAssertEqual(
                    report.fullDiskAccessWouldHelp,
                    shouldHelp,
                    "\(kind.rawValue) + \(status)"
                )
            }
        }
    }

    func testAReportWithNoObstacleNeverClaimsFullDiskAccessWouldHelp() {
        let report = AccessReport(
            fullDiskAccess: .notGranted,
            codeSignature: .signed,
            obstacles: [],
            unreadableFileCount: 0,
            isTruncated: false
        )

        XCTAssertFalse(report.fullDiskAccessWouldHelp)
        XCTAssertTrue(report.isEmpty)
    }

    func testObstaclesAreDeduplicatedByResolvedPath() throws {
        let name = "AccessProbeTests-\(UUID().uuidString)"
        let shortURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: shortURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shortURL) }
        let longURL = URL(fileURLWithPath: "/private" + shortURL.path)
        try XCTSkipUnless(
            shortURL.path.hasPrefix("/var/") && FileManager.default.fileExists(atPath: longURL.path),
            "the temporary directory is not under /var"
        )

        let probe = AccessProbe(
            fileSystem: Self.fileSystem(
                inspect: .facts(Self.facts(userID: 501, mode: 0o700)),
                read: EPERM
            ),
            currentUserID: 501
        )
        let short = UnreadablePath(
            url: shortURL,
            root: URL(fileURLWithPath: "/tmp/soapido-access"),
            errnoValue: EPERM
        )
        let long = UnreadablePath(
            url: longURL,
            root: URL(fileURLWithPath: "/somewhere/else"),
            errnoValue: EPERM
        )

        let report = probe.report(
            for: [short, long],
            unreadableFileCount: 2,
            fullDiskAccess: .notGranted,
            codeSignature: .unsigned
        )

        XCTAssertEqual(report.obstacles.count, 1)
        XCTAssertEqual(report.obstacles.first?.root, short.root)
    }

    func testAReportIsTruncatedWhenMoreEntriesFailedThanWereRecorded() {
        let probe = AccessProbe(
            fileSystem: Self.fileSystem(
                inspect: .facts(Self.facts(userID: 501, mode: 0o700)),
                read: EPERM
            ),
            currentUserID: 501
        )

        let report = probe.report(
            for: [path],
            unreadableFileCount: 900,
            fullDiskAccess: .notGranted,
            codeSignature: .unsigned
        )

        XCTAssertTrue(report.isTruncated)
        XCTAssertEqual(report.unreadableFileCount, 900)
    }

    // MARK: - Full Disk Access probe

    func testProbeAnswersFromTheFileSystemEveryTime() {
        let answers = Answers(codes: [EPERM, nil])
        let probe = FullDiskAccessProbe(
            fileSystem: AccessFileSystem(
                inspect: { _ in .failure(errnoValue: ENOENT) },
                read: { _, _ in answers.next() }
            )
        )

        XCTAssertEqual(probe.status(), .notGranted)
        XCTAssertEqual(probe.status(), .granted)
    }

    func testAnUnexpectedErrnoIsUndeterminedNotDenied() {
        let probe = FullDiskAccessProbe(
            fileSystem: AccessFileSystem(
                inspect: { _ in .failure(errnoValue: ENOENT) },
                read: { _, _ in ENOENT }
            )
        )

        XCTAssertEqual(probe.status(), .undetermined)

        let report = AccessProbe(
            fileSystem: Self.fileSystem(
                inspect: .facts(Self.facts(userID: 501, mode: 0o700)),
                read: EPERM
            ),
            currentUserID: 501
        ).report(
            for: [path],
            unreadableFileCount: 1,
            fullDiskAccess: probe.status(),
            codeSignature: .unsigned
        )
        XCTAssertFalse(report.fullDiskAccessWouldHelp)
    }

    func testTheProbePathIsTheOneOnlyFullDiskAccessOpens() {
        let observed = Recorder()
        _ = FullDiskAccessProbe(
            fileSystem: AccessFileSystem(
                inspect: { _ in .failure(errnoValue: ENOENT) },
                read: { url, isDirectory in
                    observed.record(path: url.path, isDirectory: isDirectory)
                    return EPERM
                }
            )
        ).status()

        XCTAssertEqual(observed.path, FullDiskAccessProbe.probePath)
        XCTAssertEqual(observed.isDirectory, false)
    }

    // MARK: - Helpers

    private static func facts(
        userID: uid_t,
        mode: mode_t,
        flags: UInt32 = 0,
        isDirectory: Bool = true
    ) -> AccessFacts {
        AccessFacts(userID: userID, mode: mode, flags: flags, isDirectory: isDirectory)
    }

    private static func fileSystem(
        inspect: AccessInspection,
        read: Int32? = nil
    ) -> AccessFileSystem {
        AccessFileSystem(inspect: { _ in inspect }, read: { _, _ in read })
    }
}

private final class Answers: @unchecked Sendable {
    private let lock = NSLock()
    private var codes: [Int32?]

    init(codes: [Int32?]) {
        self.codes = codes
    }

    func next() -> Int32? {
        lock.lock()
        defer { lock.unlock() }
        return codes.isEmpty ? nil : codes.removeFirst()
    }
}

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var path: String?
    private(set) var isDirectory: Bool?

    func record(path: String, isDirectory: Bool) {
        lock.lock()
        defer { lock.unlock() }
        self.path = path
        self.isDirectory = isDirectory
    }
}
