<div align="center">
  <img src="./assets/banner.svg" alt="QuietAX バナー" width="100%">
  <h1>QuietAX</h1>
  <p>macOS のメニューバーに表示される「システムとアプリの保護のオーバーライド」のライブアクティビティとアイコンを非表示にします。</p>
  <p>
    <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · 日本語
  </p>
</div>

> **macOS 27.3 で追加された表示です。** Apple には早くシステム設定でオフにできるようにしてほしいところです。今の仕様は正直ひどすぎます。
>
> QuietAX は現実的な回避策として、数字付きのライブアクティビティをアプリごと（または一括）に非表示にし、単独のメニューバーアイコンが再表示された際も自動で隠します。アイコンは macOS が再作成した後に隠す仕組みのため、タイミングによっては一瞬見えることがあります。

## インストール

Homebrew でインストールする場合：

```bash
brew install --cask maxchang3/tap/quietax
```

または [GitHub Releases](https://github.com/maxchang3/QuietAX/releases) から DMG をダウンロードし、**QuietAX** を「アプリケーション」フォルダへドラッグしてから起動してください（DMG や「ダウンロード」から直接起動すると権限やログイン項目が保存されません）。

<details>
<summary>初回起動：アプリを許可する</summary>

## 使い方

</details>

## 使い方

アプリが **「システムとアプリの保護のオーバーライド」** の権限を使うと、macOS はメニューバーに2種類の表示を出します。表示を隠してもアプリの権限は変わりません。

| 表示 | 表示されるタイミング | QuietAX での操作 |
| :--- | :--- | :--- |
| **ライブアクティビティ**（数字付きのカプセル） | アプリが権限を使用している間 | アプリごとにオフ（**「アプリごとに管理…」**）または一括オフ（**「すべてのライブアクティビティをオフ」**） |
| **メニューバーアイコン**（単独の小さなアイコン） | カプセルの終了後やオフ時に残る場合 | 自動で非表示（**「メニューバーアイコンを自動で隠す」**） |

### ライブアクティビティ

コントロールセンターのフォルダ権限は不要です。初回変更時のみ、ファイル選択画面で `com.apple.universalaccess.plist` を選んで **「アクセスを許可」** をクリックします。

- **アプリごとに設定（推奨）**：**「アプリごとに管理…」** で信頼できるアプリのスイッチをオフにします。新しいアプリはデフォルトでオンです。
- **一括オフ**：**「すべてのライブアクティビティをオフ」** をオンにすると、現在および今後検出されるアプリを対象にします（新しいアプリにも対応するため起動したままにしてください）。オフにするか **「個別設定に戻す」** を選ぶと、一括設定で隠したものだけが元に戻ります。

> **注意**：全アプリでオフにすると、**信頼していないアプリ**のライブアクティビティ通知も非表示になります。メニューバーアイコンも隠している場合、権限の使用に気づけないことがあります。

### 3. バックグラウンド動作とアップデート

- **バックグラウンド動作**　どちらかのスイッチがオンのときは、ウインドウを閉じてもバックグラウンドで動作し続けます。**QuietAX.app** をダブルクリックすると再度ウインドウが開きます。必要に応じて **「ログイン時に起動」** を有効にしてください。
- **アップデート**　初期設定では毎日アップデートを確認します。ウインドウ下部の **「アップデートを確認…」** から手動確認でき、隣の歯車ボタン（**「アップデート設定」**）から自動確認・自動インストールを設定できます。Homebrew Cask は `auto_updates true` のため通常の `brew upgrade` ではスキップされます。Homebrew で更新したい場合は自動確認をオフにし、`brew upgrade --cask maxchang3/tap/quietax` を実行してください。

### バックグラウンド動作・アップデート・言語

- **バックグラウンド動作**：どちらかのスイッチがオンならウインドウを閉じても動作を続けます。**QuietAX.app** をダブルクリックで再表示でき、必要に応じて **「ログイン時に起動」** を有効にします。
- **アップデート**：初期設定で毎日確認します。バージョン横の更新ボタンまたは **「QuietAX」→「アップデートを確認…」** から手動確認でき、自動確認・自動インストールも **「QuietAX」** メニューで切り替えられます。Cask は `auto_updates true` のため `brew upgrade` ではスキップされます。Homebrew で更新する場合は自動確認をオフにし、`brew upgrade --cask maxchang3/tap/quietax` を実行してください。
- **言語**：**「QuietAX」→「設定…」**（`⌘,`）からいつでも切り替えられます。初期設定は「システムに合わせる」で、変更は即座に反映されます。

## トラブルシューティング

メインウインドウの **「まだ表示されますか？」** を開き、表示されている項目に合わせて対処します。

- **数字付きカプセルが消えない**：**「アプリごとに管理…」** でオンになっているアプリを確認し、変更後は macOS の反映を少し待ちます。
- **小さなアイコンが消えない**：まず **「今回だけアイコンを隠す」** を試します。消えない場合は **「まだ表示されますか？」→「メニューバーを再起動…」** で `MenuBarAgent` を再起動し（自動実行はされず、ライブアクティビティには効きません）、戻ってから再度 **「今回だけアイコンを隠す」** を試してください。
- **診断情報**：**「まだ表示されますか？」→「診断情報をコピー」** で設定と直近の操作結果をコピーできます（アプリ一覧やファイルパスは含まれません）。
- **アンインストール前**：元に戻したい設定がある場合は、事前にスイッチをオフにするか個別設定を戻してください。

## 仕組み

macOS はシステムエージェント `com.apple.accessibility.AXVisualSupportAgent` を通じて両方の表示を制御します。

1. **ライブアクティビティ**：`com.apple.universalaccess.plist` の `DisplayInUseState` を監視し、`libAccessibility` の非公開関数 `_AXAPIUsageSetLiveActivityHiddenForClient` でアプリごとに更新してシステムへ通知後、別プロセスの `defaults` で `APIUsageLiveActivityHiddenClients` を検証します。一括オフ時はロック解除時にも再確認します。
2. **メニューバーアイコン**：`CurrentHost` に `NSStatusItem VisibleCC Item-0 = false` を設定（非表示処理時に `AnyHost` の `true` を `false` に戻す）し、`~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist` の `trackedApplications` を読み書きします。再作成時は既存の `isAllowed = false` が無視されるため、**表示後に `true → false` へ切り替える**ことで非表示にします。自動非表示をオフにすると `true` に戻ります。
3. **自動非表示のトリガ**：ロック時にあらかじめ `isAllowed = true` にし、ロック解除後は最大 1.5 秒間 `AnyHost` が `true` になりロック画面が閉じるのを待ってから `false` を書き込みます。スリープ復帰、セッション再アクティブ化、Darwin 通知、設定ファイルの FSEvents、`MenuBarAgent` / `AXVisualSupportAgent` の起動にも反応します。

> **既知の制限**：macOS がアイコンを再作成した後に設定を書き換えるため、描画前には防げず、タイミングによっては**一瞬だけ表示される**ことがあります。

## 開発とビルド

必要な環境：macOS 27.3 以降、Xcode、[XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

```bash
# project.yml から Xcode プロジェクトを生成
xcodegen generate

# ユニットテストを実行
xcodebuild test -project QuietAX.xcodeproj -scheme QuietAX -destination 'platform=macOS'

# Release 版アプリをビルド（ad-hoc 署名、出力先は build/Build/Products/Release/QuietAX.app）
xcodebuild build \
  -project QuietAX.xcodeproj \
  -scheme QuietAX \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath build
```

- **Sparkle**　Xcode が Swift Package Manager 経由で自動的に解決します。Debug ビルドではアップデータは起動しません。
- **リリース署名**　リリースワークフローは GitHub Actions のシークレット `SPARKLE_PRIVATE_KEY` を使って DMG と `appcast.xml` に署名します。対応する公開鍵は `Info.plist` の `SUPublicEDKey` と一致している必要があります。

## 謝辞

- `trackedApplications` / `isAllowed` の仕組みは、Reddit の [u/NotProtonMac](https://www.reddit.com/user/NotProtonMac/) による[こちらのコメント](https://www.reddit.com/r/MacOS/s/d8dqqpZtZF)に基づいています（[u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/) による初期の発見にも言及されています）。
