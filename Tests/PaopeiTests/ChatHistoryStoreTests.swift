import XCTest
@testable import Paopei

final class ChatHistoryStoreTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    func testExpiryPrunesEveryArticleAndKeepsMessagesAtTheBoundary() throws {
        let firstDay = Date(timeIntervalSince1970: 1_700_000_000)
        let day: TimeInterval = 86_400
        var date = firstDay
        let store = ChatHistoryStore(directory: directory, now: { date })
        let article = directory.appending(path: "site-a/content/posts/example.md")
        let other = directory.appending(path: "site-b/content/posts/example.md")
        let active = try store.load(for: article).selectedID
        let inactive = try store.load(for: other).selectedID
        try store.save(ChatMessage(role: .user, text: "old title"), in: active)
        try store.save(ChatMessage(role: .user, text: "other blog"), in: inactive)
        date = firstDay.addingTimeInterval(day)
        let retained = ChatMessage(role: .user, text: "retained title")
        try store.save(retained, in: active)
        let answer = ChatMessage(role: .assistant, text: "image with a source",
                                 citations: [WebCitation(url: article, title: "source")], imageData: Data([1, 2, 3]))
        try store.save(answer, in: active)

        date = firstDay.addingTimeInterval(366 * day)
        let reopened = ChatHistoryStore(directory: directory, now: { date })
        try reopened.cleanUpIfPresent()
        let history = try reopened.load(for: article)
        XCTAssertEqual(history.sessions.map(\.title), ["retained title"])
        XCTAssertEqual(history.sessions.first?.messages, [retained, answer])
        XCTAssertEqual(history.selectedID, active)
        XCTAssertThrowsError(try store.save(ChatMessage(role: .user, text: "stale write"), in: inactive))
        let fresh = try reopened.load(for: other)
        XCTAssertNotEqual(fresh.selectedID, inactive)
        XCTAssertEqual(fresh.sessions.first?.messages, [])
    }

    func testTwoOpenConnectionsPreserveBothWritersAndCannotReviveDeletedChat() throws {
        let first = ChatHistoryStore(directory: directory)
        let second = ChatHistoryStore(directory: directory)
        let article = directory.appending(path: "example.md")
        let id = try first.load(for: article).selectedID
        XCTAssertEqual(try second.load(for: article).selectedID, id)
        let a = ChatMessage(role: .user, text: "first window")
        let b = ChatMessage(role: .user, text: "second window")
        try first.save(a, in: id)
        try second.save(b, in: id)
        XCTAssertEqual(try first.load(for: article).sessions.first?.messages, [a, b])
        let replacement = try first.delete(id, selecting: nil, for: article).selectedID
        XCTAssertThrowsError(try second.save(a, in: id))
        XCTAssertEqual(try second.load(for: article).selectedID, replacement)
        XCTAssertEqual(try second.load(for: article).sessions.first?.messages, [])
        try second.save(b, in: replacement)
        try first.deleteHistory(for: article)
        XCTAssertNotEqual(try second.load(for: article).selectedID, replacement)
        XCTAssertEqual(try second.load(for: article).sessions.first?.messages, [])
    }

    func testReplacingDeletedOpenSessionWithAnExistingEmptyChatPersistsSelection() throws {
        let store = ChatHistoryStore(directory: directory)
        let article = directory.appending(path: "article.md")
        let deleted = try store.load(for: article).selectedID
        let empty = UUID()
        try store.create(empty, for: article)
        let unrelated = UUID()
        try store.create(unrelated, for: article)
        try store.save(ChatMessage(role: .user, text: "別の話題"), in: unrelated)
        _ = try store.delete(deleted, selecting: unrelated, for: article)

        let active = try store.load(for: article, preferring: deleted)
        XCTAssertEqual(active.selectedID, empty)
        let question = ChatMessage(role: .user, text: "次の質問")
        try store.save(question, in: active.selectedID)
        let reopened = try ChatHistoryStore(directory: directory).load(for: article)
        XCTAssertEqual(reopened.selectedID, empty)
        XCTAssertEqual(reopened.sessions.first(where: { $0.id == empty })?.messages, [question])
    }

    func testPickerReadsOnlySelectedPayloadAndOlderArchivesFillTitlesWhenOpened() throws {
        let store = ChatHistoryStore(directory: directory)
        let article = directory.appending(path: "article.md")
        let older = try store.load(for: article).selectedID
        try store.save(ChatMessage(role: .user, text: "古い画像チャット"), in: older)
        let image = ChatMessage(role: .assistant, text: "画像", imageData: Data(repeating: 42, count: 1_000_000))
        try store.save(image, in: older)
        let selected = UUID()
        try store.create(selected, for: article)
        let answer = ChatMessage(role: .user, text: "選択中")
        try store.save(answer, in: selected)
        let connection = try ChatHistoryTestConnection(directory: directory)
        try connection.execute("DROP TABLE message_titles")
        let reopened = ChatHistoryStore(directory: directory)
        let initial = try reopened.load(for: article)
        XCTAssertEqual(initial.selectedID, selected)
        XCTAssertEqual(initial.sessions.first(where: { $0.id == older })?.displayTitle, L10n.text("Chat.sessions.saved.title"))
        XCTAssertEqual(initial.sessions.first(where: { $0.id == older })?.messages, [])
        XCTAssertEqual(try reopened.select(older, for: article).sessions.first?.messages.last, image)

        try connection.execute("UPDATE messages SET payload = x'ff' WHERE id = '\(image.id.uuidString)'")
        let other = try reopened.select(selected, for: article)
        XCTAssertEqual(other.sessions.map(\.title), ["古い画像チャット", "選択中"])
        XCTAssertEqual(other.sessions.first(where: { $0.id == selected })?.messages, [answer])
        XCTAssertThrowsError(try reopened.select(older, for: article))
        XCTAssertEqual(try reopened.load(for: article).selectedID, selected)
    }

    func testUserTitleMatchingNewChatIsPreservedWhenReopened() throws {
        let store = ChatHistoryStore(directory: directory)
        let article = directory.appending(path: "article.md")
        let empty = try store.load(for: article)
        XCTAssertNil(empty.sessions.first?.title)
        XCTAssertEqual(empty.sessions.first?.displayTitle, L10n.text("Chat.sessions.untitled.title"))

        let literalTitle = "新しいチャット"
        try store.save(ChatMessage(role: .user, text: literalTitle), in: empty.selectedID)
        try store.save(ChatMessage(role: .user, text: "second question"), in: empty.selectedID)
        let reopened = try ChatHistoryStore(directory: directory).load(for: article)
        XCTAssertEqual(reopened.sessions.first?.title, literalTitle)
        XCTAssertEqual(reopened.sessions.first?.displayTitle, literalTitle)
    }

    func testUnreadableHistoryIsReportedAndPreserved() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "history.sqlite3")
        let damaged = Data("unrecognized history".utf8)
        try damaged.write(to: file)
        let store = ChatHistoryStore(directory: directory)
        XCTAssertThrowsError(try store.load(for: directory.appending(path: "example.md")))
        XCTAssertEqual(try Data(contentsOf: file), damaged)
    }
}
