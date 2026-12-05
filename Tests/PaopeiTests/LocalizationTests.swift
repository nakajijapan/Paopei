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

    func testAppUsesThePreferredSupportedLanguage() {
        let language = Bundle.preferredLocalizations(from: ["en", "ja"], forPreferences: Locale.preferredLanguages).first
        XCTAssertEqual(L10n.text("Check for Updates…"), language == "ja" ? "アップデートを確認…" : "Check for Updates…")
    }

    func testDefaultEditingInstructionsPreservePublishingFieldsInBothLanguages() throws {
        let key = "post.defaultEditingInstructions"
        let english = try XCTUnwrap(translations(for: "en")[key])
        XCTAssertTrue(english.contains("Return only the complete Markdown"))
        XCTAssertTrue(english.contains("Do not change the draft value"))
        XCTAssertTrue(english.contains("Preserve the date exactly as it appears in the current post, including its formatting"))

        let japanese = try XCTUnwrap(translations(for: "ja")[key])
        XCTAssertTrue(japanese.contains("Markdown全文だけ"))
        XCTAssertTrue(japanese.contains("draftの値を変更してはいけません"))
        XCTAssertTrue(japanese.contains("dateは現在の記事の値をそのまま残し、表記を含めて変更してはいけません"))
    }

    private func translations(for language: String) throws -> [String: String] {
        let url = try XCTUnwrap(L10n.bundle.url(
            forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language
        ))
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
    }
}
