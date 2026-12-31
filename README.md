<div align="center">
  <img src="./assets/banner.svg" alt="QuietAX banner" width="100%">
  <h1>QuietAX</h1>
  <p>Hide the "System & App Protection Override" Live Activity and icon in the macOS menu bar.</p>
  <p>
    English · <a href="README.zh-CN.md">简体中文</a> · <a href="README.ja.md">日本語</a>
  </p>
</div>

> **Introduced in macOS 27.3.** Hopefully Apple adds a system-level toggle soon—the current design is just plain dumb.

QuietAX offers two modes.

1. **Hide All** works even after you quit QuietAX. No background process is needed.
2. **Manage by App** lets you hide alerts for selected apps. macOS shows a menu bar icon instead. To hide that icon too, QuietAX needs to run in the background.

<table align="center">
  <tr>
    <th width="50%">Main Window</th>
    <th width="50%">Hiding Modes</th>
  </tr>
  <tr>
    <td align="center" valign="middle">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/en/main-dark.png">
        <img src="./assets/screenshots/en/main-light.png" alt="Hide All applied" width="380">
      </picture>
    </td>
    <td align="center" valign="middle">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/en/modes-dark.png">
        <img src="./assets/screenshots/en/modes-light.png" alt="Hiding Modes" width="380">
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

### Hide All

1. Choose **Hide All**. If you’re switching from **Manage by App**, confirm in the dialog.
2. Allow access to the preselected `Preferences` folder in `com.apple.MenuBar`. The menu bar and Control Center briefly restart.
3. Once the setting takes effect, close the window to quit QuietAX.

- This mode also hides alerts for newly installed apps, including apps you don’t trust.
- If you previously turned off Live Activities for individual apps, QuietAX asks to turn them back on temporarily so macOS won’t show a menu bar icon. Switching back to **Manage by App** restores your choices.

### Manage by App

1. Select **Manage by App** and click **Choose Apps…**. You can change your choices later under **Manage Apps…**.
2. Turn on the switch next to an app to turn off its Live Activity. New apps show alerts by default. On your first change, allow access to `com.apple.universalaccess.plist`.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/screenshots/en/apps-dark.png">
    <img src="./assets/screenshots/en/apps-light.png" alt="Example per-app settings with Live Activities hidden for Shortcuts and shown for Terminal" width="380" align="middle">
  </picture>
</p>

To hide the menu bar icon that macOS displays instead, enable **Auto-Hide Menu Bar Icon** and allow access to Control Center settings. This feature requires QuietAX to run in the background. You can also enable **Launch at Login**.

- The icon may briefly appear when your Mac wakes or you unlock it.
- Switching to **Hide All** or turning off the main switch stops background monitoring and removes the login item.

### Restore and Troubleshoot

- Turn off the main switch to undo QuietAX’s changes (do this before uninstalling). Turning it back on resumes your last choice.
- If an alert remains, click the question mark to identify it, restart the menu bar, or copy diagnostics (no app lists or paths are included).
- Use the QuietAX menu to check for updates and **Settings…** (`⌘,`) to change language. For Homebrew updates, disable automatic checks and run `brew upgrade --cask maxchang3/tap/quietax`.

## How It Works

Hide All adds `com.apple.accessibility.AXVisualSupportAgent` to the menu bar’s `MenuBarDeniedLiveActivityBundleIDs`. macOS filters the Live Activity without QuietAX tracking new apps. This preference is undocumented and may change in a macOS update.

Manage by App uses `_AXAPIUsageSetLiveActivityHiddenForClient` and independently verifies the selected apps’ settings. Optional icon auto-hide observes wake, unlock, and status item recreation to toggle `isAllowed` in Control Center’s `trackedApplications`.

## Development

Requires macOS 27.3+, Xcode, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
xcodegen generate
xcodebuild test -project QuietAX.xcodeproj -scheme QuietAX -destination 'platform=macOS'
xcodebuild build -project QuietAX.xcodeproj -scheme QuietAX -configuration Release -destination 'platform=macOS' -derivedDataPath build
```

Sparkle is managed via Swift Package Manager and disabled in Debug builds. Release builds sign the DMG and `appcast.xml` with `SPARKLE_PRIVATE_KEY` (matching `SUPublicEDKey` in `Info.plist`).

## Acknowledgments

- The `trackedApplications` / `isAllowed` mechanism is based on [this Reddit comment](https://www.reddit.com/r/MacOS/s/d8dqqpZtZF) by [u/NotProtonMac](https://www.reddit.com/user/NotProtonMac/) (crediting an earlier finding by [u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/)).
- Menu bar filtering follows [BadgeFold](https://github.com/jmtecera/badgefold) and [Barely](https://github.com/max1874/barely).
