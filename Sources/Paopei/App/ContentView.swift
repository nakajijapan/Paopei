import AppKit
import ImageIO
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openSettings) private var openSettings
    @State private var selectedDetailPanel: DetailPanel = .chat
    @State private var editorSelection = NSRange(location: 0, length: 0)
    @State private var editorScrollOffset: CGFloat = 0
    @State private var appliedEditorSelectionRequestID: UUID?
    @State private var postPendingDeletion: BlogPost?
    @StateObject private var previewController = HugoPreviewController()
    @StateObject private var previewWorkspace = PreviewWorkspaceStore()
    @FocusState private var isArticleSearchFocused: Bool

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 350, ideal: 350, max: 380)
        } content: {
            editor
                .navigationSplitViewColumnWidth(min: 850, ideal: 1_080)
        } detail: {
            detailPanel
                .navigationSplitViewColumnWidth(min: 500, ideal: 530, max: 560)
        }
        .toolbar { toolbar }
        .sheet(isPresented: $model.showingNewPost) {
            NewPostSheet()
                .environmentObject(model)
        }
        .sheet(item: Binding(
            get: { model.publishReview },
            set: { if $0 == nil { model.cancelPublishReview() } }
        )) { review in
            PublishReviewSheet(review: review, cancel: model.cancelPublishReview, confirm: model.confirmPublishReview)
        }
        .alert(L10n.text("Couldn’t Complete the Operation"), isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button(L10n.text("Close"), role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? L10n.text("An unknown error occurred."))
        }
        .confirmationDialog(
            L10n.text("Save this external image to the post?"),
            isPresented: Binding(
                get: { model.pendingRemoteImage != nil },
                set: { if !$0 { model.cancelRemoteImageImport() } }
            ),
            titleVisibility: .visible
        ) {
            Button(L10n.text("Save and Insert into Markdown")) { model.confirmRemoteImageImport() }
            Button(L10n.text("Cancel"), role: .cancel) { model.cancelRemoteImageImport() }
        } message: {
            if let candidate = model.pendingRemoteImage {
                Text(L10n.text("Image URL: \(candidate.imageURL.absoluteString)\nSource page: \((candidate.sourcePageURL ?? candidate.imageURL).absoluteString)\n\nCheck the terms of use and copyright. Only JPEG, PNG, and GIF images up to 10 MB can be saved. The source URL will be added to the Markdown. The post will not be published."))
            }
        }
        .confirmationDialog(
            L10n.text("Move this post to the Trash?"),
            isPresented: Binding(
                get: { postPendingDeletion != nil },
                set: { if !$0 { postPendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L10n.text("Move to Trash"), role: .destructive) {
                if let postPendingDeletion {
                    model.movePostToTrash(postPendingDeletion)
                }
                postPendingDeletion = nil
            }
            Button(L10n.text("Cancel"), role: .cancel) { postPendingDeletion = nil }
        } message: {
            if let postPendingDeletion {
                Text(L10n.text("The Markdown file for “\(postPendingDeletion.title)” will move to the Trash. Referenced images will be kept."))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            previewController.stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: ArticleSearchCommand.focusNotification)) { _ in
            isArticleSearchFocused = true
        }
        .onDisappear {
            previewController.stop()
        }
        .background {
            WindowCloseObserver {
                previewController.stop()
            }
        }
    }

    private var detailPanel: some View {
        NativeDetailPanelContainer(
            selection: $selectedDetailPanel,
            content: detailContent
        )
        .navigationTitle(selectedDetailPanel.title)
    }

    private var detailContent: AnyView {
        switch selectedDetailPanel {
        case .chat:
            AnyView(chat)
        case .images:
            AnyView(ImageManagementView().environmentObject(model))
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            articleListControls

            ZStack {
                // `List` section headers are hosted by AppKit's table view. In this split view
                // they can be composited below a row during scrolling. Keep the header and rows
                // in one SwiftUI scroll surface instead, so each pinned header stays opaque and
                // rows always pass behind it.
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(model.postYearSections) { section in
                            Section {
                                ForEach(section.posts) { post in
                                    VStack(spacing: 0) {
                                        Button {
                                            do { try model.select(post) } catch { model.present(error) }
                                        } label: {
                                            PostRow(post: post, isSelected: model.selectedPost?.url == post.url)
                                                .padding(.vertical, 8)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(model.isImportingImages || model.isPublishing)
                                        .contextMenu {
                                            Button(L10n.text("Move to Trash"), systemImage: "trash", role: .destructive) {
                                                postPendingDeletion = post
                                            }
                                            .disabled(model.isImportingImages || model.isPublishing || model.isGenerating)
                                        }

                                        Divider().padding(.leading, 88)
                                    }
                                    .background {
                                        if model.selectedPost?.url == post.url {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(Color.accentColor)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                }
                            } header: {
                                PostYearSectionHeader(
                                    title: section.title,
                                    postCount: section.posts.count
                                )
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                // Keep the pinned header opaque while matching the sidebar surface,
                                // so rows always pass behind it without turning it into a card.
                                .background(Color(nsColor: .windowBackgroundColor))
                                .overlay(alignment: .bottom) { Divider() }
                                .zIndex(1)
                            }
                        }
                    }
                    .padding(.bottom, 10)
                }
                .scrollIndicators(.automatic)

                if model.isLoadingPosts && model.posts.isEmpty {
                    ProgressView(L10n.text("Loading posts…"))
                        .controlSize(.small)
                        .accessibilityLabel(L10n.text("Loading the post list"))
                }
            }
            #if !SWIFT_PACKAGE
            UpdateNoticeFooter()
            #endif
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(L10n.text("Posts"))
    }

    private var articleListControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.text("Posts: \(model.filteredPosts.count)"))
                    .font(.headline)
                    .accessibilityLabel(L10n.text("Visible posts: \(model.filteredPosts.count)"))
                Spacer()
                Button { model.showingNewPost = true } label: {
                    Label(L10n.text("Add"), systemImage: "plus")
                        .font(.body.weight(.medium))
                        .frame(minWidth: 74, minHeight: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(!model.canCreatePost)
                .help(L10n.text("Create a new post"))
                .accessibilityLabel(L10n.text("Add a new post"))
            }

            AccentSegmentedPicker(
                selection: $model.filter,
                accessibilityLabel: L10n.text("Filter posts")
            )
            .frame(height: 36)

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(L10n.text("Search posts"), text: $model.searchQuery)
                    .textFieldStyle(.plain)
                    .focused($isArticleSearchFocused)
                    .accessibilityLabel(L10n.text("Search posts"))
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45))
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var editor: some View {
        if let post = model.selectedPost {
            HSplitView {
                HStack(spacing: 0) {
                    MarkdownLineNumberGutter(
                        text: model.editorText,
                        fontSize: model.markdownEditorFontSize,
                        scrollOffset: editorScrollOffset
                    )
                    .frame(width: 44)

                    MarkdownEditor(
                        text: $model.editorText,
                        selection: $editorSelection,
                        appliedSelectionRequestID: $appliedEditorSelectionRequestID,
                        selectionRequest: model.editorSelectionRequest,
                        onPasteImages: { inputs, selection in
                            model.importPastedImages(inputs, replacing: selection)
                        },
                        onScrollOffsetChange: { editorScrollOffset = $0 },
                        fontSize: model.markdownEditorFontSize
                    )
                    .disabled(model.isPublishing)
                    .accessibilityLabel(L10n.text("Markdown editor"))
                    .accessibilityHint(L10n.text("Pasting an image saves it to the post’s image folder and inserts Markdown at the selection"))
                }
                .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

                PreviewWorkspacePane(
                    previewController: previewController,
                    workspace: previewWorkspace
                )
                    .frame(minWidth: 430, maxHeight: .infinity)
                    .clipped()
            }
            .navigationTitle(FrontMatterParser.parse(model.editorText).title)
            .navigationSubtitle(post.relativePath)
            .task(id: post.url) {
                updatePreview(for: post, immediately: true)
            }
            .onChange(of: model.editorText) {
                updatePreview(for: post)
            }
            .onChange(of: model.savedText) {
                updatePreview(for: post, immediately: true)
            }
            .onChange(of: model.sourcePath) {
                previewController.stop()
                updatePreview(for: post, immediately: true)
            }
        } else {
            ContentUnavailableView(
                L10n.text("Select a Post"),
                systemImage: "doc.text",
                description: Text(L10n.text("Select a post from the list to edit it, or create a new one."))
            )
        }
    }

    private func updatePreview(for post: BlogPost, immediately: Bool = false) {
        previewController.update(HugoPreviewRequest(
            sourceRepository: URL(fileURLWithPath: model.sourcePath, isDirectory: true),
            postURL: post.url,
            markdown: model.editorText,
            isSaved: !model.isDirty
        ), immediately: immediately)
    }

    private var chat: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Picker(L10n.text("Chat"), selection: Binding(
                        get: { model.selectedChatSessionID },
                        set: { if let id = $0 { model.selectChatSession(id) } }
                    )) {
                        ForEach(model.chatSessions) { session in
                            Text(session.displayTitle).tag(Optional(session.id))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.large)
                    .font(.body)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .disabled(model.isGenerating)
                    .accessibilityLabel(L10n.text("Switch chats for this post"))

                    Button { model.createChatSession() } label: {
                        Label(L10n.text("New Chat"), systemImage: "plus.bubble")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 26, height: 28)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(model.selectedPost == nil || model.isGenerating)
                    .help(L10n.text("Create another chat for this post"))
                    .accessibilityLabel(L10n.text("Create a new chat"))

                    Button(role: .destructive) { model.deleteSelectedChatSession() } label: {
                        Label(L10n.text("Delete Chat"), systemImage: "trash")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 26, height: 28)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(model.selectedPost == nil || model.isGenerating)
                    .help(L10n.text("Delete the current chat"))
                    .accessibilityLabel(L10n.text("Delete the current chat"))
                }

                AccentSegmentedPicker(
                    selection: $model.chatMode,
                    accessibilityLabel: L10n.text("Chat mode")
                )
                .frame(height: 36)
                .help(L10n.text("Ask a question for an answer, or choose Edit Post for suggested Markdown changes you can review"))

                HStack(spacing: 8) {
                    Toggle(L10n.text("Web Search"), isOn: Binding(
                        get: { model.webSearchEnabled },
                        set: { model.setWebSearchEnabled($0) }
                    ))
                    .toggleStyle(.switch)
                    .disabled(model.chatMode != .consultation || model.isGenerating)
                    .accessibilityHint(L10n.text("Only messages sent with this option enabled use OpenRouter web search"))
                    Spacer()
                    Text(model.webSearchEnabled && model.chatMode == .consultation
                         ? L10n.text("Web search may incur additional charges")
                         : L10n.text("Web search is available in Ask mode"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(Color(nsColor: .windowBackgroundColor))

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if model.chatMessages.isEmpty {
                            ChatGuide(mode: model.chatMode) { prompt in
                                model.chatInput = prompt
                            }
                        }
                        ForEach(model.chatMessages) { message in
                            if message.role != .assistant || !message.text.isEmpty {
                                ChatBubble(
                                    message: message,
                                    canGenerateImage: model.selectedPost != nil && model.isChatAvailable && !model.isGenerating,
                                    addImage: { data in model.importImages([.data(data, fileExtension: "png")]) },
                                    generateImage: { model.generateChatImage(from: message.id) }
                                )
                                    .id(message.id)
                            }
                        }

                        if model.isGenerating {
                            ChatGeneratingBubble()
                                .id(ChatGeneratingBubble.scrollID)
                        }

                        if let proposal = model.proposedMarkdown {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(L10n.text("Suggested Changes")).font(.headline)
                                ScrollView {
                                    Text(proposal)
                                        .font(.caption.monospaced())
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(maxHeight: 220)
                                .padding(8)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))

                                HStack {
                                    Button(L10n.text("Discard")) { model.discardProposal() }
                                        .help(L10n.text("Discard these changes without applying them to the post"))
                                    Spacer()
                                    Button(L10n.text("Apply to Post")) { model.applyProposal() }
                                        .buttonStyle(.borderedProminent)
                                        .disabled(model.isPublishing)
                                        .help(L10n.text("Save and apply the changes only if the post has not changed since they were suggested"))
                                }
                            }
                            .padding(10)
                            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                            .id(ChatProposalScrollTarget.id)
                        }
                    }
                    .padding(14)
                }
                .onChange(of: model.chatMessages) {
                    if model.chatProposal != nil {
                        withAnimation { proxy.scrollTo(ChatProposalScrollTarget.id, anchor: .bottom) }
                    } else if let id = model.chatMessages.last?.id {
                        withAnimation { proxy.scrollTo(id, anchor: .bottom) }
                    }
                }
                .onChange(of: model.selectedChatSessionID) {
                    if model.chatProposal != nil {
                        proxy.scrollTo(ChatProposalScrollTarget.id, anchor: .bottom)
                    } else if let id = model.chatMessages.last?.id {
                        proxy.scrollTo(id, anchor: .bottom)
                    }
                }
                .onChange(of: model.chatProposal) { _, proposal in
                    guard proposal != nil else { return }
                    Task { @MainActor in
                        await Task.yield()
                        withAnimation { proxy.scrollTo(ChatProposalScrollTarget.id, anchor: .bottom) }
                    }
                }
                .onChange(of: model.isGenerating) { wasGenerating, isGenerating in
                    guard !wasGenerating, isGenerating else { return }
                    Task { @MainActor in
                        await Task.yield()
                        withAnimation {
                            proxy.scrollTo(ChatGeneratingBubble.scrollID, anchor: .bottom)
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .layoutPriority(1)

            Divider()
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $model.chatInput)
                    .font(.body)
                    .frame(height: 84)
                    .overlay(alignment: .topLeading) {
                        if model.chatInput.isEmpty {
                            Text(L10n.text("Ask about this post or describe an edit…"))
                                .font(.body)
                                .foregroundStyle(Color(nsColor: .placeholderTextColor))
                                .padding(.horizontal, 5)
                                .padding(.top, 2)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(6)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel(L10n.text("Chat input"))
                Text(L10n.text("Image generation sends the first 12,000 characters of the post and your recent conversation. OpenRouter charges apply."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                HStack {
                    if !model.isGenerating {
                        Button {
                            model.generateChatImage()
                        } label: {
                            Label(L10n.text("Generate Image"), systemImage: "photo.badge.plus")
                        }
                        .disabled(!model.canSendChat)
                        .help(L10n.text("Send your request, the first 12,000 characters of the post, and the recent conversation to the image model. Charges apply"))
                    }
                    Spacer()
                    if model.isGenerating {
                        Button { model.cancelChatGeneration() } label: {
                            Image(systemName: "stop.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                            .help(L10n.text("Cancel the response being generated"))
                            .accessibilityLabel(L10n.text("Stop generating the response"))
                    } else {
                        Button { model.sendChat() } label: {
                            Image(systemName: "arrow.up")
                        }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.return, modifiers: .command)
                            .help(sendButtonHelp)
                            .accessibilityLabel(L10n.text("Send message"))
                            .disabled(!model.canSendChat)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .fixedSize(horizontal: false, vertical: true)
            .background(.bar)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var sendButtonHelp: String {
        if !model.isChatAvailable { return model.chatAvailability }
        if model.chatMode == .edit, model.chatProposal != nil {
            return L10n.text("Apply or discard the pending changes first")
        }
        return L10n.text("Send (Command–Return)")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button {
                model.loadInBackground()
            } label: {
                Label(L10n.text("Reload"), systemImage: "arrow.clockwise")
            }
            .labelStyle(.iconOnly)
            .disabled(model.isLoadingPosts)
            .help(L10n.text("Reload the post list"))

            Button {
                do { try model.save() } catch { model.present(error) }
            } label: {
                Label(L10n.text("Save"), systemImage: "square.and.arrow.down")
            }
            .labelStyle(.iconOnly)
            .disabled(model.selectedPost == nil || !model.isDirty || model.isPublishing)
            .help(L10n.text("Save the current post (Command–S)"))

            Button {
                model.selectedSettingsSection = .repository
                openSettings()
            } label: {
                Label(L10n.text("Repository Settings"), systemImage: "gearshape")
            }
            .labelStyle(.iconOnly)
            .help(L10n.text("Open Hugo repository settings"))
            .accessibilityLabel(L10n.text("Open repository settings"))

            if model.isPublishing {
                ProgressView()
                    .controlSize(.small)
                    .help(model.statusMessage)
                    .accessibilityLabel(model.statusMessage)
            }
            Button { model.preparePublishReview() } label: {
                Label(L10n.text("Publish"), systemImage: "paperplane.fill")
            }
            .labelStyle(.iconOnly)
            .disabled(model.selectedPost == nil || model.isPublishing || model.isImportingImages)
            .help(L10n.text("Review the destination and the posts that will change"))
        }
    }
}

private struct PublishReviewSheet: View {
    let review: PublishReview
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text("Review Before Publishing"))
                .font(.title2.bold())
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text(L10n.text("Publish Destination"))
                        .foregroundStyle(.secondary)
                    Text("github.com/\(review.profile.outputRepository) · \(review.profile.outputBranch)")
                }
                GridRow {
                    Text(L10n.text("Source Repository"))
                        .foregroundStyle(.secondary)
                    Text("github.com/\(review.profile.sourceRepository) · \(review.sourceBranch)")
                }
            }
            .textSelection(.enabled)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.text("Changed Posts (\(review.articles.count))"))
                        .font(.headline)
                    if review.articles.isEmpty {
                        Text(L10n.text("No posts have changed."))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(review.articles) { article in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(article.title)
                            Text(article.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !review.otherChangedPages.isEmpty {
                        Text(L10n.text("Other Published Page Changes"))
                            .font(.headline)
                        ForEach(review.otherChangedPages, id: \.path) { page in
                            Text(page.isDeleted ? L10n.text("\(page.path) (deleted)") : page.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !review.changedFiles.isEmpty {
                        DisclosureGroup(L10n.text("Changed Output Files (\(review.changedFiles.count))")) {
                            Text(review.changedFiles.joined(separator: "\n"))
                                .font(.caption.monospaced())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 6)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .frame(minHeight: 130, idealHeight: 260, maxHeight: 360)

            HStack {
                Spacer()
                Button(L10n.text("Cancel"), role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(L10n.text("Confirm and Publish"), action: confirm)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 570)
    }
}

private struct WindowCloseObserver: NSViewRepresentable {
    let onClose: @MainActor () -> Void

    func makeNSView(context: Context) -> WindowObservingView {
        let view = WindowObservingView()
        view.onClose = onClose
        return view
    }

    func updateNSView(_ nsView: WindowObservingView, context: Context) {
        nsView.onClose = onClose
        nsView.observeCurrentWindow()
    }

    @MainActor
    final class WindowObservingView: NSView {
        var onClose: (@MainActor () -> Void)?
        private weak var observedWindow: NSWindow?
        private static let minimumContentSize = NSSize(width: 1_500, height: 900)

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observeCurrentWindow()
        }

        func observeCurrentWindow() {
            enforceMinimumContentSize()
            guard observedWindow !== window else { return }
            NotificationCenter.default.removeObserver(
                self,
                name: NSWindow.willCloseNotification,
                object: observedWindow
            )
            observedWindow = window
            guard let window else { return }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowWillClose),
                name: NSWindow.willCloseNotification,
                object: window
            )
        }

        private func enforceMinimumContentSize() {
            guard let window else { return }
            window.minSize = Self.minimumContentSize
            guard let visibleFrame = window.screen?.visibleFrame else { return }
            let targetSize = NSSize(
                width: min(Self.minimumContentSize.width, visibleFrame.width),
                height: min(Self.minimumContentSize.height, visibleFrame.height)
            )
            guard window.frame.width < targetSize.width || window.frame.height < targetSize.height else {
                return
            }
            let previousFrame = window.frame
            var expandedFrame = previousFrame
            expandedFrame.size.width = max(previousFrame.width, targetSize.width)
            expandedFrame.size.height = max(previousFrame.height, targetSize.height)
            expandedFrame.origin.y -= expandedFrame.height - previousFrame.height
            expandedFrame.origin.x = min(
                max(expandedFrame.origin.x, visibleFrame.minX),
                visibleFrame.maxX - expandedFrame.width
            )
            expandedFrame.origin.y = min(
                max(expandedFrame.origin.y, visibleFrame.minY),
                visibleFrame.maxY - expandedFrame.height
            )
            window.setFrame(expandedFrame, display: true)
        }

        @objc private func windowWillClose() {
            onClose?()
        }
    }
}

private enum DetailPanel: String, CaseIterable, Identifiable {
    case chat = "チャット"
    case images = "画像管理"

    var title: String {
        switch self {
        case .chat: L10n.text("Chat")
        case .images: L10n.text("Images")
        }
    }

    var id: Self { self }
}

/// Keeps the app's blue selection language consistent on macOS appearances
/// where the standard segmented picker is rendered in gray.
private struct AccentSegmentedPicker<Option>: View where Option: LocalizedOption, Option.AllCases: RandomAccessCollection {
    @Binding var selection: Option
    let accessibilityLabel: String

    private var options: [Option] { Array(Option.allCases) }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.element) { index, option in
                Button {
                    selection = option
                } label: {
                    Text(option.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(selection == option ? Color.white : Color.primary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if selection == option {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.accentColor)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(selection == option ? .isSelected : [])

                if index < options.count - 1 {
                    Divider().padding(.vertical, 6)
                }
            }
        }
        .padding(2)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.24))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// A SwiftUI sibling of the AppKit text view. Keeping this out of the scroll
/// view hierarchy avoids the AppKit compositing issue caused by ruler overlays.
private struct MarkdownLineNumberGutter: View {
    let text: String
    let fontSize: CGFloat
    let scrollOffset: CGFloat

    private var lineCount: Int {
        max(1, text.reduce(into: 1) { total, character in
            if character == "\n" { total += 1 }
        })
    }

    private var lineHeight: CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        return ceil(font.ascender - font.descender + font.leading)
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(1...lineCount, id: \.self) { line in
                    Text("\(line)")
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, minHeight: lineHeight, alignment: .trailing)
                }
            }
            .padding(.top, 60)
            .padding(.trailing, 8)
            .offset(y: -scrollOffset)
            .frame(width: proxy.size.width, alignment: .trailing)
        }
        .clipped()
        .padding(.bottom, MarkdownEditor.statusBarHeight)
        .background(Color(nsColor: .textBackgroundColor))
        .overlay(alignment: .trailing) { Divider() }
        .accessibilityHidden(true)
    }
}

/// The chat transcript is an AppKit scroll view. When its segmented picker is
/// hosted as a SwiftUI sibling, AppKit can composite the scroll surface above
/// it. Keep the existing segmented control in a native header above the hosted
/// detail content so the two controls remain independently addressable.
private struct NativeDetailPanelContainer: NSViewRepresentable {
    @Binding var selection: DetailPanel
    let content: AnyView

    func makeNSView(context: Context) -> NativeDetailPanelView {
        NativeDetailPanelView(
            content: content,
            selection: selection,
            onSelectionChange: { selection = $0 }
        )
    }

    func updateNSView(_ nsView: NativeDetailPanelView, context: Context) {
        nsView.update(
            content: content,
            selection: selection,
            onSelectionChange: { selection = $0 }
        )
    }
}

private final class NativeDetailPanelView: NSView {
    private let contentHost: NSHostingView<AnyView>
    private let header = NSVisualEffectView()
    private let panelSelector = NativeDetailPanelSelector()
    private var onSelectionChange: ((DetailPanel) -> Void)?

    init(
        content: AnyView,
        selection: DetailPanel,
        onSelectionChange: @escaping (DetailPanel) -> Void
    ) {
        contentHost = NSHostingView(rootView: content)
        self.onSelectionChange = onSelectionChange
        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        header.material = .headerView
        header.blendingMode = .withinWindow
        header.state = .active
        panelSelector.onSelectionChange = { [weak self] selection in
            self?.onSelectionChange?(selection)
        }

        addSubview(contentHost)
        addSubview(header, positioned: .above, relativeTo: contentHost)
        header.addSubview(panelSelector)
        update(content: content, selection: selection, onSelectionChange: onSelectionChange)
    }

    required init?(coder: NSCoder) { nil }

    func update(
        content: AnyView,
        selection: DetailPanel,
        onSelectionChange: @escaping (DetailPanel) -> Void
    ) {
        contentHost.rootView = content
        panelSelector.update(selection: selection)
        self.onSelectionChange = onSelectionChange
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let headerHeight: CGFloat = 46
        let contentHeight = max(0, bounds.height - headerHeight)
        contentHost.frame = NSRect(x: 0, y: 0, width: bounds.width, height: contentHeight)
        header.frame = NSRect(x: 0, y: contentHeight, width: bounds.width, height: headerHeight)
        panelSelector.frame = NSRect(
            x: 12,
            y: 6,
            width: max(0, bounds.width - 24),
            height: 34
        )
    }
}

private final class NativeDetailPanelSelector: NSView {
    private var buttons: [NSButton] = []
    private var selection: DetailPanel = .chat
    var onSelectionChange: ((DetailPanel) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        setAccessibilityLabel(L10n.text("Right panel"))
        setAccessibilityHelp(L10n.text("Switch between the writing chat and image management"))

        for (index, panel) in DetailPanel.allCases.enumerated() {
            let button = NSButton(title: panel.title, target: self, action: #selector(selectPanel(_:)))
            button.tag = index
            button.bezelStyle = .inline
            button.isBordered = false
            button.font = .systemFont(ofSize: 13, weight: .semibold)
            button.alignment = .center
            button.wantsLayer = true
            button.layer?.cornerRadius = 7
            button.layer?.cornerCurve = .continuous
            button.setAccessibilityLabel(panel.title)
            addSubview(button)
            buttons.append(button)
        }
        updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard !buttons.isEmpty else { return }
        let width = bounds.width / CGFloat(buttons.count)
        for (index, button) in buttons.enumerated() {
            button.frame = NSRect(x: CGFloat(index) * width + 2, y: 2, width: max(0, width - 4), height: max(0, bounds.height - 4))
        }
    }

    func update(selection: DetailPanel) {
        self.selection = selection
        updateAppearance()
    }

    @objc private func selectPanel(_ sender: NSButton) {
        guard DetailPanel.allCases.indices.contains(sender.tag) else { return }
        let selected = DetailPanel.allCases[sender.tag]
        guard selected != selection else { return }
        selection = selected
        updateAppearance()
        onSelectionChange?(selected)
    }

    private func updateAppearance() {
        for (index, button) in buttons.enumerated() {
            let isSelected = DetailPanel.allCases[index] == selection
            button.contentTintColor = isSelected ? .white : .labelColor
            button.layer?.backgroundColor = isSelected ? NSColor.systemBlue.cgColor : NSColor.clear.cgColor
            button.setAccessibilityValue(isSelected ? L10n.text("Selected") : "")
        }
    }
}

private struct PostYearSectionHeader: View {
    let title: String
    let postCount: Int

    var body: some View {
        HStack(spacing: 8) {
            Label(title, systemImage: "calendar")
                .font(.callout.weight(.semibold))
            Spacer(minLength: 8)
            Text(L10n.text("Total: \(postCount)"))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("\(title), posts: \(postCount)"))
    }
}

private struct PostRow: View {
    let post: BlogPost
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            PostThumbnail(
                imageURL: post.previewImages.first?.fileURL,
                isSelected: isSelected
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(post.title)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .lineLimit(2)

                HStack(spacing: 6) {
                    if let date = post.date {
                        Text(date, format: .dateTime.year().month().day())
                    }
                }
                .font(.caption)
                .foregroundStyle(isSelected ? Color.white.opacity(0.82) : Color.secondary)
            }

            Spacer(minLength: 8)
            Circle()
                .fill(isSelected ? Color.white.opacity(0.9) : (post.isDraft ? .orange : .green))
                .frame(width: 8, height: 8)
                .accessibilityLabel(post.isDraft ? L10n.text("Draft") : L10n.text("Published"))
        }
        // The card itself is inset by its parent. Keep the thumbnail and
        // publication indicator equally inset within that card.
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        let state = post.isDraft ? L10n.text("Draft") : L10n.text("Published")
        let imageCount = post.previewImages.count
        return L10n.text("\(post.title), \(state), images: \(imageCount)")
    }
}

/// Decodes a small, display-sized image away from the main actor. Article rows remain cheap even
/// when their source files are high-resolution photos.
private struct PostThumbnail: View {
    let imageURL: URL?
    let isSelected: Bool
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "doc.text.image")
                    .font(.title3)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.quaternary)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(.white.opacity(isSelected ? 0.45 : 0), lineWidth: 1)
        }
        .accessibilityHidden(true)
        .task(id: imageURL) {
            guard let imageURL else {
                image = nil
                return
            }
            let thumbnail = await PostThumbnailCache.shared.image(for: imageURL)
            guard !Task.isCancelled else { return }
            image = thumbnail.image
        }
    }
}

/// `NSImage` is used immutably after its background construction. The actor serializes cache
/// mutation, while the box carries the AppKit object back to SwiftUI's main actor.
private final class PostThumbnailBox: @unchecked Sendable {
    let image: NSImage?

    init(image: NSImage?) {
        self.image = image
    }
}

private actor PostThumbnailCache {
    static let shared = PostThumbnailCache()

    private let maximumImageCount = 72
    private var images: [URL: PostThumbnailBox] = [:]
    private var recency: [URL] = []

    func image(for url: URL) -> PostThumbnailBox {
        if let cached = images[url] {
            recordUse(of: url)
            return cached
        }

        let thumbnail = PostThumbnailBox(image: Self.decode(url))
        images[url] = thumbnail
        recency.append(url)
        if recency.count > maximumImageCount {
            images.removeValue(forKey: recency.removeFirst())
        }
        return thumbnail
    }

    private func recordUse(of url: URL) {
        recency.removeAll { $0 == url }
        recency.append(url)
    }

    private static func decode(_ url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 128
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: 64, height: 44))
    }
}

private struct DraftBadge: View {
    let isDraft: Bool

    var body: some View {
        Text(isDraft ? L10n.text("Draft") : L10n.text("Public"))
            .font(.caption.weight(.semibold))
            .foregroundStyle(isDraft ? .orange : .green)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background((isDraft ? Color.orange : Color.green).opacity(0.12), in: Capsule())
    }
}

private enum ChatProposalScrollTarget {
    static let id = "chat-proposal"
}

private struct ChatGuide: View {
    let mode: ChatMode
    let choosePrompt: (String) -> Void

    private var actions: [(title: String, detail: String, symbol: String, prompt: String)] {
        switch mode {
        case .consultation:
            [
                (L10n.text("Summarize"), L10n.text("Summarize the main points of this post."), "doc.text", L10n.text("Please summarize the main points of this post.")),
                (L10n.text("Improve readability"), L10n.text("Make the writing clear and natural."), "text.alignleft", L10n.text("Suggest ways to make this post easier to read.")),
                (L10n.text("Suggest headings"), L10n.text("Suggest a heading structure based on the content."), "list.bullet.rectangle", L10n.text("Suggest a heading structure that fits this post.")),
                (L10n.text("Review before publishing"), L10n.text("Check spelling and suggest clearer wording."), "checkmark.seal", L10n.text("Give this post a final review. Suggest improvements to spelling, wording, and structure."))
            ]
        case .edit:
            [
                (L10n.text("Polish the writing"), L10n.text("Make the text sound natural and easy to read."), "text.badge.checkmark", L10n.text("Suggest an edit that makes this post sound natural and easy to read.")),
                (L10n.text("Suggest headings"), L10n.text("Organize the post around its main points."), "list.bullet.rectangle", L10n.text("Suggest an edit that improves the heading structure of this post.")),
                (L10n.text("Improve the introduction"), L10n.text("Write an introduction that invites readers to continue."), "text.quote", L10n.text("Suggest an edit that improves the introduction to this post.")),
                (L10n.text("Check for publication"), L10n.text("Review the post for publication."), "checkmark.seal", L10n.text("Give this post a final review and suggest edits if needed."))
            ]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: mode == .consultation ? "sparkles" : "square.and.pencil")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(mode == .consultation ? L10n.text("Writing Assistant") : L10n.text("Edit Post"))
                        .font(.headline)
                    Text(mode == .consultation
                         ? L10n.text("Choose a suggestion or ask a question about your post.")
                         : L10n.text("Review suggested changes before applying them to your post."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(actions, id: \.title) { action in
                Button {
                    choosePrompt(action.prompt)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: action.symbol)
                            .font(.title3)
                            .foregroundStyle(.tint)
                            .frame(width: 34, height: 34)
                            .background(Color.accentColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(action.title)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(action.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("\(action.title): \(action.detail)"))
                .help(L10n.text("Insert this request into the message field"))
            }
        }
        .padding(.vertical, 6)
    }
}

private struct PersonaSettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text("Chat Persona"))
                .font(.title2.bold())
            Text(L10n.text("Set the style, perspective, and tone. Save an empty field to turn the persona off."))
                .foregroundStyle(.secondary)

            TextEditor(text: $model.personaDraft)
                .font(.body)
                .frame(minHeight: 220)
                .padding(6)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel(L10n.text("Chat persona settings"))

            HStack {
                Text(L10n.text("\(model.personaDraft.count) / \(PersonaStore.maximumLength) characters"))
                    .foregroundStyle(model.personaDraft.count > PersonaStore.maximumLength ? .red : .secondary)
                Spacer()
                Text(L10n.text("Do not enter secrets or credentials"))
                    .foregroundStyle(.orange)
            }
            .font(.caption)

            Text(L10n.text("The persona affects style and perspective only. It cannot override accuracy, safety rules, or the output format."))
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Button(L10n.text("Revert Changes")) { model.beginEditingPersona() }
                    .help(L10n.text("Restore the saved persona"))
                Spacer()
                Button(L10n.text("Save")) {
                    do {
                        try model.savePersona()
                    } catch {
                        model.present(error)
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(model.personaDraft.count > PersonaStore.maximumLength)
                .help(L10n.text("Save the persona on this Mac"))
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { model.beginEditingPersona() }
    }
}

struct AppSettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView {
            List {
                Section(L10n.text("Workspace")) {
                    SettingsSidebarItem(
                        title: L10n.text("Repository"),
                        subtitle: L10n.text("Hugo source and publish destination"),
                        systemImage: "externaldrive",
                        isSelected: model.selectedSettingsSection == .repository
                    ) {
                        model.selectedSettingsSection = .repository
                    }
                    SettingsSidebarItem(
                        title: L10n.text("Editor"),
                        subtitle: L10n.text("Markdown appearance"),
                        systemImage: "textformat.size",
                        isSelected: model.selectedSettingsSection == .editor
                    ) {
                        model.selectedSettingsSection = .editor
                    }
                    SettingsSidebarItem(
                        title: L10n.text("Writing and Editing"),
                        subtitle: L10n.text("Post template and AI instructions"),
                        systemImage: "text.badge.plus",
                        isSelected: model.selectedSettingsSection == .articlePrompts
                    ) {
                        model.selectedSettingsSection = .articlePrompts
                    }
                }

                Section(L10n.text("AI Assistant")) {
                    SettingsSidebarItem(
                        title: L10n.text("AI Assistant"),
                        subtitle: L10n.text("OpenRouter and web search"),
                        systemImage: "sparkles",
                        isSelected: model.selectedSettingsSection == .ai
                    ) {
                        model.selectedSettingsSection = .ai
                    }
                    SettingsSidebarItem(
                        title: L10n.text("Persona"),
                        subtitle: L10n.text("Chat style and perspective"),
                        systemImage: "person.text.rectangle",
                        isSelected: model.selectedSettingsSection == .persona
                    ) {
                        model.selectedSettingsSection = .persona
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationTitle(L10n.text("Settings"))
            .frame(minWidth: 210)
        } detail: {
            Group {
                switch model.selectedSettingsSection {
                case .repository:
                    RepositorySettingsView()
                case .editor:
                    MarkdownEditorSettingsView()
                case .articlePrompts:
                    ArticlePromptSettingsView()
                case .ai:
                    OpenRouterSettingsView()
                case .persona:
                    PersonaSettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(width: 800, height: 610)
    }
}

private struct ArticlePromptSettingsView: View {
    private enum Field: String, CaseIterable, Identifiable {
        case template = "新規記事の本文"
        case editing = "AIの記事編集"

        var title: String {
            switch self {
            case .template: L10n.text("New Post Body")
            case .editing: L10n.text("AI Post Editing")
            }
        }

        var id: Self { self }
        var keyPath: WritableKeyPath<ArticlePromptSettings, String> {
            switch self {
            case .template: \.newArticleTemplate
            case .editing: \.editingInstructions
            }
        }
    }

    @EnvironmentObject private var model: AppModel
    @State private var selectedField: Field = .template
    @State private var message: String?
    @State private var saveError: String?

    private var text: Binding<String> {
        Binding(
            get: { model.articlePromptDraft[keyPath: selectedField.keyPath] },
            set: {
                model.articlePromptDraft[keyPath: selectedField.keyPath] = $0
                message = nil
            }
        )
    }

    private var exceedsLimit: Bool {
        model.articlePromptDraft.newArticleTemplate.count > ArticlePromptSettingsStore.maximumLength
            || model.articlePromptDraft.editingInstructions.count > ArticlePromptSettingsStore.maximumLength
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsPageHeader(
                title: L10n.text("Writing and Editing"),
                description: L10n.text("Save the body template for new posts and the AI editing instructions on this Mac.")
            )

            Picker(L10n.text("Setting to edit"), selection: $selectedField) {
                ForEach(Field.allCases) { field in
                    Text(field.title).tag(field)
                }
            }
            .pickerStyle(.segmented)

            SettingsCard(
                title: selectedField.title,
                systemImage: selectedField == .template ? "doc.badge.plus" : "square.and.pencil"
            ) {
                Text(selectedField == .template
                     ? L10n.text("This template is inserted only when creating a post. The title, date, and draft status are generated automatically. Existing posts stay as they are.")
                     : L10n.text("Applies to your next Edit Post request. Rules for returning the full Markdown, preserving front matter, and sticking to the facts still apply."))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextEditor(text: text)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 220, maxHeight: .infinity)
                    .padding(6)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor)))
                    .accessibilityLabel(selectedField == .template ? L10n.text("New post body template") : L10n.text("AI editing instructions"))

                HStack {
                    Text(L10n.text("\(text.wrappedValue.count) / \(ArticlePromptSettingsStore.maximumLength) characters"))
                        .foregroundStyle(text.wrappedValue.count > ArticlePromptSettingsStore.maximumLength ? .red : .secondary)
                    Spacer()
                    Text(L10n.text("Save an empty field to use its default"))
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }

            Text(exceedsLimit ? L10n.text("Keep each field within \(ArticlePromptSettingsStore.maximumLength) characters.") : (message ?? L10n.text("Save to apply your changes. Do not enter secrets or credentials.")))
                .font(.caption)
                .foregroundStyle(exceedsLimit ? .red : .secondary)
                .accessibilityLabel(exceedsLimit ? L10n.text("Character limit exceeded") : (message ?? L10n.text("Save to apply your changes")))

            HStack {
                Button(L10n.text("Revert Changes")) {
                    model.beginEditingArticlePrompts()
                    message = L10n.text("Restored the saved settings")
                }
                .disabled(model.articlePromptDraft == model.articlePromptSettings)
                Button(L10n.text("Restore Default")) {
                    text.wrappedValue = ArticlePromptSettings.defaults[keyPath: selectedField.keyPath]
                }
                .help(L10n.text("Restore the current field’s default. Save to apply it"))
                Spacer()
                Button(L10n.text("Save")) {
                    do {
                        try model.saveArticlePrompts()
                        message = L10n.text("Saved. Changes apply to new posts and future AI edits")
                    } catch {
                        saveError = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(exceedsLimit || model.articlePromptDraft == model.articlePromptSettings)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { model.beginEditingArticlePrompts() }
        .alert(L10n.text("Couldn’t Save Post Settings"), isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button(L10n.text("Close"), role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? L10n.text("Check your settings."))
        }
    }
}

private struct SettingsSidebarItem: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .frame(width: 18)
                    .foregroundStyle(isSelected ? .white : .accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(isSelected ? .white.opacity(0.78) : .secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? .white : .primary)
        .listRowBackground(isSelected ? Color.accentColor : Color.clear)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage)
                .font(.headline)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct MarkdownEditorSettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsPageHeader(
                title: L10n.text("Editor"),
                description: L10n.text("Adjust the appearance of the Markdown editor on this Mac.")
            )

            SettingsCard(title: L10n.text("Font Size"), systemImage: "textformat.size") {
                Picker(L10n.text("Font Size"), selection: Binding(
                    get: { model.markdownEditorFontSize },
                    set: { model.setMarkdownEditorFontSize($0) }
                )) {
                    ForEach(MarkdownEditorSettingsStore.availableFontSizes, id: \.self) { fontSize in
                        Text("\(Int(fontSize)) pt").tag(fontSize)
                    }
                }
                .accessibilityLabel(L10n.text("Markdown editor font size"))
                .accessibilityHint(L10n.text("Select a size to update the Markdown editor immediately"))

                Text(L10n.text("Current size: \(Int(model.markdownEditorFontSize)) pt. Changes take effect immediately and are saved on this Mac."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct SettingsPageHeader: View {
    let title: String
    let description: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title2.weight(.semibold))
            Text(description)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

struct OpenRouterSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var apiKey = ""
    @State private var modelID = OpenRouterSettingsStore.defaultModelID
    @State private var imageModelID = OpenRouterSettingsStore.defaultImageModelID
    @State private var imageModels: [OpenRouterModel] = []
    @State private var isLoadingImageModels = false
    @State private var imageModelsMessage: String?
    @State private var showingDeleteConfirmation = false
    @State private var localErrorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SettingsPageHeader(
                    title: L10n.text("AI Assistant"),
                    description: L10n.text("Manage your OpenRouter connection, model, and web search for questions.")
                )

                SettingsCard(title: L10n.text("Connection"), systemImage: "key.fill") {
                HStack {
                    Text(L10n.text("API Key")).font(.headline)
                    Spacer()
                    Label(
                        model.hasSavedOpenRouterAPIKey ? L10n.text("Saved key") : L10n.text("Not set"),
                        systemImage: model.hasSavedOpenRouterAPIKey ? "checkmark.circle.fill" : "exclamationmark.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(model.hasSavedOpenRouterAPIKey ? .green : .orange)
                }
                SecureField(
                    model.hasSavedOpenRouterAPIKey ? L10n.text("Enter a new API key to replace the saved key") : L10n.text("OpenRouter API key"),
                    text: $apiKey
                )
                .textContentType(.password)
                .accessibilityLabel(L10n.text("OpenRouter API key"))
                Text(L10n.text("The saved key is hidden. Leave the field empty to keep it."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(L10n.text("The API key is encrypted in macOS Keychain and is available only on this Mac while it is unlocked."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                SettingsCard(title: L10n.text("Model"), systemImage: "cpu") {
                Text(L10n.text("Model ID")).font(.subheadline.weight(.medium))
                TextField(OpenRouterSettingsStore.defaultModelID, text: $modelID)
                    .accessibilityLabel(L10n.text("OpenRouter model ID"))
                HStack {
                    Button(L10n.text("Fetch Models")) { model.fetchOpenRouterModels() }
                        .disabled(
                            !model.hasSavedOpenRouterAPIKey
                                || model.isFetchingOpenRouterModels
                                || model.isSavingAISettings
                        )
                        .help(L10n.text("Fetch available models from OpenRouter"))
                    if model.isFetchingOpenRouterModels {
                        ProgressView().controlSize(.small)
                    }
                }
                if !model.openRouterModels.isEmpty {
                    Picker(L10n.text("Available models"), selection: $modelID) {
                        if !model.openRouterModels.contains(where: { $0.id == modelID }) {
                            Text(L10n.text("Manually entered: \(modelID)")).tag(modelID)
                        }
                        ForEach(model.openRouterModels) { availableModel in
                            Text("\(availableModel.name) — \(availableModel.id)")
                                .tag(availableModel.id)
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel(L10n.text("Choose from the available OpenRouter models"))
                }
                Text(L10n.text("Leave blank to use \(OpenRouterSettingsStore.defaultModelName) (\(OpenRouterSettingsStore.defaultModelID)). You can always enter a model ID manually."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !model.hasSavedOpenRouterAPIKey {
                    Text(L10n.text("Save the API key before fetching models. Unsaved keys are not used to fetch the list."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                }

                SettingsCard(title: L10n.text("Image Generation"), systemImage: "photo") {
                    Picker(L10n.text("Image generation model"), selection: $imageModelID) {
                        if !imageModels.contains(where: { $0.id == imageModelID }) {
                            Text(imageModelID).tag(imageModelID)
                        }
                        ForEach(imageModels) { availableModel in
                            Text(availableModel.name).tag(availableModel.id)
                        }
                    }
                    Button(L10n.text("Fetch ZDR Models")) {
                        isLoadingImageModels = true
                        imageModelsMessage = nil
                        Task {
                            defer { isLoadingImageModels = false }
                            do {
                                imageModels = try await model.fetchZDRImageModels()
                                if imageModels.isEmpty {
                                    imageModelsMessage = L10n.text("No ZDR-compatible image generation models were found.")
                                }
                            } catch {
                                imageModelsMessage = error.localizedDescription
                            }
                        }
                    }
                    .disabled(!model.hasSavedOpenRouterAPIKey || isLoadingImageModels)
                    if isLoadingImageModels {
                        ProgressView().controlSize(.small)
                    }
                    if let imageModelsMessage {
                        Text(imageModelsMessage).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(L10n.text("Image generation uses only endpoints with zero data retention (ZDR). Select a model, then click Save."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                SettingsCard(title: L10n.text("Search"), systemImage: "globe") {
                Toggle(L10n.text("Use web search in Ask mode"), isOn: Binding(
                    get: { model.webSearchEnabled },
                    set: { model.setWebSearchEnabled($0) }
                ))
                .accessibilityHint(L10n.text("Use OpenRouter’s web search tool when sending a question"))
                Text(L10n.text("Web search applies only to questions sent with it enabled. Sources appear as links in the chat. Additional charges may apply based on the searches and results. Edit Post does not use web search."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                SettingsCard(title: L10n.text("Data Sharing and Charges"), systemImage: "exclamationmark.shield") {
                    VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.text("The post, recent conversation, and persona are sent to OpenRouter and the selected model provider."))
                    Text(L10n.text("Charges depend on the model and usage. Do not send secrets or credentials."))
                    Text(L10n.text("Stopping generation may not stop processing or charges at the provider."))
                    }
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let message = model.aiSettingsMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                HStack {
                    Button(L10n.text("Delete API Key"), role: .destructive) {
                        showingDeleteConfirmation = true
                    }
                    .disabled(
                        !model.hasSavedOpenRouterAPIKey
                            || model.isSavingAISettings
                            || model.isFetchingOpenRouterModels
                    )
                    .help(L10n.text("Delete the OpenRouter API key saved in Keychain"))
                    Spacer()
                    Button(L10n.text("Save")) {
                        do {
                            try model.saveAISettings(apiKey: apiKey, modelID: modelID, imageModelID: imageModelID)
                            apiKey = ""
                            modelID = model.openRouterModelID
                            localErrorMessage = nil
                        } catch {
                            localErrorMessage = L10n.text("Could not save the settings. Check Keychain access and try again.")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.isSavingAISettings || model.isFetchingOpenRouterModels)
                    .help(L10n.text("Save the API key and model ID settings"))
                }
            }
            .padding(24)
        }
        .onAppear {
            apiKey = ""
            model.prepareAISettings()
            modelID = model.openRouterModelID
            imageModelID = model.openRouterImageModelID
        }
        .onDisappear { apiKey = "" }
        .confirmationDialog(
            L10n.text("Delete the saved OpenRouter API key?"),
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button(L10n.text("Delete API Key"), role: .destructive) {
                do {
                    try model.deleteOpenRouterAPIKey()
                    apiKey = ""
                    localErrorMessage = nil
                } catch {
                    localErrorMessage = L10n.text("Could not delete the API key. Check Keychain access and try again.")
                }
            }
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: {
            Text(L10n.text("The API key will be deleted from Keychain. The model ID will be kept."))
        }
        .alert(L10n.text("Couldn’t Update OpenRouter Settings"), isPresented: Binding(
            get: { localErrorMessage != nil },
            set: { if !$0 { localErrorMessage = nil } }
        )) {
            Button(L10n.text("Close"), role: .cancel) { localErrorMessage = nil }
        } message: {
            Text(localErrorMessage ?? "")
        }
    }
}

private struct ChatBubble: View {
    let message: ChatMessage
    let canGenerateImage: Bool
    let addImage: (Data) -> Void
    let generateImage: () -> Void
    @State private var didCopyResponse = false

    var body: some View {
        HStack {
            if message.role == .user { Spacer(minLength: 30) }
            content
                .textSelection(.enabled)
                .padding(10)
                .background(background, in: RoundedRectangle(cornerRadius: 12))
            if message.role != .user { Spacer(minLength: 30) }
        }
    }

    @ViewBuilder
    private var content: some View {
        if message.role == .assistant {
            VStack(alignment: .leading, spacing: 10) {
                ChatMarkdownRenderer(markdown: message.text)
                if let data = message.imageData, let image = NSImage(data: data) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 360, maxHeight: 300)
                        .accessibilityLabel(L10n.text("Generated image"))
                    Button(L10n.text("Add to Post")) { addImage(data) }
                        .help(L10n.text("Save the image and append it to the post"))
                }
                HStack {
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(message.text, forType: .string)
                        didCopyResponse = true

                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            didCopyResponse = false
                        }
                    } label: {
                        Label(
                            didCopyResponse ? L10n.text("Copied") : L10n.text("Copy"),
                            systemImage: didCopyResponse ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.text("Copy the response to the clipboard"))
                    .accessibilityLabel(didCopyResponse ? L10n.text("Response copied") : L10n.text("Copy response"))
                    .accessibilityHint(L10n.text("Copy the response as Markdown to the clipboard"))
                }
                if !message.citations.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L10n.text("Search Sources"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(message.citations) { citation in
                            Link(destination: citation.url) {
                                Text(citation.title)
                                    .lineLimit(1)
                            }
                            .font(.caption)
                            .help(citation.url.absoluteString)
                        }
                    }
                }
            }
        } else if message.role == .user {
            VStack(alignment: .leading, spacing: 8) {
                Text(message.text)
                Button(L10n.text("Generate Image from This Request"), action: generateImage)
                    .font(.caption)
                    .disabled(!canGenerateImage)
                    .help(L10n.text("Send the first 12,000 characters of the post and the conversation through this request. OpenRouter charges apply"))
            }
        } else {
            Text(message.text)
        }
    }

    private var background: Color {
        switch message.role {
        case .user: return .accentColor.opacity(0.18)
        case .assistant: return Color(nsColor: .controlBackgroundColor)
        case .system: return .orange.opacity(0.14)
        }
    }
}

private struct ChatGeneratingBubble: View {
    static let scrollID = "chat-generating-bubble"
    private static let label = L10n.text("Generating…")

    var body: some View {
        HStack {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text(Self.label)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            Spacer(minLength: 30)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.label)
    }
}

private struct NewPostSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var category = "life"

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L10n.text("New Post")).font(.title2.bold())
            TextField(L10n.text("Title"), text: $title)
            TextField(L10n.text("Category"), text: $category)
            Text(L10n.text("Creates a draft .md file. You can publish it separately."))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L10n.text("Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .help(L10n.text("Close without creating a post"))
                Button(L10n.text("Create")) {
                    model.createPost(
                        title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                        category: category.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help(L10n.text("Create a draft Markdown post"))
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}

struct RepositorySettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsPageHeader(
                title: L10n.text("Repository"),
                description: L10n.text("Check the Hugo source folder used to load posts and the submodule used for publishing.")
            )

            SettingsCard(title: L10n.text("Source"), systemImage: "externaldrive") {
                repositoryField(
                    title: L10n.text("Hugo Source"),
                    path: model.sourcePath,
                    action: model.chooseSourceFolder
                )
            }

            SettingsCard(title: L10n.text("Published Output"), systemImage: "arrow.up.right.square") {
                Text(L10n.text("The public submodule inside the Hugo source folder"))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Text(model.sourcePath.isEmpty ? L10n.text("Choose a Hugo source folder") : URL(fileURLWithPath: model.sourcePath).appendingPathComponent("public").path)
                    .font(.callout.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            Text(L10n.text("Publishing requires a .paopei.json configuration. Paopei publishes to the public submodule inside the Hugo source folder and checks both origin remotes."))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func repositoryField(title: String, path: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            HStack {
                Text(path.isEmpty ? L10n.text("Choose a Hugo source folder") : path)
                    .font(.callout.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                Button(L10n.text("Choose…"), action: action)
                    .help(L10n.text("Choose the Hugo source repository folder"))
                    .accessibilityLabel(L10n.text("Choose the Hugo source repository"))
            }
        }
    }
}
