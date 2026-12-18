<div align="center">
  <img src="./assets/banner.svg" alt="QuietAX banner" width="50%">
  <h1>QuietAX</h1>
  <p>Automatically hide the "System & App Protection Override" (<code>AXVisualSupportAgent</code>) icon from the macOS menu bar.</p>
  <p>
    English · <a href="README.zh-CN.md">简体中文</a> · <a href="README.ja.md">日本語</a>
  </p>
</div>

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

1. Try **Hide Once**.
2. If it remains visible, click **Icon still visible?** → **Restart Menu Bar**. This restarts `MenuBarAgent` for your account (icons will briefly disappear). Once they return, try **Hide Once** again.

**Diagnostics:** Choose **Icon still visible? → Copy Diagnostics** to copy settings and the last operation to your clipboard (excludes app lists and file paths). Visibility is checked only on copy and reports `unknown` if existing permissions can't verify it.

*Note: QuietAX never restarts the menu bar automatically, and restarting it won't hide the blue Live Activity.*

## Usage

- **Background Mode & Restore:** Once auto-hide is enabled, closing the window moves QuietAX to the background; double-click **QuietAX.app** again to reopen it. Turning off the main toggle immediately restores the menu bar icon.
- **Relationship with Live Activities:** QuietAX only hides the menu bar icon and does not touch Live Activities (the blue pill). macOS only displays the menu bar icon once a Live Activity is disabled or ends. If you also want to hide the blue pill, disable Live Activities for trusted apps as needed in System Settings.

To globally disable Live Activities for `AXVisualSupportAgent`, run:

```bash
defaults write com.apple.liveactivitiesd AppAuthorizationRecords -dict-add com.apple.accessibility.AXVisualSupportAgent -int 0
```

> **Note:** This disables `AXVisualSupportAgent` Live Activities for **all** apps (including untrusted ones) and may require logging out or restarting to take effect.

## Updates

QuietAX checks for updates daily by default. Click **Check for Updates…** at the bottom of the window to check manually, or open the gear menu (**Update Settings**) to turn off automatic checks or enable **Automatically Download and Install Updates** (off by default).

The Homebrew cask is marked as self-updating (`auto_updates true`), so `brew upgrade` skips it by default. If you prefer managing updates with Homebrew, turn off automatic checks and run `brew upgrade --cask maxchang3/tap/quietax`.

## How It Works

macOS displays the "System & App Protection Override" menu bar icon via the system agent `com.apple.accessibility.AXVisualSupportAgent`. QuietAX reads and writes the following preferences via `CFPreferences` to hide and restore the icon automatically:

### 1. Hiding & Restoring the Menu Bar Icon

- **Agent preferences** — QuietAX sets `NSStatusItem VisibleCC Item-0` to `false` in `CurrentHost`. When the agent recreates the icon, it writes `true` to the same key in `AnyHost`. QuietAX resets that signal to `false` when hiding and leaves a missing key absent. Turning off auto-hide removes the current host override and the `false` marker in `AnyHost`.
- **Control Center Configuration**: Reads and writes `trackedApplications` in `~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist`.
  - **Hiding:** Whenever `AXVisualSupportAgent` recreates its status item, macOS displays the icon again even if `isAllowed` is already `false`. Therefore, **QuietAX must wait until the icon appears and perform a `true → false` transition on `isAllowed`** for hiding to take effect.
  - **Restoring:** When the hide toggle is turned off, setting `isAllowed` back to `true` immediately brings the icon back.

### 2. Auto-Hiding After Unlock & Icon Re-Creation

- **Lock and wake** — On lock, QuietAX sets `isAllowed` to `true` in advance. After unlock, it checks for up to 1.5 seconds for `AnyHost` to become `true` and the lock screen to disappear before writing `false` to the allowlist. It also checks when the Mac or display wakes or the session becomes active. A locked session waits for unlock.
- **While in use** — Darwin notifications, FSEvents for the agent's preferences, and launches of `MenuBarAgent` or `AXVisualSupportAgent` trigger checks. Each new `true` signal can trigger a hide without a cooldown. The preference signals recreation but cannot confirm what is visible on screen.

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

- **Sparkle:** Xcode resolves Sparkle automatically through Swift Package Manager. Debug builds do not start the updater.
- **Release signing:** The release workflow signs the DMG and `appcast.xml` with the `SPARKLE_PRIVATE_KEY` GitHub Actions secret (its public key must match `SUPublicEDKey` in `Info.plist`).

## Acknowledgments

- The `trackedApplications` / `isAllowed` mechanism comes from [this Reddit comment](https://www.reddit.com/r/MacOS/s/d8dqqpZtZF) by [u/NotProtonMac](https://www.reddit.com/user/NotProtonMac/) (which also credits an earlier finding by [u/JBMLHHT](https://www.reddit.com/user/JBMLHHT/)).