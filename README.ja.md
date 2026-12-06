# Paopei

[English](README.md) | 日本語

Hugoブログの記事を作成・編集し、プレビューや投稿ができるmacOSアプリです。記事は利用者のブログ内にMarkdown形式で保存します。Hugoとブログはアプリに同梱されません。

## 動作環境

- macOS 15以降、Xcode 26以降、Swift 6.2以降
- プレビューと投稿にはHugo、投稿にはGitが必要です。
- AIチャットにはOpenRouterのAPIキーとネットワーク接続が必要です。APIキーはmacOSのKeychainに保存されます。記事本文や会話は送信先へ渡されるため、秘密情報を入力しないでください。

## 開発

```sh
make test
make app
open dist/Paopei.app
```

実ブログを使わずに試す場合は、`examples/hugo-site`を別のフォルダへコピーし、アプリで選択してください。サンプルでは投稿できません。

## ブログの設定と投稿

現行版は`config.toml`、`content/posts`、公開先の`public`サブモジュールを持つHugoサイトに対応します。投稿前に`examples/publishing-profile.json`をHugoソース直下の`.paopei.json`へコピーし、利用者自身のリポジトリとブランチを設定してください。このファイルにAPIキーは書かないでください。

設定画面でHugoソースのフォルダを選択してください。投稿設定ファイルがない場合、投稿は実行されません。投稿前に設定ファイルと実際のGit remoteを確認してください。投稿はブログの生成、commit、pushを実行します。

## 配布

`make app`はローカル確認用のDebugビルドです。配布用のReleaseビルドにはDeveloper ID署名とAppleの公証が必要です。CI用の証明書や認証情報はGitHub Actionsのシークレットなどに設定し、リポジトリに保存しないでください。

`make version` で、このチェックアウトに設定されたバージョンを確認できます。配布前に `make version VERSION=1.2.0` のようにリリース番号を指定し、`Support/Version.xcconfig` の変更をコミットして `main` に反映します。Xcode はこの番号を「Paopei について」の表示バージョンと、Sparkle が比較するビルド番号に使います。

反映後、同じ番号で `./scripts/publish-release.sh 1.2.0` を実行します。スクリプトは番号の一致を確認してからタグを作成・送信します。GitHub Actions はテスト、署名、公証を行い、アプリ本体と更新フィードの番号を検証してから公開します。署名・公証に必要なシークレットの事前設定が必要です。

Paopei は起動時と起動中の6時間ごとに GitHub Releases を確認します。新版があると記事一覧の下にカードが表示されます。「再起動して更新」を押すと、編集中の記事を保存して更新します。「あとで」を押した版は次の起動まで非表示になります。メニューの **Paopei → アップデートを確認…** からも確認できます。この機能が入る前の版をお使いの場合は、対応版の DMG を一度手動でインストールしてください。

開発時は [更新カードの確認手順](docs/test-updates.md) のローカル配布を使って動作を確認できます。

初回の対応版を配布する前に、Sparkle の `generate_keys --account paopei-release` で署名鍵を作成します。`generate_keys --account paopei-release -x <private-key-file>` で書き出したファイルの内容を GitHub Actions のシークレット `SPARKLE_ED_PRIVATE_KEY` に設定してください。鍵は Keychain と安全なバックアップ先に保管してください。インストール済みのアプリは対応する公開鍵で検証するため、次回以降も同じ鍵を使います。配布ワークフローは公証済みの DMG と更新フィードに署名し、DMG と一緒に `appcast.xml` を公開します。

## チャットから画像を生成

記事のチャット入力欄に画像の依頼を書き、「画像を生成」を押します。送信済みの依頼からも「この依頼で画像を生成」を選べます。記事の先頭12,000文字、直近の会話と依頼は OpenRouter の画像生成モデル（Seedream 4.5）に送信され、利用料金が発生します。結果はチャットに表示され、「記事に追加」を押すと画像を保存し記事末尾に挿入します。チャットの画像はアプリ終了時に消えるため、必要な画像は記事に追加してください。

## ライセンス

MITライセンスです。詳細は `LICENSE` を参照してください。
