import Foundation
import XCTest
@testable import Paopei

final class LocalizationTests: XCTestCase {
    func testEnglishAndJapaneseResourcesContainTheSameKeys() throws {
        let english = try translations(for: "en")
        let japanese = try translations(for: "ja")
        XCTAssertEqual(Set(english.keys), Set(japanese.keys))
        XCTAssertEqual(english["Check for Updates…"], "Check for Updates…")
        XCTAssertEqual(japanese["Check for Updates…"], "アップデートを確認…")
        XCTAssertFalse(english.values.contains(""))
        XCTAssertFalse(japanese.values.contains(""))
    }

    func testLocalizedMessagesPreserveCountsAndUserContent() throws {
        let path = "100% 日本語.md"
        let count = 2
        for language in ["en", "ja"] {
            let url = try XCTUnwrap(L10n.bundle.url(forResource: language, withExtension: "lproj"))
            let bundle = try XCTUnwrap(Bundle(url: url))
            XCTAssertEqual(
                String(localized: "Posts: \(count)", bundle: bundle),
                language == "en" ? "Posts: 2" : "2件の記事"
            )
            XCTAssertEqual(
                String(localized: "Show \(path) in Finder", bundle: bundle),
                language == "en" ? "Show 100% 日本語.md in Finder" : "100% 日本語.mdをFinderで表示"
            )
        }
    }

    private func translations(for language: String) throws -> [String: String] {
        let url = try XCTUnwrap(L10n.bundle.url(
            forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language
        ))
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
    }
}
