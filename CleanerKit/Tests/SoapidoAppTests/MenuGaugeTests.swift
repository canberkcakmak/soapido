import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class MenuGaugeTests: XCTestCase {
    private static let four: [MenuGauge.Kind] = [.processor, .memory, .disk, .network]

    func testThePanelsStripLeavesOutWhatHeadsThePanel() {
        let gauges = MenuGauges.gauges(from: .pending, kinds: MenuGauge.Kind.panel)

        XCTAssertEqual(gauges.map(\.id), [.processor, .network])
        XCTAssertEqual(gauges.filter { $0.title.isEmpty }.count, 0)
    }

    func testTheStatusTabAddsGraphicsAndBattery() {
        let gauges = MenuGauges.gauges(from: .pending, kinds: MenuGauge.Kind.allCases)

        XCTAssertEqual(gauges.map(\.id), MenuGauge.Kind.allCases)
        XCTAssertEqual(gauges.filter { $0.title.isEmpty }.count, 0)
    }

    func testAMachineWithoutABatteryHasNoBatteryGauge() {
        let readings = LiveReadings(
            processor: .pending,
            memory: .pending,
            disk: .pending,
            network: .pending,
            battery: .measured(nil)
        )

        let kinds = MenuGauges.gauges(from: readings, kinds: MenuGauge.Kind.allCases).map(\.id)

        XCTAssertFalse(kinds.contains(.battery))
    }

    func testTheBatteryNamesItsHealthCyclesAndTemperature() {
        let battery = BatteryReading(
            chargeFraction: 0.88,
            isCharging: false,
            isOnPower: false,
            healthFraction: 0.928,
            cycleCount: 181,
            temperatureCelsius: 30.17
        )
        let readings = LiveReadings(
            processor: .pending,
            memory: .pending,
            disk: .pending,
            network: .pending,
            battery: .measured(battery)
        )

        let gauge = MenuGauges.gauges(from: readings, kinds: [.battery]).first
        let detail = try? XCTUnwrap(gauge?.detail)

        XCTAssertEqual(gauge?.figure, .stated(L("gauge.percent", 88)))
        XCTAssertTrue(detail?.contains("93") == true)
        XCTAssertTrue(detail?.contains("181") == true)
        XCTAssertTrue(detail?.contains("30") == true)
    }

    func testAReadingNobodyHasTakenYetIsBlankRatherThanZero() {
        let gauges = MenuGauges.gauges(from: .pending, kinds: Self.four)

        XCTAssertEqual(gauges.map(\.figure), [.pending, .pending, .pending, .pending])
        XCTAssertEqual(gauges.compactMap { $0.meter?.fraction }, [0, 0, 0])
        XCTAssertEqual(gauges.compactMap(\.detail), [])
    }

    func testAReadingTheMachineRefusedIsMarkedUnknownAndExplained() {
        let readings = LiveReadings(
            processor: .unreadable,
            memory: .unreadable,
            disk: .unreadable,
            network: .unreadable
        )

        let gauges = MenuGauges.gauges(from: readings, kinds: Self.four)

        XCTAssertEqual(gauges.map(\.figure), [.unreadable, .unreadable, .unreadable, .unreadable])
        XCTAssertEqual(gauges.compactMap(\.detail).count, 4)
    }

    func testAMeasuredShareIsPrintedAndDrawn() throws {
        let gauges = MenuGauges.gauges(from: readings(processor: 0.42), kinds: MenuGauge.Kind.allCases)
        let processor = try XCTUnwrap(gauges.first { $0.id == .processor })

        XCTAssertEqual(try XCTUnwrap(processor.meter).fraction, 0.42, accuracy: 1e-9)
        guard case .stated = processor.figure else {
            return XCTFail("a measured load is printed")
        }
    }

    func testPercentagesAreRoundedAndNeverLeaveTheScale() {
        XCTAssertEqual(MenuGauges.percentage(0.716), 72)
        XCTAssertEqual(MenuGauges.percentage(0.0049), 0)
        XCTAssertEqual(MenuGauges.percentage(1), 100)
        XCTAssertEqual(MenuGauges.percentage(1.03), 100)
        XCTAssertEqual(MenuGauges.percentage(-0.2), 0)
    }

    func testTheNetworkHasNoBarAndPrintsBothDirections() {
        let gauges = MenuGauges.gauges(
            from: readings(network: NetworkThroughput(receivedBytesPerSecond: 3_000_000, sentBytesPerSecond: 4_000)),
            kinds: Self.four
        )
        let network = gauges.first { $0.id == .network }

        XCTAssertNil(network?.meter)
        guard case .rates(let received, let sent) = network?.figure else {
            return XCTFail("both directions are printed")
        }
        XCTAssertNotEqual(received, sent)
    }

    func testARateKeepsItsFigureApartFromItsUnit() {
        let rate = RateText(bytesPerSecond: 2_100)

        XCTAssertFalse(rate.figure.contains("KB"))
        XCTAssertTrue(rate.unit.contains("KB"))
        XCTAssertTrue(rate.text.contains(rate.figure))
    }

    func testMemoryUnderPressureIsDrawnInTheColourThatAsksToBeRead() {
        let calm = gauge(.memory, in: readings(memory: memory(pressure: .normal)))
        let warned = gauge(.memory, in: readings(memory: memory(pressure: .warning)))
        let critical = gauge(.memory, in: readings(memory: memory(pressure: .critical)))

        XCTAssertEqual(calm?.meter?.tint, .measured)
        XCTAssertEqual(warned?.meter?.tint, .attention)
        XCTAssertEqual(critical?.meter?.tint, .attention)
    }

    func testAnUnrecognisedPressureLevelIsNotDrawnAsCalm() {
        let unknown = gauge(.memory, in: readings(memory: memory(pressure: .unknown)))

        XCTAssertEqual(unknown?.meter?.tint, .attention)
    }

    func testEachReadingLeadsToTheScreenThatOwnsIt() {
        let gauges = MenuGauges.gauges(from: .pending, kinds: MenuGauge.Kind.allCases)

        XCTAssertEqual(gauges.first { $0.id == .memory }?.destination, .module(ScanModule.memory.id))
        XCTAssertEqual(gauges.first { $0.id == .disk }?.destination, .screen(.overview))
        XCTAssertEqual(
            gauges.first { $0.id == .processor }?.destination,
            .module(ScanModule.memory.id, groupID: HolderOrder.processor.rawValue)
        )
        XCTAssertEqual(gauges.first { $0.id == .network }?.destination, .screen(.tab(.network)))
        XCTAssertNil(gauges.first { $0.id == .graphics }?.destination)
    }

    private func gauge(_ kind: MenuGauge.Kind, in readings: LiveReadings) -> MenuGauge? {
        MenuGauges.gauges(from: readings, kinds: MenuGauge.Kind.allCases).first { $0.id == kind }
    }

    private func memory(pressure: MemoryPressure) -> MemoryReading {
        MemoryReading(usedBytes: 6, totalBytes: 10, pressure: pressure)
    }

    private func readings(
        processor: Double = 0.1,
        memory: MemoryReading? = nil,
        disk: DiskReading = DiskReading(freeBytes: 400, totalBytes: 1_000),
        network: NetworkThroughput = NetworkThroughput(receivedBytesPerSecond: 0, sentBytesPerSecond: 0)
    ) -> LiveReadings {
        LiveReadings(
            processor: .measured(processor),
            memory: .measured(memory ?? self.memory(pressure: .normal)),
            disk: .measured(disk),
            network: .measured(network)
        )
    }
}
