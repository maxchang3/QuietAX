<div align="center">
  <img src="./assets/banner.svg" alt="QuietAX バナー" width="100%">
  <h1>QuietAX</h1>
  <p>macOS のメニューバーに表示される「システムとアプリの保護のオーバーライド」のライブアクティビティとアイコンを非表示にします。</p>
  <p>
    <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · 日本語
  </p>
</div>

> **macOS 27.3 で追加された表示です。** Apple には早くシステム設定でオフにできるようにしてほしいところです。今の仕様は正直ひどすぎます。

QuietAX には 2 つのモードがあります。

1. **「すべて隠す」** は常駐不要で、QuietAX を終了した後も有効です。
2. **「アプリごとに管理」** では、指定したアプリの通知を隠せます。代わりに macOS がメニューバーにアイコンを表示します。このアイコンも隠すには、QuietAX の常駐が必要です。

<table align="center">
  <tr>
    <th width="50%">メイン画面</th>
    <th width="50%">非表示の方法</th>
  </tr>
  <tr>
    <td align="center" valign="middle">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/ja/main-dark.png">
        <img src="./assets/screenshots/ja/main-light.png" alt="すべて隠すを適用した状態" width="380">
      </picture>
    </td>
    <td align="center" valign="middle">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/ja/modes-dark.png">
        <img src="./assets/screenshots/ja/modes-light.png" alt="非表示の方法" width="380">
      </picture>
    </td>
  </tr>
</table>

## インストール

```bash
brew install --cask maxchang3/tap/quietax
```

または [GitHub Releases](https://github.com/maxchang3/QuietAX/releases) から DMG をダウンロードし、**QuietAX** を「アプリケーション」フォルダへドラッグしてから起動してください（DMG や「ダウンロード」から直接起動すると権限やログイン項目が保存されません）。

<details>
<summary>初回起動：アプリを許可する</summary>

次のいずれかの方法で起動を許可します：
- Finder で **QuietAX.app** を右クリック →「開く」→「開く」
- 「システム設定」→「プライバシーとセキュリティ」→「このまま開く」
- ターミナル：`xattr -dr com.apple.quarantine /Applications/QuietAX.app`

</details>

## 使い方

### すべて隠す

1. 「すべて隠す」を選びます。「アプリごとに管理」から切り替える場合は、ダイアログで確認します。
2. `com.apple.MenuBar` 内の選択済みの `Preferences` フォルダへのアクセスを許可します。メニューバーとコントロールセンターが再起動します。
3. 設定が反映されたら、ウインドウを閉じて QuietAX を終了できます。

- 新しくインストールしたアプリにも適用され、信頼していないアプリの通知も隠れます。
- アプリごとにライブアクティビティをオフにしていた場合、メニューバーにアイコンが表示されないよう、QuietAX が確認のうえ一時的にオンに戻します。「アプリごとに管理」に戻すと、元の設定が復元されます。

### アプリごとに管理

1. 「アプリごとに管理」を選び、「アプリを選択…」をクリックします。後から「アプリを管理…」で選び直せます。
2. アプリの横のスイッチをオンにすると、そのアプリのライブアクティビティがオフになります。新しいアプリの通知は初期設定で表示されます。初回の変更時は `com.apple.universalaccess.plist` へのアクセスを許可してください。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/ja/apps-dark.png">
    <img src="./assets/screenshots/ja/apps-light.png" alt="アプリごとの設定例。ショートカットのライブアクティビティは非表示、ターミナルは表示" width="380" align="middle">
  </picture>
</p>

代わりに macOS が表示するメニューバーアイコンも隠すには、「メニューバーアイコンを自動で隠す」を有効にし、コントロールセンターの設定へのアクセスを許可してください。この機能には QuietAX の常駐が必要です。必要に応じて「ログイン時に起動」も有効にできます。

- スリープ復帰やロック解除時にアイコンが一瞬表示されることがあります。
- 「すべて隠す」に戻すかメインスイッチをオフにすると、バックグラウンドでの監視が停止し、ログイン項目が削除されます。

### 復元とトラブルシューティング

- メインスイッチをオフにすると QuietAX の変更を元に戻せます（アンインストール前にも実行してください）。再度オンにすると前回の選択が復元されます。
- 通知が残る場合は右上の「？」から説明の確認、メニューバーの再起動、診断情報のコピーができます（アプリ一覧やパスは含まれません）。
- QuietAX メニューでアップデートを確認し、「設定…」（`⌘,`）で言語を変更できます。Homebrew で更新する場合は自動確認をオフにして `brew upgrade --cask maxchang3/tap/quietax` を実行します。

## 仕組み

「すべて隠す」はメニューバーの `MenuBarDeniedLiveActivityBundleIDs` に `com.apple.accessibility.AXVisualSupportAgent` を追加します。新しいアプリを監視しなくても macOS が表示を制御します。非公開の設定のため、macOS の更新で動作が変わる可能性があります。

「アプリごとに管理」は `_AXAPIUsageSetLiveActivityHiddenForClient` で対象アプリの設定を変更して検証します。アイコンの自動非表示はスリープ復帰やロック解除、アイコンの再作成を検出し、コントロールセンターの `trackedApplications` で `isAllowed` を切り替えます。

## 開発

必要な環境：macOS 27.3 以降、Xcode、[XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

```bash
xcodegen generate
xcodebuild test -project QuietAX.xcodeproj -scheme QuietAX -destination 'platform=macOS'
xcodebuild build -project QuietAX.xcodeproj -scheme QuietAX -configuration Release -destination 'platform=macOS' -derivedDataPath build
```

自動更新には Sparkle を使用し、Swift Package Manager で管理されます（Debug ビルドでは無効）。リリース時は `Info.plist` の `SUPublicEDKey` に対応する `SPARKLE_PRIVATE_KEY` で DMG と `appcast.xml` に署名します。

## 謝辞

- `trackedApplications` / `isAllowed` の仕組みは、Reddit の [u/NotProtonMac](https://www.reddit.com/user/NotProtonMac/) による[こちらのコメント](https://www.reddit.com/r/MacOS/s/d8dqqpZtZF)に基づいています（[u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/) による初期の発見にも言及されています）。
- メニューバーのフィルタは [BadgeFold](https://github.com/jmtecera/badgefold) および [Barely](https://github.com/max1874/barely) を参考にしました。
