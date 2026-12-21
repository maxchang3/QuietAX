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
> QuietAX 是目前最实用的权宜方案：支持按应用（或一键全部）隐藏带数字的实时活动胶囊，并在系统重新显示单独的菜单栏图标时尽快将其自动隐藏。由于图标只能在系统重建后隐藏，偶尔仍可能会短暂闪现一下。

<table align="center">
  <tr>
    <th width="50%">主窗口</th>
    <th width="50%">首次引导</th>
  </tr>
  <tr>
    <td align="center" valign="middle">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/zh-Hans/main-dark.png">
        <img src="./assets/screenshots/zh-Hans/main-light.png" alt="QuietAX 主窗口中分别控制实时活动和菜单栏图标的开关" width="380">
      </picture>
    </td>
    <td align="center" valign="middle">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/zh-Hans/guide-dark.png">
        <img src="./assets/screenshots/zh-Hans/guide-light.png" alt="首次引导说明带数字的实时活动胶囊和单独的菜单栏图标有何区别" width="380">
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

当应用使用 **「系统与 App 保护覆盖」** 权限时，macOS 可能在菜单栏显示两种独立提示。隐藏提示不会影响应用的任何权限。

| 提示样式 | 出现时机 | QuietAX 处理方式 |
| :--- | :--- | :--- |
| **实时活动**（带数字的胶囊） | 应用正在使用该权限时 | 按应用关闭（**「按应用管理…」**）或一键关闭（**「关闭全部实时活动」**） |
| **菜单栏图标**（不带数字的小图标） | 胶囊关闭或结束后残留显示 | 自动隐藏（**「自动隐藏菜单栏图标」**） |

### 实时活动

无需授权控制中心文件夹。首次修改时，在文件窗口中选择 `com.apple.universalaccess.plist` 并点按 **「允许访问」** 即可。

- **按应用设置（推荐）**：点按 **「按应用管理…」**，关闭信任应用的开关即可隐藏其胶囊。新应用默认开启显示。
- **全部关闭**：开启 **「关闭全部实时活动」**，覆盖当前及之后新增的应用（请保持 QuietAX 运行以处理新应用）。关闭全局开关或点按 **「恢复按应用设置」** 只会恢复全局开关隐藏的项目。

> **注意**：全部关闭会同时隐藏**未信任应用**的实时活动提示；若同时隐藏菜单栏图标，你可能看不到任何提示。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/zh-Hans/apps-dark.png">
    <img src="./assets/screenshots/zh-Hans/apps-light.png" alt="按应用管理示例，隐藏快捷指令的实时活动，保留终端的实时活动" width="380" align="middle">
  </picture>
</p>

### 菜单栏图标

在主窗口点按 **「授权访问…」**，在弹出窗口中直接点按 **「允许访问」**。授权后，**「自动隐藏菜单栏图标」** 会在解锁、唤醒及系统重建图标后自动隐藏；关闭开关即可恢复显示。

### 后台运行、更新与语言

- **后台运行**：开启任一开关后，关闭窗口会自动转入后台。再次双击 **QuietAX.app** 可重新打开窗口，需要随系统启动可勾选 **「登录时自动启动」**。
- **更新**：默认每天自动检查更新。点按版本号旁的刷新图标或选择 **「QuietAX」→「检查更新…」** 可手动检查，自动检查与安装也在 **「QuietAX」** 菜单中设置。因 Cask 标记了 `auto_updates true`，`brew upgrade` 默认跳过；若偏好 Homebrew 升级，请关闭自动检查并运行 `brew upgrade --cask maxchang3/tap/quietax`。
- **语言**：在 **「QuietAX」→「设置…」**（`⌘,`）中随时切换界面语言，默认跟随系统并即时生效。

## 常见问题

点按主窗口左下角的 **「提示还在？」**，对照菜单栏样式处理：

- **数字胶囊仍在**：打开 **「按应用管理…」** 确认哪些应用仍允许显示，修改后稍等片刻让系统刷新。
- **小图标仍在**：先点 **「隐藏一次图标」**；若无效，选择 **「提示还在？」→「重启菜单栏…」**（会短暂重启 `MenuBarAgent`，QuietAX 不会自动执行，且无法隐藏实时活动），恢复后再点一次 **「隐藏一次图标」**。
- **诊断信息**：选择 **「提示还在？」→「复制诊断信息」** 可复制设置与最近一次操作结果（不含应用列表与文件路径）。
- **卸载前**：如需恢复原有提示，请在卸载前关闭对应开关或恢复按应用设置。

## 实现原理

macOS 通过系统代理进程 `com.apple.accessibility.AXVisualSupportAgent` 控制上述两种提示。

1. **实时活动**：监听 `com.apple.universalaccess.plist` 中的 `DisplayInUseState`，通过 `libAccessibility` 私有函数 `_AXAPIUsageSetLiveActivityHiddenForClient` 逐个更新并通知系统，再用独立 `defaults` 进程校验 `APIUsageLiveActivityHiddenClients`。全局隐藏开启时，解锁后也会重新核对并请求刷新。
2. **菜单栏图标**：在 `CurrentHost` 写入 `NSStatusItem VisibleCC Item-0 = false`（隐藏时将系统写回 `AnyHost` 的 `true` 重置为 `false`），并读写 `~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist` 中的 `trackedApplications`。由于系统重建状态项时会忽略本就为 `false` 的 `isAllowed`，QuietAX 必须在图标出现后执行一次 **`true → false` 切换**；关闭自动隐藏时设回 `true` 即可恢复。
3. **自动触发机制**：锁屏时预先将 `isAllowed` 设为 `true`，解锁后在最长 1.5 秒内等待 `AnyHost` 变为 `true` 且锁屏退场后再写入 `false`。同时监听唤醒、会话激活、Darwin 通知、偏好文件 `FSEvents` 及 `MenuBarAgent` / `AXVisualSupportAgent` 启动事件。

> **已知限制**：隐藏必须在图标重建后触发，无法在渲染前拦截，因此特定时机下仍可能**短暂闪现**。

## 开发与编译

环境要求：macOS 27.3+、Xcode 与 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

```bash
xcodegen generate
xcodebuild test -project QuietAX.xcodeproj -scheme QuietAX -destination 'platform=macOS'
xcodebuild build -project QuietAX.xcodeproj -scheme QuietAX -configuration Release -destination 'platform=macOS' -derivedDataPath build
```

Sparkle 通过 Swift Package Manager 自动解析（Debug 构建不启动更新器）。发布工作流使用与 `Info.plist` 中 `SUPublicEDKey` 匹配的 `SPARKLE_PRIVATE_KEY` Secret 为 DMG 与 `appcast.xml` 签名。

## 致谢

- `trackedApplications` / `isAllowed` 机制源自 Reddit 上 [u/NotProtonMac](https://www.reddit.com/user/NotProtonMac/) 的[这条评论](https://www.reddit.com/r/MacOS/s/d8dqqpZtZF)（其中亦提及 [u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/) 的早期发现）。
