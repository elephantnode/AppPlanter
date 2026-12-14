<p align="center">
  <img src="AppPlanter/Assets.xcassets/AppIcon.appiconset/256-mac.png" width="128" height="128" alt="AppPlanter">
</p>

<h1 align="center">AppPlanter</h1>

<p align="center"><b>ローカルの開発サーバーを、macOS のメニューバーからワンクリックで。</b></p>

<p align="center">
  <a href="https://github.com/elephantnode/AppPlanter/releases/latest"><img src="https://img.shields.io/github/v/release/elephantnode/AppPlanter?label=download" alt="Download"></a>
  <img src="https://img.shields.io/badge/macOS-26.1%2B-blue" alt="macOS 26.1+">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/dependencies-none-brightgreen" alt="No dependencies">
</p>

<p align="center">
  <a href="https://github.com/elephantnode/AppPlanter/releases/latest">ダウンロード</a> ·
  <a href="docs/GUIDE.ja.md">利用ガイド</a> ·
  <a href="https://elephantnode.com/app/appplanter/">Web サイト</a> ·
  <a href="README.md">English</a>
</p>

<p align="center">
  <img src="docs/images/apps.gif" width="800" alt="AppPlanter でアプリを起動し、ログを見る様子">
</p>

AppPlanter は、ローカル開発を支える macOS のメニューバーアプリです。Swift で書かれていて、外部のライブラリを使っていません。

プロジェクトのフォルダを、好きな IDE やエディタでワンクリックで開けます。開発サーバーは一度登録すれば（名前・フォルダ・コマンド）、あとはメニューバーから起動・停止できます。ログを残し、ローカルの URL を見つけ、アプリごとに `myapp.test` のようなドメインと HTTPS も用意できます。

## 特徴

- **メニューバーから起動・停止** — `npm run dev`、`rails s`、`uvicorn` など、ターミナルで動かすものなら何でも。**Stop** は、そのコマンドが起動したものをまとめて止めます。
- **好きなエディタとターミナル** — VS Code、Grok Build（旧 Cursor）、Zed、Xcode など、使う IDE やエディタをいくつでも登録でき（`cursor .` のようなコマンドも可）、好きなターミナルも選べます。プロジェクトをお気に入りのエディタやターミナルでワンクリックで開けます。
- **ログと URL** — アプリごとの出力をその場で表示。ログから `localhost` の URL を拾い、ワンクリックで開けます。**AI 向けにコピー** で、ログを状況の説明付きで AI のチャットに貼れます。
- **グループ** — フロントエンド・バックエンド・ワーカーなど、案件ごとのサービスを色分けしてまとめられます。
- **クイックスイッチャー** — **Option-Tab** で案件を選び、エディタで開く・起動する・ブラウザで開く。
- **ローカルドメインと HTTPS** — アプリに `myapp.test` を付け、`https://myapp.test` をブラウザの警告なしで開けます。
- **ポート** — どのポートで何が待ち受けているかを見て、止められます。
- **`plant` コマンド** — `plant add --cmd "npm run dev"` で、いまいるフォルダを登録できます。
- **AI エージェント** — Claude Code や Codex などのエージェントが、サーバーをもう 1 つ起動する代わりに、プロジェクトのサーバー・URL・ポート・ログを AppPlanter に聞けます。許可すれば、登録したアプリの起動・停止や、新しいプロジェクトの登録の依頼もできます（ON にするまで OFF）。詳しくは [AI エージェント](docs/AI_AGENTS.ja.md) を見てください。
- **Mac の外に何も出さない** — アカウントも利用状況の収集もありません。通信は GitHub Releases への更新確認だけです。

どのアプリも、メニューバーから操作できます。

<p align="center">
  <img src="docs/images/menubar.gif" width="640" alt="メニューバーのメニュー: アプリから「Open in Editor」を開く">
</p>

**Option-Tab** でグループ・プロジェクト・エディタを選びます。

<p align="center">
  <img src="docs/images/quick-switcher.gif" width="640" alt="クイックスイッチャー: グループ、プロジェクト、エディタの順に選ぶ">
</p>

すべての機能は [利用ガイド](docs/GUIDE.ja.md) で説明しています。

## インストール

[Releases](https://github.com/elephantnode/AppPlanter/releases/latest) から最新の `.dmg` をダウンロードして開き、AppPlanter をアプリケーションフォルダへドラッグしてください。macOS 26.1 以降が必要です。各リリースには DMG の SHA-256 も載せています。ダウンロードしたものの確かめ方は [安全に使うために](docs/GUIDE.ja.md#安全に使うために) を見てください。

アンインストールするときは、先に **設定 > 一般 > すべての変更を元に戻す…** を実行してください。AppPlanter がこの Mac に加えた hosts のエントリ、ローカルの証明書、ヘルパーを取り除きます。そのあと AppPlanter をゴミ箱に入れます。詳しくは [アンインストール](docs/GUIDE.ja.md#アンインストール) を見てください。

## はじめ方

1. AppPlanter を起動し、利用規約に同意
2. Apps タブで **新規アプリ** をクリック
3. 名前・作業ディレクトリのパス・シェルコマンド（例: `npm run dev`）を入力
4. **Start** をクリック

AppPlanter はログインシェル（`zsh`）でコマンドを実行するため、`.zshrc` や `.zprofile` の環境変数が自動的に引き継がれます。

その他の操作については、メニューバーから **AppPlanter ヘルプ** を開いてください。

`plant` をインストールすれば（設定 > コマンドライン）、ターミナルからいまのフォルダを登録することもできます。

```bash
cd ~/projects/my-site
plant add --cmd "npm run dev"
```

## ドキュメント

- [利用ガイド](docs/GUIDE.ja.md) — すべての機能、コマンドライン、アンインストール、データの保存場所、安全に使うために、既知の制限事項、トラブルシューティング、ソースからのビルド
- [変更履歴](CHANGELOG.md)（英語）
- [セキュリティポリシー](SECURITY.ja.md) — 脆弱性を非公開で報告する方法
- [Issues](https://github.com/elephantnode/AppPlanter/issues) — 不具合の報告、要望、プルリクエストをお寄せください

## 利用規約

<details>
<summary>初回起動時に、これらの規約への同意を求めます。クリックすると読めます。</summary>

AppPlanter を使用することで、以下の規約に同意したものとみなします。

- **シェルコマンドの実行** — AppPlanter は、登録したコマンドをログインシェル（`zsh`）でユーザー環境ごと実行します。各コマンドは、ターミナルで直接実行した場合と同じ権限で動作します。
- **ユーザーの責任** — 登録するコマンドの内容についてはユーザーが全責任を負います。AppPlanter は基本的な安全チェックを行いますが、コマンドの動作をサンドボックス化または制限するものではありません。管理者権限を必要とするコマンドや、意図しないシステム変更を引き起こすコマンドは登録しないでください。
- **プロセス制御** — AppPlanter はプロセスの起動・停止・強制終了を行うことができ、Ports タブに表示された任意のプロセスを PID で終了させることができます。これらの機能は慎重に使用してください。
- **ファイルシステムへのアクセス** — AppPlanter は作業ディレクトリを参照し、`~/.appplanter/logs/` にログファイルを書き込みます。GitHub Releases API への更新確認（About を開いたときと、設定 > 一般 で止めていなければ 1 日 1 回）を除き、データが外部サーバーに送信されることはありません。
- **システムファイルの変更** — Hosts のエントリを ON にすると、AppPlanter は管理者権限で動くヘルパーをインストールし、`/etc/hosts` を変更します。変更するのは AppPlanter が目印を付けた自分の区画だけで、区画の外の行には触れません。エントリは Hosts タブの **すべて解除** で、ヘルパーは 設定 > 一般 の **ヘルパーをアンインストール…** で取り除けます。
- **証明書の信頼** — HTTPS を ON にすると、AppPlanter はローカルの認証局（CA）を作り、鍵をログインキーチェーンに保管し、ご利用のユーザーの信頼設定に追加します（macOS の確認が出ます）。署名できるのはローカル用の名前と、登録したドメインだけです。設定 > 一般 から削除できます。
- **AI エージェント** — AI エージェントへのアクセスを ON にすると、つないだコーディングエージェントが、登録したアプリとその状態、URL、ポート、ローカルドメインを読めるようになり、あわせて許可すればアプリのログも読めるようになります。さらに許可すれば、登録したアプリの起動・停止と開く操作、既存の hosts 項目の ON/OFF ができ、プロジェクトの登録、開発用ドメインの追加、プロセスの停止を依頼できるようになります（依頼は、先に AppPlanter であなたに確かめます）。また、エージェントの接続が切れたときに、そのエージェントが起動したアプリを AppPlanter に止めさせることもできます。読んだ内容は、それぞれのエージェントを提供する会社に、その会社の規約のもとで送られます。これらの設定は、どれも ON にするまで OFF です。
- **利用許諾** — AppPlanter のソースコードは、MIT ライセンスで公開しているオープンソースソフトウェアです。ライセンスの条件に従って、利用、複製、改変、再配布ができます。AppPlanter という名前とアイコン、elephantnode の名前とロゴは対象外で、改変したものには別の名前とアイコンを使い、elephantnode のロゴは使えません。詳しくは [LICENSE](LICENSE) を参照してください。
- **変更について** — 機能は今後のバージョンで変更・削除されることがあります。
- **無保証** — AppPlanter は「現状のまま」提供され、いかなる保証もありません。開発者は、本アプリの使用によって生じたいかなる損害、データの損失、またはシステムの問題についても責任を負いません。
- **規約の更新** — 利用規約はアプリの新バージョンとともに更新される場合があります。更新後も引き続きアプリを使用することで、改訂後の規約に同意したものとみなします。

初回起動時に、これらの規約への同意確認が表示されます。

</details>

## 応援

AppPlanter は無料のオープンソースです。役に立ったら [GitHub Sponsors](https://github.com/sponsors/elephantnode) で開発を応援していただけるとうれしいです。応援は任意で、それによって使える機能が増えることはありません。

## ライセンス

ソースコードは MIT ライセンスです。AppPlanter という名前とアプリのアイコン、`docs/images` にある画面の画像とアニメーション、elephantnode の名前とロゴ（「開発を応援」の画面と About に表示）は対象外で、権利はすべて elephantnode solutions が持ちます。改変していないものは、名前・アイコン・ロゴのまま無償で再配布できます。改変したものや販売するものには、別の名前とアイコンを使い、elephantnode のロゴは使わないでください。詳しくは [LICENSE](LICENSE) を参照してください。
