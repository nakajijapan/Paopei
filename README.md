# Paopei

**Write in Markdown. See the post take shape in your own Hugo theme.** Paopei is a macOS app for drafting, previewing, and publishing posts from the Markdown files in your blog.

[Download for macOS](https://github.com/nakajijapan/Paopei/releases/latest) · [Try the sample blog](#try-the-sample-blog) · [日本語](README.ja.md)

![The post “山の朝を歩く” open in Paopei, with the article list on the left and the Markdown beside its Hugo preview](docs/images/editor-preview.png)

*The demo blog above uses its own theme. The sample below uses a plain layout.*

## Try the sample blog

1. **Install Paopei.** On macOS 15 or later, open the `.dmg` from the download link above, drag **Paopei** into **Applications**, and launch it.
2. **Install Hugo for the preview.** If you use Homebrew, run `brew install hugo`. Paopei looks for the `hugo` executable in `/opt/homebrew/bin`, `/usr/local/bin`, or `/usr/bin`. [Hugo’s macOS installation guide](https://gohugo.io/installation/macos/)
3. **Get a blog to edit.** Download and unzip the [repository ZIP](https://github.com/nakajijapan/Paopei/archive/refs/heads/main.zip), then copy its [examples/hugo-site](examples/hugo-site) folder to Documents. This gives you a local draft and a layout to preview it with.
4. **Open the blog.** Click the gear in the toolbar. In **リポジトリ** (Repository), click **選択…** (Choose) next to **Hugoソース** (Hugo source). Select the copied `hugo-site` folder containing `config.toml` and return to the editor.
5. **Make your first edit.** Select **サンプル記事** (Sample post) in the sidebar. Add a sentence at the end of the Markdown and look for it in the **Preview** tab beside the editor. Press **⌘S** to save it to `content/posts/2026/2026-01-01-welcome.md` in your copy. If the preview still shows the previous text, click its circular reload arrow.

<details>
<summary>Where to select the Hugo folder</summary>

![Repository settings with the Choose button to the right of the Hugo source field](docs/images/select-hugo-source.png)

</details>

To start a fresh draft, click **追加** (+) above the article list, enter a title, and click **作成** (Create). The app creates a Markdown file under `content/posts/` in a folder for the current year.

## Work with your own blog

Select your site’s root folder using the same gear. Paopei reads Markdown from `content/posts/` and expects `config.toml` at the root. Editing and previewing work with just these site files, your layouts, and Hugo.

- **Add an image.** Copy an image and paste it where you want it in the editor. Paopei saves the image in your site and inserts its Markdown reference at the cursor.
- **Use AI chat.** In settings, choose **AIアシスタント** and save your OpenRouter API key. In **チャット**, choose **相談** to ask about a post, or **記事を編集** to get a proposed edit you can apply with **記事に反映**. The key stays in macOS Keychain. Requests send article content and conversation context to OpenRouter and the model provider over the internet, so keep sensitive information out of the chat and article.
- **Generate an image** (introduced after v1.2.1). Type an image request in chat and click **画像を生成**, or use **この依頼で画像を生成** on a previous request. The request, the first 12,000 characters of the post, and recent conversation go to Seedream 4.5 via OpenRouter and incur usage charges. Click **記事に追加** to save the result and insert it at the end of the post. Images left in chat are cleared when the app quits.

### Publish from Paopei

Publishing requires Hugo, Git, and push access to both GitHub repositories. The sample blog is for local editing and preview.

1. In your site's Git repository, add the output repository as the `public` submodule. Commit the submodule setup and check that there are no staged changes before publishing.
2. Copy the [publishing profile](examples/publishing-profile.json) to `.paopei.json` at the site root. Enter the two repository names matching their Git `origin` remotes and the output branch (`main` or `master`). Keep credentials out of this file.
3. For an existing post, check that its opening YAML block (between `---` lines) contains a `title` and a `slug`. Paopei fills these in for drafts it creates.
4. Click the paper-plane button **投稿** to review the destination and changed pages. **確認して投稿** publishes the draft by committing and pushing the changes.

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

Paopei checks for updates at launch and every six hours. On the card below the article list, **再起動して更新** saves the current article and installs the update. **あとで** hides that version until the next launch. You can also choose **Paopei → アップデートを確認…**. For versions predating the updater, install an update-enabled DMG manually. [Test the update card locally (in Japanese)](docs/test-updates.md)

</details>

## License

[MIT License](LICENSE)
