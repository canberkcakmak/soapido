import Foundation
@testable import SoapidoApp

@MainActor
final class SparkleStandIn: UpdaterControls {
    var canCheckForUpdates = false {
        didSet { change?() }
    }
    var feedURL: URL? = URL(string: "https://soapido.com/updates/appcast.xml")
    private(set) var writes: [String] = []
    private(set) var starts = 0
    private(set) var checkRequests = 0
    private var change: (@MainActor @Sendable () -> Void)?
    private var checksAutomatically = true
    private var installsAutomatically = false

    var automaticallyChecksForUpdates: Bool {
        get { checksAutomatically }
        set {
            writes.append("checks \(newValue)")
            checksAutomatically = newValue
            change?()
        }
    }

    var allowsAutomaticUpdates: Bool { checksAutomatically }

    var automaticallyDownloadsUpdates: Bool {
        get { allowsAutomaticUpdates && installsAutomatically }
        set {
            guard allowsAutomaticUpdates else { return }
            writes.append("installs \(newValue)")
            installsAutomatically = newValue
            change?()
        }
    }

    func start() throws {
        starts += 1
        canCheckForUpdates = true
    }

    func checkForUpdates() {
        guard starts > 0 else { return }
        checkRequests += 1
    }

    func observeChanges(_ change: @escaping @MainActor @Sendable () -> Void) -> AnyObject {
        self.change = change
        return self
    }

    func tickAutomaticInstallInUpdateWindow() {
        installsAutomatically = true
        change?()
    }
}
