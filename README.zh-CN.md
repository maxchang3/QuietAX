<div align="center">
  <img src="./assets/banner.svg" alt="QuietAX 横幅" width="100%">
  <h1>QuietAX</h1>
  <p>隐藏 macOS 菜单栏中的「系统与 App 保护覆盖」实时活动和图标。</p>
  <p>
    <a href="README.md">English</a> · 简体中文 · <a href="README.ja.md">日本語</a>
  </p>
</div>

> **macOS 27.3 新增了这套提示。** 希望苹果尽快提供系统级开关，现在的设计实在太蠢了。
>
> 「全部隐藏」退出后仍生效。想保留新应用的提示，可选择「按应用管理」。

<table align="center">
  <tr>
    <th width="50%">主窗口</th>
    <th width="50%">隐藏方式</th>
  </tr>
  <tr>
    <td align="center" valign="middle">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/zh-Hans/main-dark.png">
        <img src="./assets/screenshots/zh-Hans/main-light.png" alt="全部隐藏已生效" width="380">
      </picture>
    </td>
    <td align="center" valign="middle">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/zh-Hans/modes-dark.png">
        <img src="./assets/screenshots/zh-Hans/modes-light.png" alt="隐藏方式" width="380">
      </picture>
    </td>
  </tr>
</table>

## 安装

```bash
brew install --cask maxchang3/tap/quietax
```

或从 [GitHub Releases](https://github.com/maxchang3/QuietAX/releases) 下载 DMG，将 **QuietAX** 拖入「应用程序」文件夹后打开（请勿直接从 DMG 或「下载」运行，否则无法保留权限与登录项）。

<details>
<summary>首次打开：信任应用</summary>

任选以下一种方式：
- 在访达中右键 **QuietAX.app** →「打开」→「打开」
- 前往「系统设置 → 隐私与安全性」→「仍要打开」
- 终端执行：`xattr -dr com.apple.quarantine /Applications/QuietAX.app`

</details>

## 使用方法

### 全部隐藏

1. 选择「全部隐藏」。如果从「按应用管理」切换，请在对话框中确认。
2. 允许访问预选的 `com.apple.MenuBar` 下的 `Preferences` 文件夹。菜单栏和控制中心会短暂重启。
3. 生效后即可关闭窗口，QuietAX 会完全退出。以后安装的应用也适用，**不信任的应用也不会显示提示**。

若部分应用的实时活动此前被单独关闭，macOS 可能会显示小图标；QuietAX 会先征得确认再临时开启它们，切回「按应用管理」时仍会保留原有选择。

### 按应用管理

首次设置时，选中「按应用管理」，点击「选择应用…」。之后从「隐藏方式」菜单切换到「按应用管理」时，会直接打开应用列表。

**打开开关即可隐藏该应用的提示**。新应用默认显示提示。首次修改时请允许访问 `com.apple.universalaccess.plist`，之后可点击「管理应用…」调整选择。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/zh-Hans/apps-dark.png">
    <img src="./assets/screenshots/zh-Hans/apps-light.png" alt="按应用管理示例，隐藏快捷指令的实时活动，保留终端的实时活动" width="380" align="middle">
  </picture>
</p>

若关闭实时活动后仍留有小图标，可开启「自动隐藏菜单栏图标」并授权访问控制中心设置。**这是唯一需要后台运行的功能**，唤醒或解锁时图标仍可能短暂闪现；也可按需开启「登录时自动启动」。切回「全部隐藏」或关闭总开关后，QuietAX 会停止监听并移除登录项。

### 恢复与排查

- 关闭总开关可撤销 QuietAX 的更改（卸载前也请先关闭），重新开启会沿用上次选择。
- 提示仍在时，点按右上角的问号即可查看说明、重启菜单栏或复制诊断信息（不含应用列表或路径）。
- 在 QuietAX 菜单中检查更新，或通过「设置…」（`⌘,`）切换语言。若偏好 Homebrew，请关闭自动检查并运行 `brew upgrade --cask maxchang3/tap/quietax`。

## 实现原理

「全部隐藏」将 `com.apple.accessibility.AXVisualSupportAgent` 加入菜单栏的 `MenuBarDeniedLiveActivityBundleIDs`，由系统过滤实时活动，无需跟踪新应用。此设置未公开，macOS 更新可能改变其行为。

「按应用管理」通过 `_AXAPIUsageSetLiveActivityHiddenForClient` 修改指定应用，并独立验证写入。可选的小图标自动隐藏监听解锁、唤醒及图标重建，通过控制中心的 `trackedApplications` 切换 `isAllowed`。

## 开发

环境要求：macOS 27.3+、Xcode 与 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

```bash
xcodegen generate
xcodebuild test -project QuietAX.xcodeproj -scheme QuietAX -destination 'platform=macOS'
xcodebuild build -project QuietAX.xcodeproj -scheme QuietAX -configuration Release -destination 'platform=macOS' -derivedDataPath build
```

自动更新依赖 Sparkle，由 Swift Package Manager 管理（Debug 构建下禁用）。发布时使用与 `Info.plist` 中 `SUPublicEDKey` 配对的 `SPARKLE_PRIVATE_KEY` 对 DMG 和 `appcast.xml` 签名。

## 致谢

- `trackedApplications` / `isAllowed` 机制源自 Reddit 上 [u/NotProtonMac](https://www.reddit.com/user/NotProtonMac/) 的[这条评论](https://www.reddit.com/r/MacOS/s/d8dqqpZtZF)（其中亦提及 [u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/) 的早期发现）。
- 菜单栏过滤方案参考了 [BadgeFold](https://github.com/jmtecera/badgefold) 和 [Barely](https://github.com/max1874/barely)。
