# QuietAX

English | [简体中文](README.zh-CN.md) | [日本語](README.ja.md)

Hide the "System & App Protection Override" (`AXVisualSupportAgent`) icon from the macOS menu bar.

> **This indicator was introduced in macOS 27.3.** Hopefully Apple adds a system-level toggle to turn this off soon—the current design is just plain dumb.
>
> **TL;DR:** This isn't a perfect solution, just the best workaround found so far. It puts the icon into a hideable state and hides it the moment the system resurfaces it after unlock or re-creation—though you may still catch a brief flash on occasion.

## Installation & Permissions

Install with Homebrew:

```bash
brew install --cask maxchang3/tap/quietax
```

Or download the DMG from [GitHub Releases](https://github.com/maxchang3/QuietAX/releases), drag **QuietAX** into your **Applications** folder, and open it from there (do not run it directly from the DMG or the Downloads folder, or permissions and Login Items will not persist).

On first launch, trust the app using any of the following methods:
   - Right-click **QuietAX.app** in Finder → **Open** → **Open**
   - Go to **System Settings → Privacy & Security** and click **Open Anyway**
   - Run in Terminal: `xattr -dr com.apple.quarantine /Applications/QuietAX.app`

If QuietAX asks for access to Control Center settings, click **Choose Folder…**, then click **Allow Access** in the window that opens.

## What if the icon stays visible?

If the standalone menu bar icon stays visible, try **Hide Once**. If that doesn't work, click **Icon still visible?** to the right of **Launch at Login** and confirm **Restart Menu Bar**. QuietAX will request a restart of `MenuBarAgent` for your account. All menu bar icons may briefly disappear. Once they return, try **Hide Once** again.

For troubleshooting, choose **Icon still visible? → Copy Diagnostics**. The report includes settings and the last operation. It stays on this Mac’s clipboard and omits app lists and file paths. QuietAX checks the icon only when you copy diagnostics. If it can’t verify visibility with existing permissions, the report says `unknown`.

QuietAX never restarts the menu bar automatically. Restarting it won't hide the blue Live Activity.

## Usage

- **Background Mode & Restore:** Once auto-hide is enabled, closing the window moves QuietAX to the background; double-click **QuietAX.app** again to reopen it. Turning off the main toggle immediately restores the menu bar icon.
- **Relationship with Live Activities:** QuietAX only hides the menu bar icon and does not touch Live Activities (the blue pill). macOS only displays the menu bar icon once a Live Activity is disabled or ends. If you also want to hide the blue pill, disable Live Activities for trusted apps as needed in System Settings.

To globally disable Live Activities for `AXVisualSupportAgent`, run:

```bash
defaults write com.apple.liveactivitiesd AppAuthorizationRecords -dict-add com.apple.accessibility.AXVisualSupportAgent -int 0
```

> **Note:** This disables `AXVisualSupportAgent` Live Activities for **all** apps (including untrusted ones) and may require logging out or restarting to take effect.

## How It Works

macOS displays the "System & App Protection Override" menu bar icon via the system agent `com.apple.accessibility.AXVisualSupportAgent`. QuietAX reads and writes the following preferences via `CFPreferences` to hide and restore the icon automatically:

### 1. Hiding & Restoring the Menu Bar Icon

- **Agent Preferences:** Under the `currentHost` domain, sets `NSStatusItem VisibleCC Item-0` for `com.apple.accessibility.AXVisualSupportAgent` to `false` to hide the icon, and removes this override when restoring.
- **Control Center Configuration**: Reads and writes `trackedApplications` in `~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist`.
  - **Hiding:** Whenever `AXVisualSupportAgent` recreates its status item, macOS displays the icon again even if `isAllowed` is already `false`. Therefore, **QuietAX must wait until the icon appears and perform a `true → false` transition on `isAllowed`** for hiding to take effect.
  - **Restoring:** When the hide toggle is turned off, setting `isAllowed` back to `true` immediately brings the icon back.

### 2. Auto-Hiding After Unlock & Icon Re-Creation

- **Lock & Unlock Coordination:** Pairs listeners for screen lock (`com.apple.screenIsLocked` / system sleep) and unlock (`com.apple.screenIsUnlocked`) notifications. On lock, `isAllowed` is pre-set to `true`; after unlock, QuietAX polls read-only for up to 1.5 seconds until the lock screen is dismissed and `AXVisualSupportAgent` recreates its status item record, then performs a single write of `false` to hide it (falling back to a `true → false` transition if not pre-set).
- **Non-Lock Triggers:** Combines Darwin notifications and `FSEvents` to monitor changes to `~/Library/Preferences/com.apple.accessibility.AXVisualSupportAgent.plist`, covering cases such as a Live Activity ending (switching back to the menu bar icon ~60 seconds after closing a protected app), toggling Live Activities in System Settings, and delayed icon creation after boot.
- With auto-hide on, QuietAX checks for the icon again when `MenuBarAgent` or `AXVisualSupportAgent` starts.

> **Known Limitation:** Because the write must happen after the icon is recreated rather than intercepting it before rendering, the icon will still **appear briefly before disappearing** under certain conditions.

## Development & Build

Requirements: macOS 27.3+, Xcode, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
# Generate the Xcode project from project.yml
xcodegen generate

# Run unit tests
xcodebuild test -project QuietAX.xcodeproj -scheme QuietAX -destination 'platform=macOS'

# Build the Release app (ad-hoc signed; output at build/Build/Products/Release/QuietAX.app)
xcodebuild build \
  -project QuietAX.xcodeproj \
  -scheme QuietAX \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath build
```

## Acknowledgments

- The `trackedApplications` / `isAllowed` mechanism comes from [this Reddit comment](https://www.reddit.com/r/MacOS/s/d8dqqpZtZF) by [u/NotProtonMac](https://www.reddit.com/user/NotProtonMac/) (which also credits an earlier finding by [u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/)).