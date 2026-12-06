import Foundation
import XCTest
@testable import Paopei

final class PublishingServiceTests: XCTestCase {
    func testCustomMainBranchAttachesDetachedHeadWithoutChangingGeneratedFiles() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let source = temporary.appendingPathComponent("source")
        let output = source.appendingPathComponent("public")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try git(["init", "-b", "main"], at: output)
        try git(["config", "user.name", "NKJBlogPoster Tests"], at: output)
        try git(["config", "user.email", "tests@example.com"], at: output)
        let page = output.appendingPathComponent("index.html")
        try "original".write(to: page, atomically: true, encoding: .utf8)
        try git(["add", "index.html"], at: output)
        try git(["commit", "-m", "Initial"], at: output)
        try git(["switch", "--detach"], at: output)
        try "interrupted output".write(to: page, atomically: true, encoding: .utf8)

        try PublishingService.prepareOutputRepository(output, from: source, branch: "main")

        XCTAssertEqual(try gitOutput(["branch", "--show-current"], at: output), "main")
        XCTAssertEqual(try String(contentsOf: page, encoding: .utf8), "interrupted output")
        XCTAssertEqual(try gitOutput(["status", "--porcelain"], at: output), "M index.html")
    }

    func testPrepareOutputRepositoryRepairsDeletedSubmoduleGitFile() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let source = temporary.appendingPathComponent("source")
        let output = source.appendingPathComponent("public")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        try git(["init", "-b", "master"], at: source)
        try git(["init", "-b", "master"], at: output)
        try git(["config", "user.name", "NKJBlogPoster Tests"], at: output)
        try git(["config", "user.email", "tests@example.com"], at: output)
        try "generated".write(
            to: output.appendingPathComponent("index.html"),
            atomically: true,
            encoding: .utf8
        )
        try git(["add", "index.html"], at: output)
        try git(["commit", "-m", "Initial"], at: output)

        let moduleGitDirectory = source.appendingPathComponent(".git/modules/public")
        try FileManager.default.createDirectory(
            at: moduleGitDirectory.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.moveItem(
            at: output.appendingPathComponent(".git"),
            to: moduleGitDirectory
        )

        try PublishingService.prepareOutputRepository(output, from: source)

        XCTAssertEqual(
            try String(contentsOf: output.appendingPathComponent(".git"), encoding: .utf8),
            "gitdir: ../.git/modules/public\n"
        )
        let actualTopLevel = URL(
            fileURLWithPath: try gitOutput(["rev-parse", "--show-toplevel"], at: output)
        ).resolvingSymlinksInPath()
        XCTAssertEqual(actualTopLevel, output.resolvingSymlinksInPath())
    }

    func testPrepareOutputRepositorySwitchesDetachedHeadToMaster() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let source = temporary.appendingPathComponent("source")
        let output = source.appendingPathComponent("public")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        try git(["init", "-b", "master"], at: output)
        try git(["config", "user.name", "NKJBlogPoster Tests"], at: output)
        try git(["config", "user.email", "tests@example.com"], at: output)
        try "generated".write(
            to: output.appendingPathComponent("index.html"),
            atomically: true,
            encoding: .utf8
        )
        try git(["add", "index.html"], at: output)
        try git(["commit", "-m", "Initial"], at: output)
        try git(["switch", "--detach"], at: output)

        try PublishingService.prepareOutputRepository(output, from: source)

        XCTAssertEqual(try gitOutput(["branch", "--show-current"], at: output), "master")
    }

    func testPrepareOutputRepositoryPreservesInterruptedGeneratedChanges() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let source = temporary.appendingPathComponent("source")
        let output = source.appendingPathComponent("public")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        try git(["init", "-b", "master"], at: output)
        try git(["config", "user.name", "NKJBlogPoster Tests"], at: output)
        try git(["config", "user.email", "tests@example.com"], at: output)
        let generatedFile = output.appendingPathComponent("index.html")
        try "before".write(to: generatedFile, atomically: true, encoding: .utf8)
        try git(["add", "index.html"], at: output)
        try git(["commit", "-m", "Initial"], at: output)
        try git(["switch", "--detach"], at: output)
        try "after Hugo build".write(to: generatedFile, atomically: true, encoding: .utf8)

        try PublishingService.prepareOutputRepository(output, from: source)

        XCTAssertEqual(try gitOutput(["branch", "--show-current"], at: output), "master")
        XCTAssertEqual(try String(contentsOf: generatedFile, encoding: .utf8), "after Hugo build")
        XCTAssertEqual(try gitOutput(["status", "--porcelain"], at: output), "M index.html")
    }

    func testReviewShowsOtherChangedArticlesAndPushesOnlyAfterConfirmation() throws {
        guard ["/opt/homebrew/bin/hugo", "/usr/local/bin/hugo", "/usr/bin/hugo"]
            .contains(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw XCTSkip("Hugo is required for the publishing integration test")
        }
        let files = FileManager.default
        let temporary = files.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? files.removeItem(at: temporary) }
        let source = temporary.appendingPathComponent("source")
        let output = source.appendingPathComponent("public")
        let posts = source.appendingPathComponent("content/posts")
        try files.createDirectory(at: posts, withIntermediateDirectories: true)
        try files.createDirectory(at: output, withIntermediateDirectories: true)

        let ssh = temporary.appendingPathComponent("git-transport")
        try """
        #!/bin/sh
        for command do :; done
        case "$command" in
            "git-upload-pack 'example/source.git'") exec /usr/bin/git upload-pack "\(temporary.path)/source.git" ;;
            "git-upload-pack 'example/output.git'") exec /usr/bin/git upload-pack "\(temporary.path)/output.git" ;;
            "git-receive-pack 'example/source.git'") exec /usr/bin/git receive-pack "\(temporary.path)/source.git" ;;
            "git-receive-pack 'example/output.git'") exec /usr/bin/git receive-pack "\(temporary.path)/output.git" ;;
            *) exit 1 ;;
        esac
        """.write(to: ssh, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ssh.path)

        for (repository, name) in [(source, "source"), (output, "output")] {
            try git(["init", "-b", "main"], at: repository)
            try git(["config", "user.name", "Paopei Tests"], at: repository)
            try git(["config", "user.email", "tests@example.com"], at: repository)
            try git(["config", "core.sshCommand", "'\(ssh.path)'"], at: repository)
            try git(["config", "ssh.variant", "ssh"], at: repository)
            try git(["remote", "add", "origin", "git@github.com:example/\(name).git"], at: repository)
            try git(["init", "--bare", "\(name).git"], at: temporary)
        }

        try "original".write(to: output.appendingPathComponent("legacy.html"), atomically: true, encoding: .utf8)
        let existingOtherPage = output.appendingPathComponent("custom/other/index.html")
        try files.createDirectory(at: existingOtherPage.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "Other article".write(to: existingOtherPage, atomically: true, encoding: .utf8)
        try git(["add", "legacy.html", "custom"], at: output)
        try git(["commit", "-m", "Initial output"], at: output)
        try git(["push", "origin", "main"], at: output)

        try """
        baseURL = "https://example.com/blog/"
        enableGitInfo = true
        themesDir = "../themes"
        theme = "fixture"
        disableKinds = ["taxonomy", "term", "rss", "sitemap"]
        [outputs]
        page = ["HTML", "JSON"]
        """.write(to: source.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
        try """
        {"sourceRepository":"example/source","outputRepository":"example/output","outputBranch":"main"}
        """.write(to: source.appendingPathComponent(".paopei.json"), atomically: true, encoding: .utf8)
        let defaultLayouts = temporary.appendingPathComponent("themes/fixture/layouts/_default")
        try files.createDirectory(at: defaultLayouts, withIntermediateDirectories: true)
        try "{{ if eq .Title \"Selected\" }}{{ .Content }} {{ with .GitInfo }}git={{ .Hash }}{{ end }}{{ else }}Other article{{ end }}"
            .write(to: defaultLayouts.appendingPathComponent("single.html"), atomically: true, encoding: .utf8)
        try "{{ .RawContent | jsonify }}"
            .write(to: defaultLayouts.appendingPathComponent("single.json"), atomically: true, encoding: .utf8)
        let image = source.appendingPathComponent("static/images/fixture.png")
        try files.createDirectory(at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: image)
        let selected = posts.appendingPathComponent("selected.md")
        let other = posts.appendingPathComponent("other.md")
        let draft = """
        ---
        title: Selected
        slug: selected
        draft: true
        ---
        Original body

        ![](/images/fixture.png)
        """
        let otherArticle = """
        ---
        title: 'Other, "quoted"'
        slug: other
        url: /custom/other/
        draft: false
        ---
        Another change
        """
        try draft.write(to: selected, atomically: true, encoding: .utf8)
        let originalOther = otherArticle.replacingOccurrences(of: "Another change", with: "Original other article")
        try originalOther.write(to: other, atomically: true, encoding: .utf8)
        try git(["add", "config.toml", ".paopei.json", "static", "content"], at: source)
        try git(["add", "public"], at: source)
        try git(["commit", "-m", "Initial source"], at: source)
        try git(["push", "origin", "main"], at: source)
        try otherArticle.write(to: other, atomically: true, encoding: .utf8)

        let originalOutput = try gitOutput(["rev-parse", "HEAD"], at: output)
        let candidate = FrontMatterParser.replacingField("draft", with: "false", in: draft)
            .replacingOccurrences(of: "Original body", with: "Unsaved changes")
        let configuration = PublishConfiguration(
            sourceRepository: source, outputRepository: output, postURL: selected, commitMessage: "Publish: Selected"
        )
        let canceled = try PublishingService.prepareReview(configuration, markdown: candidate)
        canceled.workspace.remove()
        XCTAssertEqual(try String(contentsOf: selected, encoding: .utf8), draft)
        XCTAssertEqual(try gitOutput(["rev-parse", "refs/heads/main"], at: temporary.appendingPathComponent("output.git")), originalOutput)
        XCTAssertEqual(try gitOutput(["status", "--porcelain"], at: output), "")

        let config = source.appendingPathComponent("config.toml")
        let originalConfig = try String(contentsOf: config, encoding: .utf8)
        try ("cleanDestinationDir = true\n" + originalConfig).write(to: config, atomically: true, encoding: .utf8)
        let cleanupReview = try PublishingService.prepareReview(configuration, markdown: candidate)
        XCTAssertTrue(cleanupReview.otherChangedPages.contains { $0.path == "legacy.html" && $0.isDeleted })
        cleanupReview.workspace.remove()
        try originalConfig.write(to: config, atomically: true, encoding: .utf8)

        let review = try PublishingService.prepareReview(configuration, markdown: candidate)
        defer { review.workspace.remove() }
        XCTAssertEqual(review.articles.map(\.title), ["Other, \"quoted\"", "Selected"])
        XCTAssertFalse(review.changedFiles.contains("custom/other/index.html"))
        XCTAssertTrue(review.changedFiles.contains("custom/other/index.json"))
        XCTAssertTrue(review.changedFiles.contains("posts/selected/index.html"))
        XCTAssertEqual(review.profile.outputRepository, "example/output")
        XCTAssertEqual(review.profile.outputBranch, "main")

        try git(["remote", "set-url", "--push", "origin", "git@github.com:example/different.git"], at: output)
        XCTAssertThrowsError(try PublishingService.publish(review))
        XCTAssertEqual(try String(contentsOf: selected, encoding: .utf8), draft)
        try git(["remote", "set-url", "--push", "origin", "git@github.com:example/output.git"], at: output)

        try "External edit".write(to: selected, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try PublishingService.publish(review))
        try draft.write(to: selected, atomically: true, encoding: .utf8)

        try Data([4, 5, 6]).write(to: image)
        XCTAssertThrowsError(try PublishingService.publish(review))
        XCTAssertEqual(try gitOutput(["status", "--porcelain"], at: output), "")
        try Data([1, 2, 3]).write(to: image)

        let sourceHead = try gitOutput(["rev-parse", "HEAD"], at: source)
        let report = try PublishingService.publish(review)
        XCTAssertEqual(report.summary, L10n.text("Publishing.status.complete"))
        XCTAssertEqual(try String(contentsOf: selected, encoding: .utf8), candidate)
        let outputRemote = temporary.appendingPathComponent("output.git")
        let html = try gitOutput(["show", "main:posts/selected/index.html"], at: outputRemote)
        XCTAssertTrue(html.contains("Unsaved changes"))
        XCTAssertTrue(html.contains("git=\(sourceHead)"))
        XCTAssertTrue(try gitOutput(["show", "main:custom/other/index.json"], at: outputRemote).contains("Another change"))
        XCTAssertEqual(try gitOutput(["show", "main:legacy.html"], at: outputRemote), "original")
        let sourceRemote = temporary.appendingPathComponent("source.git")
        XCTAssertTrue(try gitOutput(["show", "main:content/posts/selected.md"], at: sourceRemote).contains("draft: false"))
        XCTAssertEqual(try gitOutput(["show", "main:content/posts/other.md"], at: sourceRemote), originalOther)
    }

    private func git(_ arguments: [String], at directory: URL) throws {
        _ = try gitOutput(arguments, at: directory)
    }

    private func gitOutput(_ arguments: [String], at directory: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = directory
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(data: data, encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            XCTFail("git \(arguments.joined(separator: " ")) failed: \(output)")
            throw AppError.commandFailed(command: "git", output: output)
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
