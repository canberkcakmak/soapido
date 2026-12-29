import XCTest
@testable import CleanerKit

final class QuitPromptButtonsTests: XCTestCase {
    private func table(_ languages: [String: [String: String]]) throws -> Data {
        var table: [String: Any] = languages
        table[QuitPromptButtons.provenanceKey] = ["source": "test"]
        return try PropertyListSerialization.data(fromPropertyList: table, format: .binary, options: 0)
    }

    private let english = [QuitPromptButtons.reopenKey: "Quit & Reopen", QuitPromptButtons.laterKey: "Later"]
    private let turkish = [QuitPromptButtons.reopenKey: "Çık ve Yeniden Aç", QuitPromptButtons.laterKey: "Daha Sonra"]

    func testTheSystemLanguagePicksTheWording() throws {
        let data = try table(["en": english, "tr": turkish, "zh_CN": ["QUIT_APP": "退出并重新打开", "QUIT_LATER": "以后"]])

        XCTAssertEqual(
            QuitPromptButtons.resolve(tableData: data, languages: ["tr-TR"]),
            QuitPromptButtons(reopen: "Çık ve Yeniden Aç", later: "Daha Sonra")
        )
        XCTAssertEqual(QuitPromptButtons.resolve(tableData: data, languages: ["en-TR", "tr-TR"])?.later, "Later")
        XCTAssertEqual(QuitPromptButtons.resolve(tableData: data, languages: ["zh-Hans-TR"])?.later, "以后")
    }

    func testAMissingButtonIsNoWordingAtAll() throws {
        let data = try table(["en": [QuitPromptButtons.reopenKey: "Quit & Reopen"]])

        XCTAssertNil(QuitPromptButtons.resolve(tableData: data, languages: ["en"]))
        XCTAssertNil(QuitPromptButtons.resolve(tableData: Data("not a table".utf8), languages: ["en"]))
    }

    func testThisMacsTableStillCarriesBothButtons() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: QuitPromptButtons.tablePath))
        let buttons = try XCTUnwrap(QuitPromptButtons.system())
        XCTAssertFalse(buttons.reopen.isEmpty)
        XCTAssertFalse(buttons.later.isEmpty)
    }
}
