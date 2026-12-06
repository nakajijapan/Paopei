<div align="center">

<img src="docs/images/paopei-icon.png" alt="Paopei app icon" width="256" height="256">

# Paopei

**A Markdown editor for macOS that previews posts in your own Hugo theme.**

[**Download for macOS**](https://github.com/nakajijapan/Paopei/releases/latest) · [Try the sample blog](#try-the-sample-blog) · [日本語](README.ja.md)

<sub>macOS 15 or later · The interface follows your Mac’s English or Japanese language preference.</sub>

![A Markdown draft alongside the same post rendered in the blog’s Hugo theme](docs/images/editor-preview-en.png)

*The demo blog shown here uses its own theme. The sample below uses a plain layout.*

</div>

## Why Paopei?

The Chinese word 寶貝 means “treasure.” In Japanese editions of the novel *Fengshen Yanyi*, 宝貝 (read *paopei*) refers to a magical tool wielded by an immortal. [Dictionary entry for 寶貝](https://dict.concised.moe.edu.tw/dictView.jsp?ID=749&la=0&powerMode=0) · [Kodansha’s edition of the novel](https://www.kodansha.co.jp/book/products/0000193269)

Paopei takes its name from those tools. It comes into its own in the hands of someone writing with Hugo. You draft a post in Paopei, and Hugo turns the Markdown into a page in your blog’s own theme.

## What you can do

![Paopei’s English workspace with “Morning on the ridge” selected in the post list, its Markdown beside the Hugo preview, and the Chat panel on the right](docs/images/editor-preview-en.png)


- **Write in your own repository.** Drafts are ordinary Markdown files in your blog’s `content/posts/` folder.
- **Preview with your theme.** See how Hugo renders a draft with your site’s layouts while you edit.
- **Edit with AI.** With an OpenRouter key, you can ask questions about a draft and review suggested edits before applying them.
- **Check what will go live.** Review the destination and changed pages before publishing to GitHub. [Publishing setup](#publish-from-paopei)

## Try the sample blog

1. **Install Paopei.** On macOS 15 or later, open the `.dmg` from the download link above, drag **Paopei** into **Applications**, and launch it. The English controls shown here were added after v1.2.1. If you have that release, you can [build from source](#build-from-source) to follow along in English.
2. **Install Hugo for the preview.** If you use Homebrew, run `brew install hugo`. Paopei looks for the `hugo` executable in `/opt/homebrew/bin`, `/usr/local/bin`, or `/usr/bin`. [Hugo’s macOS installation guide](https://gohugo.io/installation/macos/)
3. **Get a blog to edit.** Download and unzip the [repository ZIP](https://github.com/nakajijapan/Paopei/archive/refs/heads/main.zip), then copy its [examples/hugo-site](examples/hugo-site) folder to Documents. This gives you a local draft and a layout to preview it with.
4. **Open the blog.** Click **Repository Settings** (the gear in the toolbar). Under **Repository → Hugo Source**, click **Choose…**. Select the copied `hugo-site` folder containing `config.toml`, click **Open**, and return to the editor.
5. **Make your first edit.** Select the sample post in the sidebar. Its title is in Japanese. Add a sentence at the end of the Markdown and look for it in **Preview**. Click **Save** in the toolbar or press **⌘S** to write the change to `content/posts/2026/2026-01-01-welcome.md`. To refresh the page manually, click **Reload preview** (the circular arrow above the page).

<details>
<summary>Show the Hugo Source setting</summary>

![Paopei Settings with Repository selected and the Choose… button beside Hugo Source](docs/images/repository-settings-en.png)

</details>

To start a fresh draft, click **Add** above the post list. In **New Post**, enter a **Title**, then click **Create**. Paopei creates a Markdown file under `content/posts/` in a folder for the current year.

## Work with your own blog

Open **Repository Settings** and choose your site's root folder under **Hugo Source**. Paopei reads Markdown from `content/posts/` and expects `config.toml` at the root. Editing and previewing work with just these site files, your layouts, and Hugo.

- **Add an image.** Copy an image and paste it where you want it in the editor. Paopei saves the image in your site and inserts its Markdown reference at the cursor.
- **Use AI chat.** In **Paopei Settings → AI Assistant**, enter your OpenRouter **API Key** and click **Save**. In **Chat**, choose **Ask** for a question or **Edit Post** for a suggested edit. Review the changes, then click **Apply to Post** to save them. The key stays in macOS Keychain. Requests send article content and conversation context to OpenRouter and the model provider, so keep sensitive information out of the chat and article.
- **Generate an image** (introduced after v1.2.1). Type a request in **Chat** and click **Generate Image**, or choose **Generate Image from This Request** on an earlier message. Click **Add to Post** beneath the result to save the image and append it to the post. Images left in chat are cleared when the app quits.

  The request, the first 12,000 characters of the post, and recent conversation go to the selected image model via OpenRouter and incur usage charges. The default is Gemini 2.5 Flash Image. To change it, open **AI Assistant → Image Generation**, click **Fetch ZDR Models**, select a model, and click **Save**. Image generation uses only endpoints with zero data retention (ZDR).

### Chat history

Reopen an article and use its chat picker to revisit past conversations. Paopei keeps messages, cited links, and generated images for 365 days in `~/Library/Application Support/Paopei/ChatHistory/history.sqlite3` on your Mac. It removes expired messages at launch and during use. The trash button deletes the selected conversation. Unapplied article edits are temporary.

### Publish from Paopei

Publishing requires Hugo, Git, and push access to both GitHub repositories. The sample blog is for local editing and preview.

1. In your site's Git repository, add the output repository as the `public` submodule. Commit the submodule setup and check that there are no staged changes before publishing.
2. Copy the [publishing profile](examples/publishing-profile.json) to `.paopei.json` at the site root. Enter the two repository names matching their Git `origin` remotes and the output branch (`main` or `master`). Keep credentials out of this file.
3. For an existing post, check that its opening YAML block (between `---` lines) contains a `title` and a `slug`. Paopei fills these in for drafts it creates.
4. Click **Publish** (the paper plane) to open **Review Before Publishing**. Check the destination and changed pages. Click **Confirm and Publish** when you are ready for Paopei to commit and push the changes.

## Build from source

With Xcode 26 or later and Swift 6.2 or later, run these commands from the repository root:

```sh
make test
make app
open dist/Paopei.app
```

Run `make check-l10n` to check translations before submitting changes. It downloads a pinned version of [Locheck](https://github.com/Asana/locheck) on first use and compares translations against English. Missing or duplicate keys and incompatible format arguments fail CI. For strings with multiple arguments, use numbered placeholders such as `%1$@` and `%2$lld` so translations can reorder them.

<details>
<summary>Distributing and updating Paopei</summary>

`make app` creates a Debug build. Distribution requires Developer ID signing, Apple notarization, and the appropriate GitHub Actions secrets.

1. Before merging a release into `main`, run `make version VERSION=1.2.0` with the intended version and commit the change to `Support/Version.xcconfig`. Xcode uses it for the version shown in About Paopei and the build number Sparkle compares.
2. For the first Sparkle-enabled release, create a signing key with `generate_keys --account paopei-release`. Export its base64 seed with `generate_keys --account paopei-release -x <private-key-file>` and set the Actions secret `SPARKLE_ED_PRIVATE_KEY` to the file’s contents. Keep the key in Keychain and retain a secure backup. Installed copies use the corresponding public key to verify subsequent updates.
3. After merging, run `./scripts/publish-release.sh 1.2.0` with the same version. The script verifies the version and pushes the tag. Actions runs the tests, signs and notarizes the app, verifies the versions, and publishes the signed DMG and `appcast.xml`.

Paopei checks for updates at launch and every six hours. When an update card appears below the article list, choose **Restart and Update** to save your article, restart, and install the update. Choosing **Later** hides that version until the next launch. You can also check for updates from **Paopei → Check for Updates…**. For versions predating the updater, install an update-enabled DMG manually. [Test the update card locally (in Japanese)](docs/test-updates.md)

</details>

## License

[MIT License](LICENSE)
