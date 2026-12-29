import XCTest
@testable import CleanerKit

final class SimulatorInventoryTests: XCTestCase {
    private let deviceListJSON = """
    {
      "devices" : {
        "com.apple.CoreSimulator.SimRuntime.iOS-26-4" : [
          {
            "lastBootedAt" : "2026-09-06T21:07:52Z",
            "dataPath" : "/Users/x/Library/Developer/CoreSimulator/Devices/AAA/data",
            "dataPathSize" : 7724851200,
            "udid" : "AAA",
            "isAvailable" : true,
            "deviceTypeIdentifier" : "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro",
            "state" : "Shutdown",
            "name" : "iPhone 17 Pro"
          },
          {
            "dataPath" : "/Users/x/Library/Developer/CoreSimulator/Devices/BBB/data",
            "dataPathSize" : 1024,
            "udid" : "BBB",
            "isAvailable" : false,
            "state" : "Booted",
            "name" : "iPhone SE"
          }
        ]
      }
    }
    """.data(using: .utf8)!

    private let runtimeListJSON = """
    {
      "9BD4741C-5BA7-4471-A579-90D95830E47B" : {
        "build" : "23E254a",
        "deletable" : true,
        "identifier" : "9BD4741C-5BA7-4471-A579-90D95830E47B",
        "kind" : "Patchable Cryptex Disk Image",
        "lastUsedAt" : "2026-09-06T22:23:47Z",
        "path" : "/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime/abc.asset/AssetData/Restore/094-99015-001.dmg",
        "platformIdentifier" : "com.apple.platform.iphonesimulator",
        "runtimeIdentifier" : "com.apple.CoreSimulator.SimRuntime.iOS-26-4",
        "sizeBytes" : 8485014416,
        "state" : "Ready",
        "version" : "26.4.1"
      },
      "11111111-0000-0000-0000-000000000000" : {
        "build" : "22G86",
        "deletable" : false,
        "identifier" : "11111111-0000-0000-0000-000000000000",
        "path" : "/Library/Developer/CoreSimulator/Cryptex/Images/watch.dmg",
        "platformIdentifier" : "com.apple.platform.watchsimulator",
        "runtimeIdentifier" : "com.apple.CoreSimulator.SimRuntime.watchOS-11-0",
        "sizeBytes" : 4000,
        "state" : "Ready",
        "version" : "11.0"
      }
    }
    """.data(using: .utf8)!

    func testDecodesDevicesWithTheirRuntimeKey() throws {
        let devices = try SimulatorInventory.decodeDevices(from: deviceListJSON)

        XCTAssertEqual(devices.count, 2)
        let first = try XCTUnwrap(devices.first { $0.udid == "AAA" })
        XCTAssertEqual(first.runtimeIdentifier, "com.apple.CoreSimulator.SimRuntime.iOS-26-4")
        XCTAssertEqual(first.dataPath?.lastPathComponent, "data")
        XCTAssertTrue(first.isAvailable)
        XCTAssertFalse(first.isBooted)
    }

    func testParsesTimestampsWithoutFractionalSeconds() throws {
        let devices = try SimulatorInventory.decodeDevices(from: deviceListJSON)
        let booted = try XCTUnwrap(devices.first { $0.udid == "AAA" })

        XCTAssertTrue(booted.hasEverBooted)
        XCTAssertEqual(booted.lastBootedAt?.timeIntervalSince1970, 1_788_728_872)
    }

    func testDeviceWithoutLastBootedAtReportsNeverBooted() throws {
        let devices = try SimulatorInventory.decodeDevices(from: deviceListJSON)
        let never = try XCTUnwrap(devices.first { $0.udid == "BBB" })

        XCTAssertFalse(never.hasEverBooted)
        XCTAssertFalse(never.isAvailable)
        XCTAssertTrue(never.isBooted)
    }

    func testMalformedDeviceOutputThrowsInsteadOfReturningNothing() {
        XCTAssertThrowsError(try SimulatorInventory.decodeDevices(from: Data("not json".utf8))) { error in
            guard case SimulatorInventoryError.malformedOutput = error else {
                return XCTFail("expected malformedOutput, got: \(error)")
            }
        }
    }

    func testRuntimeInTheMobileAssetStoreIsMarkedAssetBacked() throws {
        let runtimes = try SimulatorInventory.decodeRuntimes(from: runtimeListJSON)
        let ios = try XCTUnwrap(runtimes.first { $0.version == "26.4.1" })

        XCTAssertTrue(ios.isBackedByMobileAsset)
        XCTAssertEqual(ios.sizeBytes, 8_485_014_416)
        XCTAssertTrue(ios.isDeletable)
        XCTAssertEqual(ios.displayName, "iOS 26.4.1")
    }

    func testCryptexBackedRuntimeIsNotAssetBacked() throws {
        let runtimes = try SimulatorInventory.decodeRuntimes(from: runtimeListJSON)
        let watch = try XCTUnwrap(runtimes.first { $0.version == "11.0" })

        XCTAssertFalse(watch.isBackedByMobileAsset)
        XCTAssertFalse(watch.isDeletable)
        XCTAssertEqual(watch.displayName, "watchOS 11.0")
    }

    func testUnknownPlatformFallsBackToItsIdentifier() {
        XCTAssertEqual(SimulatorRuntime.platformName(from: "com.apple.platform.unknown"), "com.apple.platform.unknown")
    }

    func testDeviceSetPassesItsPathToSimctl() {
        let set = SimulatorDeviceSet.previews(userDataDirectory: URL(fileURLWithPath: "/tmp/UserData"))
        XCTAssertEqual(set.arguments, ["--set", "/tmp/UserData/Previews/Simulator Devices"])
        XCTAssertEqual(SimulatorDeviceSet.default.arguments, [])
    }
}
