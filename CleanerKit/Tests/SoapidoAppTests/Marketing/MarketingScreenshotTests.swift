import AppKit
@testable import CleanerKit
import SwiftUI
import Vision
import XCTest
@testable import SoapidoApp

final class MarketingScreenshotTests: XCTestCase {
    private static let outputVariable = "SOAPIDO_MARKETING_SHOTS"
    private static let onlyVariable = "SOAPIDO_MARKETING_ONLY"
    private static let englishArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    private static let windowSize = CGSize(width: 980, height: 680)
    private static let appearance = NSAppearance.Name.darkAqua

    @MainActor
    func testRendersMarketingScreenshots() async throws {
        guard let output = ProcessInfo.processInfo.environment[Self.outputVariable], !output.isEmpty else {
            throw XCTSkip("\(Self.outputVariable) is not set; the marketing screenshots are rendered on request only.")
        }
        guard Self.runsInEnglish else {
            try Self.runAgainInEnglish()
            return
        }

        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let workDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("soapido-marketing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        defer { Self.remove(workDirectory) }

        _ = NSApplication.shared
        let restoreAccent = AppAccent.adopt()
        defer { restoreAccent() }
        let stage = try await MarketingStage.make(workDirectory: workDirectory)

        let only = ProcessInfo.processInfo.environment[Self.onlyVariable]
            .map { Set($0.split(separator: ",").map(String.init)) }
        for shot in Self.shots(on: stage) where only?.contains(shot.name) ?? true {
            try await render(shot, on: stage, into: directory)
        }
    }

    // MARK: - The shots

    struct Shot {
        let name: String
        let chrome: MarketingRenderer.Chrome
        let view: AnyView
        var size: CGSize?
        var refreshedModule: ScanModule?
        var afterAppearing: (@MainActor () async -> Void)?
    }

    @MainActor
    private static func shots(on stage: MarketingStage) -> [Shot] {
        let cleanup = stage.windowState(showing: .tab(.cleanup))
        cleanup.focus = ScreenFocus(moduleID: ScanModule.aiResidue.id, groupID: AIGroup.tooling)

        return [
            Shot(
                name: "01-summary",
                chrome: .window,
                view: AnyView(stage.mainWindow(stage.windowState(showing: .overview))),
                refreshedModule: .memory
            ),
            Shot(
                name: "08-overview",
                chrome: .window,
                view: AnyView(stage.mainWindow(stage.windowState(showing: .overview))),
                size: CGSize(width: 1440, height: 868),
                refreshedModule: .memory
            ),
            Shot(
                name: "02-cleanup-ai",
                chrome: .window,
                view: AnyView(stage.mainWindow(cleanup)),
                refreshedModule: .docker,
                afterAppearing: {
                    await MarketingRenderer.settle(for: .seconds(1))
                    cleanup.focus = ScreenFocus(moduleID: ScanModule.aiResidue.id)
                }
            ),
            Shot(
                name: "03-uninstaller",
                chrome: .window,
                view: AnyView(stage.mainWindow(stage.windowState(showing: .tab(.applications)))),
                refreshedModule: .uninstaller
            ),
            Shot(
                name: "04-disk",
                chrome: .window,
                view: AnyView(stage.mainWindow(stage.windowState(showing: .tab(.space)))),
                refreshedModule: .diskMap
            ),
            Shot(
                name: "05-status",
                chrome: .window,
                view: AnyView(stage.mainWindow(stage.windowState(showing: .tab(.memory)))),
                refreshedModule: .memory
            ),
            Shot(name: "06-menubar", chrome: .bare, view: AnyView(stage.menuPanel())),
            Shot(
                name: "07-welcome",
                chrome: .window,
                view: AnyView(stage.mainWindow(stage.windowState(showing: .overview), onboarding: stage.freshOnboarding()))
            ),
        ]
    }

    @MainActor
    private func render(_ shot: Shot, on stage: MarketingStage, into directory: URL) async throws {
        if let module = shot.refreshedModule {
            await stage.store.remeasureAndWait(module.id)
        }
        let capture = MarketingRenderer.host(
            shot.view,
            size: shot.chrome == .window ? shot.size ?? Self.windowSize : nil,
            chrome: shot.chrome,
            appearance: Self.appearance
        )
        defer { MarketingRenderer.close(capture) }

        await MarketingRenderer.settle(for: .seconds(2))
        if let afterAppearing = shot.afterAppearing { await afterAppearing() }
        if shot.chrome == .bare { MarketingRenderer.fitToContent(capture) }
        await MarketingRenderer.settle(for: .seconds(1.5))

        let url = directory.appendingPathComponent("\(shot.name).png")
        try MarketingRenderer.capture(capture, to: url)

        let points = capture.window.frame.size
        let image = try XCTUnwrap(NSImage(contentsOf: url)?.representations.first, "\(shot.name): no image written")
        XCTAssertEqual(image.pixelsWide, Int(points.width * 2), "\(shot.name): not drawn at 2x")
        XCTAssertEqual(image.pixelsHigh, Int(points.height * 2), "\(shot.name): not drawn at 2x")

        let lines = try ScreenText.recognize(in: url)
        XCTAssertFalse(lines.isEmpty, "\(shot.name): no text could be read back")
        for problem in ScreenText.problems(in: lines) {
            XCTFail("\(shot.name): \(problem)")
        }
        print("rendered \(url.path) (\(image.pixelsWide)×\(image.pixelsHigh) px)")
    }

    private static func remove(_ workDirectory: URL) {
        do {
            try FileManager.default.removeItem(at: workDirectory)
        } catch {
            print("could not remove \(workDirectory.path): \(error.localizedDescription)")
        }
    }

    // MARK: - English

    private static var runsInEnglish: Bool {
        localizationBundle.preferredLocalizations.first == "en" && Locale.current.identifier == "en_US"
    }

    private static func runAgainInEnglish() throws {
        let arguments = ProcessInfo.processInfo.arguments
        guard !arguments.contains(englishArguments[0]) else {
            XCTFail("launched with \(englishArguments) and still not in English: \(localizationBundle.preferredLocalizations), \(Locale.current.identifier)")
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: arguments[0])
        process.arguments = englishArguments + [
            "-XCTest", "SoapidoAppTests.MarketingScreenshotTests/testRendersMarketingScreenshots",
            Bundle(for: MarketingScreenshotTests.self).bundleURL.path,
        ]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "the English run of the marketing screenshots failed; its log is above")
    }
}

private enum AppAccent {
    static func adopt() -> () -> Void {
        guard let method = class_getClassMethod(NSColor.self, #selector(getter: NSColor.controlAccentColor)) else {
            XCTFail("NSColor.controlAccentColor is not there to stand in for")
            return {}
        }
        let accent = NSColor(srgbRed: 0.953, green: 0.341, blue: 0.557, alpha: 1)
        let replacement: @convention(block) (AnyObject) -> NSColor = { _ in accent }
        let original = method_setImplementation(method, imp_implementationWithBlock(replacement))
        return { method_setImplementation(method, original) }
    }
}

enum ScreenText {
    static func recognize(in url: URL) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["tr-TR", "en-US"]
        try VNImageRequestHandler(url: url).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }

    static func problems(in lines: [String]) -> [String] {
        let account = NSUserName().lowercased()
        let turkishLetters = CharacterSet(charactersIn: "ğĞşŞıİçÇöÖüÜ")
        var problems: [String] = []
        for line in lines {
            if line.lowercased().contains(account) { problems.append("names the account: \(line)") }
            if line.rangeOfCharacter(from: turkishLetters) != nil { problems.append("not English: \(line)") }
            if line.range(of: #"%(\d+\$)?[@dlf]"#, options: .regularExpression) != nil {
                problems.append("an unfilled placeholder: \(line)")
            }
            if line.range(of: #"^[a-z]+(\.[a-z_]+)+$"#, options: .regularExpression) != nil {
                problems.append("an untranslated key: \(line)")
            }
        }
        return problems
    }
}
