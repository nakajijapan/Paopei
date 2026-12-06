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

- **Write in your own repository.** Drafts are ordinary Markdown files in your blog’s `content/posts/` folder.
- **Preview with your theme.** See how Hugo renders a draft with your site’s layouts while you edit.
- **Edit with AI.** With an OpenRouter key, you can ask questions about a draft and review suggested edits before applying them.
- **Check what will go live.** Review the destination and changed pages before publishing to GitHub. [Publishing setup](#publish-from-paopei)

## Try the sample blog

1. **Install Paopei.** On macOS 15 or later, open the `.dmg` from the download link above, drag **Paopei** into **Applications**, and launch it.
2. **Install Hugo for the preview.** If you use Homebrew, run `brew install hugo`. Paopei looks for the `hugo` executable in `/opt/homebrew/bin`, `/usr/local/bin`, or `/usr/bin`. [Hugo’s macOS installation guide](https://gohugo.io/installation/macos/)
3. **Get a blog to edit.** Download and unzip the [repository ZIP](https://github.com/nakajijapan/Paopei/archive/refs/heads/main.zip), then copy its [examples/hugo-site](examples/hugo-site) folder to Documents. This gives you a local draft and a layout to preview it with.
4. **Open the blog.** Click the gear in the toolbar to open repository settings. Click the button beside the first path field, then choose the copied `hugo-site` folder. You should see `config.toml`, `content`, and `layouts` inside it.
5. **Make your first edit.** Back in the editor, select the single sample post in the sidebar. Its title is in Japanese. Add a sentence at the end of the Markdown and look for it in the **Preview** tab. Press **⌘S** to save it to `content/posts/2026/2026-01-01-welcome.md`. If the preview still shows the previous text, click its reload arrow.

<details>
<summary>Which folder should I select?</summary>

![The folder picker with hugo-site selected and its config.toml, layouts, and content entries visible](docs/images/sample-folder-en.png)

</details>

To start a fresh draft, click **+** above the article list, enter a title in the first field, and press **Return**. Paopei creates a Markdown file under `content/posts/` in a folder for the current year.

## Work with your own blog

Select your site’s root folder using the same gear. Paopei reads Markdown from `content/posts/` and expects `config.toml` at the root. Editing and previewing work with just these site files, your layouts, and Hugo.

- **Add an image.** Copy an image and paste it where you want it in the editor. Paopei saves the image in your site and inserts its Markdown reference at the cursor.
- **Use AI chat.** In settings, select the sparkles icon and save your OpenRouter API key. In the chat panel, use the left mode to ask a question or the right mode to request an edit. Read the proposed changes, then use the button at the bottom right of the proposal to apply them. The key stays in macOS Keychain. Requests send article content and conversation context to OpenRouter and the model provider, so keep sensitive information out of the chat and article.
- **Generate an image** (introduced after v1.2.1). Type a request in chat and click the photo-with-plus button below the input, or use the image action on a previous request. The request, the first 12,000 characters of the post, and recent conversation go to the selected image model via OpenRouter and incur usage charges. Under **AI Assistant → Image Generation**, you can fetch and select a model, then click **Save**. The default is Gemini 2.5 Flash Image. Image generation uses only endpoints with zero data retention (ZDR). Use the button beneath the generated image to save it and append it to the post. Images left in chat are cleared when the app quits.

### Publish from Paopei

Publishing requires Hugo, Git, and push access to both GitHub repositories. The sample blog is for local editing and preview.

1. In your site's Git repository, add the output repository as the `public` submodule. Commit the submodule setup and check that there are no staged changes before publishing.
2. Copy the [publishing profile](examples/publishing-profile.json) to `.paopei.json` at the site root. Enter the two repository names matching their Git `origin` remotes and the output branch (`main` or `master`). Keep credentials out of this file.
3. For an existing post, check that its opening YAML block (between `---` lines) contains a `title` and a `slug`. Paopei fills these in for drafts it creates.
4. Click the paper-plane button to review the destination and changed pages. To publish, click the confirmation button at the bottom right. Paopei commits and pushes the changes.

## Build from source

With Xcode 26 or later and Swift 6.2 or later, run these commands from the repository root:

```sh
make test
make app
open dist/Paopei.app
```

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
