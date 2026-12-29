import Foundation
import Sparkle

@MainActor
protocol UpdaterControls: AnyObject {
    var canCheckForUpdates: Bool { get }
    var automaticallyChecksForUpdates: Bool { get set }
    var automaticallyDownloadsUpdates: Bool { get set }
    var allowsAutomaticUpdates: Bool { get }
    var feedURL: URL? { get }
    /// Until this runs, Sparkle checks nothing and reports `canCheckForUpdates` as false.
    func start() throws
    func checkForUpdates()
    func observeChanges(_ change: @escaping @MainActor @Sendable () -> Void) -> AnyObject
}

extension SPUUpdater: UpdaterControls {
    func observeChanges(_ change: @escaping @MainActor @Sendable () -> Void) -> AnyObject {
        // Sparkle changes these on the main thread only, and KVO calls back on the thread that made
        // the change.
        let report: @Sendable (SPUUpdater, NSKeyValueObservedChange<Bool>) -> Void = { _, _ in
            MainActor.assumeIsolated { change() }
        }
        let observations = [
            observe(\.canCheckForUpdates, changeHandler: report),
            observe(\.automaticallyChecksForUpdates, changeHandler: report),
            observe(\.automaticallyDownloadsUpdates, changeHandler: report),
            observe(\.allowsAutomaticUpdates, changeHandler: report),
        ]
        return observations as NSArray
    }
}
