# QuietAX

[English](README.md) | [简体中文](README.zh-CN.md) | 日本語

QuietAX は、macOS のメニューバーに表示される「システムとアプリの保護の上書き」（`AXVisualSupportAgent`）のアイコンを隠すアプリです。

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

メニューバーのアイコンが消えないときは、まず「今回だけ隠す」をクリックしてください。それでも消えない場合は、「ログイン時に起動」の右側にある「アイコンが消えない場合」をクリックし、確認画面で「メニューバーを再起動」を選びます。QuietAX は現在のユーザの `MenuBarAgent` の再起動を要求します。メニューバーのすべてのアイコンが一時的に消えることがあります。メニューバーが戻ったら、もう一度「今回だけ隠す」をお試しください。

「アイコンが消えない場合」→「診断情報をコピー」を選ぶと、設定と直近の操作結果がこの Mac のクリップボードにコピーされます。アプリの一覧やファイルパスは含まれません。アイコンの表示状態はコピー時にのみ確認し、現在の権限で確認できない場合は `unknown` と記録します。

QuietAX がメニューバーを自動で再起動することはありません。再起動しても青いライブアクティビティは隠れません。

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

## 仕組み

アプリが「[システムとアプリの保護のオーバーライド](https://developer.apple.com/jp/news/?id=oqng0zjk)」の権限を使って別のアプリを操作すると、macOS はシステムエージェント `com.apple.accessibility.AXVisualSupportAgent` を通じてインジケータを表示します。QuietAX は `CFPreferences` で以下の設定を読み書きし、メニューバーのアイコンを隠したり、再表示したりします。

### 1. アイコンを隠す仕組みと元に戻す方法

**システムエージェントの設定**

`com.apple.accessibility.AXVisualSupportAgent` の `currentHost` ドメインで `NSStatusItem VisibleCC Item-0` を `false` に設定し、アイコンを隠します。元に戻すときは、この設定を削除します。

**コントロールセンターの設定**

QuietAX は `~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist` の `trackedApplications` を読み書きします。

- **隠すとき**　`AXVisualSupportAgent` がステータス項目を作り直すと、`isAllowed` がすでに `false` でも、macOS はアイコンを再表示します。そのため、**アイコンが表示されてから** `isAllowed` を `true` から `false` に切り替える必要があります。
- **元に戻すとき**　メインのスイッチをオフにすると、QuietAX は `isAllowed` を `true` に戻します。これでアイコンがすぐに再表示されます。

### 2. 再表示されたアイコンを自動で隠す仕組み

**画面のロックを解除した場合**

画面のロック（`com.apple.screenIsLocked`）またはスリープの通知を受け取ると、QuietAX はあらかじめ `isAllowed` を `true` に設定します。

ロック解除の通知（`com.apple.screenIsUnlocked`）を受け取ると、最大 1.5 秒間、ロック画面が閉じて `AXVisualSupportAgent` がステータス項目の情報を作り直すのを待ちます。この間は定期的に状態を確認するだけで、設定は変更しません。両方の条件がそろったら、`false` を一度だけ書き込んでアイコンを隠します。事前に `true` に設定できなかった場合は、この時点で `true` にしてから `false` に切り替えます。

**ロック解除以外の場合**

QuietAX は Darwin 通知と `FSEvents` を使って、システムの状態や `~/Library/Preferences/com.apple.accessibility.AXVisualSupportAgent.plist` の変更を監視します。これにより、次のような場合にもアイコンを自動で隠せます。

- 保護対象のアプリを閉じてから約 60 秒後にライブアクティビティが終了し、メニューバーのアイコンに切り替わったとき
- 「システム設定」でライブアクティビティのオンとオフを切り替えたとき
- Mac の起動後、しばらくしてからアイコンが表示されたとき
- `MenuBarAgent` または `AXVisualSupportAgent` が起動したとき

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

## 謝辞

- `trackedApplications` / `isAllowed` の仕組みは、Reddit の [u/NotProtonMac](https://www.reddit.com/user/NotProtonMac/) による[こちらのコメント](https://www.reddit.com/r/MacOS/s/d8dqqpZtZF)に基づいています（[u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/) による初期の発見にも言及されています）。
