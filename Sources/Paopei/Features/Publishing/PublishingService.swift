import Foundation

enum PublishingService {
    private struct CommandResult {
        let status: Int32
        let output: String
    }

    static func prepareReview(_ configuration: PublishConfiguration, markdown: String) throws -> PublishReview {
        let source = configuration.sourceRepository.standardizedFileURL
        let output = configuration.outputRepository.standardizedFileURL
        let profile = try preflight(configuration, markdown: markdown)
        let sourceBranch = try gitLine(["symbolic-ref", "--short", "HEAD"], at: source)
        let sourceHead = try gitLine(["rev-parse", "HEAD"], at: source)
        let outputHead = try gitLine(["rev-parse", "HEAD"], at: output)
        let outputBase = try gitLine(["rev-parse", "FETCH_HEAD"], at: output)
        let sourceRef = "refs/heads/\(sourceBranch)"
        let sourceBase = try gitLine(["ls-remote", "--refs", "origin", sourceRef], at: source)
            .split(separator: "\t").first.map(String.init)
        if let sourceBase, sourceBase != sourceHead {
            _ = try run("/usr/bin/git", ["fetch", "--no-tags", "origin", sourceRef], at: source)
            _ = try run("/usr/bin/git", ["merge-base", "--is-ancestor", sourceBase, sourceHead], at: source)
        }

        let originalMarkdown = try BlogRepository.readText(at: configuration.postURL)
        let candidateNeedsSave = try Data(contentsOf: configuration.postURL) != Data(markdown.utf8)
        let workspace = try createBuildWorkspace(source: source, configuration: configuration, markdown: markdown)
        do {
            let buildSource = workspace.content.deletingLastPathComponent()
            let generated = workspace.root.appendingPathComponent("public", isDirectory: true)
            let files = FileManager.default
            try files.createDirectory(at: generated, withIntermediateDirectories: true)
            // Keep the legacy output that Hugo leaves in place during incremental builds.
            for entry in try files.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)
                where entry.lastPathComponent != ".git" {
                try files.copyItem(at: entry, to: generated.appendingPathComponent(entry.lastPathComponent))
            }

            let initialTree = try snapshotTree(of: generated, repository: output, index: workspace.root)
            let hugo = try executable(named: "hugo")
            let hugoArguments = [
                "--source", buildSource.path, "--destination", generated.path, "--noBuildLock",
                "--clock", ISO8601DateFormatter().string(from: Date())
            ]
            let environment = try hugoEnvironment(hugo, source: source, workspace: workspace)
            let buildLog = try run(hugo, hugoArguments, at: buildSource, environment: environment).output
            let generatedTree = try snapshotTree(of: generated, repository: output, index: workspace.root)
            let changedFiles = try changedPaths(from: outputBase, to: generatedTree, at: output)
            let filesToInstall = try changedPaths(from: initialTree, to: generatedTree, at: output)
            let published = try run(hugo, ["list", "published"] + hugoArguments, at: buildSource, environment: environment).output

            let postPath = relativePath(of: configuration.postURL, under: source)
            let committedSourcePaths: [String]
            if let sourceBase {
                committedSourcePaths = try changedPaths(from: sourceBase, to: sourceHead, at: source)
            } else {
                committedSourcePaths = try run("/usr/bin/git", ["ls-tree", "-r", "--name-only", "-z", sourceHead], at: source)
                    .output.split(separator: "\0").map(String.init)
            }
            var sourcePaths = Set(committedSourcePaths)
            let localPostChanged = try !gitLine(["--literal-pathspecs", "status", "--porcelain", "--", postPath], at: source).isEmpty
            if candidateNeedsSave || sourceBase == nil || localPostChanged {
                sourcePaths.insert(postPath)
            }
            let (articles, articlePages) = articleChanges(
                published: published,
                generated: generated,
                workspace: workspace,
                changedFiles: Set(changedFiles),
                sourcePaths: sourcePaths,
                source: source,
                postPath: postPath,
                markdown: markdown
            )
            let otherChangedPages = changedFiles.compactMap { path -> PublishReview.ChangedPage? in
                let page = generated.appendingPathComponent(path)
                guard page.pathExtension.lowercased() == "html", !articlePages.contains(path) else { return nil }
                return .init(path: path, isDeleted: !files.fileExists(atPath: page.path))
            }
            return PublishReview(
                configuration: configuration, profile: profile, sourceBranch: sourceBranch,
                sourceHead: sourceHead, sourceBase: sourceBase, outputHead: outputHead, outputBase: outputBase,
                originalMarkdown: originalMarkdown, markdown: markdown, workspace: workspace,
                initialTree: initialTree, generatedTree: generatedTree, filesToInstall: filesToInstall,
                changedFiles: changedFiles, articles: articles, otherChangedPages: otherChangedPages, buildLog: buildLog
            )
        } catch {
            workspace.remove()
            throw error
        }
    }

    static func publish(_ review: PublishReview) throws -> PublishReport {
        let configuration = review.configuration
        let source = configuration.sourceRepository.standardizedFileURL
        let output = configuration.outputRepository.standardizedFileURL
        let profile = try PublishingProfile.load(from: source)
        let reviewChanged = AppError.invalidRepository(
            L10n.text("The post or repository changed after you opened the review. Review the changes again before publishing.")
        )
        guard profile == review.profile else { throw reviewChanged }
        let sourceRef = "refs/heads/\(review.sourceBranch)"
        let outputRef = "refs/heads/\(profile.outputBranch)"
        try validateGitRepository(source, expectedName: profile.sourceRepository)
        try validateGitRepository(output, expectedName: profile.outputRepository)
        let currentSourceBase = try gitLine(["ls-remote", "--refs", "origin", sourceRef], at: source)
            .split(separator: "\t").first.map(String.init)
        let currentOutputBase = try gitLine(["ls-remote", "--refs", "origin", outputRef], at: output)
            .split(separator: "\t").first.map(String.init)
        guard currentSourceBase == review.sourceBase, currentOutputBase == review.outputBase,
              try gitLine(["symbolic-ref", "HEAD"], at: source) == sourceRef,
              try gitLine(["symbolic-ref", "HEAD"], at: output) == outputRef,
              try gitLine(["rev-parse", "HEAD"], at: source) == review.sourceHead,
              try gitLine(["rev-parse", "HEAD"], at: output) == review.outputHead,
              try !hasStagedChanges(at: source),
              try snapshotTree(of: output, repository: output, index: review.workspace.root) == review.initialTree,
              try BlogRepository.readText(at: configuration.postURL) == review.originalMarkdown else {
            throw reviewChanged
        }
        let validationErrors = FrontMatterParser.validationErrors(markdown: review.markdown, repository: source)
        guard validationErrors.isEmpty else { throw AppError.invalidPost(validationErrors) }

        let imagePaths = FrontMatterParser.imagePaths(in: review.markdown).map {
            "static/" + ($0.hasPrefix("/") ? String($0.dropFirst()) : $0)
        }
        let reviewedSite = review.workspace.content.deletingLastPathComponent()
        let reviewedImages = try imagePaths.map { path in
            let reviewedImage = reviewedSite.appendingPathComponent(path)
            let currentImage = source.appendingPathComponent(path)
            let reviewedBlob = try imageBlob(at: reviewedImage, path: path, repository: source, scratch: review.workspace.root)
            guard try imageBlob(at: currentImage, path: path, repository: source, scratch: review.workspace.root) == reviewedBlob else {
                throw reviewChanged
            }
            return (path, reviewedBlob)
        }

        let generated = review.workspace.root.appendingPathComponent("public", isDirectory: true)
        try installGeneratedFiles(review.filesToInstall, from: generated, into: output)
        _ = try run("/usr/bin/git", ["add", "-A"], at: output)
        guard try gitLine(["write-tree"], at: output) == review.generatedTree else {
            throw AppError.invalidRepository(L10n.text("The output files no longer match the reviewed changes. Review them again before publishing."))
        }

        var log = [review.buildLog]
        if try hasStagedChanges(at: output) {
            log.append(try run("/usr/bin/git", ["commit", "-m", configuration.commitMessage], at: output).output)
        }
        if try Data(contentsOf: configuration.postURL) != Data(review.markdown.utf8) {
            try BlogRepository(root: source).save(review.markdown, to: configuration.postURL)
        }
        let postPath = relativePath(of: configuration.postURL, under: source)
        let sourcePaths = [postPath, "public"] + imagePaths
        _ = try run("/usr/bin/git", ["--literal-pathspecs", "add", "--"] + sourcePaths, at: source)
        if try hasStagedChanges(at: source) {
            log.append(try run("/usr/bin/git", ["commit", "-m", configuration.commitMessage], at: source).output)
        }
        let outputRevision = try gitLine(["rev-parse", "HEAD"], at: output)
        let sourceRevision = try gitLine(["rev-parse", "HEAD"], at: source)
        let reviewedPost = review.workspace.content.appendingPathComponent(
            try HugoPreviewPaths.relativeContentPath(postURL: configuration.postURL, sourceRepository: source)
        )
        let reviewedBlob = try gitLine(["hash-object", "--path", postPath, reviewedPost.path], at: source)
        let stagedSourceChanges = try changedPaths(from: review.sourceHead, to: sourceRevision, at: source)
        guard try gitLine(["rev-parse", "\(outputRevision)^{tree}"], at: output) == review.generatedTree,
              try gitLine(["rev-parse", "\(sourceRevision):\(postPath)"], at: source) == reviewedBlob,
              Set(stagedSourceChanges).isSubset(of: Set(sourcePaths)),
              try reviewedImages.allSatisfy({ path, blob in
                  try gitLine(["rev-parse", "\(sourceRevision):\(path)"], at: source) == blob
              }) else {
            throw reviewChanged
        }
        let pushesOutput = outputRevision != review.outputBase
        let pushesSource = sourceRevision != review.sourceBase
        if pushesOutput {
            log.append(try run("/usr/bin/git", ["push", "origin", "\(outputRevision):\(outputRef)"], at: output).output)
        }
        if pushesSource {
            log.append(try run("/usr/bin/git", ["push", "origin", "\(sourceRevision):\(sourceRef)"], at: source).output)
        }
        let summary = pushesOutput || pushesSource ? L10n.text("Publishing complete.") : L10n.text("Hugo built successfully. There are no changes to publish.")
        return PublishReport(summary: summary, log: log.filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    private static func imageBlob(at image: URL, path: String, repository: URL, scratch: URL) throws -> String {
        if try image.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
            let link = try FileManager.default.destinationOfSymbolicLink(atPath: image.path)
            let linkFile = scratch.appendingPathComponent("image-link")
            try Data(link.utf8).write(to: linkFile)
            return try gitLine(["hash-object", "--no-filters", linkFile.path], at: repository)
        }
        return try gitLine(["hash-object", "--path", path, image.path], at: repository)
    }

    private static func hugoEnvironment(
        _ hugo: String, source: URL, workspace: HugoPreviewWorkspace
    ) throws -> [String: String] {
        let config = try run(hugo, ["config", "--format", "json", "--logLevel", "error"], at: source).output
        let values = try JSONSerialization.jsonObject(with: Data(config.utf8)) as? [String: Any]
        var environment = ["HUGO_CACHEDIR": workspace.cache.path]
        if let themesDir = values?["themesdir"] as? String {
            let directory = URL(fileURLWithPath: themesDir, relativeTo: source).standardizedFileURL
            if directory != source, !directory.path.hasPrefix(source.path + "/") {
                environment["HUGO_THEMESDIR"] = directory.path
            }
        }
        return environment
    }

    private static func createBuildWorkspace(
        source: URL, configuration: PublishConfiguration, markdown: String
    ) throws -> HugoPreviewWorkspace {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("PaopeiPublish-\(UUID().uuidString)", isDirectory: true)
        let site = root.appendingPathComponent("site", isDirectory: true)
        let workspace = HugoPreviewWorkspace(
            root: root,
            content: site.appendingPathComponent("content", isDirectory: true),
            cache: root.appendingPathComponent("cache", isDirectory: true)
        )
        do {
            try files.createDirectory(at: site, withIntermediateDirectories: true)
            for entry in try files.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
                where ![".git", "public", ".hugo_build.lock"].contains(entry.lastPathComponent) {
                try files.copyItem(at: entry, to: site.appendingPathComponent(entry.lastPathComponent))
            }
            // Keep Hugo's GitInfo lookups relative to content/ with the original commit history.
            let gitDir = try gitLine(["rev-parse", "--absolute-git-dir"], at: source)
            try "gitdir: \(gitDir)\n".write(to: site.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
            try workspace.write(HugoPreviewRequest(
                sourceRepository: source, postURL: configuration.postURL, markdown: markdown, isSaved: false
            ))
            return workspace
        } catch {
            workspace.remove()
            throw error
        }
    }

    private static func snapshotTree(of workTree: URL, repository: URL, index: URL) throws -> String {
        let gitDir = try gitLine(["rev-parse", "--absolute-git-dir"], at: repository)
        let environment = ["GIT_INDEX_FILE": index.appendingPathComponent("publish-index").path]
        let options = ["--git-dir", gitDir, "--work-tree", workTree.path]
        _ = try run("/usr/bin/git", options + ["read-tree", "HEAD"], at: workTree, environment: environment)
        _ = try run("/usr/bin/git", options + ["add", "-A"], at: workTree, environment: environment)
        return try run("/usr/bin/git", options + ["write-tree"], at: workTree, environment: environment)
            .output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func changedPaths(from before: String, to after: String, at repository: URL) throws -> [String] {
        try run("/usr/bin/git", ["diff", "--name-only", "--no-renames", "-z", before, after], at: repository)
            .output.split(separator: "\0").map(String.init)
    }

    private static func installGeneratedFiles(_ paths: [String], from generated: URL, into output: URL) throws {
        let files = FileManager.default
        let entries = paths.map { path in
            (generated.appendingPathComponent(path), output.appendingPathComponent(path))
        }
        // Remove old paths first so a file can become a directory in the new build.
        for (_, destination) in entries {
            if (try? destination.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == false {
                try files.removeItem(at: destination)
            }
        }
        for (source, destination) in entries where files.fileExists(atPath: source.path, isDirectory: nil) {
            guard (try? source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == false else { continue }
            try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if files.fileExists(atPath: destination.path) {
                try files.removeItem(at: destination)
            }
            try files.copyItem(at: source, to: destination)
        }
    }

    private static func articleChanges(
        published: String, generated: URL, workspace: HugoPreviewWorkspace, changedFiles: Set<String>,
        sourcePaths: Set<String>, source: URL, postPath: String, markdown: String
    ) -> ([PublishReview.Article], Set<String>) {
        var articles: [String: PublishReview.Article] = [:]
        var articlePages = Set<String>()
        let pagesByStem = Dictionary(grouping: changedFiles) { path in
            (path as NSString).deletingPathExtension
        }
        let rows = csvRows(published)
        if let headerIndex = rows.firstIndex(where: { $0.first == "path" && $0.contains("permalink") }),
           let pathIndex = rows[headerIndex].firstIndex(of: "path"),
           let titleIndex = rows[headerIndex].firstIndex(of: "title"),
           let permalinkIndex = rows[headerIndex].firstIndex(of: "permalink") {
            let prefix = workspace.content.path + "/"
            for row in rows.dropFirst(headerIndex + 1) where row.count == rows[headerIndex].count {
                let file = row[pathIndex]
                let path = file.hasPrefix(prefix) ? "content/" + file.dropFirst(prefix.count) : file
                guard path.hasPrefix("content/posts/"), let url = URL(string: row[permalinkIndex]) else { continue }
                let urlPath = url.path(percentEncoded: false)
                var components = urlPath.split(separator: "/")
                if row[permalinkIndex].hasSuffix("/") { components.append("index.html") }
                if components.isEmpty { components.append("index.html") }
                while !components.isEmpty {
                    let candidate = components.joined(separator: "/")
                    if candidate == "index.html", urlPath != "/" { break }
                    let variants = pagesByStem[(candidate as NSString).deletingPathExtension] ?? []
                    let changedPages = variants.filter {
                        ["html", "json", "xml", "amp", "txt"].contains(($0 as NSString).pathExtension.lowercased())
                            && FileManager.default.fileExists(atPath: generated.appendingPathComponent($0).path)
                    }
                    if !changedPages.isEmpty {
                        articles[path] = .init(path: path, title: row[titleIndex])
                        articlePages.formUnion(changedPages)
                        break
                    }
                    components.removeFirst()
                }
            }
        }
        // Keep source changes visible even for drafts, deleted files, or custom Hugo outputs.
        for path in sourcePaths where path.hasPrefix("content/posts/") && articles[path] == nil {
            let file = source.appendingPathComponent(path)
            guard ["md", "markdown", "html"].contains(file.pathExtension.lowercased()) else { continue }
            let content = path == postPath ? markdown : try? String(contentsOf: file, encoding: .utf8)
            articles[path] = .init(path: path, title: content.map { FrontMatterParser.parse($0).title } ?? file.lastPathComponent)
        }
        return (articles.values.sorted { $0.path < $1.path }, articlePages)
    }

    private static func csvRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var characters = text.makeIterator()
        var next = characters.next()
        while let character = next {
            next = characters.next()
            if character == "\"" {
                if quoted && next == "\"" {
                    field.append(character)
                    next = characters.next()
                } else {
                    quoted.toggle()
                }
            } else if !quoted && character == "," {
                row.append(field)
                field = ""
            } else if !quoted && character.isNewline {
                rows.append(row + [field])
                row.removeAll()
                field = ""
            } else {
                field.append(character)
            }
        }
        if !row.isEmpty || !field.isEmpty { rows.append(row + [field]) }
        return rows
    }

    private static func gitLine(_ arguments: [String], at directory: URL) throws -> String {
        try run("/usr/bin/git", arguments, at: directory).output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func preflight(_ configuration: PublishConfiguration, markdown: String) throws -> PublishingProfile {
        let source = configuration.sourceRepository.standardizedFileURL
        let output = configuration.outputRepository.standardizedFileURL
        guard source != output else {
            throw AppError.invalidRepository(L10n.text("The Hugo source folder and published output must be in different folders."))
        }

        try BlogRepository(root: source).validate()
        let profile = try PublishingProfile.load(from: source)
        try validateGitRepository(source, expectedName: profile.sourceRepository)
        _ = try executable(named: "hugo")
        try prepareOutputRepository(output, from: source, branch: profile.outputBranch)
        try validateGitRepository(output, expectedName: profile.outputRepository)

        // public is a generated-only repository. A previous publish can be interrupted
        // after Hugo generation but before commit, so its working tree must be resumable.
        _ = try run("/usr/bin/git", ["pull", "--ff-only", "origin", profile.outputBranch], at: output)

        let sourceStaged = try run("/usr/bin/git", ["diff", "--cached", "--name-only"], at: source)
        guard sourceStaged.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppError.invalidRepository(L10n.text("The Hugo source repository already has staged changes. Publishing was stopped to avoid committing them."))
        }

        let validationErrors = FrontMatterParser.validationErrors(markdown: markdown, repository: source)
        guard validationErrors.isEmpty else { throw AppError.invalidPost(validationErrors) }
        if FrontMatterParser.parse(markdown).isDraft {
            throw AppError.invalidPost([L10n.text("Posts with draft: true cannot be published. Review the post, then set draft: false.")])
        }
        return profile
    }

    static func prepareOutputRepository(_ output: URL, from source: URL, branch expectedBranch: String = "master") throws {
        guard ["main", "master"].contains(expectedBranch) else {
            throw AppError.invalidRepository(L10n.text("The publishing branch must be main or master."))
        }
        let expectedOutput = source.appendingPathComponent("public", isDirectory: true).standardizedFileURL
        guard output.standardizedFileURL == expectedOutput else {
            throw AppError.invalidRepository(L10n.text("The publish destination must be the public submodule inside the Hugo source repository."))
        }
        if !FileManager.default.fileExists(atPath: output.appendingPathComponent(".git").path) {
            if try !repairOutputGitLinkIfPossible(output, from: source) {
                _ = try run("/usr/bin/git", ["submodule", "update", "--init", "--", "public"], at: source)
                guard try repairOutputGitLinkIfPossible(output, from: source) else {
                    throw AppError.invalidRepository(L10n.text("Git metadata for the public submodule could not be found."))
                }
            }
        }

        let topLevel = try run("/usr/bin/git", ["rev-parse", "--show-toplevel"], at: output)
            .output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard URL(fileURLWithPath: topLevel).standardizedFileURL == output.standardizedFileURL else {
            throw AppError.invalidRepository(L10n.text("Could not verify the Git metadata for the public submodule."))
        }

        let branchResult = try runAllowingFailure("/usr/bin/git", ["branch", "--show-current"], at: output)
        let branch = branchResult.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if branchResult.status != 0 || branch.isEmpty {
            let head = try runAllowingFailure("/usr/bin/git", ["rev-parse", "HEAD"], at: output)
            let master = try runAllowingFailure("/usr/bin/git", ["rev-parse", "refs/heads/\(expectedBranch)"], at: output)
            let headRevision = head.output.trimmingCharacters(in: .whitespacesAndNewlines)
            let masterRevision = master.output.trimmingCharacters(in: .whitespacesAndNewlines)

            if head.status == 0,
               master.status == 0,
               !headRevision.isEmpty,
               headRevision == masterRevision {
                // Attaching HEAD directly does not touch generated working-tree files.
                _ = try run("/usr/bin/git", ["symbolic-ref", "HEAD", "refs/heads/\(expectedBranch)"], at: output)
            } else {
                let switchResult = try runAllowingFailure("/usr/bin/git", ["switch", expectedBranch], at: output)
                if switchResult.status != 0 {
                    _ = try run("/usr/bin/git", ["fetch", "origin", expectedBranch], at: output)
                    _ = try run(
                        "/usr/bin/git",
                        ["switch", "-C", expectedBranch, "--track", "origin/\(expectedBranch)"],
                        at: output
                    )
                }
            }
        } else if branch != expectedBranch {
            throw AppError.invalidRepository(L10n.text("The output repository must be on branch \(expectedBranch). Current branch: \(branch)"))
        }
    }

    private static func repairOutputGitLinkIfPossible(_ output: URL, from source: URL) throws -> Bool {
        let gitFile = output.appendingPathComponent(".git")
        guard !FileManager.default.fileExists(atPath: gitFile.path) else { return true }

        let modulePathResult = try run(
            "/usr/bin/git",
            ["rev-parse", "--path-format=absolute", "--git-path", "modules/public"],
            at: source
        )
        let modulePath = modulePathResult.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modulePath.isEmpty,
              FileManager.default.fileExists(atPath: URL(fileURLWithPath: modulePath).appendingPathComponent("HEAD").path) else {
            return false
        }

        let relativeGitDirectory = "../.git/modules/public"
        try "gitdir: \(relativeGitDirectory)\n".write(to: gitFile, atomically: true, encoding: .utf8)
        return true
    }

    private static func validateGitRepository(_ url: URL, expectedName: String) throws {
        guard FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) else {
            throw AppError.invalidRepository(L10n.text("Not a Git repository: \(url.path)"))
        }
        let fetchURL = try gitLine(["remote", "get-url", "origin"], at: url)
        let pushURLs = try gitLine(["remote", "get-url", "--push", "--all", "origin"], at: url)
            .split(whereSeparator: \.isNewline)
        guard PublishingProfile.matches(remote: fetchURL, repository: expectedName),
              pushURLs.count == 1,
              PublishingProfile.matches(remote: String(pushURLs[0]), repository: expectedName) else {
            throw AppError.invalidRepository(L10n.text("The fetch or push URL for origin does not match \(expectedName) in the publishing configuration."))
        }
    }

    private static func relativePath(of child: URL, under parent: URL) -> String {
        let childPath = child.standardizedFileURL.path
        let prefix = parent.standardizedFileURL.path + "/"
        return childPath.hasPrefix(prefix) ? String(childPath.dropFirst(prefix.count)) : child.lastPathComponent
    }

    private static func hasStagedChanges(at url: URL) throws -> Bool {
        let result = try runAllowingFailure("/usr/bin/git", ["diff", "--cached", "--quiet"], at: url)
        if result.status == 0 { return false }
        if result.status == 1 { return true }
        throw AppError.commandFailed(command: "git diff --cached --quiet", output: result.output)
    }

    private static func executable(named name: String) throws -> String {
        let candidates = ["/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)", "/usr/bin/\(name)"]
        if let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return path
        }
        let result = try runAllowingFailure("/usr/bin/which", [name], at: nil)
        let path = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.status == 0, !path.isEmpty else {
            throw AppError.invalidRepository(L10n.text("\(name) was not found. Install it using Homebrew or another package manager."))
        }
        return path
    }

    @discardableResult
    private static func run(_ executable: String, _ arguments: [String], at directory: URL?, environment: [String: String] = [:]) throws -> CommandResult {
        let result = try runAllowingFailure(executable, arguments, at: directory, environment: environment)
        guard result.status == 0 else {
            throw AppError.commandFailed(
                command: ([executable] + arguments).joined(separator: " "),
                output: result.output
            )
        }
        return result
    }

    private static func runAllowingFailure(_ executable: String, _ arguments: [String], at directory: URL?, environment overrides: [String: String] = [:]) throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = environment.merging(overrides) { _, override in override }

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return CommandResult(
            status: process.terminationStatus,
            output: String(data: data, encoding: .utf8) ?? ""
        )
    }
}
