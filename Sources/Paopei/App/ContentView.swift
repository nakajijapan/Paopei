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
        .alert(L10n.text("Common.error.alert.title"), isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button(L10n.text("Common.button.close"), role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? L10n.text("Common.error.unknown"))
        }
        .confirmationDialog(
            L10n.text("Images.webImport.confirmation.title"),
            isPresented: Binding(
                get: { model.pendingRemoteImage != nil },
                set: { if !$0 { model.cancelRemoteImageImport() } }
            ),
            titleVisibility: .visible
        ) {
            Button(L10n.text("Images.webImport.confirmation.save.button")) { model.confirmRemoteImageImport() }
            Button(L10n.text("Common.button.cancel"), role: .cancel) { model.cancelRemoteImageImport() }
        } message: {
            if let candidate = model.pendingRemoteImage {
                Text(L10n.text("Images.webImport.confirmation.message", candidate.imageURL.absoluteString, (candidate.sourcePageURL ?? candidate.imageURL).absoluteString))
            }
        }
        .confirmationDialog(
            L10n.text("Posts.trash.confirmation.title"),
            isPresented: Binding(
                get: { postPendingDeletion != nil },
                set: { if !$0 { postPendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L10n.text("Posts.trash.button"), role: .destructive) {
                if let postPendingDeletion {
                    model.movePostToTrash(postPendingDeletion)
                }
                postPendingDeletion = nil
            }
            Button(L10n.text("Common.button.cancel"), role: .cancel) { postPendingDeletion = nil }
        } message: {
            if let postPendingDeletion {
                Text(L10n.text("Posts.trash.confirmation.message", postPendingDeletion.title))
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
                                            Button(L10n.text("Posts.trash.button"), systemImage: "trash", role: .destructive) {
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
                    ProgressView(L10n.text("Posts.list.status.loading"))
                        .controlSize(.small)
                        .accessibilityLabel(L10n.text("Posts.list.loading.accessibilityLabel"))
                }
            }
            #if !SWIFT_PACKAGE
            UpdateNoticeFooter()
            #endif
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(L10n.text("Posts.list.header.title"))
    }

    private var articleListControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.text("Posts.list.header.count", model.filteredPosts.count))
                    .font(.headline)
                    .accessibilityLabel(L10n.text("Posts.list.header.countAccessibilityLabel", model.filteredPosts.count))
                Spacer()
                Button { model.showingNewPost = true } label: {
                    Label(L10n.text("Posts.list.add.button"), systemImage: "plus")
                        .font(.body.weight(.medium))
                        .frame(minWidth: 74, minHeight: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(!model.canCreatePost)
                .help(L10n.text("Posts.list.add.help"))
                .accessibilityLabel(L10n.text("Posts.list.add.accessibilityLabel"))
            }

            AccentSegmentedPicker(
                selection: $model.filter,
                accessibilityLabel: L10n.text("Posts.list.filter.accessibilityLabel")
            )
            .frame(height: 36)

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(L10n.text("Posts.list.searchField.title"), text: $model.searchQuery)
                    .textFieldStyle(.plain)
                    .focused($isArticleSearchFocused)
                    .accessibilityLabel(L10n.text("Posts.list.searchField.title"))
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
                    .accessibilityLabel(L10n.text("Editor.markdown.textArea.accessibilityLabel"))
                    .accessibilityHint(L10n.text("Editor.markdown.textArea.accessibilityHint"))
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
                L10n.text("Editor.emptyState.title"),
                systemImage: "doc.text",
                description: Text(L10n.text("Editor.emptyState.subtitle"))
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
                    Picker(L10n.text("Chat.sessions.picker.title"), selection: Binding(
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
                    .accessibilityLabel(L10n.text("Chat.sessions.picker.accessibilityLabel"))

                    Button { model.createChatSession() } label: {
                        Label(L10n.text("Chat.sessions.new.button"), systemImage: "plus.bubble")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 26, height: 28)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(model.selectedPost == nil || model.isGenerating)
                    .help(L10n.text("Chat.sessions.new.help"))
                    .accessibilityLabel(L10n.text("Chat.sessions.new.accessibilityLabel"))

                    Button(role: .destructive) { model.deleteSelectedChatSession() } label: {
                        Label(L10n.text("Chat.sessions.delete.button"), systemImage: "trash")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 26, height: 28)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(model.selectedPost == nil || model.isGenerating)
                    .help(L10n.text("Chat.sessions.delete.help"))
                    .accessibilityLabel(L10n.text("Chat.sessions.delete.help"))
                }

                AccentSegmentedPicker(
                    selection: $model.chatMode,
                    accessibilityLabel: L10n.text("Chat.composer.modePicker.accessibilityLabel")
                )
                .frame(height: 36)
                .help(L10n.text("Chat.composer.modePicker.help"))

                HStack(spacing: 8) {
                    Toggle(L10n.text("Chat.composer.webSearch.toggle"), isOn: Binding(
                        get: { model.webSearchEnabled },
                        set: { model.setWebSearchEnabled($0) }
                    ))
                    .toggleStyle(.switch)
                    .disabled(model.chatMode != .consultation || model.isGenerating)
                    .accessibilityHint(L10n.text("Chat.composer.webSearch.accessibilityHint"))
                    Spacer()
                    Text(model.webSearchEnabled && model.chatMode == .consultation
                         ? L10n.text("Chat.composer.webSearch.costHelp")
                         : L10n.text("Chat.composer.webSearch.modeHelp"))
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
                                Text(L10n.text("Chat.proposal.header.title")).font(.headline)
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
                                    Button(L10n.text("Chat.proposal.discard.button")) { model.discardProposal() }
                                        .help(L10n.text("Chat.proposal.discard.help"))
                                    Spacer()
                                    Button(L10n.text("Chat.proposal.apply.button")) { model.applyProposal() }
                                        .buttonStyle(.borderedProminent)
                                        .disabled(model.isPublishing)
                                        .help(L10n.text("Chat.proposal.apply.help"))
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
                            Text(L10n.text("Chat.composer.messageField.placeholder"))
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
                    .accessibilityLabel(L10n.text("Chat.composer.messageField.accessibilityLabel"))
                Text(L10n.text("Chat.composer.generateImage.notice"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                HStack {
                    if !model.isGenerating {
                        Button {
                            model.generateChatImage()
                        } label: {
                            Label(L10n.text("Chat.composer.generateImage.button"), systemImage: "photo.badge.plus")
                        }
                        .disabled(!model.canSendChat)
                        .help(L10n.text("Chat.composer.generateImage.help"))
                    }
                    Spacer()
                    if model.isGenerating {
                        Button { model.cancelChatGeneration() } label: {
                            Image(systemName: "stop.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                            .help(L10n.text("Chat.composer.stop.help"))
                            .accessibilityLabel(L10n.text("Chat.composer.stop.accessibilityLabel"))
                    } else {
                        Button { model.sendChat() } label: {
                            Image(systemName: "arrow.up")
                        }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.return, modifiers: .command)
                            .help(sendButtonHelp)
                            .accessibilityLabel(L10n.text("Chat.composer.send.accessibilityLabel"))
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
            return L10n.text("Chat.composer.send.pendingProposalHelp")
        }
        return L10n.text("Chat.composer.send.help")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button {
                model.loadInBackground()
            } label: {
                Label(L10n.text("Common.button.reload"), systemImage: "arrow.clockwise")
            }
            .labelStyle(.iconOnly)
            .disabled(model.isLoadingPosts)
            .help(L10n.text("Posts.list.reload.help"))

            Button {
                do { try model.save() } catch { model.present(error) }
            } label: {
                Label(L10n.text("Common.button.save"), systemImage: "square.and.arrow.down")
            }
            .labelStyle(.iconOnly)
            .disabled(model.selectedPost == nil || !model.isDirty || model.isPublishing)
            .help(L10n.text("Editor.toolbar.save.help"))

            Button {
                model.selectedSettingsSection = .repository
                openSettings()
            } label: {
                Label(L10n.text("Editor.toolbar.settings.button"), systemImage: "gearshape")
            }
            .labelStyle(.iconOnly)
            .help(L10n.text("Editor.toolbar.settings.help"))
            .accessibilityLabel(L10n.text("Editor.toolbar.settings.accessibilityLabel"))

            if model.isPublishing {
                ProgressView()
                    .controlSize(.small)
                    .help(model.statusMessage)
                    .accessibilityLabel(model.statusMessage)
            }
            Button { model.preparePublishReview() } label: {
                Label(L10n.text("Publishing.toolbar.publish.button"), systemImage: "paperplane.fill")
            }
            .labelStyle(.iconOnly)
            .disabled(model.selectedPost == nil || model.isPublishing || model.isImportingImages)
            .help(L10n.text("Publishing.toolbar.publish.help"))
        }
    }
}

private struct PublishReviewSheet: View {
    let review: PublishReview
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text("Publishing.review.header.title"))
                .font(.title2.bold())
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text(L10n.text("Publishing.review.destination.title"))
                        .foregroundStyle(.secondary)
                    Text("github.com/\(review.profile.outputRepository) · \(review.profile.outputBranch)")
                }
                GridRow {
                    Text(L10n.text("Publishing.review.source.title"))
                        .foregroundStyle(.secondary)
                    Text("github.com/\(review.profile.sourceRepository) · \(review.sourceBranch)")
                }
            }
            .textSelection(.enabled)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.text("Publishing.review.changedPosts.title", review.articles.count))
                        .font(.headline)
                    if review.articles.isEmpty {
                        Text(L10n.text("Publishing.review.changedPosts.empty"))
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
                        Text(L10n.text("Publishing.review.otherPages.title"))
                            .font(.headline)
                        ForEach(review.otherChangedPages, id: \.path) { page in
                            Text(page.isDeleted ? L10n.text("Publishing.review.output.deletedPath", page.path) : page.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !review.changedFiles.isEmpty {
                        DisclosureGroup(L10n.text("Publishing.review.changedFiles.title", review.changedFiles.count)) {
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
                Button(L10n.text("Common.button.cancel"), role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(L10n.text("Publishing.review.confirm.button"), action: confirm)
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
        case .chat: L10n.text("Chat.panel.title")
        case .images: L10n.text("Images.panel.title")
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
        setAccessibilityLabel(L10n.text("Editor.detailPanel.accessibilityLabel"))
        setAccessibilityHelp(L10n.text("Editor.detailPanel.accessibilityHint"))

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
            button.setAccessibilityValue(isSelected ? L10n.text("Common.accessibility.selected") : "")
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
            Text(L10n.text("Posts.list.yearHeader.count", postCount))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("Posts.list.yearHeader.accessibilityLabel", title, postCount))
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
                .accessibilityLabel(post.isDraft ? L10n.text("Posts.status.draft") : L10n.text("Posts.status.published"))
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
        let state = post.isDraft ? L10n.text("Posts.status.draft") : L10n.text("Posts.status.published")
        let imageCount = post.previewImages.count
        return L10n.text("Posts.list.row.accessibilityLabel", post.title, state, imageCount)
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
        Text(isDraft ? L10n.text("Posts.status.draft") : L10n.text("Posts.list.badge.public"))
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
                (L10n.text("Chat.guide.ask.summary.title"), L10n.text("Chat.guide.ask.summary.subtitle"), "doc.text", L10n.text("Chat.guide.ask.summary.prompt")),
                (L10n.text("Chat.guide.ask.readability.title"), L10n.text("Chat.guide.ask.readability.subtitle"), "text.alignleft", L10n.text("Chat.guide.ask.readability.prompt")),
                (L10n.text("Chat.guide.headings.title"), L10n.text("Chat.guide.ask.headings.subtitle"), "list.bullet.rectangle", L10n.text("Chat.guide.ask.headings.prompt")),
                (L10n.text("Chat.guide.ask.review.title"), L10n.text("Chat.guide.ask.review.subtitle"), "checkmark.seal", L10n.text("Chat.guide.ask.review.prompt"))
            ]
        case .edit:
            [
                (L10n.text("Chat.guide.edit.polish.title"), L10n.text("Chat.guide.edit.polish.subtitle"), "text.badge.checkmark", L10n.text("Chat.guide.edit.polish.prompt")),
                (L10n.text("Chat.guide.headings.title"), L10n.text("Chat.guide.edit.headings.subtitle"), "list.bullet.rectangle", L10n.text("Chat.guide.edit.headings.prompt")),
                (L10n.text("Chat.guide.edit.introduction.title"), L10n.text("Chat.guide.edit.introduction.subtitle"), "text.quote", L10n.text("Chat.guide.edit.introduction.prompt")),
                (L10n.text("Chat.guide.edit.review.title"), L10n.text("Chat.guide.edit.review.subtitle"), "checkmark.seal", L10n.text("Chat.guide.edit.review.prompt"))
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
                    Text(mode == .consultation ? L10n.text("Chat.guide.ask.header.title") : L10n.text("Chat.guide.edit.header.title"))
                        .font(.headline)
                    Text(mode == .consultation
                         ? L10n.text("Chat.guide.ask.header.subtitle")
                         : L10n.text("Chat.guide.edit.header.subtitle"))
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
                .accessibilityLabel(L10n.text("Chat.guide.suggestion.accessibilityLabel", action.title, action.detail))
                .help(L10n.text("Chat.guide.suggestion.help"))
            }
        }
        .padding(.vertical, 6)
    }
}

private struct PersonaSettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text("Settings.persona.header.title"))
                .font(.title2.bold())
            Text(L10n.text("Settings.persona.header.subtitle"))
                .foregroundStyle(.secondary)

            TextEditor(text: $model.personaDraft)
                .font(.body)
                .frame(minHeight: 220)
                .padding(6)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel(L10n.text("Settings.persona.textField.accessibilityLabel"))

            HStack {
                Text(L10n.text("Common.textField.characterCount", model.personaDraft.count, PersonaStore.maximumLength))
                    .foregroundStyle(model.personaDraft.count > PersonaStore.maximumLength ? .red : .secondary)
                Spacer()
                Text(L10n.text("Settings.persona.textField.privacyNotice"))
                    .foregroundStyle(.orange)
            }
            .font(.caption)

            Text(L10n.text("Settings.persona.textField.scopeNotice"))
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Button(L10n.text("Common.button.revertChanges")) { model.beginEditingPersona() }
                    .help(L10n.text("Settings.persona.revert.help"))
                Spacer()
                Button(L10n.text("Common.button.save")) {
                    do {
                        try model.savePersona()
                    } catch {
                        model.present(error)
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(model.personaDraft.count > PersonaStore.maximumLength)
                .help(L10n.text("Settings.persona.save.help"))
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
                Section(L10n.text("Settings.sidebar.workspace.title")) {
                    SettingsSidebarItem(
                        title: L10n.text("Settings.repository.header.title"),
                        subtitle: L10n.text("Settings.sidebar.repository.subtitle"),
                        systemImage: "externaldrive",
                        isSelected: model.selectedSettingsSection == .repository
                    ) {
                        model.selectedSettingsSection = .repository
                    }
                    SettingsSidebarItem(
                        title: L10n.text("Settings.editor.header.title"),
                        subtitle: L10n.text("Settings.sidebar.editor.subtitle"),
                        systemImage: "textformat.size",
                        isSelected: model.selectedSettingsSection == .editor
                    ) {
                        model.selectedSettingsSection = .editor
                    }
                    SettingsSidebarItem(
                        title: L10n.text("Settings.writing.header.title"),
                        subtitle: L10n.text("Settings.sidebar.writing.subtitle"),
                        systemImage: "text.badge.plus",
                        isSelected: model.selectedSettingsSection == .articlePrompts
                    ) {
                        model.selectedSettingsSection = .articlePrompts
                    }
                }

                Section(L10n.text("Settings.sidebar.assistantSection.title")) {
                    SettingsSidebarItem(
                        title: L10n.text("Settings.ai.header.title"),
                        subtitle: L10n.text("Settings.sidebar.ai.subtitle"),
                        systemImage: "sparkles",
                        isSelected: model.selectedSettingsSection == .ai
                    ) {
                        model.selectedSettingsSection = .ai
                    }
                    SettingsSidebarItem(
                        title: L10n.text("Settings.sidebar.persona.title"),
                        subtitle: L10n.text("Settings.sidebar.persona.subtitle"),
                        systemImage: "person.text.rectangle",
                        isSelected: model.selectedSettingsSection == .persona
                    ) {
                        model.selectedSettingsSection = .persona
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationTitle(L10n.text("Settings.sidebar.header.title"))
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
            case .template: L10n.text("Settings.writing.template.title")
            case .editing: L10n.text("Settings.writing.instructions.title")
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
                title: L10n.text("Settings.writing.header.title"),
                description: L10n.text("Settings.writing.header.subtitle")
            )

            Picker(L10n.text("Settings.writing.fieldPicker.title"), selection: $selectedField) {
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
                     ? L10n.text("Settings.writing.template.description")
                     : L10n.text("Settings.writing.instructions.description"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextEditor(text: text)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 220, maxHeight: .infinity)
                    .padding(6)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor)))
                    .accessibilityLabel(selectedField == .template ? L10n.text("Settings.writing.template.accessibilityLabel") : L10n.text("Settings.writing.instructions.accessibilityLabel"))

                HStack {
                    Text(L10n.text("Common.textField.characterCount", text.wrappedValue.count, ArticlePromptSettingsStore.maximumLength))
                        .foregroundStyle(text.wrappedValue.count > ArticlePromptSettingsStore.maximumLength ? .red : .secondary)
                    Spacer()
                    Text(L10n.text("Settings.writing.textField.emptyHint"))
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }

            Text(exceedsLimit ? L10n.text("Settings.writing.characterLimit.message", ArticlePromptSettingsStore.maximumLength) : (message ?? L10n.text("Settings.writing.status.unsaved")))
                .font(.caption)
                .foregroundStyle(exceedsLimit ? .red : .secondary)
                .accessibilityLabel(exceedsLimit ? L10n.text("Settings.writing.characterLimit.accessibilityLabel") : (message ?? L10n.text("Settings.writing.status.unsavedAccessibilityLabel")))

            HStack {
                Button(L10n.text("Common.button.revertChanges")) {
                    model.beginEditingArticlePrompts()
                    message = L10n.text("Settings.writing.status.reverted")
                }
                .disabled(model.articlePromptDraft == model.articlePromptSettings)
                Button(L10n.text("Settings.writing.restoreDefault.button")) {
                    text.wrappedValue = ArticlePromptSettings.defaults[keyPath: selectedField.keyPath]
                }
                .help(L10n.text("Settings.writing.restoreDefault.help"))
                Spacer()
                Button(L10n.text("Common.button.save")) {
                    do {
                        try model.saveArticlePrompts()
                        message = L10n.text("Settings.writing.save.confirmation")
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
        .alert(L10n.text("Settings.writing.saveError.title"), isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button(L10n.text("Common.button.close"), role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? L10n.text("Settings.writing.saveError.message"))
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
                title: L10n.text("Settings.editor.header.title"),
                description: L10n.text("Settings.editor.header.subtitle")
            )

            SettingsCard(title: L10n.text("Settings.editor.fontSize.title"), systemImage: "textformat.size") {
                Picker(L10n.text("Settings.editor.fontSize.title"), selection: Binding(
                    get: { model.markdownEditorFontSize },
                    set: { model.setMarkdownEditorFontSize($0) }
                )) {
                    ForEach(MarkdownEditorSettingsStore.availableFontSizes, id: \.self) { fontSize in
                        Text("\(Int(fontSize)) pt").tag(fontSize)
                    }
                }
                .accessibilityLabel(L10n.text("Settings.editor.fontSize.accessibilityLabel"))
                .accessibilityHint(L10n.text("Settings.editor.fontSize.accessibilityHint"))

                Text(L10n.text("Settings.editor.fontSize.description", Int(model.markdownEditorFontSize)))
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
                    title: L10n.text("Settings.ai.header.title"),
                    description: L10n.text("Settings.ai.header.subtitle")
                )

                SettingsCard(title: L10n.text("Settings.ai.connection.title"), systemImage: "key.fill") {
                HStack {
                    Text(L10n.text("Settings.ai.apiKey.title")).font(.headline)
                    Spacer()
                    Label(
                        model.hasSavedOpenRouterAPIKey ? L10n.text("Settings.ai.apiKey.status.saved") : L10n.text("Settings.ai.apiKey.status.missing"),
                        systemImage: model.hasSavedOpenRouterAPIKey ? "checkmark.circle.fill" : "exclamationmark.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(model.hasSavedOpenRouterAPIKey ? .green : .orange)
                }
                SecureField(
                    model.hasSavedOpenRouterAPIKey ? L10n.text("Settings.ai.apiKey.replacementPlaceholder") : L10n.text("Settings.ai.apiKey.fieldLabel"),
                    text: $apiKey
                )
                .textContentType(.password)
                .accessibilityLabel(L10n.text("Settings.ai.apiKey.fieldLabel"))
                Text(L10n.text("Settings.ai.apiKey.fieldDescription"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(L10n.text("Settings.ai.apiKey.storageDescription"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                SettingsCard(title: L10n.text("Settings.ai.model.title"), systemImage: "cpu") {
                Text(L10n.text("Settings.ai.modelField.title")).font(.subheadline.weight(.medium))
                TextField(OpenRouterSettingsStore.defaultModelID, text: $modelID)
                    .accessibilityLabel(L10n.text("Settings.ai.modelField.accessibilityLabel"))
                HStack {
                    Button(L10n.text("Settings.ai.fetchModels.button")) { model.fetchOpenRouterModels() }
                        .disabled(
                            !model.hasSavedOpenRouterAPIKey
                                || model.isFetchingOpenRouterModels
                                || model.isSavingAISettings
                        )
                        .help(L10n.text("Settings.ai.fetchModels.help"))
                    if model.isFetchingOpenRouterModels {
                        ProgressView().controlSize(.small)
                    }
                }
                if !model.openRouterModels.isEmpty {
                    Picker(L10n.text("Settings.ai.modelPicker.title"), selection: $modelID) {
                        if !model.openRouterModels.contains(where: { $0.id == modelID }) {
                            Text(L10n.text("Settings.ai.modelPicker.manualOption", modelID)).tag(modelID)
                        }
                        ForEach(model.openRouterModels) { availableModel in
                            Text("\(availableModel.name) — \(availableModel.id)")
                                .tag(availableModel.id)
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel(L10n.text("Settings.ai.modelPicker.accessibilityLabel"))
                }
                Text(L10n.text("Settings.ai.modelField.description", OpenRouterSettingsStore.defaultModelName, OpenRouterSettingsStore.defaultModelID))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !model.hasSavedOpenRouterAPIKey {
                    Text(L10n.text("Settings.ai.fetchModels.missingKeyHint"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                }

                SettingsCard(title: L10n.text("Settings.ai.imageGeneration.title"), systemImage: "photo") {
                    Picker(L10n.text("Settings.ai.imageGeneration.modelPicker.title"), selection: $imageModelID) {
                        if !imageModels.contains(where: { $0.id == imageModelID }) {
                            Text(imageModelID).tag(imageModelID)
                        }
                        ForEach(imageModels) { availableModel in
                            Text(availableModel.name).tag(availableModel.id)
                        }
                    }
                    Button(L10n.text("Settings.ai.imageGeneration.fetchModels.button")) {
                        isLoadingImageModels = true
                        imageModelsMessage = nil
                        Task {
                            defer { isLoadingImageModels = false }
                            do {
                                imageModels = try await model.fetchZDRImageModels()
                                if imageModels.isEmpty {
                                    imageModelsMessage = L10n.text("Settings.ai.imageGeneration.modelPicker.empty")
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
                    Text(L10n.text("Settings.ai.imageGeneration.description"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                SettingsCard(title: L10n.text("Settings.ai.search.title"), systemImage: "globe") {
                Toggle(L10n.text("Settings.ai.search.toggle"), isOn: Binding(
                    get: { model.webSearchEnabled },
                    set: { model.setWebSearchEnabled($0) }
                ))
                .accessibilityHint(L10n.text("Settings.ai.search.accessibilityHint"))
                Text(L10n.text("Settings.ai.search.description"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                SettingsCard(title: L10n.text("Settings.ai.dataSharing.title"), systemImage: "exclamationmark.shield") {
                    VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.text("Settings.ai.dataSharing.contentDescription"))
                    Text(L10n.text("Settings.ai.dataSharing.costDescription"))
                    Text(L10n.text("Settings.ai.dataSharing.cancelDescription"))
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
                    Button(L10n.text("Settings.ai.deleteKey.button"), role: .destructive) {
                        showingDeleteConfirmation = true
                    }
                    .disabled(
                        !model.hasSavedOpenRouterAPIKey
                            || model.isSavingAISettings
                            || model.isFetchingOpenRouterModels
                    )
                    .help(L10n.text("Settings.ai.deleteKey.help"))
                    Spacer()
                    Button(L10n.text("Common.button.save")) {
                        do {
                            try model.saveAISettings(apiKey: apiKey, modelID: modelID, imageModelID: imageModelID)
                            apiKey = ""
                            modelID = model.openRouterModelID
                            localErrorMessage = nil
                        } catch {
                            localErrorMessage = L10n.text("Settings.ai.saveError.message")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.isSavingAISettings || model.isFetchingOpenRouterModels)
                    .help(L10n.text("Settings.ai.save.help"))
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
            L10n.text("Settings.ai.deleteKey.confirmation.title"),
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button(L10n.text("Settings.ai.deleteKey.button"), role: .destructive) {
                do {
                    try model.deleteOpenRouterAPIKey()
                    apiKey = ""
                    localErrorMessage = nil
                } catch {
                    localErrorMessage = L10n.text("Settings.ai.deleteKey.error")
                }
            }
            Button(L10n.text("Common.button.cancel"), role: .cancel) {}
        } message: {
            Text(L10n.text("Settings.ai.deleteKey.confirmation.message"))
        }
        .alert(L10n.text("Settings.ai.saveError.title"), isPresented: Binding(
            get: { localErrorMessage != nil },
            set: { if !$0 { localErrorMessage = nil } }
        )) {
            Button(L10n.text("Common.button.close"), role: .cancel) { localErrorMessage = nil }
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
                ChatMarkdownRenderer(markdown: message.displayText)
                if let data = message.imageData, let image = NSImage(data: data) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 360, maxHeight: 300)
                        .accessibilityLabel(L10n.text("Chat.message.image.accessibilityLabel"))
                    Button(L10n.text("Chat.message.image.addToPost.button")) { addImage(data) }
                        .help(L10n.text("Chat.message.image.addToPost.help"))
                }
                HStack {
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(message.displayText, forType: .string)
                        didCopyResponse = true

                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            didCopyResponse = false
                        }
                    } label: {
                        Label(
                            didCopyResponse ? L10n.text("Chat.message.copy.completedTitle") : L10n.text("Common.button.copy"),
                            systemImage: didCopyResponse ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.text("Chat.message.copy.help"))
                    .accessibilityLabel(didCopyResponse ? L10n.text("Chat.message.copy.completedAccessibilityLabel") : L10n.text("Chat.message.copy.accessibilityLabel"))
                    .accessibilityHint(L10n.text("Chat.message.copy.accessibilityHint"))
                }
                if !message.citations.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L10n.text("Chat.message.sources.title"))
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
                Text(message.displayText)
                Button(L10n.text("Chat.message.generateImage.button"), action: generateImage)
                    .font(.caption)
                    .disabled(!canGenerateImage)
                    .help(L10n.text("Chat.message.generateImage.help"))
            }
        } else {
            Text(message.displayText)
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
    private static let label = L10n.text("Chat.message.generating.title")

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
            Text(L10n.text("Posts.new.header.title")).font(.title2.bold())
            TextField(L10n.text("Posts.new.titleField.title"), text: $title)
            TextField(L10n.text("Posts.new.categoryField.title"), text: $category)
            Text(L10n.text("Posts.new.form.description"))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L10n.text("Common.button.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .help(L10n.text("Posts.new.cancel.help"))
                Button(L10n.text("Posts.new.create.button")) {
                    model.createPost(
                        title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                        category: category.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help(L10n.text("Posts.new.create.help"))
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}

struct RepositorySettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var sourceFolderError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsPageHeader(
                title: L10n.text("Settings.repository.header.title"),
                description: L10n.text("Settings.repository.header.subtitle")
            )

            SettingsCard(title: L10n.text("Settings.repository.source.title"), systemImage: "externaldrive") {
                repositoryField(
                    title: L10n.text("Settings.repository.sourcePath.title"),
                    path: model.sourcePath
                ) {
                    do {
                        try model.chooseSourceFolder()
                        sourceFolderError = nil
                    } catch {
                        sourceFolderError = error.localizedDescription
                    }
                }
                if let sourceFolderError {
                    Text(sourceFolderError)
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }

            SettingsCard(title: L10n.text("Settings.repository.output.title"), systemImage: "arrow.up.right.square") {
                Text(L10n.text("Settings.repository.output.submoduleDescription"))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Text(model.sourcePath.isEmpty ? L10n.text("Settings.repository.sourcePath.placeholder") : URL(fileURLWithPath: model.sourcePath).appendingPathComponent("public").path)
                    .font(.callout.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            Text(L10n.text("Settings.repository.output.profileDescription"))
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
                Text(path.isEmpty ? L10n.text("Settings.repository.sourcePath.placeholder") : path)
                    .font(.callout.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                Button(L10n.text("Settings.repository.choose.button"), action: action)
                    .help(L10n.text("Settings.repository.choose.help"))
                    .accessibilityLabel(L10n.text("Settings.repository.choose.accessibilityLabel"))
            }
        }
    }
}
