import Combine
import Foundation
import XCTest
@testable import Paopei

@MainActor
final class AppModelTests: XCTestCase {
    func testImageGenerationUsesConversationAndKeepsResultOutOfArticleUntilAdded() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let imageService = MockImageService()
        let model = fixture.makeModel(chatService: imageService,
                             apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        model.load()
        model.chatMessages = [ChatMessage(role: .user, text: "猫の記事です"),
                              ChatMessage(role: .assistant, text: "水彩画が合います")]
        let original = model.editorText
        model.chatInput = "青い背景で描いて"
        model.generateChatImage()
        await waitForGeneration(model)
        let prompt = await imageService.lastPrompt
        XCTAssertTrue(prompt.contains("猫の記事です"))
        XCTAssertTrue(prompt.contains("水彩画が合います"))
        XCTAssertTrue(prompt.contains("青い背景で描いて"))
        XCTAssertEqual(model.chatMessages.last?.imageData, Data([1, 2, 3]))
        XCTAssertEqual(model.editorText, original)
        let restored = fixture.makeModel(apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        restored.load()
        XCTAssertEqual(restored.chatMessages.last, model.chatMessages.last)
    }

    func testImageGenerationSendsBoundedArticleContextForNewConversation() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let imageService = MockImageService()
        let model = fixture.makeModel(chatService: imageService,
                             apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        model.load()
        model.editorText = "本文の先頭" + String(repeating: "あ", count: 12_000) + "送信されない末尾"
        model.chatInput = "この記事に合う画像を作って"
        model.generateChatImage()
        await waitForGeneration(model)
        let prompt = await imageService.lastPrompt
        XCTAssertTrue(prompt.contains("本文の先頭"))
        XCTAssertFalse(prompt.contains("送信されない末尾"))
        XCTAssertTrue(prompt.contains("この記事に合う画像を作って"))
        let article = try XCTUnwrap(prompt.components(separatedBy: "記事:\n").last?.components(separatedBy: "\n会話:").first)
        XCTAssertEqual(article.count, 12_000)
    }

    func testImageGenerationFromEarlierMessagePreservesDraftAndUsesEarlierContext() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let imageService = MockImageService()
        let model = fixture.makeModel(chatService: imageService,
                             apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        model.load()
        let request = ChatMessage(role: .user, text: "猫の絵を作って")
        model.chatMessages = [ChatMessage(role: .assistant, text: "水彩がよいです"), request,
                              ChatMessage(role: .assistant, text: "後の会話")]
        model.chatInput = "書きかけの別の相談"
        model.generateChatImage(from: request.id)
        await waitForGeneration(model)
        let prompt = await imageService.lastPrompt
        XCTAssertTrue(prompt.contains("猫の絵を作って"))
        XCTAssertTrue(prompt.contains("水彩がよいです"))
        XCTAssertFalse(prompt.contains("後の会話"))
        XCTAssertEqual(model.chatInput, "書きかけの別の相談")
        XCTAssertEqual(model.chatMessages.last?.imageData, Data([1, 2, 3]))
    }

    func testImageImportRestoresEditorAndRemovesImageWhenSaveFails() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        model.load()
        let selected = try XCTUnwrap(model.selectedPost)
        let saved = model.savedText
        let edited = FrontMatterParser.replacingField(
            "date", with: "2025-11-12T12:00:00+09:00", in: saved
        ) + "\nUnsaved paragraph"
        model.editorText = edited
        let files = FileManager.default
        let articleDirectory = selected.url.deletingLastPathComponent()
        let movedDirectory = fixture.root.appendingPathComponent("moved-articles")
        try files.moveItem(at: articleDirectory, to: movedDirectory)

        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        let imageDirectory = fixture.root.appendingPathComponent("static/images/posts/2025")
        let imageURL = imageDirectory.appendingPathComponent("11-001.png")
        var copiedImage: Data?
        let observation = model.objectWillChange.sink {
            if copiedImage == nil { copiedImage = try? Data(contentsOf: imageURL) }
        }
        defer { observation.cancel() }

        model.importImages([.data(png, fileExtension: "png")])
        for _ in 0..<100 where model.isImportingImages {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(model.isImportingImages)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(copiedImage, png)
        XCTAssertTrue(try files.contentsOfDirectory(atPath: imageDirectory.path).isEmpty)
        XCTAssertEqual(model.editorText, edited)
        XCTAssertEqual(model.savedText, saved)
        XCTAssertTrue(model.isDirty)

        try files.moveItem(at: movedDirectory, to: articleDirectory)
        try model.save()
        XCTAssertEqual(try String(contentsOf: selected.url, encoding: .utf8), edited)
        XCTAssertFalse(model.isDirty)
    }

    func testUnconfiguredSourceDoesNotLoadOrCreatePosts() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(apiKeyStore: fixture.apiKeyStore)

        XCTAssertEqual(model.sourcePath, "")
        model.loadInBackground()
        XCTAssertFalse(model.isLoadingPosts)
        XCTAssertTrue(model.posts.isEmpty)
        XCTAssertEqual(model.statusMessage, L10n.text("Settings.repository.sourcePath.status"))
        model.createPost(title: "新規記事", category: "")
        XCTAssertEqual((model.errorMessage ?? ""), L10n.text("Posts.new.error.sourceRequired"))
    }

    func testChangingSourceFolderSavesEditsInPreviousRepository() async throws {
        let oldSource = try Fixture()
        defer { oldSource.cleanup() }
        let newSource = try Fixture()
        defer { newSource.cleanup() }
        let model = oldSource.makeModel(apiKeyStore: oldSource.apiKeyStore, sourcePath: oldSource.root.path)
        model.load()
        let previous = try XCTUnwrap(model.selectedPost)
        let edited = model.editorText + "\nNew paragraph"
        model.editorText = edited

        try model.changeSourceFolder(to: newSource.root.path)
        await waitForPostsLoading(model)

        XCTAssertEqual(try String(contentsOf: previous.url, encoding: .utf8), edited)
        XCTAssertEqual(model.sourcePath, newSource.root.path)
        XCTAssertEqual(oldSource.defaults.string(forKey: "sourceRepositoryPath"), newSource.root.path)
        let current = try XCTUnwrap(model.selectedPost)
        XCTAssertTrue(current.url.path.hasPrefix(newSource.root.path + "/"))
        XCTAssertEqual(model.editorText, try String(contentsOf: current.url, encoding: .utf8))
        XCTAssertFalse(model.isDirty)
    }

    func testChangingSourceFolderKeepsPreviousRepositoryAndEditsWhenSaveFails() throws {
        let source = try Fixture()
        defer { source.cleanup() }
        source.defaults.set(source.root.path, forKey: "sourceRepositoryPath")
        let model = source.makeModel(apiKeyStore: source.apiKeyStore)
        model.load()
        let previous = try XCTUnwrap(model.selectedPost)
        let saved = model.savedText
        let edited = model.editorText + "\nNew paragraph"
        model.editorText = edited
        try FileManager.default.moveItem(
            at: previous.url.deletingLastPathComponent(), to: source.root.appendingPathComponent("moved")
        )

        XCTAssertThrowsError(try model.changeSourceFolder(to: source.root.appendingPathComponent("other").path))

        XCTAssertEqual(model.sourcePath, source.root.path)
        XCTAssertEqual(source.defaults.string(forKey: "sourceRepositoryPath"), source.root.path)
        XCTAssertEqual(model.selectedPost, previous)
        XCTAssertEqual(model.editorText, edited)
        XCTAssertEqual(model.savedText, saved)
        XCTAssertTrue(model.isDirty)
        XCTAssertFalse(model.isLoadingPosts)
    }

    func testFeatureStateChangesPropagateToWorkspaceObjectWillChange() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        func assertWorkspaceNotification(
            _ feature: String,
            action: @escaping @MainActor () -> Void
        ) async {
            let change = expectation(description: "\(feature) reaches the workspace")
            change.assertForOverFulfill = true
            let observation = model.objectWillChange.sink { change.fulfill() }
            Task { @MainActor in action() }
            await fulfillment(of: [change], timeout: 1)
            observation.cancel()
        }

        await assertWorkspaceNotification("PostEditorFeature") {
            model.searchQuery = "SwiftUI"
        }
        await assertWorkspaceNotification("ChatFeature") {
            model.chatInput = "記事を確認して"
        }
        await assertWorkspaceNotification("ImageFeature") {
            model.pendingRemoteImage = RemoteImageCandidate(
                imageURL: URL(string: "https://example.com/image.png")!,
                sourcePageURL: nil,
                insertion: .append
            )
        }
        await assertWorkspaceNotification("PublishFeature") {
            model.isPublishing = true
        }
    }

    func testPostYearSectionsSortYearsPreservePostOrderAndPlaceUndatedPostsLast() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        let calendar = Calendar.current
        let year2026 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        let year2025 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 1, day: 1)))
        model.posts = [
            post(title: "2025年の記事", date: year2025, isDraft: false),
            post(title: "日付なしの記事", date: nil, isDraft: false),
            post(title: "2026年の先頭", date: year2026, isDraft: true),
            post(title: "2026年の次", date: year2026, isDraft: false)
        ]

        let sections = model.postYearSections

        XCTAssertEqual(sections.map(\.year), [2026, 2025, nil])
        XCTAssertEqual(sections.map(\.title), [L10n.text("Posts.list.yearHeader.year", String(2026)), L10n.text("Posts.list.yearHeader.year", String(2025)), L10n.text("Posts.list.yearHeader.undated")])
        XCTAssertEqual(sections[0].posts.map(\.title), ["2026年の先頭", "2026年の次"])
        XCTAssertEqual(sections[1].posts.map(\.title), ["2025年の記事"])
        XCTAssertEqual(sections[2].posts.map(\.title), ["日付なしの記事"])
    }

    func testPostYearSectionsApplyFilterAndSearchBeforeGrouping() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        let calendar = Calendar.current
        let year2026 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        let year2024 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 1, day: 1)))
        model.posts = [
            post(title: "公開済みSwift", date: year2026, isDraft: false, slug: "swift-public"),
            post(title: "下書きSwift", date: year2024, isDraft: true, slug: "swift-draft"),
            post(title: "公開済みRust", date: nil, isDraft: false, slug: "rust-public")
        ]
        model.filter = .published
        model.searchQuery = "swift"

        let sections = model.postYearSections

        XCTAssertEqual(sections.map(\.year), [2026])
        XCTAssertEqual(sections.flatMap(\.posts).map(\.title), ["公開済みSwift"])
    }

    func testPostYearSectionsApplyDraftFilterToDatedAndUndatedPosts() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        let draftDate = try XCTUnwrap(
            Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1))
        )
        model.posts = [
            post(title: "公開済みの記事", date: draftDate, isDraft: false),
            post(title: "日付ありの下書き", date: draftDate, isDraft: true),
            post(title: "日付なしの下書き", date: nil, isDraft: true),
            post(title: "日付なしの公開済み記事", date: nil, isDraft: false)
        ]
        model.filter = .drafts

        let sections = model.postYearSections

        XCTAssertEqual(sections.map(\.year), [2026, nil])
        XCTAssertEqual(sections[0].posts.map(\.title), ["日付ありの下書き"])
        XCTAssertEqual(sections[1].title, L10n.text("Posts.list.yearHeader.undated"))
        XCTAssertEqual(sections[1].posts.map(\.title), ["日付なしの下書き"])
    }

    func testBackgroundLoadSelectsFirstPostAndReturnsToIdle() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )

        model.loadInBackground()
        XCTAssertTrue(model.isLoadingPosts)
        await waitForPostsLoading(model)

        XCTAssertFalse(model.isLoadingPosts)
        XCTAssertEqual(model.posts.count, 2)
        XCTAssertNotNil(model.selectedPost)
        XCTAssertEqual(model.statusMessage, model.selectedPost?.relativePath)
    }

    func testRepeatedBackgroundLoadsLeaveTheNewestLoadApplied() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )

        model.loadInBackground()
        model.loadInBackground()
        await waitForPostsLoading(model)

        XCTAssertFalse(model.isLoadingPosts)
        XCTAssertEqual(model.posts.count, 2)
        XCTAssertNotNil(model.selectedPost)
    }

    func testCreatePostLoadsAndSelectsNewDraftInBackground() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()

        model.createPost(title: "非同期の新規下書き", category: "tech")
        await waitForPostsLoading(model)

        XCTAssertEqual(model.posts.count, 3)
        XCTAssertEqual(model.selectedPost?.title, "非同期の新規下書き")
        XCTAssertFalse(model.isDirty)
    }

    func testSavedTemplateSurvivesRelaunchAndOnlyChangesNewArticles() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        model.articlePromptDraft.newArticleTemplate = "# 独自の見出し\n\n本文のひな形"
        XCTAssertEqual(model.articlePromptSettings, .defaults)
        model.beginEditingArticlePrompts()
        XCTAssertEqual(model.articlePromptDraft, .defaults)

        model.articlePromptDraft.newArticleTemplate = "# 独自の見出し\n\n本文のひな形"
        try model.saveArticlePrompts()
        let restored = fixture.makeModel(apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        restored.createPost(title: "テンプレートの確認", category: "tech")
        await waitForPostsLoading(restored)

        let posts = try BlogRepository(root: fixture.root).loadPosts()
        let created = try XCTUnwrap(posts.first(where: { $0.title == "テンプレートの確認" }))
        let markdown = try BlogRepository(root: fixture.root).read(created)
        XCTAssertTrue(markdown.hasSuffix("# 独自の見出し\n\n本文のひな形\n"))
        XCTAssertTrue(markdown.contains("draft: true"))
        XCTAssertFalse(markdown.contains(ArticlePromptSettings.defaults.newArticleTemplate))
        XCTAssertEqual(try String(contentsOf: fixture.root.appendingPathComponent("content/posts/2026/a.md"), encoding: .utf8), fixture.markdown)
    }

    func testAIEditUsesSavedInstructionsRatherThanUnsavedSettingsDraft() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let state = MockChatState(responses: [fixture.markdown])
        let model = fixture.makeModel(
            chatService: MockChatService(state: state),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        let post = try XCTUnwrap(model.posts.first(where: { $0.title == "記事A" }))
        try model.select(post)
        model.articlePromptDraft.editingInstructions = "見出しを保って文章を短くしてください。"
        try model.saveArticlePrompts()
        model.articlePromptDraft.editingInstructions = "まだ保存しない指示"
        model.chatMode = .edit
        model.chatInput = "本文を整えて"
        model.sendChat()
        await waitForGeneration(model)

        let requests = await state.recordedRequests()
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.editingInstructions, "見出しを保って文章を短くしてください。")
        XCTAssertNotNil(model.chatProposal)
    }

    func testConsultationUsesHistoryAndSavedPersona() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let state = MockChatState(responses: ["最初の回答", "次の回答"])
        let model = fixture.makeModel(
            chatService: MockChatService(state: state),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.personaDraft = "端的な一人称"
        try model.savePersona()

        model.chatInput = "最初の相談"
        model.sendChat()
        await waitForGeneration(model)
        model.chatInput = "続きの相談"
        model.sendChat()
        await waitForGeneration(model)

        let requests = await state.recordedRequests()
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[0].mode, .consultation)
        XCTAssertEqual(requests[0].persona, "端的な一人称")
        XCTAssertTrue(requests[1].history.contains(where: { $0.text == "最初の回答" }))
        XCTAssertEqual(model.chatMessages.last?.text, "次の回答")

        let restored = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        XCTAssertEqual(restored.personaText, "端的な一人称")
    }

    func testArticleKeepsMultipleIndependentChatSessions() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let state = MockChatState(responses: ["最初の回答", "次の回答"])
        let model = fixture.makeModel(
            chatService: MockChatService(state: state),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()

        model.chatInput = "最初の相談"
        model.sendChat()
        await waitForGeneration(model)
        let firstSessionID = try XCTUnwrap(model.selectedChatSessionID)
        XCTAssertEqual(model.chatSessions.count, 1)
        XCTAssertEqual(model.chatSessions[0].title, "最初の相談")

        model.createChatSession()
        let secondSessionID = try XCTUnwrap(model.selectedChatSessionID)
        XCTAssertNotEqual(firstSessionID, secondSessionID)
        XCTAssertTrue(model.chatMessages.isEmpty)

        model.chatInput = "別テーマの相談"
        model.sendChat()
        await waitForGeneration(model)
        XCTAssertEqual(model.chatSessions.count, 2)
        XCTAssertEqual(model.chatMessages.last?.text, "次の回答")

        model.selectChatSession(firstSessionID)
        XCTAssertEqual(model.chatMessages.last?.text, "最初の回答")

        let requests = await state.recordedRequests()
        XCTAssertEqual(requests.count, 2)
        XCTAssertFalse(requests[1].history.contains(where: { $0.text == "最初の回答" }))

        let restored = fixture.makeModel(apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        restored.load()
        XCTAssertEqual(restored.selectedChatSessionID, firstSessionID)
        XCTAssertEqual(restored.chatMessages, model.chatMessages)
        XCTAssertEqual(restored.chatSessions.map(\.title), ["最初の相談", "別テーマの相談"])

        model.deleteSelectedChatSession()
        XCTAssertEqual(model.chatSessions.count, 1)
        XCTAssertEqual(model.selectedChatSessionID, secondSessionID)
        XCTAssertEqual(model.chatMessages.last?.text, "次の回答")
        let afterDeletion = fixture.makeModel(apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        afterDeletion.load()
        XCTAssertEqual(afterDeletion.chatSessions.map(\.id), [secondSessionID])
        XCTAssertEqual(afterDeletion.chatMessages, model.chatMessages)
    }

    func testSendingAfterAYearRefreshesOpenConversationBeforeBuildingRequest() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        let archive = ChatHistoryStore(directory: fixture.root.appending(path: "chat-history"), now: { clock })
        let state = MockChatState(responses: ["古い回答", "新しい回答"])
        let model = AppModel(defaults: fixture.defaults, chatHistoryStore: archive, chatService: MockChatService(state: state),
                             apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        model.load()
        model.chatInput = "去年の質問"
        model.sendChat()
        await waitForGeneration(model)
        let oldID = model.selectedChatSessionID
        clock = clock.addingTimeInterval(366 * 86_400)
        model.chatInput = "新しい質問"
        model.sendChat()
        await waitForGeneration(model)
        let requests = await state.recordedRequests()
        XCTAssertEqual(requests.last?.history, [])
        XCTAssertNotEqual(model.selectedChatSessionID, oldID)
        XCTAssertEqual(model.chatMessages.map(\.text), ["新しい質問", "新しい回答"])
        XCTAssertNil(model.errorMessage)
        let stored = try archive.load(for: XCTUnwrap(model.selectedPost?.url))
        XCTAssertEqual(stored.sessions.first?.messages, model.chatMessages)
    }

    func testCreatingAChatAfterExpiryRemovesTheOldConversationFromThePicker() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        let archive = ChatHistoryStore(directory: fixture.root.appending(path: "chat-history"), now: { clock })
        let model = AppModel(defaults: fixture.defaults, chatHistoryStore: archive,
                             apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        model.load()
        let post = try XCTUnwrap(model.selectedPost)
        let oldID = try XCTUnwrap(model.selectedChatSessionID)
        try archive.save(ChatMessage(role: .user, text: "去年の質問"), in: oldID)
        try model.select(post)
        XCTAssertEqual(model.chatMessages.first?.text, "去年の質問")

        clock = clock.addingTimeInterval(366 * 86_400)
        model.createChatSession()
        let newID = try XCTUnwrap(model.selectedChatSessionID)
        model.selectChatSession(oldID)
        XCTAssertFalse(model.chatSessions.contains { $0.id == oldID })
        XCTAssertEqual(model.selectedChatSessionID, newID)
        XCTAssertTrue(model.chatMessages.isEmpty)
    }

    func testDeletingGeneratingConversationDiscardsResponsesAndNextRequestStartsFresh() async throws {
        enum Response: CaseIterable { case text, partialError, edit, image, error }
        for kind in Response.allCases {
            let fixture = try Fixture()
            defer { fixture.cleanup() }
            let state = MockChatState(responses: [kind == .edit ? fixture.markdown : "完了", "新しい回答"])
            let service: any ChatDraftServing
            switch kind {
            case .text, .edit: service = MockChatService(state: state)
            case .partialError: service = PartialThenThrowChatService()
            case .image: service = MockImageService()
            case .error: service = ThrowingChatService()
            }
            let model = fixture.makeModel(chatService: service, apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
            model.load()
            let article = try XCTUnwrap(model.selectedPost?.url)
            let deleted = try XCTUnwrap(model.selectedChatSessionID)
            model.chatMode = kind == .edit ? .edit : .consultation
            model.chatInput = "削除する会話"
            if kind == .image { model.generateChatImage() } else { model.sendChat() }
            let replacement = try fixture.historyStore.delete(deleted, selecting: nil, for: article).selectedID
            await waitForGeneration(model)
            XCTAssertFalse(model.isGenerating)
            XCTAssertEqual(model.selectedChatSessionID, replacement)
            XCTAssertTrue(model.chatMessages.isEmpty)
            XCTAssertNil(model.chatProposal)
            XCTAssertEqual(try fixture.historyStore.load(for: article).sessions.flatMap(\.messages), [])
            if kind == .text {
                model.chatInput = "次の質問"
                model.sendChat()
                await waitForGeneration(model)
                let requests = await state.recordedRequests()
                XCTAssertEqual(requests.last?.history, [])
                XCTAssertEqual(model.chatMessages.map(\.text), ["次の質問", "新しい回答"])
            }
        }
    }

    func testLockedHistoryKeepsDraftThenRetriesCompletedAnswerInOriginalConversation() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let state = MockChatState(responses: ["回答"])
        let model = fixture.makeModel(chatService: MockChatService(state: state), apiKeyStore: fixture.apiKeyStore,
                                      sourcePath: fixture.root.path)
        model.load()
        let article = try XCTUnwrap(model.selectedPost?.url)
        let session = try XCTUnwrap(model.selectedChatSessionID)
        let connection = try ChatHistoryTestConnection(directory: fixture.root.appending(path: "chat-history"))
        try connection.execute("BEGIN IMMEDIATE")
        model.chatInput = "保持する質問"
        model.sendChat()
        XCTAssertEqual(model.chatInput, "保持する質問")
        XCTAssertFalse(model.isGenerating)
        XCTAssertTrue(model.chatMessages.isEmpty)
        let noRequests = await state.recordedRequests()
        XCTAssertTrue(noRequests.isEmpty)
        try connection.execute("ROLLBACK")

        model.sendChat()
        try connection.execute("BEGIN IMMEDIATE")
        await waitForGeneration(model)
        XCTAssertEqual(model.chatMessages.map(\.text), ["保持する質問", "回答"])
        let next = try XCTUnwrap(model.posts.first { $0.url != article })
        try model.select(next)
        try connection.execute("ROLLBACK")
        let archive = fixture.historyStore
        var messages: [ChatMessage] = []
        for _ in 0..<50 {
            messages = try archive.load(for: article).sessions.first(where: { $0.id == session })?.messages ?? []
            if messages.count == 2 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(messages.map(\.text), ["保持する質問", "回答"])
        XCTAssertEqual(try archive.load(for: next.url).sessions.flatMap(\.messages), [])
    }

    func testRetryDiscardsQueuedAnswerWhenItsSessionWasDeletedDuringOutage() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let state = MockChatState(responses: ["保存待ちの回答", "新規回答"])
        let model = fixture.makeModel(chatService: MockChatService(state: state), apiKeyStore: fixture.apiKeyStore,
                                      sourcePath: fixture.root.path)
        model.load()
        let old = try XCTUnwrap(model.selectedChatSessionID)
        let article = try XCTUnwrap(model.selectedPost?.url)
        let connection = try ChatHistoryTestConnection(directory: fixture.root.appending(path: "chat-history"))
        model.chatInput = "元の質問"
        model.sendChat()
        try connection.execute("BEGIN IMMEDIATE")
        await waitForGeneration(model)
        XCTAssertEqual(model.chatMessages.last?.text, "保存待ちの回答")
        try connection.execute("ROLLBACK")
        let archive = fixture.historyStore
        let fresh = try archive.delete(old, selecting: nil, for: article).selectedID
        model.chatInput = "次の質問"
        model.sendChat()
        await waitForGeneration(model)
        XCTAssertEqual(model.selectedChatSessionID, fresh)
        XCTAssertEqual(model.chatMessages.map(\.text), ["次の質問", "新規回答"])
        let requests = await state.recordedRequests()
        XCTAssertEqual(requests.last?.history, [])
        XCTAssertEqual(try archive.load(for: article).sessions.first?.messages, model.chatMessages)
    }

    func testFailedInitialLoadRecoversRealSessionBeforeSending() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let first = fixture.makeModel(apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        first.load()
        let original = try XCTUnwrap(first.selectedChatSessionID)
        let earlier = ChatMessage(role: .user, text: "履歴")
        try fixture.historyStore.save(earlier, in: original)
        let connection = try ChatHistoryTestConnection(directory: fixture.root.appending(path: "chat-history"))
        try connection.execute("BEGIN EXCLUSIVE")
        let state = MockChatState(responses: ["回答"])
        let model = fixture.makeModel(chatService: MockChatService(state: state), apiKeyStore: fixture.apiKeyStore,
                                      sourcePath: fixture.root.path)
        model.load()
        XCTAssertNil(model.selectedChatSessionID)
        model.chatInput = "続き"
        model.sendChat()
        XCTAssertEqual(model.chatInput, "続き")
        try connection.execute("ROLLBACK")
        model.sendChat()
        await waitForGeneration(model)
        let requests = await state.recordedRequests()
        XCTAssertEqual(requests.first?.history, [earlier])
        XCTAssertEqual(model.selectedChatSessionID, original)
        XCTAssertEqual(model.chatMessages.map(\.text), ["履歴", "続き", "回答"])
    }

    func testEmptyPersonaDoesNotReadRepositoryFiles() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )

        XCTAssertEqual(model.personaText, "")
        model.personaDraft = ""
        try model.savePersona()
        XCTAssertEqual(model.personaText, "")
    }

    func testEditProposalRejectsManualChangesAndIsNotSilentlyReplaced() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let candidate = fixture.markdown.replacingOccurrences(of: "本文A", with: "更新本文")
        let state = MockChatState(responses: [candidate])
        let model = fixture.makeModel(
            chatService: MockChatService(state: state),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.chatMode = .edit
        model.chatInput = "本文を更新して"
        model.sendChat()
        await waitForGeneration(model)
        let proposal = try XCTUnwrap(model.chatProposal)

        model.chatInput = "別の編集"
        model.sendChat()
        XCTAssertEqual(model.chatProposal, proposal)
        XCTAssertTrue(model.chatMessages.contains(where: { $0.text == L10n.text("Chat.proposal.status.pending") }))

        model.editorText += "手編集"
        model.applyProposal()
        XCTAssertNotNil(model.chatProposal)
        XCTAssertEqual(model.errorMessage, L10n.text("Chat.proposal.error.postChanged"))
    }

    func testApplyingEditProposalSavesMarkdownAndRefreshesPostMetadata() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let candidate = fixture.markdown
            .replacingOccurrences(of: "記事A", with: "保存済みの記事A")
            .replacingOccurrences(of: "本文A", with: "保存済みの本文")
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [candidate])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        try model.select(try XCTUnwrap(model.posts.first(where: { $0.title == "記事A" })))
        let selectedURL = try XCTUnwrap(model.selectedPost?.url)
        model.chatMode = .edit
        model.chatInput = "本文を更新して"
        model.sendChat()
        await waitForGeneration(model)

        model.applyProposal()

        XCTAssertEqual(try String(contentsOf: selectedURL, encoding: .utf8), candidate)
        XCTAssertEqual(model.editorText, candidate)
        XCTAssertEqual(model.savedText, candidate)
        XCTAssertFalse(model.isDirty)
        XCTAssertNil(model.chatProposal)
        XCTAssertEqual(model.selectedPost?.title, "保存済みの記事A")
        XCTAssertEqual(
            model.posts.first(where: { $0.url == selectedURL })?.title,
            "保存済みの記事A"
        )
    }

    func testReloadRefreshesCleanEditorAndSidebarAfterExternalMarkdownWrite() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        let selectedURL = try XCTUnwrap(model.selectedPost?.url)
        let originalTitle = try XCTUnwrap(model.selectedPost?.title)
        let externallyUpdated = model.editorText
            .replacingOccurrences(of: originalTitle, with: "外部更新された記事")
            .replacingOccurrences(of: "本文A", with: "外部更新された本文。十分に長くしてファイルサイズも変えます。")
        try externallyUpdated.write(to: selectedURL, atomically: true, encoding: .utf8)

        model.load()

        XCTAssertEqual(model.editorText, externallyUpdated)
        XCTAssertEqual(model.savedText, externallyUpdated)
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(model.selectedPost?.title, "外部更新された記事")
        XCTAssertEqual(
            model.posts.first(where: { $0.url == selectedURL })?.title,
            "外部更新された記事"
        )
    }

    func testFailedPostSelectionKeepsEditsAndChatOnOriginalArticle() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        model.load()
        let original = try XCTUnwrap(model.selectedPost)
        let other = try XCTUnwrap(model.posts.first(where: { $0.url != original.url }))
        let otherContents = try Data(contentsOf: other.url)
        try FileManager.default.removeItem(at: other.url)

        let edited = model.editorText + "\nNew paragraph"
        model.editorText = edited
        let selection = model.editorSelectionRequest
        let sessionID = try XCTUnwrap(model.selectedChatSessionID)
        let messages = [ChatMessage(role: .user, text: "Earlier question")]
        model.chatMessages = messages
        let proposal = ChatProposal(postURL: original.url, baseMarkdown: edited, markdown: edited + "!")
        model.chatProposal = proposal
        model.chatInput = "Follow-up"

        XCTAssertThrowsError(try model.select(other))

        XCTAssertEqual(model.selectedPost, original)
        XCTAssertEqual(model.editorText, edited)
        XCTAssertEqual(model.savedText, edited)
        XCTAssertEqual(try String(contentsOf: original.url, encoding: .utf8), edited)
        XCTAssertEqual(model.editorSelectionRequest, selection)
        XCTAssertEqual(model.selectedChatSessionID, sessionID)
        XCTAssertEqual(model.chatMessages, messages)
        XCTAssertEqual(model.chatProposal, proposal)
        XCTAssertEqual(model.chatInput, "Follow-up")

        try otherContents.write(to: other.url)
        let nextEdit = edited + "\nAnother paragraph"
        model.editorText = nextEdit
        try model.save()
        XCTAssertEqual(try Data(contentsOf: other.url), otherContents)
        XCTAssertEqual(try String(contentsOf: original.url, encoding: .utf8), nextEdit)
    }

    func testReselectingEditedArticleSavesAndKeepsEditedText() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        model.load()
        let post = try XCTUnwrap(model.selectedPost)
        let edited = model.editorText + "\nNew paragraph"
        model.editorText = edited

        try model.select(post)

        XCTAssertEqual(model.editorText, edited)
        XCTAssertEqual(model.savedText, edited)
        XCTAssertEqual(try String(contentsOf: post.url, encoding: .utf8), edited)
    }

    func testSelectingArticleThroughSymlinkReadsSavedEdits() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        model.load()
        let original = try XCTUnwrap(model.selectedPost)
        let alias = try XCTUnwrap(model.posts.first(where: { $0.url != original.url }))
        try FileManager.default.removeItem(at: alias.url)
        try FileManager.default.createSymbolicLink(at: alias.url, withDestinationURL: original.url)
        let edited = model.editorText + "\nNew paragraph"
        model.editorText = edited

        try model.select(alias)

        XCTAssertEqual(model.selectedPost?.url, alias.url)
        XCTAssertEqual(model.editorText, edited)
        XCTAssertEqual(model.savedText, edited)
    }

    func testSwitchingPostRestoresChatForEachPostAndDiscardsProposal() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let candidate = fixture.markdown.replacingOccurrences(of: "本文A", with: "更新本文")
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [candidate])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.chatMode = .edit
        model.chatInput = "更新"
        model.sendChat()
        await waitForGeneration(model)
        XCTAssertNotNil(model.chatProposal)
        let initialHistory = model.chatMessages

        let other = try XCTUnwrap(model.posts.first(where: { $0.url != model.selectedPost?.url }))
        try model.select(other)

        XCTAssertNil(model.chatProposal)
        XCTAssertTrue(model.chatMessages.isEmpty)
        XCTAssertEqual(model.selectedPost?.url, other.url)

        model.chatInput = "別の記事の相談"
        model.sendChat()
        await waitForGeneration(model)
        let otherHistory = model.chatMessages

        let initial = try XCTUnwrap(model.posts.first(where: { $0.url != other.url }))
        try model.select(initial)

        XCTAssertEqual(model.selectedPost?.url, initial.url)
        XCTAssertEqual(model.chatMessages, initialHistory)
        XCTAssertNil(model.chatProposal)

        let restored = fixture.makeModel(apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        restored.load()
        try restored.select(initial)
        XCTAssertEqual(restored.chatMessages, initialHistory)
        XCTAssertNil(restored.chatProposal)
        try restored.select(other)
        XCTAssertEqual(restored.chatMessages, otherHistory)

        try model.select(other)
        XCTAssertEqual(model.chatMessages, otherHistory)
    }

    func testUnavailableServiceCannotSend() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: UnavailableChatService(),
            apiKeyStore: InMemoryAPIKeyStore(),
            sourcePath: fixture.root.path
        )
        model.load()
        model.chatInput = "相談"

        XCTAssertFalse(model.canSendChat)
        model.sendChat()
        XCTAssertEqual(model.openRouterAPIKeyStatus, .missing)
        XCTAssertEqual(model.chatMessages.last?.text, L10n.text("Chat.composer.error.missingKey"))
    }

    func testKeychainFailureStatusDisablesChatWithoutExposingSecret() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: FailingAPIKeyStore(),
            sourcePath: fixture.root.path
        )
        model.load()
        model.chatInput = "相談"

        XCTAssertEqual(model.openRouterAPIKeyStatus, .keychainError)
        XCTAssertFalse(model.canSendChat)
        model.sendChat()
        XCTAssertEqual(model.chatMessages.last?.text, L10n.text("Chat.openRouter.error.readKey"))
    }

    func testAvailabilityReadsKeyStoreOnlyDuringExplicitRefresh() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let keyStore = CountingAPIKeyStore(value: "fake-key")
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: keyStore,
            sourcePath: fixture.root.path
        )
        XCTAssertEqual(keyStore.loadCount, 1)

        for _ in 0..<20 {
            _ = model.chatAvailability
            _ = model.isChatAvailable
            _ = model.canSendChat
        }
        XCTAssertEqual(keyStore.loadCount, 1)

        model.prepareAISettings()
        XCTAssertEqual(keyStore.loadCount, 2)
    }

    func testGenerationCanBeCancelled() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: DelayedChatService(response: "遅い回答", delay: .seconds(1)),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.chatInput = "相談"
        model.sendChat()
        XCTAssertTrue(model.isGenerating)

        model.cancelChatGeneration()
        try await Task.sleep(for: .milliseconds(20))

        XCTAssertFalse(model.isGenerating)
        XCTAssertFalse(model.chatMessages.contains(where: { $0.text == "遅い回答" }))
        XCTAssertFalse(model.chatMessages.contains(where: { $0.text == "相談" }))
    }

    func testCancellingConsultationKeepsGeneratedStreamText() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: PartialThenWaitChatService(),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.chatInput = "途中で止める相談"
        model.sendChat()
        for _ in 0..<100 where !model.chatMessages.contains(where: { $0.text == "途中までの回答" }) {
            await Task.yield()
        }

        model.cancelChatGeneration()

        XCTAssertFalse(model.isGenerating)
        XCTAssertTrue(model.chatMessages.contains(where: { $0.role == .user && $0.text == "途中で止める相談" }))
        XCTAssertTrue(model.chatMessages.contains(where: { $0.role == .assistant && $0.text == "途中までの回答" }))
        let restored = fixture.makeModel(apiKeyStore: fixture.apiKeyStore, sourcePath: fixture.root.path)
        restored.load()
        XCTAssertEqual(restored.chatMessages, model.chatMessages)
    }

    func testConsultationStreamErrorKeepsGeneratedTextAndShowsError() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: PartialThenThrowChatService(),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.chatInput = "失敗するストリーム"
        model.sendChat()
        await waitForGeneration(model)

        XCTAssertFalse(model.isGenerating)
        XCTAssertTrue(model.chatMessages.contains(where: { $0.role == .assistant && $0.text == "途中までの回答" }))
        XCTAssertEqual(model.chatMessages.last?.role, .system)
        XCTAssertTrue(model.chatMessages.last?.text.contains("ストリーム失敗") == true)
    }

    func testGenerationStateChangesFromTrueToFalseAfterSuccess() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: ["成功した回答"])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.chatInput = "相談"

        model.sendChat()
        XCTAssertTrue(model.isGenerating)
        await waitForGeneration(model)

        XCTAssertFalse(model.isGenerating)
        XCTAssertEqual(model.chatMessages.last?.role, .assistant)
        XCTAssertEqual(model.chatMessages.last?.text, "成功した回答")
    }

    func testThrownGenerationEndsWithSystemError() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: ThrowingChatService(),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.chatInput = "失敗する相談"

        model.sendChat()
        XCTAssertTrue(model.isGenerating)
        await waitForGeneration(model)

        XCTAssertFalse(model.isGenerating)
        XCTAssertEqual(model.chatMessages.last?.role, .system)
        XCTAssertTrue(model.chatMessages.last?.text.contains("テスト生成失敗") == true)
    }

    func testEmptyConsultationEndsWithSystemError() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: EmptyChatService(),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.chatInput = "空になる相談"

        model.sendChat()
        await waitForGeneration(model)

        XCTAssertFalse(model.isGenerating)
        XCTAssertEqual(model.chatMessages.last?.role, .system)
        XCTAssertEqual(model.chatMessages.last?.text, L10n.text("Chat.message.error.emptyResponse"))
    }

    func testInvalidEditResponseEndsWithSystemError() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: ["Front Matterのない本文"])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.chatMode = .edit
        model.chatInput = "編集"

        model.sendChat()
        await waitForGeneration(model)

        XCTAssertFalse(model.isGenerating)
        XCTAssertNil(model.chatProposal)
        XCTAssertEqual(model.chatMessages.last?.role, .system)
        XCTAssertEqual(model.chatMessages.last?.text, L10n.text("Chat.proposal.error.missingFrontMatter"))
    }

    func testCancelledUserMessageIsNotIncludedInNextRequestHistory() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let state = CancelThenRecordState()
        let model = fixture.makeModel(
            chatService: CancelThenRecordService(state: state),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.chatInput = "取り消す相談"
        model.sendChat()
        for _ in 0..<100 {
            if await state.requestCount() == 1 { break }
            await Task.yield()
        }

        model.cancelChatGeneration()
        model.chatInput = "次の相談"
        model.sendChat()
        await waitForGeneration(model)

        let requests = await state.recordedRequests()
        XCTAssertEqual(requests.count, 2)
        XCTAssertFalse(requests[1].history.contains(where: { $0.text == "取り消す相談" }))
        XCTAssertEqual(model.chatMessages.last?.text, "次の回答")
    }

    func testGenerationResultIsDiscardedWhenBodyChanges() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: DelayedChatService(response: "回答", delay: .milliseconds(20)),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.chatInput = "相談"
        model.sendChat()
        model.editorText += "手編集"
        try await Task.sleep(for: .milliseconds(40))
        await waitForGeneration(model)

        XCTAssertFalse(model.chatMessages.contains(where: { $0.text == "回答" }))
        XCTAssertTrue(model.chatMessages.contains(where: { $0.text == L10n.text("Chat.message.error.postChanged") }))
    }

    func testSaveRefreshesSelectedPostPreviewImages() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let imageURL = fixture.root.appendingPathComponent("static/images/posts/2026/10-001.png")
        try FileManager.default.createDirectory(
            at: imageURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data([1]).write(to: imageURL)
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        XCTAssertTrue(model.selectedPost?.previewImages.isEmpty == true)

        model.editorText += "\n![](/images/posts/2026/10-001.png)\n"
        try model.save()

        XCTAssertEqual(
            model.selectedPost?.previewImages.map(\.publicPath),
            ["/images/posts/2026/10-001.png"]
        )
        XCTAssertEqual(
            model.posts.first(where: { $0.url == model.selectedPost?.url })?.previewImages.map(\.publicPath),
            ["/images/posts/2026/10-001.png"]
        )
    }

    func testFinderImageDeletionAutomaticallyRefreshesReferencedImageState() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let imageURL = fixture.root.appendingPathComponent("static/images/posts/2026/10-001.png")
        try FileManager.default.createDirectory(
            at: imageURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data([1]).write(to: imageURL)
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.editorText += "\n![](/images/posts/2026/10-001.png)\n"
        try model.save()

        try FileManager.default.removeItem(at: imageURL)
        for _ in 0..<100 where model.statusMessage != L10n.text("Images.library.status.reloaded") {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(model.referencedImages.map(\.publicPath), ["/images/posts/2026/10-001.png"])
        XCTAssertFalse(model.referencedImages[0].exists)
        XCTAssertTrue(model.selectedPost?.previewImages.isEmpty == true)
        XCTAssertTrue(model.posts.first(where: { $0.url == model.selectedPost?.url })?.previewImages.isEmpty == true)
        XCTAssertFalse(model.isDirty)
        XCTAssertTrue(model.editorText.contains("![](/images/posts/2026/10-001.png)"))
        XCTAssertEqual(model.statusMessage, L10n.text("Images.library.status.reloaded"))
    }

    func testImportImagesRefreshesSelectedPostPreviewImages() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let sourceImage = fixture.root.appendingPathComponent("incoming.png")
        try Data([1, 2, 3]).write(to: sourceImage)
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()

        model.importImages([sourceImage])
        for _ in 0..<100 where model.isImportingImages {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertFalse(model.isImportingImages)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.selectedPost?.previewImages.count, 1)
        XCTAssertEqual(
            model.posts.first(where: { $0.url == model.selectedPost?.url })?.previewImages.count,
            1
        )
        XCTAssertTrue(model.editorText.contains("![](/images/posts/"))
    }

    func testImportDroppedImageDataAppendsMarkdownAndRefreshesImageList() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.editorText = FrontMatterParser.replacingField(
            "date",
            with: "2025-11-12T12:00:00+09:00",
            in: model.editorText
        )

        model.importImages([.data(Data([1, 2, 3]), fileExtension: "png")])
        for _ in 0..<100 where model.isImportingImages {
            try await Task.sleep(for: .milliseconds(10))
        }

        let markdown = "![](/images/posts/2025/11-001.png)"
        XCTAssertNil(model.errorMessage)
        XCTAssertTrue(model.editorText.contains(markdown))
        XCTAssertEqual(model.referencedImages.map(\.publicPath), ["/images/posts/2025/11-001.png"])
        XCTAssertEqual(model.selectedPost?.previewImages.map(\.publicPath), ["/images/posts/2025/11-001.png"])
        XCTAssertEqual(try String(contentsOf: model.selectedPost!.url, encoding: .utf8), model.editorText)
    }

    func testReferencedImageListPublishesNewImageAfterDroppedDataImport() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.editorText = FrontMatterParser.replacingField(
            "date",
            with: "2025-11-12T12:00:00+09:00",
            in: model.editorText
        )

        let listUpdated = expectation(description: "referenced image list is published")
        listUpdated.assertForOverFulfill = false
        var observation: AnyCancellable?
        observation = model.objectWillChange
            .sink { _ in
                DispatchQueue.main.async {
                    if model.referencedImages.contains(where: { $0.publicPath == "/images/posts/2025/11-001.png" }) {
                        listUpdated.fulfill()
                    }
                }
            }

        model.importImages([.data(Data([1, 2, 3]), fileExtension: "png")])
        await fulfillment(of: [listUpdated], timeout: 1)
        for _ in 0..<100 where model.isImportingImages {
            try await Task.sleep(for: .milliseconds(10))
        }
        observation?.cancel()

        XCTAssertFalse(model.isImportingImages)
        XCTAssertEqual(model.referencedImages.map(\.publicPath), ["/images/posts/2025/11-001.png"])
    }

    func testPastedImageIsSavedAndMarkdownReplacesEditorSelection() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.editorText = FrontMatterParser.replacingField(
            "date",
            with: "2025-11-12T12:00:00+09:00",
            in: model.editorText
        )
        let selection = (model.editorText as NSString).range(of: "本文A")

        XCTAssertTrue(model.importPastedImages(
            [.data(Data([1, 2, 3]), fileExtension: "png")],
            replacing: selection
        ))
        for _ in 0..<100 where model.isImportingImages {
            try await Task.sleep(for: .milliseconds(10))
        }

        let markdown = "![](/images/posts/2025/11-001.png)"
        XCTAssertFalse(model.editorText.contains("本文A"))
        XCTAssertTrue(model.editorText.contains(markdown))
        XCTAssertEqual(model.savedText, model.editorText)
        XCTAssertEqual(
            model.editorSelectionRequest?.range,
            NSRange(location: selection.location + (markdown as NSString).length, length: 0)
        )
        XCTAssertEqual(try String(contentsOf: model.selectedPost!.url, encoding: .utf8), model.editorText)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: fixture.root.appendingPathComponent("static/images/posts/2025/11-001.png").path
        ))
    }

    func testOpenRouterSettingsUseDedicatedDefaultsAndInMemoryKeyStore() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let keyStore = InMemoryAPIKeyStore()
        let model = fixture.makeModel(
            chatService: SettingsChatService(models: nil),
            apiKeyStore: keyStore,
            sourcePath: fixture.root.path
        )
        model.prepareAISettings()
        XCTAssertFalse(model.hasSavedOpenRouterAPIKey)
        XCTAssertEqual(model.openRouterModelID, OpenRouterSettingsStore.defaultModelID)

        try model.saveAISettings(apiKey: "fake-secret-key", modelID: " provider/custom ")

        XCTAssertEqual(try keyStore.load(), "fake-secret-key")
        XCTAssertEqual(model.openRouterModelID, "provider/custom")
        XCTAssertTrue(model.hasSavedOpenRouterAPIKey)
        let persisted = fixture.defaults.persistentDomain(forName: fixture.suiteName) ?? [:]
        XCTAssertFalse(String(describing: persisted).contains("fake-secret-key"))

        model.fetchOpenRouterModels()
        for _ in 0..<100 where model.isFetchingOpenRouterModels { await Task.yield() }
        XCTAssertEqual(model.openRouterModelID, "provider/custom")
        XCTAssertEqual(model.aiSettingsMessage, OpenRouterError.network.localizedDescription)

        let restored = fixture.makeModel(
            chatService: SettingsChatService(models: []),
            apiKeyStore: keyStore,
            sourcePath: fixture.root.path
        )
        restored.prepareAISettings()
        XCTAssertEqual(restored.openRouterModelID, "provider/custom")
        XCTAssertTrue(restored.hasSavedOpenRouterAPIKey)

        try restored.deleteOpenRouterAPIKey()
        try restored.deleteOpenRouterAPIKey()
        XCTAssertNil(try keyStore.load())
        XCTAssertFalse(restored.hasSavedOpenRouterAPIKey)
    }

    func testMarkdownEditorFontSizeUpdatesAndRestoresFromSettings() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )

        model.setMarkdownEditorFontSize(19)

        XCTAssertEqual(model.markdownEditorFontSize, 19)
        let restored = fixture.makeModel(
            chatService: MockChatService(state: MockChatState(responses: [])),
            apiKeyStore: fixture.apiKeyStore,
            sourcePath: fixture.root.path
        )
        XCTAssertEqual(restored.markdownEditorFontSize, 19)
    }

    func testSavingAISettingsCancelsGeneration() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let keyStore = InMemoryAPIKeyStore(value: "existing-fake-key")
        let model = fixture.makeModel(
            chatService: DelayedChatService(response: "遅い回答", delay: .seconds(1)),
            apiKeyStore: keyStore,
            sourcePath: fixture.root.path
        )
        model.load()
        model.chatInput = "取り消される相談"
        model.sendChat()
        XCTAssertTrue(model.isGenerating)

        try model.saveAISettings(apiKey: "fake-secret-key", modelID: "")

        XCTAssertFalse(model.isGenerating)
        XCTAssertFalse(model.chatMessages.contains(where: { $0.text == "取り消される相談" }))
        XCTAssertEqual(model.openRouterModelID, OpenRouterSettingsStore.defaultModelID)
    }

    private func waitForGeneration(_ model: AppModel) async {
        for _ in 0..<100 where model.isGenerating {
            await Task.yield()
        }
    }

    private func waitForPostsLoading(_ model: AppModel) async {
        for _ in 0..<100 where model.isLoadingPosts {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func post(
        title: String,
        date: Date?,
        isDraft: Bool,
        slug: String? = nil
    ) -> BlogPost {
        BlogPost(
            url: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).md"),
            title: title,
            date: date,
            isDraft: isDraft,
            category: "tech",
            slug: slug ?? title,
            previewImages: []
        )
    }
}

private actor MockChatState {
    private var responses: [String]
    private var requests: [ChatDraftRequest] = []

    init(responses: [String]) {
        self.responses = responses
    }

    func next(for request: ChatDraftRequest) throws -> ChatDraftResponse {
        requests.append(request)
        guard !responses.isEmpty else {
            throw AppError.modelUnavailable("テスト応答がありません")
        }
        return ChatDraftResponse(content: responses.removeFirst())
    }

    func recordedRequests() -> [ChatDraftRequest] { requests }
}

private struct MockChatService: ChatDraftServing {
    let state: MockChatState

    func generate(_ request: ChatDraftRequest) async throws -> ChatDraftResponse {
        try await state.next(for: request)
    }
}

private struct UnavailableChatService: ChatDraftServing {
    func generate(_ request: ChatDraftRequest) async throws -> ChatDraftResponse {
        throw AppError.modelUnavailable("利用不可")
    }
}

private struct DelayedChatService: ChatDraftServing {
    let response: String
    let delay: Duration

    func generate(_ request: ChatDraftRequest) async throws -> ChatDraftResponse {
        try await Task.sleep(for: delay)
        return ChatDraftResponse(content: response)
    }
}

private struct PartialThenWaitChatService: ChatDraftServing {
    func generate(_ request: ChatDraftRequest) async throws -> ChatDraftResponse {
        throw AppError.modelUnavailable("このテストではstreamだけを使います")
    }

    func stream(
        _ request: ChatDraftRequest,
        onDelta: @escaping @MainActor @Sendable (ChatDraftStreamDelta) -> Void
    ) async throws -> ChatDraftResponse {
        await onDelta(ChatDraftStreamDelta(content: "途中までの回答"))
        try await Task.sleep(for: .seconds(1))
        return ChatDraftResponse(content: "完了した回答")
    }
}

private struct PartialThenThrowChatService: ChatDraftServing {
    func generate(_ request: ChatDraftRequest) async throws -> ChatDraftResponse {
        throw AppError.modelUnavailable("このテストではstreamだけを使います")
    }

    func stream(
        _ request: ChatDraftRequest,
        onDelta: @escaping @MainActor @Sendable (ChatDraftStreamDelta) -> Void
    ) async throws -> ChatDraftResponse {
        await onDelta(ChatDraftStreamDelta(content: "途中までの回答"))
        throw AppError.modelUnavailable("ストリーム失敗")
    }
}

private struct ThrowingChatService: ChatDraftServing {
    func generate(_ request: ChatDraftRequest) async throws -> ChatDraftResponse {
        throw AppError.modelUnavailable("テスト生成失敗")
    }
}

private struct EmptyChatService: ChatDraftServing {
    func generate(_ request: ChatDraftRequest) async throws -> ChatDraftResponse {
        ChatDraftResponse(content: "")
    }
}

private actor CancelThenRecordState {
    private var requests: [ChatDraftRequest] = []

    func generate(_ request: ChatDraftRequest) async throws -> ChatDraftResponse {
        requests.append(request)
        if requests.count == 1 {
            try await Task.sleep(for: .seconds(1))
            return ChatDraftResponse(content: "取り消される回答")
        }
        return ChatDraftResponse(content: "次の回答")
    }

    func requestCount() -> Int { requests.count }
    func recordedRequests() -> [ChatDraftRequest] { requests }
}

private struct CancelThenRecordService: ChatDraftServing {
    let state: CancelThenRecordState

    func generate(_ request: ChatDraftRequest) async throws -> ChatDraftResponse {
        try await state.generate(request)
    }
}

private final class InMemoryAPIKeyStore: APIKeyStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    init(value: String? = nil) {
        self.value = value
    }

    func load() throws -> String? {
        lock.withLock { value }
    }

    func save(_ apiKey: String) throws {
        lock.withLock { value = apiKey }
    }

    func delete() throws {
        lock.withLock { value = nil }
    }
}

private struct FailingAPIKeyStore: APIKeyStoring {
    func load() throws -> String? { throw TestAPIKeyStoreError.failed }
    func save(_ apiKey: String) throws { throw TestAPIKeyStoreError.failed }
    func delete() throws { throw TestAPIKeyStoreError.failed }
}

private enum TestAPIKeyStoreError: Error { case failed }

private final class CountingAPIKeyStore: APIKeyStoring, @unchecked Sendable {
    private let lock = NSLock()
    private let value: String?
    private var count = 0

    init(value: String?) { self.value = value }

    var loadCount: Int { lock.withLock { count } }
    func load() throws -> String? {
        lock.withLock { count += 1 }
        return value
    }
    func save(_ apiKey: String) throws {}
    func delete() throws {}
}

private struct SettingsChatService: ChatDraftServing {
    let models: [OpenRouterModel]?

    func generate(_ request: ChatDraftRequest) async throws -> ChatDraftResponse {
        ChatDraftResponse(content: "回答")
    }
    func fetchModels() async throws -> [OpenRouterModel] {
        guard let models else { throw OpenRouterError.network }
        return models
    }
}

private struct Fixture {
    let root: URL
    let suiteName: String
    let defaults: UserDefaults
    var historyStore: ChatHistoryStore { ChatHistoryStore(directory: root.appending(path: "chat-history")) }

    @MainActor
    func makeModel(
        chatService: (any ChatDraftServing)? = nil,
        apiKeyStore: any APIKeyStoring,
        sourcePath: String? = nil,
        deferAPIKeyStatusRefresh: Bool = false
    ) -> AppModel {
        AppModel(defaults: defaults, chatHistoryStore: historyStore, chatService: chatService,
                 apiKeyStore: apiKeyStore, sourcePath: sourcePath, deferAPIKeyStatusRefresh: deferAPIKeyStatusRefresh)
    }
    let apiKeyStore = InMemoryAPIKeyStore(value: "fake-test-key")
    let markdown = """
    ---
    title: "記事A"
    draft: true
    slug: article-a
    ---

    本文A
    """

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppModelTests-\(UUID().uuidString)", isDirectory: true)
        suiteName = "AppModelTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("content/posts/2026", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("data/author-metadata/personas", isDirectory: true),
            withIntermediateDirectories: true
        )
        try "baseURL = \"https://example.invalid\"".write(
            to: root.appendingPathComponent("config.toml"),
            atomically: true,
            encoding: .utf8
        )
        try markdown.write(
            to: root.appendingPathComponent("content/posts/2026/a.md"),
            atomically: true,
            encoding: .utf8
        )
        try markdown.replacingOccurrences(of: "記事A", with: "記事B")
            .replacingOccurrences(of: "article-a", with: "article-b")
            .write(
                to: root.appendingPathComponent("content/posts/2026/b.md"),
                atomically: true,
                encoding: .utf8
            )
        try "fixture persona".write(
            to: root.appendingPathComponent("data/author-metadata/personas/v3.md"),
            atomically: true,
            encoding: .utf8
        )
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suiteName)
    }
}

private actor MockImageService: ChatDraftServing {
    private(set) var lastPrompt = ""
    func generate(_ request: ChatDraftRequest) async throws -> ChatDraftResponse {
        throw OpenRouterError.network
    }
    func generateImage(prompt: String) async throws -> Data {
        lastPrompt = prompt
        return Data([1, 2, 3])
    }
}
