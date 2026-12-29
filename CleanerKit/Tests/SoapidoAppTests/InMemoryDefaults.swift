import Foundation
import XCTest

final class InMemoryDefaults: UserDefaults {
    final class Store {
        var values: [String: Any] = [:]
    }

    let store: Store

    init(store: Store = Store()) {
        self.store = store
        super.init(suiteName: nil)!
    }

    override func object(forKey defaultName: String) -> Any? {
        store.values[defaultName]
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        guard let value else {
            removeObject(forKey: defaultName)
            return
        }
        precondition(
            PropertyListSerialization.propertyList(value, isValidFor: .binary),
            "\(defaultName) is not a property list value: \(value)"
        )
        store.values[defaultName] = value
    }

    override func removeObject(forKey defaultName: String) {
        store.values[defaultName] = nil
    }

    override func dictionaryRepresentation() -> [String: Any] {
        store.values
    }
}

final class InMemoryDefaultsTests: XCTestCase {
    private var preferencesFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences")
    }

    func testTheDefaultsTheseTestsUseLeaveNothingInThePreferencesFolder() throws {
        let before = try contentsOfPreferencesFolder()

        let defaults = InMemoryDefaults()
        defaults.set(["tr"], forKey: "AppleLanguages")
        defaults.set(7, forKey: "count")
        defaults.removeObject(forKey: "AppleLanguages")

        XCTAssertEqual(try contentsOfPreferencesFolder().subtracting(before), [])
    }

    func testItReadsBackWhatWasWrittenAndKnowsAnAbsentKeyFromAFalseOne() {
        let defaults = InMemoryDefaults()

        XCTAssertNil(defaults.object(forKey: "flag"))

        defaults.set(false, forKey: "flag")
        defaults.set("tr", forKey: "language")
        defaults.set(["cache"], forKey: "modules")
        defaults.set(30, forKey: "days")

        XCTAssertEqual(defaults.object(forKey: "flag") as? Bool, false)
        XCTAssertEqual(defaults.string(forKey: "language"), "tr")
        XCTAssertEqual(defaults.stringArray(forKey: "modules"), ["cache"])
        XCTAssertEqual(defaults.integer(forKey: "days"), 30)

        defaults.removeObject(forKey: "flag")

        XCTAssertNil(defaults.object(forKey: "flag"))
    }

    func testASecondInstanceOverTheSameStoreReadsTheFirstOnesValues() {
        let store = InMemoryDefaults.Store()
        InMemoryDefaults(store: store).set(6, forKey: "hours")

        XCTAssertEqual(InMemoryDefaults(store: store).integer(forKey: "hours"), 6)
    }

    private func contentsOfPreferencesFolder() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: preferencesFolder.path))
    }
}
