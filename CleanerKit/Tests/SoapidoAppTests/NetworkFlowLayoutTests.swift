import QuartzCore
import XCTest
@testable import SoapidoApp

@MainActor
final class NetworkFlowLayoutTests: XCTestCase {
    private func application(_ name: String, _ destinations: [(String, Int64)]) -> NetworkModel.Application {
        NetworkModel.Application(
            id: name, name: name, bundlePath: nil, aiTool: nil, isSystem: false,
            destinations: destinations.map { NetworkModel.Destination(id: $0.0, bytesIn: $0.1, connections: 1) }
        )
    }

    func testWhatDoesNotFitASideIsGatheredUnderOther() {
        let applications = (0..<9).map { application("app\($0)", [("Company\($0)", Int64(1_000 - $0))]) }

        let layout = NetworkFlowLayout(applications: applications)

        XCTAssertEqual(layout.left.count, NetworkFlowLayout.maximumSide)
        XCTAssertTrue(layout.left.last?.isOther ?? false)
        XCTAssertEqual(layout.left.reduce(Int64(0)) { $0 + $1.bytes }, (0..<9).reduce(Int64(0)) { $0 + 1_000 - Int64($1) })
        XCTAssertEqual(layout.right.count, NetworkFlowLayout.maximumSide)
        XCTAssertTrue(layout.right.last?.isOther ?? false)
    }

    func testABarIsAsTallAsTheBandsReachingIt() {
        let quiet = (0..<12).map { application("quiet\($0)", [("Small\($0)", 1)]) }
        let layout = NetworkFlowLayout(applications: [application("busy", [("Big", 1_000_000_000)])] + quiet)

        for (index, bar) in layout.rightBars.enumerated() {
            let reaching = zip(layout.links, layout.bands).filter { $0.0.right == index }.reduce(CGFloat(0)) { $0 + $1.1.thickness }
            XCTAssertGreaterThanOrEqual(bar.upperBound - bar.lowerBound + 0.001, reaching, layout.right[index].id)
        }
    }

    func testCompaniesLineUpWithTheirApplications() {
        let layout = NetworkFlowLayout(applications: [
            application("first", [("Zeta", 900)]),
            application("second", [("Alpha", 500)]),
        ])

        XCTAssertEqual(layout.right.map(\.id), ["Zeta", "Alpha"])
    }

    func testTheLightRisesWithTraffic() {
        XCTAssertEqual(NetworkFlowFrame.pulse(rate: 0), 0)
        XCTAssertLessThan(NetworkFlowFrame.pulse(rate: 1_000), NetworkFlowFrame.pulse(rate: 100_000))
        XCTAssertEqual(NetworkFlowFrame.pulse(rate: 50_000_000), Brand.flowPulseStrength.upperBound)
    }

    func testEveryBandRunsFromOneEndToTheOther() throws {
        let frame = NetworkFlowFrame(NetworkFlowLayout(applications: [application("first", [("Zeta", 900)])]))
        let band = try XCTUnwrap(frame.bands.first)

        let box = band.path(from: 100, to: 500).boundingBox

        XCTAssertEqual(box.minX, 100, accuracy: 0.001)
        XCTAssertEqual(box.maxX, 500, accuracy: 0.001)
    }

    @MainActor
    func testTheBandsRestBetweenReadings() throws {
        let layout = NetworkFlowLayout(applications: [application("first", [("Zeta", 900)])])
        var frame = NetworkFlowFrame(layout)
        frame.bands[0].pulse = 0.3

        func loops(showingTraffic: Bool) -> [String] {
            let view = NetworkFlowBandsView()
            view.frame = CGRect(x: 0, y: 0, width: 800, height: 300)
            view.showsTraffic = showingTraffic
            view.show(frame, lit: nil, width: 800, chartWidth: 800)
            return view.layer.map(Self.endlessAnimations(in:)) ?? []
        }

        XCTAssertEqual(loops(showingTraffic: false), [])
        XCTAssertEqual(loops(showingTraffic: true), ["locations"], "only the light runs, and only where it was asked for")
    }

    private static func endlessAnimations(in layer: CALayer) -> [String] {
        let own = (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) as? CAPropertyAnimation }
            .filter { $0.repeatCount == .infinity }
            .compactMap(\.keyPath)
        let mask = layer.mask.map(endlessAnimations(in:)) ?? []
        return own + mask + (layer.sublayers ?? []).flatMap(endlessAnimations(in:))
    }

    func testAClickLandsOnTheBandUnderIt() {
        let band = NetworkFlowFrame.Band(
            key: "a|b", fromTop: 0, toTop: 100, thickness: 20, pulse: 0,
            isAITool: false
        )

        XCTAssertTrue(band.contains(CGPoint(x: 101, y: 10), from: 100, to: 500))
        XCTAssertTrue(band.contains(CGPoint(x: 300, y: 60), from: 100, to: 500))
        XCTAssertTrue(band.contains(CGPoint(x: 499, y: 110), from: 100, to: 500))
        XCTAssertFalse(band.contains(CGPoint(x: 101, y: 60), from: 100, to: 500))
        XCTAssertFalse(band.contains(CGPoint(x: 50, y: 10), from: 100, to: 500))
    }

    func testAPickedBandOpensWhatItJoins() {
        let layout = NetworkFlowLayout(applications: [application("app", [("Company", 100)])])

        XCTAssertEqual(
            NetworkSelection(left: layout.left[0], right: layout.right[0]),
            .flow(application: "app", company: "Company")
        )
        XCTAssertEqual(NetworkSelection.flow(application: "app", company: "Company").applicationID, "app")
    }

    func testAThinBandIsAsEasyToClickAsAnyOther() {
        let band = NetworkFlowFrame.Band(key: "a|b", fromTop: 100, toTop: 100, thickness: 1, pulse: 0, isAITool: false)

        XCTAssertTrue(band.contains(CGPoint(x: 300, y: 104), from: 100, to: 500))
        XCTAssertFalse(band.contains(CGPoint(x: 300, y: 107), from: 100, to: 500))
    }

    func testAPickResolvesOnlyWhileItsTrafficIsThere() {
        let applications = [application("app", [("Company", 100)])]
        let layout = NetworkFlowLayout(applications: applications)

        XCTAssertTrue(NetworkSelection.flow(application: "app", company: "Company").resolves(in: applications, layout: layout))
        XCTAssertFalse(NetworkSelection.flow(application: "app", company: "Gone").resolves(in: applications, layout: layout))
        XCTAssertFalse(NetworkSelection.application("gone").resolves(in: applications, layout: layout))
        XCTAssertFalse(NetworkSelection.otherApplications.resolves(in: applications, layout: layout))
    }
}
