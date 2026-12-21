<div align="center">
  <img src="./assets/banner.svg" alt="QuietAX banner" width="100%">
  <h1>QuietAX</h1>
  <p>Hide the "System & App Protection Override" Live Activity and icon in the macOS menu bar.</p>
  <p>
    English · <a href="README.zh-CN.md">简体中文</a> · <a href="README.ja.md">日本語</a>
  </p>
</div>

> **Introduced in macOS 27.3.** Hopefully Apple adds a system-level toggle soon—the current design is just plain dumb.
>
> QuietAX is a pragmatic workaround: it manages the Live Activity pill per app (or globally) and hides the standalone menu bar icon as soon as macOS resurfaces it. Because the icon can only be hidden after macOS recreates it, you may still see an occasional brief flash.

<table align="center">
  <tr>
    <th width="50%">Main Window</th>
    <th width="50%">Getting Started</th>
  </tr>
  <tr>
    <td align="center" valign="middle">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/en/main-dark.png">
        <img src="./assets/screenshots/en/main-light.png" alt="QuietAX controls for Live Activities and the menu bar icon" width="380">
      </picture>
    </td>
    <td align="center" valign="middle">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/en/guide-dark.png">
        <img src="./assets/screenshots/en/guide-light.png" alt="First-launch guide to the numbered Live Activity pill and the standalone icon" width="380">
      </picture>
    </td>
  </tr>
</table>

## Install

```bash
brew install --cask maxchang3/tap/quietax
```

Or download the DMG from [GitHub Releases](https://github.com/maxchang3/QuietAX/releases), drag **QuietAX** into **Applications**, and launch it from there (running from the DMG or Downloads prevents permissions and Login Items from persisting).

<details>
<summary>First launch: trust the app</summary>

Use any of the following:
- Right-click **QuietAX.app** in Finder → **Open** → **Open**
- **System Settings → Privacy & Security** → **Open Anyway**
- Terminal: `xattr -dr com.apple.quarantine /Applications/QuietAX.app`

</details>

## Usage

When an app uses **System & App Protection Override**, macOS can show two separate menu bar indicators. Hiding either leaves the app’s permissions intact.

| Indicator | When it appears | How QuietAX handles it |
| :--- | :--- | :--- |
| **Live Activity** (numbered pill) | While apps actively use the permission | Hide per app (**Manage Apps…**) or globally (**Turn Off All Live Activities**) |
| **Menu Bar Icon** (standalone icon) | After the pill ends or is turned off | Hide automatically (**Auto-Hide Menu Bar Icon**) |

### Live Activities

No Control Center access is needed. On the first change, select `com.apple.universalaccess.plist` and click **Allow Access**.

- **Per app (recommended):** Click **Manage Apps…** and turn off the switch for trusted apps. New apps stay enabled by default.
- **All apps:** Enable **Turn Off All Live Activities** to cover current and future apps (keep QuietAX running to catch new ones). Turning it off—or clicking **Use Per-App Settings**—restores only what the global switch hid.

> **Warning:** Hiding Live Activities for all apps also hides alerts from **untrusted apps**. Combined with hiding the menu bar icon, you may see no warning at all.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/en/apps-dark.png">
    <img src="./assets/screenshots/en/apps-light.png" alt="Example per-app settings with Live Activities hidden for Shortcuts and shown for Terminal" width="380" align="middle">
  </picture>
</p>

### Menu Bar Icon

Click **Grant Access…** in the main window, then click **Allow Access** in the folder prompt. Once authorized, **Auto-Hide Menu Bar Icon** keeps the icon hidden across locks, wakes, and restarts. Turn it off to restore the icon.

### Background, Updates & Language

- **Background mode:** With either switch on, closing the window keeps QuietAX running in the background. Reopen it from **QuietAX.app**, and enable **Launch at Login** if desired.
- **Updates:** Checks daily by default via Sparkle. Use the refresh button next to the version or **QuietAX → Check for Updates…** (automatic check/install toggles live in the **QuietAX** menu). Because the cask sets `auto_updates true`, `brew upgrade` skips it—disable automatic checks and run `brew upgrade --cask maxchang3/tap/quietax` if you prefer Homebrew.
- **Language:** Change the UI language anytime in **QuietAX → Settings…** (`⌘,`). Defaults to **Follow System** and applies immediately.

## Troubleshooting

Open **Still Visible?** in the main window and match what you see:

- **Numbered pill:** Check **Manage Apps…** to verify which apps still allow alerts, then give macOS a moment to refresh.
- **Standalone icon:** Click **Hide Icon Once**. If it stays visible, choose **Still Visible? → Restart Menu Bar…** (`MenuBarAgent` restarts briefly—QuietAX never does this automatically, and it won’t hide Live Activities), then click **Hide Icon Once** again.
- **Diagnostics:** Choose **Still Visible? → Copy Diagnostics** to copy settings and the last operation (no app lists or file paths).
- **Before uninstalling:** Turn off switches or restore per-app settings for any changes you want to undo.

## How It Works

macOS drives both indicators through `com.apple.accessibility.AXVisualSupportAgent`.

1. **Live Activities:** Watches `DisplayInUseState` in `com.apple.universalaccess.plist`, updates each client via the private `libAccessibility` function `_AXAPIUsageSetLiveActivityHiddenForClient`, and verifies `APIUsageLiveActivityHiddenClients` in a separate `defaults` process. With global hiding on, QuietAX also rechecks on unlock.
2. **Menu Bar Icon:** Writes `NSStatusItem VisibleCC Item-0 = false` (`CurrentHost`, resetting `AnyHost` from `true → false` on hide) and toggles `isAllowed` in `trackedApplications` inside `~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist`. Because macOS ignores an already-`false` `isAllowed` when recreating the item, QuietAX performs a **`true → false` transition** after recreation. Turning auto-hide off sets `isAllowed = true`.
3. **Auto-Hide Triggers:** Pre-arms `isAllowed = true` on lock, then waits up to 1.5s after unlock for `AnyHost` to flip `true` and the lock screen to clear before writing `false`. Also reacts to wake, session activation, Darwin notifications, preference FSEvents, and `MenuBarAgent` / `AXVisualSupportAgent` launches.

> **Known Limitation:** Hiding occurs after macOS recreates the icon rather than before rendering, so a brief flash can still happen.

## Development

Requires macOS 27.3+, Xcode, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
xcodegen generate
xcodebuild test -project QuietAX.xcodeproj -scheme QuietAX -destination 'platform=macOS'
xcodebuild build -project QuietAX.xcodeproj -scheme QuietAX -configuration Release -destination 'platform=macOS' -derivedDataPath build
```

Sparkle is resolved via Swift Package Manager (disabled in Debug builds). Release workflows sign the DMG and `appcast.xml` using the `SPARKLE_PRIVATE_KEY` secret matching `SUPublicEDKey` in `Info.plist`.

## Acknowledgments

- The `trackedApplications` / `isAllowed` mechanism is based on [this Reddit comment](https://www.reddit.com/r/MacOS/s/d8dqqpZtZF) by [u/NotProtonMac](https://www.reddit.com/user/NotProtonMac/) (crediting an earlier finding by [u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/)).
