import AppKit
import Combine
import Foundation

enum AppSettingsSection: Hashable {
    case repository
    case editor
    case articlePrompts
    case ai
    case persona
}

@MainActor
final class AppModel: ObservableObject {
    // `AppModel` is the workspace coordinator. Feature-local state lives in the
    // four observable feature models below; this compatibility surface keeps the
    // existing SwiftUI bindings stable while features are adopted incrementally.
    private let postEditor = PostEditorFeature()
    private let chat = ChatFeature()
    private let images = ImageFeature()
    private let publishing = PublishFeature()

    var posts: [BlogPost] { get { postEditor.posts } set { postEditor.posts = newValue } }
    var selectedPost: BlogPost? { get { postEditor.selectedPost } set { postEditor.selectedPost = newValue } }
    var editorText: String {
        get { postEditor.editorText }
        set {
            postEditor.editorText = newValue
            refreshReferencedImages()
        }
    }
    var savedText: String { get { postEditor.savedText } set { postEditor.savedText = newValue } }
    var searchQuery: String { get { postEditor.searchQuery } set { postEditor.searchQuery = newValue } }
    var filter: PostFilter { get { postEditor.filter } set { postEditor.filter = newValue } }
    var sourcePath: String { get { postEditor.sourcePath } set { postEditor.sourcePath = newValue } }
    @Published private(set) var publishReview: PublishReview?
    @Published var errorMessage: String?
    @Published var statusMessage = ""
    var chatInput: String { get { chat.input } set { chat.input = newValue } }
    var chatMessages: [ChatMessage] { get { chat.messages } set { chat.messages = newValue } }
    private(set) var chatSessions: [ChatSession] { get { chat.sessions } set { chat.sessions = newValue } }
    private(set) var selectedChatSessionID: UUID? { get { chat.selectedSessionID } set { chat.selectedSessionID = newValue } }
    var chatMode: ChatMode { get { chat.mode } set { chat.mode = newValue } }
    var webSearchEnabled: Bool { get { chat.webSearchEnabled } set { chat.webSearchEnabled = newValue } }
    var chatProposal: ChatProposal? { get { chat.proposal } set { chat.proposal = newValue } }
    var personaText: String { get { chat.personaText } set { chat.personaText = newValue } }
    var personaDraft: String { get { chat.personaDraft } set { chat.personaDraft = newValue } }
    private(set) var openRouterModelID: String { get { chat.openRouterModelID } set { chat.openRouterModelID = newValue } }
    private(set) var openRouterModels: [OpenRouterModel] { get { chat.openRouterModels } set { chat.openRouterModels = newValue } }
    private(set) var openRouterAPIKeyStatus: OpenRouterAPIKeyStatus { get { chat.apiKeyStatus } set { chat.apiKeyStatus = newValue } }
    private(set) var isFetchingOpenRouterModels: Bool { get { chat.isFetchingModels } set { chat.isFetchingModels = newValue } }
    private(set) var isSavingAISettings: Bool { get { chat.isSavingSettings } set { chat.isSavingSettings = newValue } }
    var aiSettingsMessage: String? { get { chat.settingsMessage } set { chat.settingsMessage = newValue } }
    var isGenerating: Bool { get { chat.isGenerating } set { chat.isGenerating = newValue } }
    var isPublishing: Bool { get { publishing.isPublishing } set { publishing.isPublishing = newValue } }
    var isImportingImages: Bool { get { images.isImporting } set { images.isImporting = newValue } }
    private(set) var referencedImages: [BlogImage] { get { images.referencedImages } set { images.referencedImages = newValue } }
    private(set) var isLoadingPosts: Bool { get { postEditor.isLoadingPosts } set { postEditor.isLoadingPosts = newValue } }
    var pendingRemoteImage: RemoteImageCandidate? { get { images.pendingRemoteImage } set { images.pendingRemoteImage = newValue } }
    var editorSelectionRequest: EditorSelectionRequest? { get { postEditor.editorSelectionRequest } set { postEditor.editorSelectionRequest = newValue } }
    @Published private(set) var markdownEditorFontSize: CGFloat
    @Published private(set) var articlePromptSettings: ArticlePromptSettings = .defaults
    @Published var articlePromptDraft: ArticlePromptSettings = .defaults
    @Published var showingNewPost = false
    @Published var selectedSettingsSection: AppSettingsSection = .repository

    private let defaults: UserDefaults
    private let chatService: any ChatDraftServing
    private let personaStore: PersonaStore
    private let markdownEditorSettingsStore: MarkdownEditorSettingsStore
    private let articlePromptSettingsStore: ArticlePromptSettingsStore
    private let apiKeyStore: any APIKeyStoring
    private let openRouterSettingsStore: OpenRouterSettingsStore
    private let postLoader = PostLoader()
    private var generationTask: Task<Void, Never>?
    private var generationID: UUID?
    private var generationSessionID: UUID?
    private var pendingUserMessageID: UUID?
    private var pendingAssistantMessageID: UUID?
    private var postsLoadingTask: Task<Void, Never>?
    private var postsLoadingID: UUID?
    private let chatHistoryStore: ChatHistoryStore
    private var proposalsBySessionID: [UUID: ChatProposal] = [:]
    private struct HistoryWrite {
        let session: UUID
        let id: UUID
        let created: Date
        let message: ChatMessage? // A nil message removes a canceled request.

        func apply(to store: ChatHistoryStore) throws {
            if let message { try store.save(message, in: session, created: created) }
            else { try store.removeMessage(id) }
        }
    }
    private var pendingHistoryWrites: [HistoryWrite] = []
    private var historyRetryTask: Task<Void, Never>?
    private var featureCancellables = Set<AnyCancellable>()
    private let imageDirectoryObserver = ImageDirectoryObserver()

    init(
        defaults: UserDefaults = .standard,
        chatHistoryStore: ChatHistoryStore = ChatHistoryStore(),
        chatService: (any ChatDraftServing)? = nil,
        apiKeyStore: any APIKeyStoring = KeychainAPIKeyStore(),
        sourcePath: String? = nil,
        deferAPIKeyStatusRefresh: Bool = false
    ) {
        self.defaults = defaults
        self.chatHistoryStore = chatHistoryStore
        self.apiKeyStore = apiKeyStore
        let openRouterSettingsStore = OpenRouterSettingsStore(defaults: defaults)
        self.openRouterSettingsStore = openRouterSettingsStore
        self.chatService = chatService ?? ChatDraftService(
            apiKeyStore: apiKeyStore,
            settingsStore: openRouterSettingsStore
        )
        personaStore = PersonaStore(defaults: defaults)
        let markdownEditorSettingsStore = MarkdownEditorSettingsStore(defaults: defaults)
        self.markdownEditorSettingsStore = markdownEditorSettingsStore
        let articlePromptSettingsStore = ArticlePromptSettingsStore(defaults: defaults)
        self.articlePromptSettingsStore = articlePromptSettingsStore
        let storedArticlePrompts = articlePromptSettingsStore.load()
        articlePromptSettings = storedArticlePrompts
        articlePromptDraft = storedArticlePrompts
        markdownEditorFontSize = markdownEditorSettingsStore.fontSize()
        openRouterModelID = openRouterSettingsStore.modelID()
        self.sourcePath = sourcePath ?? defaults.string(forKey: "sourceRepositoryPath") ?? ""
        webSearchEnabled = defaults.bool(forKey: "openRouterWebSearchEnabled")
        personaText = personaStore.load() ?? ""
        personaDraft = personaText
        observeFeatureState()
        do { try chatHistoryStore.cleanUpIfPresent() } catch { presentHistoryError(error) }
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.refreshVisibleHistoryIfNeeded() }
            .store(in: &featureCancellables)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                self.savePartialResponse()
                do { try self.flushHistoryWrites() } catch { self.presentHistoryError(error) }
            }
            .store(in: &featureCancellables)
        imageDirectoryObserver.onChange = { [weak self] in
            self?.refreshImagesAfterExternalFileChange()
        }
        if !deferAPIKeyStatusRefresh {
            refreshOpenRouterAPIKeyStatus()
        }
    }

    var isDirty: Bool { postEditor.isDirty }
    var canCreatePost: Bool { !isPublishing && publishReview == nil }
    private var chatUnavailableNoticeKey: String? {
        switch openRouterAPIKeyStatus {
        case .configured: nil
        case .missing: "Chat.composer.error.missingKey"
        case .keychainError: "Chat.openRouter.error.readKey"
        }
    }
    var chatAvailability: String {
        if let key = chatUnavailableNoticeKey { return L10n.text(key) }
        return "OpenRouter: \(openRouterModelID)"
    }
    var isChatAvailable: Bool { openRouterAPIKeyStatus == .configured }
    var hasSavedOpenRouterAPIKey: Bool { openRouterAPIKeyStatus == .configured }
    var proposedMarkdown: String? { chatProposal?.markdown }
    var canSendChat: Bool {
        selectedPost != nil
            && isChatAvailable
            && !isGenerating
            && !chatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (chatMode != .edit || chatProposal == nil)
    }
    var filteredPosts: [BlogPost] { postEditor.filteredPosts }
    var postYearSections: [PostYearSection] { postEditor.postYearSections }

    func load() {
        cancelPostsLoading()
        guard !sourcePath.isEmpty else {
            statusMessage = L10n.text("Settings.repository.sourcePath.status")
            return
        }
        do {
            applyLoadedPosts(try repository().loadPosts())
        } catch {
            present(error)
        }
    }

    /// Reads the article index off the main actor so a large Hugo repository keeps the window responsive.
    func loadInBackground(selecting postURL: URL? = nil) {
        cancelPostsLoading()
        guard !sourcePath.isEmpty else {
            statusMessage = L10n.text("Settings.repository.sourcePath.status")
            return
        }

        let id = UUID()
        let root = URL(fileURLWithPath: sourcePath, isDirectory: true)
        let loader = postLoader
        postsLoadingID = id
        isLoadingPosts = true
        statusMessage = L10n.text("Posts.list.status.loading")

        postsLoadingTask = Task { [weak self] in
            do {
                let loadedPosts = try await loader.load(root: root)
                guard !Task.isCancelled, self?.postsLoadingID == id else { return }
                self?.applyLoadedPosts(loadedPosts)
                if let postURL,
                   let post = loadedPosts.first(where: { $0.url == postURL }) {
                    try self?.select(post)
                }
            } catch is CancellationError {
                return
            } catch {
                guard self?.postsLoadingID == id else { return }
                self?.present(error)
            }

            guard self?.postsLoadingID == id else { return }
            self?.isLoadingPosts = false
            self?.postsLoadingID = nil
            self?.postsLoadingTask = nil
        }
    }

    func select(_ post: BlogPost) throws {
        guard !isImportingImages else {
            throw AppError.imageImport(L10n.text("Posts.selection.error.imageImportInProgress"))
        }
        if isDirty { try save() }
        let markdown = try repository().read(post)
        cancelChatGeneration()
        // Discard the proposal when switching away from its source article. Keep the conversation history.
        if selectedPost?.url != post.url {
            chatProposal = nil
        }
        syncVisibleChatToSelectedSession()
        clearDisplayedHistory()
        selectedPost = post
        restoreChatSessions(for: post.url)
        chatInput = ""
        editorText = markdown
        savedText = editorText
        editorSelectionRequest = EditorSelectionRequest(range: NSRange(location: 0, length: 0))
        statusMessage = post.relativePath
    }

    func save() throws {
        guard !isPublishing else {
            throw AppError.invalidRepository(L10n.text("Posts.save.error.publishing"))
        }
        try SavePostUseCase(repository: repository()).execute(markdown: editorText, post: selectedPost)
        savedText = editorText
        refreshSelectedMetadata()
        statusMessage = L10n.text("Common.status.saved")
    }

    func createChatSession() {
        guard let selectedPost, !isGenerating else { return }
        guard refreshVisibleHistoryIfNeeded() else { return }
        syncVisibleChatToSelectedSession()
        let session = ChatSession()
        do { try chatHistoryStore.create(session.id, for: selectedPost.url) }
        catch { presentHistoryError(error); return }
        if let index = chatSessions.firstIndex(where: { $0.id == selectedChatSessionID }) {
            chatSessions[index].messages = []
        }
        chatSessions.append(session)
        selectedChatSessionID = session.id
        chatMessages = []
        chatProposal = nil
        chatInput = ""
        syncVisibleChatToSelectedSession()
        statusMessage = L10n.text("Chat.sessions.status.created")
    }

    func selectChatSession(_ id: UUID) {
        guard !isGenerating, let selectedPost, chatSessions.contains(where: { $0.id == id }) else { return }
        do {
            try flushHistoryWrites()
            showChatHistory(try chatHistoryStore.select(id, for: selectedPost.url))
            chatInput = ""
        } catch { presentHistoryError(error) }
    }

    func deleteSelectedChatSession() {
        guard !isGenerating, let selectedPost, let selectedChatSessionID,
              let index = chatSessions.firstIndex(where: { $0.id == selectedChatSessionID }) else { return }
        let remaining = chatSessions.filter { $0.id != selectedChatSessionID }
        let replacement = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id
        do {
            let history = try chatHistoryStore.delete(selectedChatSessionID, selecting: replacement, for: selectedPost.url)
            proposalsBySessionID.removeValue(forKey: selectedChatSessionID)
            pendingHistoryWrites.removeAll { $0.session == selectedChatSessionID }
            showChatHistory(history)
        } catch {
            presentHistoryError(error)
            return
        }
        chatInput = ""
        statusMessage = L10n.text("Chat.sessions.status.deleted")
    }

    func createPost(title: String, category: String) {
        guard canCreatePost else { return }
        guard !sourcePath.isEmpty else {
            present(AppError.invalidRepository(L10n.text("Posts.new.error.sourceRequired")))
            return
        }
        guard !isImportingImages else {
            present(AppError.imageImport(L10n.text("Posts.new.error.imageImportInProgress")))
            return
        }
        do {
            if isDirty { try save() }
            let post = try repository().createDraft(
                title: title,
                category: category,
                bodyTemplate: articlePromptSettings.newArticleTemplate
            )
            loadInBackground(selecting: post.url)
            showingNewPost = false
        } catch {
            present(error)
        }
    }

    /// Moves a post to Trash after the view has obtained explicit confirmation.
    /// Associated images remain in the Hugo repository so a shared asset is not
    /// unexpectedly removed with one article.
    func movePostToTrash(_ post: BlogPost) {
        guard !isImportingImages, !isPublishing, !isGenerating else {
            present(AppError.invalidRepository(L10n.text("Posts.trash.error.operationInProgress")))
            return
        }

        do {
            try repository().moveToTrash(post)
            let wasSelected = selectedPost?.url == post.url
            posts.removeAll { $0.url == post.url }
            do { try chatHistoryStore.deleteHistory(for: post.url) } catch { presentHistoryError(error) }
            proposalsBySessionID = proposalsBySessionID.filter { $0.value.postURL != post.url }

            if wasSelected {
                selectedPost = nil
                editorText = ""
                savedText = ""
                editorSelectionRequest = nil
                resetChat()
                if let replacement = posts.first {
                    try select(replacement)
                }
            }
            statusMessage = L10n.text("Posts.trash.status.moved")
        } catch {
            present(error)
        }
    }

    func chooseSourceFolder() throws {
        guard !isPublishing, publishReview == nil else { return }
        guard !isImportingImages else {
            throw AppError.imageImport(L10n.text("Settings.repository.error.imageImportInProgress"))
        }
        guard let path = chooseFolder(prompt: L10n.text("Settings.repository.folderPicker.prompt")) else { return }
        try changeSourceFolder(to: path)
    }

    func changeSourceFolder(to path: String) throws {
        if isDirty { try save() }
        sourcePath = path
        defaults.set(path, forKey: "sourceRepositoryPath")
        cancelChatGeneration()
        proposalsBySessionID.removeAll()
        resetChat()
        selectedPost = nil
        editorText = ""
        savedText = ""
        loadInBackground()
    }

    func sendChat() {
        guard refreshVisibleHistoryIfNeeded(), let sessionID = selectedChatSessionID else { return }
        let message = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, let selectedPost, !isGenerating else { return }
        if let key = chatUnavailableNoticeKey {
            appendChatMessage(ChatMessage(role: .system, noticeKey: key))
            return
        }
        guard chatMode != .edit || chatProposal == nil else {
            appendChatMessage(ChatMessage(
                role: .system,
                noticeKey: "Chat.proposal.status.pending"
            ))
            return
        }

        let history = Array(chatMessages.suffix(12))
        let mode = chatMode
        let targetPostURL = selectedPost.url
        let baseMarkdown = editorText
        let userMessage = ChatMessage(role: .user, text: message)
        guard appendChatMessage(userMessage, in: sessionID, canDefer: false) else { return }
        chatInput = ""
        updateSelectedChatSessionTitle(with: message)
        pendingUserMessageID = userMessage.id
        let streamingAssistantMessage: ChatMessage?
        if mode == .consultation {
            let assistantMessage = ChatMessage(role: .assistant, text: "")
            appendChatMessage(assistantMessage)
            pendingAssistantMessageID = assistantMessage.id
            streamingAssistantMessage = assistantMessage
        } else {
            pendingAssistantMessageID = nil
            streamingAssistantMessage = nil
        }
        isGenerating = true
        let request = ChatDraftRequest(
            markdown: baseMarkdown,
            message: message,
            persona: personaText,
            mode: mode,
            history: history,
            webSearchEnabled: webSearchEnabled && mode == .consultation,
            editingInstructions: articlePromptSettings.editingInstructions
        )
        let id = UUID()
        generationID = id
        generationSessionID = sessionID

        generationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.generationID == id {
                    self.finishGeneration()
                }
            }
            do {
                let response: ChatDraftResponse
                switch mode {
                case .consultation:
                    guard let streamingAssistantMessage else { return }
                    response = try await self.chatService.stream(request) { [weak self] delta in
                        guard let self, self.generationID == id, self.acceptsStreamingResponse(in: sessionID) else { return }
                        self.appendStreamingDelta(delta, to: streamingAssistantMessage.id)
                    }
                case .edit:
                    response = try await self.chatService.generate(request)
                }
                try Task.checkCancellation()
                guard self.generationID == id, self.selectedChatSessionID == sessionID else { return }
                guard self.selectedPost?.url == targetPostURL,
                      self.editorText == baseMarkdown else {
                    if let streamingAssistantMessage {
                        self.removeChatMessage(id: streamingAssistantMessage.id)
                    }
                    self.appendChatMessage(ChatMessage(
                        role: .system,
                        noticeKey: "Chat.message.error.postChanged"
                    ), in: sessionID)
                    return
                }

                switch mode {
                case .consultation:
                    guard !response.content.isEmpty else {
                        throw AppError.invalidChatProposal(L10n.text("Chat.message.error.emptyResponse"))
                    }
                    if let streamingAssistantMessage {
                        self.replaceChatMessage(
                            id: streamingAssistantMessage.id,
                            with: ChatMessage(
                                id: streamingAssistantMessage.id,
                                role: .assistant,
                                text: response.content,
                                citations: response.citations
                            ),
                            in: sessionID
                        )
                    }
                case .edit:
                    try ChatDraftService.validateProposal(response.content, baseMarkdown: baseMarkdown)
                    guard self.appendChatMessage(ChatMessage(
                        role: .assistant,
                        noticeKey: "Chat.proposal.status.ready"
                    ), in: sessionID) else { return }
                    self.chatProposal = ChatProposal(
                        postURL: targetPostURL,
                        baseMarkdown: baseMarkdown,
                        markdown: response.content
                    )
                    self.syncVisibleChatToSelectedSession()
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.generationID == id, self.selectedChatSessionID == sessionID else { return }
                self.savePartialResponse()
                if let streamingAssistantMessage,
                   self.chatMessages.first(where: { $0.id == streamingAssistantMessage.id })?.text
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
                    self.removeChatMessage(id: streamingAssistantMessage.id)
                }
                self.appendChatMessage(ChatMessage(role: .system, text: error.localizedDescription), in: sessionID)
            }
        }
    }

    /// Generates an image only after the user explicitly chooses the image action.
    func generateChatImage(from messageID: UUID? = nil) {
        guard refreshVisibleHistoryIfNeeded(), let sessionID = selectedChatSessionID else { return }
        let sourceMessage: ChatMessage?
        if let messageID {
            guard let found = chatMessages.first(where: { $0.id == messageID && $0.role == .user }) else { return }
            sourceMessage = found
        } else {
            sourceMessage = nil
        }
        let message = (sourceMessage?.text ?? chatInput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, let selectedPost, isChatAvailable, !isGenerating else { return }
        let targetPostURL = selectedPost.url
        let previousMessages: [ChatMessage]
        if let messageID, let index = chatMessages.firstIndex(where: { $0.id == messageID }) {
            previousMessages = Array(chatMessages.prefix(index))
        } else {
            previousMessages = chatMessages
        }
        let history = previousMessages.filter { $0.role == .user || $0.role == .assistant }.suffix(6)
        let context = history.map { message in
            let role = message.role == .user ? "ユーザー" : "アシスタント"
            return "\(role): \(message.text.prefix(2_000))"
        }.joined(separator: "\n")
        let articleContext = String(editorText.prefix(12_000))
        let prompt = "会話と記事を参考に、最後の依頼に沿う画像を1枚作成してください。記事は先頭から最大12,000文字です。\n記事:\n\(articleContext)\n会話:\n\(context)\n画像の依頼:\n\(message)"
        let userMessage = ChatMessage(role: .user, text: message)
        guard appendChatMessage(userMessage, in: sessionID, canDefer: false) else { return }
        if messageID == nil { chatInput = "" }
        updateSelectedChatSessionTitle(with: message)
        pendingUserMessageID = userMessage.id
        pendingAssistantMessageID = nil
        isGenerating = true
        let id = UUID()
        generationID = id
        generationSessionID = sessionID
        generationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.generationID == id {
                    self.finishGeneration()
                }
            }
            do {
                let data = try await self.chatService.generateImage(prompt: prompt)
                try Task.checkCancellation()
                guard self.generationID == id, self.selectedPost?.url == targetPostURL else { return }
                self.appendChatMessage(ChatMessage(role: .assistant, noticeKey: "Chat.message.image.generated", imageData: data), in: sessionID)
            } catch is CancellationError {
                return
            } catch {
                guard self.generationID == id else { return }
                self.appendChatMessage(ChatMessage(role: .system, text: error.localizedDescription), in: sessionID)
            }
        }
    }

    func applyProposal() {
        guard !isPublishing, let proposal = chatProposal, let session = selectedChatSessionID else { return }
        do {
            try flushHistoryWrites()
            guard selectedChatSessionID == session else { return }
            guard try chatHistoryStore.contains(session) else { discardDeletedSession(session); return }
            let appliedMarkdown = try ApplyChatProposalUseCase(repository: repository()).execute(
                proposal: proposal,
                selectedPost: selectedPost,
                currentMarkdown: editorText
            )
            editorText = appliedMarkdown
            savedText = appliedMarkdown
            refreshSelectedMetadata()
            chatProposal = nil
            syncVisibleChatToSelectedSession()
            statusMessage = L10n.text("Chat.proposal.status.applied")
        } catch {
            present(error)
        }
    }

    func discardProposal() {
        chatProposal = nil
        syncVisibleChatToSelectedSession()
        statusMessage = L10n.text("Chat.proposal.status.discarded")
    }

    func cancelChatGeneration() {
        guard generationID != nil else { return }
        generationTask?.cancel()
        let hasGeneratedText = pendingAssistantMessageID.flatMap { id in
            chatMessages.first(where: { $0.id == id })?.text
        }?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        if hasGeneratedText {
            savePartialResponse()
        } else if let pendingUserMessageID {
            removeChatMessage(id: pendingUserMessageID)
            if let pendingAssistantMessageID { removeChatMessage(id: pendingAssistantMessageID) }
        }
        finishGeneration()
    }

    private func finishGeneration() {
        generationTask = nil
        generationID = nil
        generationSessionID = nil
        pendingUserMessageID = nil
        pendingAssistantMessageID = nil
        isGenerating = false
    }

    func setWebSearchEnabled(_ enabled: Bool) {
        webSearchEnabled = enabled
        defaults.set(enabled, forKey: "openRouterWebSearchEnabled")
    }

    func setMarkdownEditorFontSize(_ fontSize: CGFloat) {
        markdownEditorSettingsStore.saveFontSize(fontSize)
        markdownEditorFontSize = markdownEditorSettingsStore.fontSize()
    }

    func beginEditingPersona() {
        personaDraft = personaText
    }

    func beginEditingArticlePrompts() {
        articlePromptSettings = articlePromptSettingsStore.load()
        articlePromptDraft = articlePromptSettings
    }

    func saveArticlePrompts() throws {
        try articlePromptSettingsStore.save(articlePromptDraft)
        articlePromptSettings = articlePromptSettingsStore.load()
        articlePromptDraft = articlePromptSettings
        statusMessage = L10n.text("Settings.writing.status.saved")
    }

    func savePersona() throws {
        try personaStore.save(personaDraft)
        personaText = personaStore.load() ?? ""
        personaDraft = personaText
        statusMessage = personaStore.load() == nil
            ? L10n.text("Settings.persona.status.restoredDefault")
            : L10n.text("Settings.persona.status.saved")
    }

    func prepareAISettings() {
        aiSettingsMessage = nil
        refreshOpenRouterAPIKeyStatus()
        if openRouterAPIKeyStatus == .keychainError {
            aiSettingsMessage = OpenRouterError.keychain.localizedDescription
        }
        openRouterModelID = openRouterSettingsStore.modelID()
    }

    var openRouterImageModelID: String { openRouterSettingsStore.imageModelID() }

    func fetchZDRImageModels() async throws -> [OpenRouterModel] {
        try await chatService.fetchZDRImageModels()
    }

    func saveAISettings(apiKey: String, modelID: String, imageModelID: String? = nil) throws {
        cancelChatGeneration()
        isSavingAISettings = true
        defer { isSavingAISettings = false }

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if !trimmedKey.isEmpty {
                try apiKeyStore.save(trimmedKey)
            }
        } catch {
            throw OpenRouterError.keychain
        }
        openRouterSettingsStore.saveModelID(modelID)
        if let imageModelID {
            openRouterSettingsStore.saveImageModelID(imageModelID)
        }
        openRouterModelID = openRouterSettingsStore.modelID()
        prepareAISettings()
        statusMessage = L10n.text("Settings.ai.status.saved")
    }

    func deleteOpenRouterAPIKey() throws {
        cancelChatGeneration()
        isSavingAISettings = true
        defer { isSavingAISettings = false }
        do {
            try apiKeyStore.delete()
        } catch {
            throw OpenRouterError.keychain
        }
        refreshOpenRouterAPIKeyStatus()
        aiSettingsMessage = openRouterAPIKeyStatus == .keychainError
            ? OpenRouterError.keychain.localizedDescription
            : nil
        statusMessage = L10n.text("Settings.ai.status.deletedKey")
    }

    func fetchOpenRouterModels() {
        guard !isFetchingOpenRouterModels else { return }
        guard hasSavedOpenRouterAPIKey else {
            aiSettingsMessage = OpenRouterError.missingAPIKey.localizedDescription
            return
        }
        isFetchingOpenRouterModels = true
        aiSettingsMessage = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.isFetchingOpenRouterModels = false }
            do {
                self.openRouterModels = try await self.chatService.fetchModels()
                if self.openRouterModels.isEmpty {
                    self.aiSettingsMessage = L10n.text("Settings.ai.modelPicker.empty")
                }
            } catch is CancellationError {
                return
            } catch {
                self.aiSettingsMessage = error.localizedDescription
            }
        }
    }

    /// Reads the Keychain after the first window exists. A protected Keychain can
    /// display a system prompt; doing that from `App` initialization prevents
    /// macOS from creating the window at all.
    func refreshOpenRouterAPIKeyStatus() {
        do {
            let value = try apiKeyStore.load()?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            openRouterAPIKeyStatus = value?.isEmpty == false ? .configured : .missing
        } catch {
            openRouterAPIKeyStatus = .keychainError
        }
    }

    func importImages(_ urls: [URL]) {
        importImages(urls.map(BlogImageInput.file))
    }

    func importImages(_ inputs: [BlogImageInput]) {
        guard let targetPostURL = selectedPost?.url, !inputs.isEmpty, !isImportingImages, !isPublishing else { return }
        let repositoryRoot = URL(fileURLWithPath: sourcePath, isDirectory: true)
        let articleDate = FrontMatterParser.parse(editorText).date ?? Date()
        isImportingImages = true
        statusMessage = L10n.text("Images.import.status.importing")

        Task {
            defer { isImportingImages = false }
            var importedImages: [BlogImage] = []
            do {
                importedImages = try await Task.detached(priority: .userInitiated) {
                    try BlogImageRepository(root: repositoryRoot)
                        .importImages(inputs, articleDate: articleDate)
                }.value
                guard selectedPost?.url == targetPostURL else {
                    throw AppError.imageImport(L10n.text("Images.import.error.selectionChanged"))
                }
                guard !importedImages.isEmpty else { return }
                let markdown = importedImages.map(\.markdown).joined(separator: "\n")
                let previousText = editorText
                editorText = ImageInsertionUseCase.appending(markdown, to: editorText)
                do {
                    try save()
                } catch {
                    editorText = previousText
                    throw error
                }
                statusMessage = L10n.text("Images.import.status.appended", importedImages.count)
            } catch {
                for image in importedImages {
                    try? FileManager.default.removeItem(at: image.fileURL)
                }
                present(error)
            }
        }
    }

    /// Stages a remote image for explicit user confirmation. No network call occurs here.
    func requestRemoteImageImport(
        _ imageURL: URL,
        sourcePageURL: URL? = nil,
        insertion: ImageInsertion = .append
    ) {
        guard selectedPost != nil else {
            present(AppError.imageImport(L10n.text("Images.import.error.noPost")))
            return
        }
        guard !isImportingImages else {
            present(AppError.imageImport(L10n.text("Images.import.error.inProgress")))
            return
        }
        do {
            try RemoteImageDownloadService.validatePublicHTTPSURL(imageURL)
            pendingRemoteImage = RemoteImageCandidate(
                imageURL: imageURL,
                sourcePageURL: sourcePageURL,
                insertion: insertion
            )
        } catch {
            present(error)
        }
    }

    func cancelRemoteImageImport() {
        pendingRemoteImage = nil
    }

    func confirmRemoteImageImport() {
        guard let candidate = pendingRemoteImage,
              let targetPostURL = selectedPost?.url,
              !isImportingImages, !isPublishing else { return }
        pendingRemoteImage = nil

        let baseMarkdown = editorText
        let insertionRange: NSRange
        switch candidate.insertion {
        case .append:
            insertionRange = NSRange(location: (baseMarkdown as NSString).length, length: 0)
        case .replace(let range):
            insertionRange = range
        }
        let markdownLength = (baseMarkdown as NSString).length
        guard insertionRange.location <= markdownLength,
              insertionRange.length <= markdownLength - insertionRange.location else {
            present(AppError.imageImport(L10n.text("Images.import.error.insertionPoint")))
            return
        }

        let repositoryRoot = URL(fileURLWithPath: sourcePath, isDirectory: true)
        let articleDate = FrontMatterParser.parse(baseMarkdown).date ?? selectedPost?.date ?? Date()
        isImportingImages = true
        statusMessage = L10n.text("Images.webImport.status.downloading")

        Task { [weak self] in
            guard let self else { return }
            var importedImages: [BlogImage] = []
            var updatedMarkdown: String?
            defer { self.isImportingImages = false }
            do {
                let downloaded = try await RemoteImageDownloadService().download(candidate.imageURL)
                try Task.checkCancellation()
                importedImages = try await Task.detached(priority: .userInitiated) {
                    try BlogImageRepository(root: repositoryRoot).importImages(
                        [.data(downloaded.data, fileExtension: downloaded.fileExtension)],
                        articleDate: articleDate
                    )
                }.value
                guard self.selectedPost?.url == targetPostURL, self.editorText == baseMarkdown else {
                    throw AppError.imageImport(L10n.text("Images.webImport.error.postChanged"))
                }
                guard let image = importedImages.first else { return }
                let attributionURL = candidate.sourcePageURL ?? downloaded.sourceURL
                let markdown = image.markdown + L10n.text("Images.webImport.markdown.attribution", attributionURL.absoluteString)
                let replacement = try ImageInsertionUseCase.replacing(
                    markdown: baseMarkdown,
                    range: insertionRange,
                    replacement: markdown
                )
                updatedMarkdown = replacement
                self.editorText = replacement
                self.editorSelectionRequest = EditorSelectionRequest(range: NSRange(
                    location: insertionRange.location + (markdown as NSString).length,
                    length: 0
                ))
                try self.save()
                self.statusMessage = L10n.text("Images.webImport.status.inserted")
            } catch is CancellationError {
                // The user cancelled before any article change was made.
            } catch {
                if let updatedMarkdown, self.editorText == updatedMarkdown {
                    self.editorText = baseMarkdown
                    self.editorSelectionRequest = EditorSelectionRequest(range: insertionRange)
                }
                for image in importedImages { try? FileManager.default.removeItem(at: image.fileURL) }
                self.present(error)
            }
        }
    }

    @discardableResult
    func importPastedImages(_ inputs: [BlogImageInput], replacing selection: NSRange) -> Bool {
        guard !isPublishing, let targetPostURL = selectedPost?.url, !inputs.isEmpty else { return false }
        guard !isImportingImages else {
            statusMessage = L10n.text("Images.paste.status.alreadyImporting")
            NSSound.beep()
            return true
        }

        let baseMarkdown = editorText
        let markdownLength = (baseMarkdown as NSString).length
        guard selection.location <= markdownLength,
              selection.length <= markdownLength - selection.location else {
            present(AppError.imageImport(L10n.text("Images.paste.error.insertionPoint")))
            return true
        }

        let repositoryRoot = URL(fileURLWithPath: sourcePath, isDirectory: true)
        let articleDate = FrontMatterParser.parse(baseMarkdown).date ?? selectedPost?.date ?? Date()
        isImportingImages = true
        statusMessage = L10n.text("Images.paste.status.importing")

        Task {
            defer { isImportingImages = false }
            var importedImages: [BlogImage] = []
            var updatedMarkdown: String?
            do {
                importedImages = try await Task.detached(priority: .userInitiated) {
                    try BlogImageRepository(root: repositoryRoot)
                        .importImages(inputs, articleDate: articleDate)
                }.value
                guard selectedPost?.url == targetPostURL, editorText == baseMarkdown else {
                    throw AppError.imageImport(L10n.text("Images.paste.error.postChanged"))
                }
                guard !importedImages.isEmpty else { return }

                let markdown = importedImages.map(\.markdown).joined(separator: "\n")
                let replacement = try ImageInsertionUseCase.replacing(
                    markdown: baseMarkdown,
                    range: selection,
                    replacement: markdown
                )
                updatedMarkdown = replacement
                editorText = replacement
                editorSelectionRequest = EditorSelectionRequest(range: NSRange(
                    location: selection.location + (markdown as NSString).length,
                    length: 0
                ))
                try save()
                statusMessage = L10n.text("Images.import.status.inserted", importedImages.count)
            } catch {
                if let updatedMarkdown, editorText == updatedMarkdown {
                    editorText = baseMarkdown
                    editorSelectionRequest = EditorSelectionRequest(range: selection)
                }
                for image in importedImages {
                    try? FileManager.default.removeItem(at: image.fileURL)
                }
                present(error)
            }
        }
        return true
    }

    func preparePublishReview() {
        guard let selectedPost, !isPublishing, publishReview == nil, !isImportingImages else { return }
        let source = URL(fileURLWithPath: sourcePath, isDirectory: true)
        let currentMarkdown = editorText
        let candidate = FrontMatterParser.replacingField("draft", with: "false", in: currentMarkdown)
        let useCase = PublishPostUseCase(sourceRepository: source)
        let configuration = useCase.configuration(for: selectedPost, markdown: candidate)
        isPublishing = true
        statusMessage = L10n.text("Publishing.review.status.checking")

        Task {
            defer { isPublishing = false }
            do {
                let review = try await Task.detached(priority: .userInitiated) {
                    try useCase.prepareReview(configuration, markdown: candidate)
                }.value
                guard matchesEditor(review), editorText == currentMarkdown, savedText == review.originalMarkdown else {
                    review.workspace.remove()
                    throw AppError.invalidPost([L10n.text("Publishing.review.error.postChanged")])
                }
                publishReview = review
                statusMessage = L10n.text("Publishing.review.status.ready")
            } catch {
                present(error)
            }
        }
    }

    func cancelPublishReview() {
        guard let review = publishReview else { return }
        publishReview = nil
        statusMessage = L10n.text("Publishing.status.canceled")
        Task.detached { review.workspace.remove() }
    }

    func confirmPublishReview() {
        guard let review = publishReview, !isPublishing else { return }
        guard matchesEditor(review), !isImportingImages, savedText == review.originalMarkdown else {
            cancelPublishReview()
            present(AppError.invalidPost([L10n.text("Publishing.review.error.postChanged")]))
            return
        }
        let originalEditorText = editorText
        publishReview = nil
        isPublishing = true
        statusMessage = L10n.text("Publishing.status.publishing")

        Task {
            defer { isPublishing = false }
            do {
                let report = try await Task.detached(priority: .userInitiated) {
                    defer { review.workspace.remove() }
                    return try PublishPostUseCase(sourceRepository: review.configuration.sourceRepository).publish(review)
                }.value
                statusMessage = report.summary
                appendChatMessage(ChatMessage(role: .system, text: report.summary))
                loadInBackground()
            } catch {
                present(error)
            }
            if let selectedPost, selectedPost.url == review.configuration.postURL,
               URL(fileURLWithPath: sourcePath, isDirectory: true) == review.configuration.sourceRepository,
               (try? repository().read(selectedPost)) == review.markdown {
                savedText = review.markdown
                if editorText == originalEditorText { editorText = review.markdown }
                refreshSelectedMetadata()
            }
        }
    }

    private func matchesEditor(_ review: PublishReview) -> Bool {
        selectedPost?.url == review.configuration.postURL
            && URL(fileURLWithPath: sourcePath, isDirectory: true) == review.configuration.sourceRepository
            && FrontMatterParser.replacingField("draft", with: "false", in: editorText) == review.markdown
    }

    func present(_ error: Error) {
        errorMessage = error.localizedDescription
        statusMessage = L10n.text("Common.status.error")
    }

    /// SwiftUI observes the workspace coordinator, while each feature owns its
    /// own state. Forwarding feature changes preserves existing bindings during
    /// the incremental migration and prevents a child feature from silently
    /// updating without invalidating the workspace view.
    private func observeFeatureState() {
        [postEditor.objectWillChange, chat.objectWillChange, images.objectWillChange, publishing.objectWillChange]
            .forEach { publisher in
                publisher
                    .sink { [weak self] _ in self?.objectWillChange.send() }
                    .store(in: &featureCancellables)
            }
    }

    private func repository() -> BlogRepository {
        BlogRepository(root: URL(fileURLWithPath: sourcePath, isDirectory: true))
    }

    private func applyLoadedPosts(_ loadedPosts: [BlogPost]) {
        posts = loadedPosts
        statusMessage = L10n.text("Posts.list.header.count", posts.count)
        if let selectedPost,
           let refreshed = posts.first(where: { $0.url == selectedPost.url }) {
            self.selectedPost = refreshed
            reloadSelectedEditorIfUnchanged(refreshed)
        } else if self.selectedPost == nil, let first = posts.first {
            do {
                try select(first)
            } catch {
                present(error)
            }
        }
    }

    /// Refreshes a clean editor after a Markdown file was changed outside this view.
    /// Unsaved local edits always take precedence, so a manual reload cannot discard them.
    private func reloadSelectedEditorIfUnchanged(_ post: BlogPost) {
        guard !isDirty else { return }
        do {
            let markdown = try repository().read(post)
            guard markdown != editorText else { return }
            editorText = markdown
            savedText = markdown
            editorSelectionRequest = nil
            chatProposal = nil
            syncVisibleChatToSelectedSession()
            refreshSelectedMetadata()
            statusMessage = L10n.text("Editor.status.reloadedFile")
        } catch {
            present(error)
        }
    }

    private func cancelPostsLoading() {
        postsLoadingTask?.cancel()
        postsLoadingTask = nil
        postsLoadingID = nil
        isLoadingPosts = false
    }

    private func resetChat() {
        clearDisplayedHistory()
        chatInput = ""
    }

    private func clearDisplayedHistory() {
        chatMessages = []
        chatSessions = []
        selectedChatSessionID = nil
        chatProposal = nil
    }

    private func restoreChatSessions(for postURL: URL) {
        do {
            try flushHistoryWrites()
            showChatHistory(try chatHistoryStore.load(for: postURL))
        } catch {
            clearDisplayedHistory()
            presentHistoryError(error)
        }
    }

    @discardableResult
    private func refreshVisibleHistoryIfNeeded() -> Bool {
        guard !isGenerating, let article = selectedPost?.url else { return false }
        do {
            try flushHistoryWrites()
            if try chatHistoryStore.needsRefresh() || selectedChatSessionID == nil {
                showChatHistory(try chatHistoryStore.load(for: article, preferring: selectedChatSessionID))
            }
            return true
        } catch {
            presentHistoryError(error)
            return false
        }
    }

    private func showChatHistory(_ history: ChatHistoryStore.History) {
        chatSessions = history.sessions.map { session in
            var session = session
            session.proposal = proposalsBySessionID[session.id]
            return session
        }
        let session = chatSessions.first { $0.id == history.selectedID } ?? chatSessions[0]
        selectedChatSessionID = session.id
        chatMessages = session.messages
        chatProposal = session.proposal
    }

    /// Keep undelivered edits in order. Each retry targets its original session, including after article switches.
    private func flushHistoryWrites() throws {
        while let edit = pendingHistoryWrites.first {
            do {
                try edit.apply(to: chatHistoryStore)
                pendingHistoryWrites.removeFirst()
            } catch ChatHistoryError.deletedSession {
                discardDeletedSession(edit.session)
            }
        }
    }

    private func scheduleHistoryRetry() {
        guard historyRetryTask == nil else { return }
        historyRetryTask = Task { [weak self] in
            var delay = 1
            while self?.pendingHistoryWrites.isEmpty == false {
                try? await Task.sleep(for: .seconds(delay))
                do { try self?.flushHistoryWrites() } catch { delay = min(30, delay * 2) }
            }
            self?.historyRetryTask = nil
        }
    }

    private func writeHistory(_ edit: HistoryWrite, canDefer: Bool) -> Bool {
        guard selectedChatSessionID == edit.session else { return false }
        do {
            try flushHistoryWrites()
            guard selectedChatSessionID == edit.session else { return false }
            try edit.apply(to: chatHistoryStore)
            return true
        } catch ChatHistoryError.deletedSession {
            discardDeletedSession(edit.session)
            return false
        } catch {
            presentHistoryError(error)
            if canDefer {
                if let index = pendingHistoryWrites.firstIndex(where: { $0.id == edit.id }) {
                    pendingHistoryWrites[index] = edit
                } else {
                    pendingHistoryWrites.append(edit)
                }
                scheduleHistoryRetry()
            }
            return canDefer
        }
    }

    private func discardDeletedSession(_ id: UUID) {
        pendingHistoryWrites.removeAll { $0.session == id }
        proposalsBySessionID.removeValue(forKey: id)
        guard selectedChatSessionID == id, let article = selectedPost?.url else { return }
        generationTask?.cancel()
        finishGeneration()
        clearDisplayedHistory()
        do { showChatHistory(try chatHistoryStore.load(for: article, preferring: id)) }
        catch { presentHistoryError(error) }
    }

    private func acceptsStreamingResponse(in session: UUID) -> Bool {
        guard selectedChatSessionID == session else { return false }
        // If the store is temporarily unavailable, the final write will retry. A confirmed deletion wins immediately.
        if (try? chatHistoryStore.contains(session)) == false {
            discardDeletedSession(session)
            return false
        }
        return true
    }

    private func presentHistoryError(_ error: Error) {
        errorMessage = L10n.text("Chat.history.error.access", error.localizedDescription)
    }

    private func savePartialResponse() {
        guard let session = generationSessionID, let id = pendingAssistantMessageID,
              let message = chatMessages.first(where: { $0.id == id }), !message.text.isEmpty else { return }
        _ = writeHistory(HistoryWrite(session: session, id: id, created: chatHistoryStore.currentDate, message: message), canDefer: true)
    }

    @discardableResult
    private func appendChatMessage(_ message: ChatMessage, in originalSession: UUID? = nil, canDefer: Bool = true) -> Bool {
        guard let session = originalSession ?? selectedChatSessionID, session == selectedChatSessionID else { return false }
        if message.role != .assistant || !message.text.isEmpty {
            let write = HistoryWrite(session: session, id: message.id, created: chatHistoryStore.currentDate, message: message)
            guard writeHistory(write, canDefer: canDefer) else { return false }
        }
        chatMessages.append(message)
        syncVisibleChatToSelectedSession()
        return true
    }

    private func appendStreamingDelta(_ delta: ChatDraftStreamDelta, to messageID: UUID) {
        guard let index = chatMessages.firstIndex(where: { $0.id == messageID }) else { return }
        let message = chatMessages[index]
        var seenCitationIDs = Set(message.citations.map(\.id))
        let citations = message.citations + delta.citations.filter { seenCitationIDs.insert($0.id).inserted }
        chatMessages[index] = ChatMessage(
            id: message.id,
            role: message.role,
            text: message.text + delta.content,
            citations: citations
        )
        syncVisibleChatToSelectedSession()
    }

    private func replaceChatMessage(id: UUID, with message: ChatMessage, in session: UUID) {
        let write = HistoryWrite(session: session, id: id, created: chatHistoryStore.currentDate, message: message)
        guard writeHistory(write, canDefer: true), let index = chatMessages.firstIndex(where: { $0.id == id }) else { return }
        chatMessages[index] = message
        syncVisibleChatToSelectedSession()
    }

    private func removeChatMessage(id: UUID) {
        guard let session = generationSessionID, selectedChatSessionID == session else { return }
        let edit = HistoryWrite(session: session, id: id, created: chatHistoryStore.currentDate, message: nil)
        guard writeHistory(edit, canDefer: true) else { return }
        chatMessages.removeAll { $0.id == id }
        syncVisibleChatToSelectedSession()
    }

    private func updateSelectedChatSessionTitle(with message: String) {
        guard let index = chatSessions.firstIndex(where: { $0.id == selectedChatSessionID }),
              chatSessions[index].title == nil else { return }
        chatSessions[index].title = ChatSession.title(from: message)
        syncVisibleChatToSelectedSession()
    }

    private func syncVisibleChatToSelectedSession() {
        guard let index = chatSessions.firstIndex(where: { $0.id == selectedChatSessionID }) else { return }
        chatSessions[index].messages = chatMessages
        chatSessions[index].proposal = chatProposal
        proposalsBySessionID[chatSessions[index].id] = chatProposal
    }

    private func refreshSelectedMetadata() {
        refreshReferencedImages()
        refreshSelectedMetadataUsingCurrentImages()
    }

    private func refreshSelectedMetadataUsingCurrentImages() {
        guard let selectedPost else { return }
        let frontMatter = FrontMatterParser.parse(editorText)
        let previewImages = Array(referencedImages.filter(\.exists).prefix(3))
        let refreshed = BlogPost(
            url: selectedPost.url,
            title: frontMatter.title,
            date: frontMatter.date ?? selectedPost.date,
            isDraft: frontMatter.isDraft,
            category: frontMatter.category,
            slug: frontMatter.slug,
            previewImages: previewImages
        )
        self.selectedPost = refreshed
        if let index = posts.firstIndex(where: { $0.url == refreshed.url }) {
            posts[index] = refreshed
        }
    }

    /// Keeps the image-management list in sync with editor and asynchronous drop imports.
    private func refreshReferencedImages() {
        referencedImages = BlogImageRepository(
            root: URL(fileURLWithPath: sourcePath, isDirectory: true)
        ).referencedImages(in: editorText)
        imageDirectoryObserver.observe(
            directories: referencedImages.map { $0.fileURL.deletingLastPathComponent() }
        )
    }

    /// Reconciles the image UI after Finder changes a referenced image. Markdown
    /// remains untouched: a missing reference is shown as such so the author can
    /// decide whether to restore the file or remove the Markdown themselves.
    func refreshImagesAfterExternalFileChange() {
        guard selectedPost != nil else { return }
        refreshReferencedImages()
        refreshSelectedMetadataUsingCurrentImages()
        statusMessage = L10n.text("Images.library.status.reloaded")
    }

    private func chooseFolder(prompt: String) -> String? {
        let panel = NSOpenPanel()
        panel.message = prompt
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
