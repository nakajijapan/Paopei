import Foundation

struct ArticlePromptSettings: Equatable, Sendable {
    var newArticleTemplate: String
    var editingInstructions: String

    static let defaults = ArticlePromptSettings(
        newArticleTemplate: L10n.text("post.defaultTemplate"),
        editingInstructions: L10n.text("post.defaultEditingInstructions")
    )
}

struct ArticlePromptSettingsStore {
    static let maximumLength = 20_000
    private let defaults: UserDefaults
    private let key = "articlePromptSettings"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> ArticlePromptSettings {
        let stored = defaults.dictionary(forKey: key)
        return ArticlePromptSettings(
            newArticleTemplate: Self.usable(stored?["newArticleTemplate"] as? String)
                ?? ArticlePromptSettings.defaults.newArticleTemplate,
            editingInstructions: Self.usable(stored?["editingInstructions"] as? String)
                ?? ArticlePromptSettings.defaults.editingInstructions
        )
    }

    func save(_ settings: ArticlePromptSettings) throws {
        guard settings.newArticleTemplate.count <= Self.maximumLength,
              settings.editingInstructions.count <= Self.maximumLength else {
            throw AppError.invalidChatProposal(L10n.text("The post template and AI editing instructions must each be within \(Self.maximumLength) characters."))
        }
        // Validate both fields before persisting either one. Preserve entered Markdown verbatim.
        var overrides: [String: String] = [:]
        if settings.newArticleTemplate != ArticlePromptSettings.defaults.newArticleTemplate {
            overrides["newArticleTemplate"] = Self.usable(settings.newArticleTemplate)
        }
        if settings.editingInstructions != ArticlePromptSettings.defaults.editingInstructions {
            overrides["editingInstructions"] = Self.usable(settings.editingInstructions)
        }
        defaults.set(overrides, forKey: key)
    }

    private static func usable(_ text: String?) -> String? {
        guard let text, text.count <= maximumLength,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }
}
