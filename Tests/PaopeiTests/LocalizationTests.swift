import Foundation
import XCTest
@testable import Paopei

final class LocalizationTests: XCTestCase {
    func testEnglishAndJapaneseResourcesContainTheSameKeys() throws {
        let english = try translations(for: "en")
        let japanese = try translations(for: "ja")
        XCTAssertEqual(Set(english.keys), Set(japanese.keys))
        for key in english.keys {
            XCTAssertNotNil(key.wholeMatch(of: /[A-Z][A-Za-z0-9]*(\.[a-z][A-Za-z0-9]*)+/), key)
        }
        XCTAssertEqual(english["Updates.menu.check.button"], "Check for Updates…")
        XCTAssertEqual(japanese["Updates.menu.check.button"], "アップデートを確認…")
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
                L10n.text("Posts.list.header.count", count, bundle: bundle),
                language == "en" ? "Posts: 2" : "2件の記事"
            )
            XCTAssertEqual(
                L10n.text("Images.library.tile.showInFinder.accessibilityLabel", path, bundle: bundle),
                language == "en" ? "Show 100% 日本語.md in Finder" : "100% 日本語.mdをFinderで表示"
            )
            XCTAssertEqual(
                L10n.text("Posts.list.yearHeader.accessibilityLabel", path, count, bundle: bundle),
                language == "en" ? "100% 日本語.md, posts: 2" : "100% 日本語.md、2件"
            )
        }
    }

    func testAppUsesThePreferredSupportedLanguage() {
        let language = Bundle.preferredLocalizations(from: ["en", "ja"], forPreferences: Locale.preferredLanguages).first
        XCTAssertEqual(L10n.text("Updates.menu.check.button"), language == "ja" ? "アップデートを確認…" : "Check for Updates…")
    }

    func testChatHistoryResourcesInBothLanguages() throws {
        for language in ["en", "ja"] {
            let url = try XCTUnwrap(L10n.bundle.url(forResource: language, withExtension: "lproj"))
            let bundle = try XCTUnwrap(Bundle(url: url))
            XCTAssertEqual(L10n.text("Chat.sessions.saved.title", bundle: bundle),
                           language == "en" ? "Saved Chat" : "保存済みのチャット")
            let detail = "test: 100%"
            XCTAssertEqual(L10n.text("Chat.history.error.access", detail, bundle: bundle),
                           language == "en" ? "Could not access chat history.\n\(detail)" : "チャット履歴にアクセスできませんでした。\n\(detail)")
        }
    }

    func testStoredNoticeUsesCurrentLanguageWhileUnmarkedTranscriptKeepsItsText() throws {
        let key = "Chat.message.image.generated"
        let notice = ChatMessage(role: .assistant, noticeKey: key)
        var record = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: PropertyListEncoder().encode(notice), format: nil
        ) as? [String: Any])
        record["text"] = "Original transcript"
        func decode(_ record: [String: Any]) throws -> ChatMessage {
            let data = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
            return try PropertyListDecoder().decode(ChatMessage.self, from: data)
        }
        let restored = try decode(record)
        XCTAssertEqual(restored.displayText, L10n.text(key))
        XCTAssertEqual(restored.text, "Original transcript")

        record.removeValue(forKey: "noticeKey")
        XCTAssertEqual(try decode(record).displayText, "Original transcript")
        let literal = ChatMessage(role: .user, text: key)
        XCTAssertEqual(literal.displayText, key)
    }

    func testDefaultEditingInstructionsPreservePublishingFieldsInBothLanguages() throws {
        let key = "Settings.writing.instructions.defaultValue"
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
