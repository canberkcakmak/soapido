@testable import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class PanelAlertsTests: XCTestCase {
    private func readings(
        pressure: MemoryPressure = .normal,
        free: Int64 = 500_000_000_000,
        total: Int64 = 1_000_000_000_000,
        battery: BatteryReading? = nil,
        memoryTotal: Int64 = 48_000_000_000,
        swap: Int64 = 0
    ) -> LiveReadings {
        LiveReadings(
            processor: .measured(0.1),
            memory: .measured(MemoryReading(
                usedBytes: 1, totalBytes: memoryTotal, pressure: pressure, swapUsedBytes: swap
            )),
            disk: .measured(DiskReading(freeBytes: free, totalBytes: total)),
            network: .pending,
            battery: .measured(battery)
        )
    }

    private func alerts(
        _ readings: LiveReadings,
        cpu: [Double] = [],
        servers: Int = 0,
        waitingUpdate: String? = nil,
        heaviest: MemoryHolder? = nil,
        busiest: HolderLine? = nil,
        idleBytes: Int64 = 0,
        helperNeedsApproval: Bool = false
    ) -> [PanelAlert] {
        PanelAlerts.alerts(
            readings: readings,
            processorHistory: cpu,
            forgottenProcesses: servers,
            forgottenGroupID: servers > 0 ? ServerGroup.forgotten : nil,
            unreadableFiles: 0,
            waitingUpdate: waitingUpdate,
            heaviestHolder: heaviest,
            busiest: busiest,
            idleBytes: idleBytes,
            helperNeedsApproval: helperNeedsApproval
        )
    }

    private func docker(gigabytes: Int64) -> MemoryHolder? {
        MemoryHolders.group([RunningProcess(
            pid: 7, name: "com.docker.backend", path: "/Applications/Docker.app/Contents/MacOS/com.docker.backend",
            footprintBytes: gigabytes * 1_000_000_000, startTime: 1, canSignal: true
        )]).first
    }

    func testHeavySwapRaisesTheMemoryAlertWhateverThePressureSays() throws {
        let alert = try XCTUnwrap(alerts(readings(swap: 22_000_000_000)).first { $0.id == "memory" })
        XCTAssertEqual(alert.severity, .warning)
        XCTAssertNil(alerts(readings(swap: 3_000_000_000)).first { $0.id == "memory" })
        XCTAssertNil(alerts(readings(swap: 11_000_000_000)).first { $0.id == "memory" })
    }

    func testTheMemoryAlertNamesWhoHoldsTheMost() throws {
        let alert = try XCTUnwrap(
            alerts(readings(pressure: .warning), heaviest: docker(gigabytes: 23)).first { $0.id == "memory" }
        )
        XCTAssertTrue(alert.text.contains("Docker"), alert.text)
        XCTAssertNil(alerts(readings(), heaviest: docker(gigabytes: 23)).first { $0.id == "memory" })
    }

    func testAHealthyMachineHasNoAlerts() {
        XCTAssertEqual(alerts(readings()), [])
    }

    func testMemoryPressureRaisesAWarningAndACriticalAlert() {
        XCTAssertEqual(alerts(readings(pressure: .warning)).first?.severity, .warning)
        XCTAssertEqual(alerts(readings(pressure: .critical)).first?.severity, .critical)
    }

    func testALowDiskIsAWarningAndANearlyFullOneIsCritical() {
        XCTAssertEqual(alerts(readings(free: 80_000_000_000)).first?.severity, .warning)
        XCTAssertEqual(alerts(readings(free: 8_000_000_000)).first?.severity, .critical)
    }

    func testTheBatteryIsWatchedForHealthHeatAndCharge() {
        let tired = BatteryReading(
            chargeFraction: 0.1, isCharging: false, isOnPower: false,
            healthFraction: 0.72, cycleCount: 900, temperatureCelsius: 43
        )
        let ids = Set(alerts(readings(battery: tired)).map(\.id))
        XCTAssertEqual(ids, ["battery.health", "battery.hot", "battery.low"])
    }

    func testAProcessorIsBusyOnlyWhenEveryRecentReadingIsHigh() {
        let busy = Array(repeating: 0.95, count: PanelAlerts.processorBusySamples)
        XCTAssertEqual(alerts(readings(), cpu: busy).map(\.id), ["processor"])
        var dip = busy
        dip[3] = 0.4
        XCTAssertEqual(alerts(readings(), cpu: dip), [])
    }

    func testABusyProcessorSaysWhoKeepsItBusy() throws {
        let holder = try XCTUnwrap(docker(gigabytes: 1))
        let alert = try XCTUnwrap(alerts(
            readings(), cpu: Array(repeating: 0.95, count: PanelAlerts.processorBusySamples),
            busiest: HolderLine(holder: holder, figure: "%62", share: 1)
        ).first)

        XCTAssertTrue(alert.text.contains(L("alert.processor.top", "Docker", "%62")), alert.text)
        XCTAssertEqual(alert.action, .open(.module(ScanModule.memory.id, groupID: HolderOrder.processor.rawValue)))
    }

    func testAMemoryAlertAboutAFamilyLeadsToItsMembers() {
        let phones = MemoryHolder(id: "phones", name: "Android", kind: .family, processes: [])
        XCTAssertEqual(
            alerts(readings(pressure: .warning), heaviest: phones).first?.action,
            .open(.module(ScanModule.memory.id, groupID: phones.id))
        )
        XCTAssertEqual(
            alerts(readings(pressure: .warning), heaviest: docker(gigabytes: 9)).first?.action,
            .open(.module(ScanModule.memory.id))
        )
    }

    func testAlertsLeadToTheModuleThatAnswersThem() {
        let result = alerts(readings(pressure: .warning), servers: 4)
        XCTAssertEqual(result.first { $0.id == "memory" }?.action, .open(.module(ScanModule.memory.id)))
        XCTAssertEqual(
            result.first { $0.id == "servers" }?.action,
            .open(.module(ScanModule.devServers.id, groupID: ServerGroup.forgotten))
        )
    }

    func testAnUpdateAScheduledCheckFoundWaitsInThePanel() {
        let update = alerts(readings(), waitingUpdate: "1.2.0").first { $0.id == "update" }

        XCTAssertEqual(update?.severity, .info)
        XCTAssertEqual(update?.action, .showUpdate)
        XCTAssertTrue(update?.text.contains("1.2.0") == true)
        XCTAssertNil(alerts(readings()).first { $0.id == "update" })
    }

    func testAMemoryAlertWithSomethingIdleOffersToCloseIt() throws {
        let alert = try XCTUnwrap(alerts(
            readings(pressure: .warning), heaviest: docker(gigabytes: 23), idleBytes: 9_000_000_000
        ).first { $0.id == "memory" })
        XCTAssertEqual(alert.action, .relieveMemory)
        XCTAssertTrue(alert.text.contains(L("alert.memory.idle", Int64(9_000_000_000).formattedBytes)), alert.text)
        XCTAssertFalse(alert.text.contains("Docker"), alert.text)
        XCTAssertEqual(alerts(readings(), idleBytes: 9_000_000_000), [], "nothing is said while there is room")
    }

    func testAHelperWaitingForApprovalIsRaisedAndLeadsToIt() {
        let helper = alerts(readings(), helperNeedsApproval: true).first { $0.id == "memory.helper" }

        XCTAssertEqual(helper?.severity, .warning)
        XCTAssertEqual(helper?.action, .allowHelper)
        XCTAssertNil(alerts(readings()).first { $0.id == "memory.helper" })
    }

    func testCriticalAlertsComeFirst() {
        let result = alerts(readings(pressure: .warning, free: 5_000_000_000), servers: 2)
        XCTAssertEqual(result.map(\.severity), [.critical, .warning, .info])
    }
}
