import Foundation
import XCTest
@testable import CleanerKit

final class TypedConfirmationTests: XCTestCase {
    private let turkish = Locale(identifier: "tr_TR")
    private let english = Locale(identifier: "en_US")

    func testEverySpellingOfTheTurkishWordIsAccepted() {
        for typed in ["SİL", "sil", "SIL", "Sil", "sİl", " sil ", "sil\n"] {
            XCTAssertTrue(
                TypedConfirmation.matches(typed, expected: "SİL", locale: turkish),
                "reddedildi: \(typed)"
            )
        }
    }

    func testADifferentWordIsStillRejected() {
        for typed in ["temizle", "silme", "si", "", "   "] {
            XCTAssertFalse(
                TypedConfirmation.matches(typed, expected: "SİL", locale: turkish),
                "kabul edildi: \(typed)"
            )
        }
    }

    func testTheTurkishWordIsAcceptedUnderAnEnglishLocaleToo() {
        XCTAssertTrue(TypedConfirmation.matches("sil", expected: "SİL", locale: english))
        XCTAssertTrue(TypedConfirmation.matches("SIL", expected: "SİL", locale: english))
        XCTAssertFalse(TypedConfirmation.matches("temizle", expected: "SİL", locale: english))
    }

    func testTheEnglishWordKeepsItsCaseInsensitivity() {
        XCTAssertTrue(TypedConfirmation.matches("delete", expected: "DELETE", locale: english))
        XCTAssertTrue(TypedConfirmation.matches("Delete ", expected: "DELETE", locale: english))
        XCTAssertFalse(TypedConfirmation.matches("remove", expected: "DELETE", locale: english))
    }
}
