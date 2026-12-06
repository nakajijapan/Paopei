<div align="center">

<img src="docs/images/paopei-icon.png" alt="Paopeiのアプリアイコン" width="256" height="256">

# Paopei

**自分のHugoテーマで記事をプレビューできる、macOS用のMarkdownエディタ。**

[**macOS版をダウンロード**](https://github.com/nakajijapan/Paopei/releases/latest) · [サンプルブログで試す](#サンプルブログで試す) · [English](README.md)

<sub>macOS 15以降 · Macの言語設定に合わせて日本語または英語で表示します。</sub>

![Paopeiで「山の朝を歩く」を編集中の画面。Markdownの下書きと、Hugoで描画した記事が並ぶ](docs/images/editor-preview.png)

*画面は独自テーマを使ったデモブログです。以下のサンプルではシンプルなレイアウトを使います。*

</div>

## Paopeiという名前の由来

「宝貝（パオペイ）」は中国語で「宝物」を意味します。小説『封神演義』では、仙人たちが使う不思議な道具を指します。[台湾教育部の辞典「寶貝」](https://dict.concised.moe.edu.tw/dictView.jsp?ID=749&la=0&powerMode=0)・[講談社『封神演義』](https://www.kodansha.co.jp/book/products/0000193269)

Paopeiは、Hugoでブログを書く人にとっての「宝貝」です。Paopeiで下書きを書くと、HugoがそのMarkdownを自分のブログのテーマで記事に仕立てます。Hugoと組み合わせてこそ力を発揮する、そんな道具にしたいと考えて名付けました。

## できること

- **自分のリポジトリで書く。** 下書きはブログの `content/posts/` にMarkdownファイルとして保存されます。
- **自分のテーマで確かめる。** 編集しながら、サイトのレイアウトでHugoが描画した記事を確認できます。
- **AIに推敲を頼む。** OpenRouterのキーを設定すると、下書きについて質問したり、編集案を読んでから反映したりできます。
- **公開前に差分を見る。** 公開先と変更されるページを確認してから、GitHubに投稿できます。[投稿の設定](#paopei-から投稿する)

## サンプルブログで試す

1. **Paopei をインストールする。** macOS 15 以降で、上のダウンロード先から `.dmg` を開きます。**Paopei** を **Applications（アプリケーション）** にドラッグして起動します。
2. **プレビュー用の Hugo を入れる。** Homebrew を使う場合は `brew install hugo` を実行します。Paopei は `/opt/homebrew/bin`、`/usr/local/bin`、`/usr/bin` のいずれかにある `hugo` を使用します。[Hugo 公式の macOS インストール手順](https://gohugo.io/installation/macos/)
3. **練習用のブログを用意する。** [リポジトリの ZIP](https://github.com/nakajijapan/Paopei/archive/refs/heads/main.zip) をダウンロードして展開し、中にある [examples/hugo-site](examples/hugo-site) フォルダを「書類」にコピーします。下書きが1本と、表示に使うレイアウトが入っています。
4. **ブログを開く。** ツールバーの歯車を押します。**リポジトリ** の **Hugoソース** にある **選択…** で、コピーした `hugo-site` フォルダ（`config.toml` がある階層）を選び、編集画面に戻ります。
5. **記事を書き換える。** 左の記事一覧で **サンプル記事** を選び、Markdown の末尾に一文を足します。隣の **Preview** タブで表示を確かめ、**⌘S** で手元の `content/posts/2026/2026-01-01-welcome.md` に保存します。表示が古いままなら、プレビュー右上の丸い矢印で再読み込みできます。

<details>
<summary>Hugo フォルダを選ぶ設定画面を見る</summary>

![リポジトリ設定。「Hugoソース」欄の右端にフォルダを選ぶ「選択…」ボタンがある](docs/images/select-hugo-source.png)

</details>

自分で下書きを作るには、記事一覧の上にある **追加**（＋）を押し、タイトルを入力して **作成** を押します。`content/posts/` の下に、その年のフォルダと Markdown ファイルができます。

## 自分のブログで使う

同じ歯車から、自分の Hugo サイトのルートフォルダを選びます。Paopei は直下の `config.toml` を確認し、`content/posts/` から記事を読み込みます。サイトのファイルとレイアウト、Hugo があれば、編集とプレビューを試せます。

- **画像を貼る。** 画像をコピーし、エディタの挿入したい位置にペーストします。画像ファイルがサイト内に保存され、カーソル位置に Markdown の画像参照が入ります。
- **AI に相談する。** 設定の **AIアシスタント** で OpenRouter の API キーを保存します。**チャット** の **相談** で記事について質問でき、**記事を編集** で作った更新案は **記事に反映** で適用できます。キーは macOS のキーチェーンに保存されます。利用時は記事の内容と会話の文脈がネットワーク経由で OpenRouter とモデル提供者に送信されるため、記事や会話に秘密情報を含めないでください。
- **チャットから画像を生成する**（v1.2.1 より後に追加）。チャットに依頼を入力して **画像を生成** を押します。送信済みの依頼では **この依頼で画像を生成** を選べます。依頼文、記事の先頭12,000文字、直近の会話が OpenRouter 経由で選択した画像生成モデルに送信され、利用料金が発生します。設定の **AIアシスタント → 画像生成** で ZDR 対応モデルを取得して選び、**保存** を押します。既定は Gemini 2.5 Flash Image で、画像生成はデータ保持ゼロ（ZDR）の接続先だけを使います。結果の **記事に追加** を押すと画像が保存され、記事の末尾に挿入されます。

### チャット履歴

記事を開くと前回のチャットが表示されます。チャット欄上部のメニューから、同じ記事の別の会話も開けます。発言、引用リンク、生成画像は Mac の `~/Library/Application Support/Paopei/ChatHistory/history.sqlite3` に保存され、365日を過ぎた発言はアプリの起動時や利用中に整理されます。ゴミ箱ボタンで表示中のチャットを削除できます。未反映の記事更新案はアプリ終了時に破棄されます。

### Paopei から投稿する

投稿には Hugo と Git、記事用・生成物用の両方の GitHub リポジトリへの push 権限が必要です。サンプルブログではローカルの編集とプレビューを試せます。

1. 記事用のリポジトリに、生成物用のリポジトリを `public` サブモジュールとして追加し、設定をコミットします。投稿前にステージ済みの変更が残っていないことを確認します。
2. [投稿設定のサンプル](examples/publishing-profile.json) をサイト直下の `.paopei.json` にコピーし、それぞれの Git の `origin` に対応するリポジトリ名と、公開ブランチ（`main` または `master`）を指定します。認証情報はこのファイルに書かないでください。
3. 既存の記事なら、先頭の `---` で囲んだ YAML に `title` と `slug` があることを確認します。Paopei で作った下書きには両方が自動で入ります。
4. 紙飛行機の **投稿** を押して、公開先と変更されるページを確認します。**確認して投稿** を押すと、下書きが公開用に切り替わり、変更がコミット・プッシュされます。

## ソースからビルドする

Xcode 26 以降と Swift 6.2 以降を用意し、リポジトリのルートで実行します。

```sh
make test
make app
open dist/Paopei.app
```

翻訳を変更したら `make check-l10n` を実行します。初回に指定バージョンの [Locheck](https://github.com/Asana/locheck) を取得し、英語を基準に各言語の翻訳を照合します。キーの欠落・重複や書式引数の不一致があると CI が失敗します。引数が複数ある訳文では `%1$@` や `%2$lld` のように番号を付けると、言語に合わせて語順を変えられます。

<details>
<summary>Paopei の配布とアップデート</summary>

`make app` で作るのはローカル確認用の Debug ビルドです。配布には Developer ID 署名と Apple の公証が必要です。CI 用の証明書や認証情報は GitHub Actions のシークレットに設定します。

1. リリースを `main` に反映する前に、`make version VERSION=1.2.0` のようにリリース番号を指定し、`Support/Version.xcconfig` の変更をコミットします。Xcode はこの番号を「Paopei について」の表示と、Sparkle が比較するビルド番号に使います。
2. 初回の Sparkle 対応版を配布する前に、`generate_keys --account paopei-release` で署名鍵を作成します。`generate_keys --account paopei-release -x <private-key-file>` で書き出したファイルの内容を Actions のシークレット `SPARKLE_ED_PRIVATE_KEY` に設定します。鍵はキーチェーンと安全なバックアップ先に保管します。インストール済みのアプリは、同じ鍵に対応する公開鍵で今後の更新を検証します。
3. マージ後、同じ番号で `./scripts/publish-release.sh 1.2.0` を実行します。スクリプトは番号を検証してタグを送信します。Actions がテスト、署名、公証を行い、バージョンを検証してから、署名済みの DMG と `appcast.xml` を公開します。

Paopei は起動時と起動中の6時間ごとに更新を確認します。記事一覧の下に出るカードの **再起動して更新** を押すと、編集中の記事を保存して更新します。**あとで** を選んだ版は次の起動まで非表示になります。メニューの **Paopei → アップデートを確認…** からも確認できます。更新機能が入る前の版からは、対応版の DMG を一度手動でインストールしてください。[更新カードを手元で確認する手順](docs/test-updates.md)

</details>


## ライセンス

[MIT ライセンス](LICENSE)
