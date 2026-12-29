import Foundation

struct FirstRunGate {
    static let defaultsKey = "firstRunExplanationVersion"
    static let currentVersion = 5

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var shouldShow: Bool {
        defaults.integer(forKey: Self.defaultsKey) < Self.currentVersion
    }

    func acknowledge() {
        defaults.set(Self.currentVersion, forKey: Self.defaultsKey)
    }
}
