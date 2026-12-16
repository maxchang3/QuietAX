# QuietAX

[English](README.md) | 简体中文 | [日本語](README.ja.md)

隐藏 macOS 菜单栏中的「系统与App保护覆盖」（`AXVisualSupportAgent`）图标。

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

如果菜单栏中的独立图标持续显示，先点按「隐藏一次」。若仍无效，点按「登录时自动启动」右侧的「图标仍可见？」→「重启菜单栏」。确认后，QuietAX 会请求重启当前用户的 `MenuBarAgent`，所有菜单栏图标可能会短暂消失。菜单栏恢复后，可再次点按「隐藏一次」验证效果。

点按「图标仍可见？」→「复制诊断信息」可将设置状态和最近一次操作的结果复制到本机剪贴板。报告不包含应用列表或文件路径。QuietAX 只在复制时检查图标是否可见，现有权限下无法确认时显示 `unknown`。

QuietAX 不会自动重启菜单栏。此操作无法隐藏蓝色实时活动。

## 使用说明

- **后台运行与恢复**：开启自动隐藏后，关闭窗口会转入后台运行，再次双击 **QuietAX.app** 即可重新打开界面；关闭主开关会立即恢复显示菜单栏图标。
- **与实时活动的关系**：QuietAX 仅隐藏菜单栏图标，不会改动实时活动（蓝色药丸）；只有当实时活动关闭或结束后，系统才会显示菜单栏图标。如需同时隐藏蓝色药丸，建议在系统设置中按需为信任的应用关闭实时活动。

若希望全局禁用 `AXVisualSupportAgent` 的实时活动，可在终端执行：

```bash
defaults write com.apple.liveactivitiesd AppAuthorizationRecords -dict-add com.apple.accessibility.AXVisualSupportAgent -int 0
```

> **注意**：此命令会禁用**所有**应用（含非信任应用）触发的该类实时活动，且可能需要注销或重启后生效。

## 实现原理

macOS 通过系统代理进程 `com.apple.accessibility.AXVisualSupportAgent` 在菜单栏显示「系统与App保护覆盖」图标。QuietAX 基于 `CFPreferences` 读写以下偏好设置，实现图标的自动隐藏与恢复：

### 1. 隐藏与恢复菜单栏图标

- **修改代理偏好**：在 `currentHost` 域下，将 `com.apple.accessibility.AXVisualSupportAgent` 的 `NSStatusItem VisibleCC Item-0` 设为 `false` 以隐藏图标；恢复时移除该覆盖项。
- **修改控制中心配置**：读写 `~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist` 中的 `trackedApplications` 字段。
  - **隐藏逻辑**：每当 `AXVisualSupportAgent` 重建状态项时，即便 `isAllowed` 仍为 `false`，系统依然会重新显示该图标。因此**必须等图标出现后，对 `isAllowed` 执行一次 `true → false` 的状态切换**，隐藏才会生效。
  - **恢复逻辑**：关闭隐藏开关时，只需将 `isAllowed` 设回 `true` 即可立即恢复显示。

### 2. 解锁及图标重建后的自动隐藏

- **锁屏与解锁联动**：配对监听系统的锁屏（`com.apple.screenIsLocked` / 系统休眠）与解锁（`com.apple.screenIsUnlocked`）通知。锁屏时提前将 `isAllowed` 预置为 `true`；解锁后进行最长 1.5 秒的只读检测，待锁屏界面退场且 `AXVisualSupportAgent` 重建状态项记录后，直接单次写入 `false` 完成隐藏（若未提前预置，则自动回退为 `true → false` 切换）。
- **非锁屏场景监听**：结合 Darwin 通知与 `FSEvents` 监听 `~/Library/Preferences/com.apple.accessibility.AXVisualSupportAgent.plist` 的变化，覆盖实时活动结束（如受保护应用关闭约 60 秒后切回菜单栏图标）、系统设置切换实时活动以及开机后延迟重建等场景。
- 开启自动隐藏后，QuietAX 会在 `MenuBarAgent` 或 `AXVisualSupportAgent` 启动时重新检查独立图标。

> **已知限制**：由于写入操作必须在图标重建后触发，无法在渲染前拦截，因此图标在特定时机下仍会**短暂出现后再消失**。

## 开发与编译

环境要求：macOS 26.3+、Xcode 与 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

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

## 致谢

- `trackedApplications` / `isAllowed` 机制源自 Reddit 上 [u/NotProtonMac](https://www.reddit.com/user/NotProtonMac/) 的[这条评论](https://www.reddit.com/r/MacOS/s/d8dqqpZtZF)（其中亦提及 [u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/) 的早期发现）。