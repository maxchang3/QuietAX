<div align="center">
  <img src="./assets/banner.svg" alt="QuietAX 横幅" width="50%">
  <h1>QuietAX</h1>
  <p>自动隐藏 macOS 菜单栏中的「系统与 App 保护覆盖」（<code>AXVisualSupportAgent</code>）图标。</p>
  <p>
    <a href="README.md">English</a> · 简体中文 · <a href="README.ja.md">日本語</a>
  </p>
</div>

> **macOS 27.3 新增了这个图标。** 希望苹果尽快提供系统级的关闭选项，现在的设计实在太蠢了。
> 
> **TL;DR**：这并非完美的方案，但目前尚未找到更好的办法。核心思路是先让图标进入可隐藏状态，并在解锁或系统重新显示它的瞬间尽快将其隐藏——不过偶尔仍可能会短暂闪现一下。

## 安装与授权

通过 Homebrew 安装：

```bash
brew install --cask maxchang3/tap/quietax
```

或从 [GitHub Releases](https://github.com/maxchang3/QuietAX/releases) 下载 DMG 安装包，将 **QuietAX** 拖入「应用程序」文件夹后打开（请勿直接从 DMG 或「下载」文件夹运行，否则无法正常保留权限与登录项）。

首次打开需通过以下任一方式信任应用：

- 在访达中右键点按 **QuietAX.app** →「打开」→「打开」
- 前往「系统设置 → 隐私与安全性」，点按「仍要打开」
- 在终端执行：`xattr -dr com.apple.quarantine /Applications/QuietAX.app`

如果 QuietAX 提示需要访问控制中心设置，点按「选择文件夹…」，在弹出的窗口中直接点按「允许访问」即可。

## 图标仍然可见怎么办？

1. 先点按 **「隐藏一次」**。
2. 若仍无效，点按 **「图标仍可见？」→「重启菜单栏」**。这会重启当前用户的 `MenuBarAgent`（菜单栏图标会短暂消失），恢复后再次点按 **「隐藏一次」** 即可。

**诊断信息：** 点按 **「图标仍可见？」→「复制诊断信息」** 可将设置状态与最近一次操作结果复制到剪贴板（不含应用列表或文件路径）。图标状态仅在复制时检查，现有权限无法确认时显示 `unknown`。

*注：QuietAX 不会自动重启菜单栏，且此操作无法隐藏蓝色实时活动。*

## 使用说明

- **后台运行与恢复**：开启自动隐藏后，关闭窗口会转入后台运行，再次双击 **QuietAX.app** 即可重新打开界面；关闭主开关会立即恢复显示菜单栏图标。
- **与实时活动的关系**：QuietAX 仅隐藏菜单栏图标，不会改动实时活动（蓝色药丸）；只有当实时活动关闭或结束后，系统才会显示菜单栏图标。如需同时隐藏蓝色药丸，建议在系统设置中按需为信任的应用关闭实时活动。

若希望全局禁用 `AXVisualSupportAgent` 的实时活动，可在终端执行：

```bash
defaults write com.apple.liveactivitiesd AppAuthorizationRecords -dict-add com.apple.accessibility.AXVisualSupportAgent -int 0
```

> **注意**：此命令会禁用**所有**应用（含非信任应用）触发的该类实时活动，且可能需要注销或重启后生效。

## 更新

默认每天检查一次更新。点按窗口底部的 **「检查更新…」** 可立即检查；点按右侧的齿轮按钮（**「更新设置」**）可关闭自动检查，或开启 **「自动下载并安装更新」**（默认关闭）。

Homebrew Cask 已标记为应用内自更新（`auto_updates true`），`brew upgrade` 默认会跳过。如果更习惯用 Homebrew 管理更新，可关闭自动检查，使用 `brew upgrade --cask maxchang3/tap/quietax` 升级。

## 实现原理

macOS 通过系统代理进程 `com.apple.accessibility.AXVisualSupportAgent` 在菜单栏显示「系统与App保护覆盖」图标。QuietAX 基于 `CFPreferences` 读写以下偏好设置，实现图标的自动隐藏与恢复：

### 1. 隐藏与恢复菜单栏图标

- **代理偏好**：QuietAX 在 `CurrentHost` 域将 `NSStatusItem VisibleCC Item-0` 设为 `false`。系统重建图标时会把同名的 `AnyHost` 值写回 `true`。QuietAX 在隐藏时将这一信号重置为 `false`，键不存在时不创建它。关闭自动隐藏时移除本机覆盖项和 `AnyHost` 中的 `false` 标记。
- **修改控制中心配置**：读写 `~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist` 中的 `trackedApplications` 字段。
  - **隐藏逻辑**：每当 `AXVisualSupportAgent` 重建状态项时，即便 `isAllowed` 仍为 `false`，系统依然会重新显示该图标。因此**必须等图标出现后，对 `isAllowed` 执行一次 `true → false` 的状态切换**，隐藏才会生效。
  - **恢复逻辑**：关闭隐藏开关时，只需将 `isAllowed` 设回 `true` 即可立即恢复显示。

### 2. 解锁及图标重建后的自动隐藏

- **锁屏和唤醒**：锁屏时预先将 `isAllowed` 设为 `true`。解锁后，在最长 1.5 秒的观察期内，等 `AnyHost` 变为 `true` 且锁屏界面退场后，再写入 `false` 隐藏图标。系统或显示器从休眠中唤醒、会话重新激活时也会检查，仍处于锁屏状态时则等待解锁。
- **日常使用**：Darwin 通知、代理偏好文件的 `FSEvents` 以及 `MenuBarAgent` 或 `AXVisualSupportAgent` 的启动事件会触发检查。只有系统重新写入 `true` 才会再次隐藏，无需固定冷却时间。偏好值只能说明状态项发生了变化，无法确认屏幕上的实际显示结果。

> **已知限制**：由于写入操作必须在图标重建后触发，无法在渲染前拦截，因此图标在特定时机下仍会**短暂出现后再消失**。

## 开发与编译

环境要求：macOS 27.3+、Xcode 与 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

```bash
# 根据 project.yml 生成 Xcode 工程
xcodegen generate

# 运行单元测试
xcodebuild test -project QuietAX.xcodeproj -scheme QuietAX -destination 'platform=macOS'

# 构建 Release 应用（ad-hoc 签名，产物位于 build/Build/Products/Release/QuietAX.app）
xcodebuild build \
  -project QuietAX.xcodeproj \
  -scheme QuietAX \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath build
```

- **Sparkle**：Xcode 会通过 Swift Package Manager 自动解析 Sparkle；Debug 构建不会启动更新器。
- **发布签名**：发布工作流使用 GitHub Actions 的 `SPARKLE_PRIVATE_KEY` Secret 为 DMG 和 `appcast.xml` 签名，对应公钥须与 `Info.plist` 中的 `SUPublicEDKey` 一致。

## 致谢

- `trackedApplications` / `isAllowed` 机制源自 Reddit 上 [u/NotProtonMac](https://www.reddit.com/user/NotProtonMac/) 的[这条评论](https://www.reddit.com/r/MacOS/s/d8dqqpZtZF)（其中亦提及 [u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/) 的早期发现）。