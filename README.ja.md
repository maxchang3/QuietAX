<div align="center">
  <img src="./assets/banner.svg" alt="QuietAX バナー" width="50%">
  <h1>QuietAX</h1>
  <p>macOS のメニューバーに表示される「システムとアプリの保護の上書き」（<code>AXVisualSupportAgent</code>）のアイコンを自動的に隠すアプリです。</p>
  <p>
    <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · 日本語
  </p>
</div>

> **このアイコンは macOS 27.3 で追加されました。** Apple には早く「システム設定」で表示をオフにできるようにしてほしいところです。今の仕様は正直ひどすぎます。
>
> **要点**　完璧な解決策ではありませんが、今のところこれが一番うまくいく方法です。QuietAX はあらかじめアイコンを隠せる状態にしておき、ロック解除後などに macOS がアイコンを再表示すると、すぐに隠します。タイミングによっては、アイコンが一瞬見えることがあります。

## インストールと権限の設定

Homebrew でインストールする場合：

```bash
brew install --cask maxchang3/tap/quietax
```

または [GitHub Releases](https://github.com/maxchang3/QuietAX/releases) から DMG をダウンロードして開き、**QuietAX** を「アプリケーション」フォルダにドラッグします。必ず移動先のフォルダから起動してください。DMG や「ダウンロード」フォルダから直接起動すると、アクセス権やログイン項目の設定が保存されません。

初回起動時は、次のいずれかの方法でアプリの起動を許可してください。

- Finder で **QuietAX.app** を右クリックして「開く」を選び、確認画面でもう一度「開く」をクリックします。
- 「システム設定」→「プライバシーとセキュリティ」で「このまま開く」をクリックします。
- ターミナルで `xattr -dr com.apple.quarantine /Applications/QuietAX.app` を実行します。

QuietAX がコントロールセンターの設定へのアクセスを求めたら、「フォルダを選択…」をクリックし、開いたウインドウで「アクセスを許可」をクリックします。

## アイコンが消えない場合

1. まず **「今回だけ隠す」** を試します。
2. それでも消えない場合は、**「アイコンが消えない場合」→「メニューバーを再起動」** を選びます。現在のユーザの `MenuBarAgent` が再起動され、アイコンが一時的に消えます。戻ったら再度 **「今回だけ隠す」** を試してください。

**診断情報:** **「アイコンが消えない場合」→「診断情報をコピー」** で、設定と直近の操作結果をクリップボードにコピーできます（アプリ一覧やファイルパスは含まれません）。表示状態はコピー時にのみ確認し、現在の権限で確認できない場合は `unknown` と記録されます。

*注：QuietAX がメニューバーを自動で再起動することはありません。また、再起動しても青いライブアクティビティは隠れません。*

## 使い方

### バックグラウンドでの動作とアイコンの再表示

メインのスイッチをオンにすると、ウインドウを閉じても QuietAX はバックグラウンドで動作し、アイコンを自動で隠します。ウインドウをもう一度開くには、**QuietAX.app** をダブルクリックします。スイッチをオフにすると、アイコンがすぐに再表示されます。

### ライブアクティビティ（青いインジケータ）

QuietAX が隠すのはメニューバーのアイコンだけです。ライブアクティビティの表示には影響しません。macOS がこのアイコンを表示するのは、ライブアクティビティがオフになっているときか、終了したあとです。

青いインジケータも隠したい場合は、「システム設定」で信頼できるアプリごとにライブアクティビティをオフにしてください。

すべてのアプリで `AXVisualSupportAgent` のライブアクティビティをオフにするには、ターミナルで次のコマンドを実行します。

```bash
defaults write com.apple.liveactivitiesd AppAuthorizationRecords -dict-add com.apple.accessibility.AXVisualSupportAgent -int 0
```

> **注意**　このコマンドは、信頼していないアプリも含め、**すべてのアプリ**でこの種類のライブアクティビティをオフにします。変更を反映するには、ログアウトするか、Mac を再起動する必要がある場合があります。

## アップデート

初期設定では毎日アップデートを確認します。ウインドウ下部の **「アップデートを確認…」** から手動で確認できるほか、隣の歯車ボタン（**「アップデート設定」**）で自動確認のオン／オフや、**「アップデートを自動的にダウンロードしてインストール」**（初期設定はオフ）を切り替えられます。

Homebrew Cask には `auto_updates true` が設定されているため、通常の `brew upgrade` ではスキップされます。Homebrew で管理したい場合は自動確認をオフにし、`brew upgrade --cask maxchang3/tap/quietax` で更新してください。

## 仕組み

アプリが「[システムとアプリの保護のオーバーライド](https://developer.apple.com/jp/news/?id=oqng0zjk)」の権限を使って別のアプリを操作すると、macOS はシステムエージェント `com.apple.accessibility.AXVisualSupportAgent` を通じてインジケータを表示します。QuietAX は `CFPreferences` で以下の設定を読み書きし、メニューバーのアイコンを隠したり、再表示したりします。

### 1. アイコンを隠す仕組みと元に戻す方法

**システムエージェントの設定**

QuietAX は `CurrentHost` の `NSStatusItem VisibleCC Item-0` を `false` に設定します。アイコンを作り直すとき、システムは `AnyHost` の同じキーに `true` を書き込みます。QuietAX はアイコンを隠すときにこの値を `false` に戻します。キーがなければ作成しません。自動非表示をオフにすると、`CurrentHost` の設定と `AnyHost` の `false` を削除します。

**コントロールセンターの設定**

QuietAX は `~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist` の `trackedApplications` を読み書きします。

- **隠すとき**　`AXVisualSupportAgent` がステータス項目を作り直すと、`isAllowed` がすでに `false` でも、macOS はアイコンを再表示します。そのため、**アイコンが表示されてから** `isAllowed` を `true` から `false` に切り替える必要があります。
- **元に戻すとき**　メインのスイッチをオフにすると、QuietAX は `isAllowed` を `true` に戻します。これでアイコンがすぐに再表示されます。

### 2. 再表示されたアイコンを自動で隠す仕組み

**画面ロックとスリープ解除**

画面をロックすると、QuietAX はあらかじめ `isAllowed` を `true` にします。ロック解除後は最大 1.5 秒間、`AnyHost` が `true` になりロック画面が閉じるのを待ってから、`isAllowed` を `false` にします。Mac やディスプレイがスリープから復帰したときや、セッションが再びアクティブになったときも確認します。画面がロックされていれば解除を待ちます。

**通常の使用中**

Darwin 通知、システムエージェントの設定ファイルに対する FSEvents、`MenuBarAgent` または `AXVisualSupportAgent` の起動をきっかけに状態を確認します。システムが再び `true` を書き込むたびに、前回の処理からの経過時間にかかわらずアイコンを隠せます。この設定値だけでは画面上の表示結果は確認できません。

> **既知の制限**　設定の変更が反映されるのは、macOS がアイコンを作り直したあとです。描画前にアイコンを隠すことはできないため、タイミングによっては**一瞬だけ表示される**ことがあります。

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
