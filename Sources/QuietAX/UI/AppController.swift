import AppKit
import Sparkle
import SwiftUI

@MainActor
final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
  let model: PanelModel
  var window: NSWindow!
  private var updates: SPUStandardUpdaterController?

  init(model: PanelModel) {
    self.model = model
    super.init()
  }

  func applicationDidFinishLaunching(_ note: Notification) {
    let launchedAtLogin = LaunchSource.launchedAtLogin
    #if !DEBUG
      if !model.installNeedsMove {
        updates = SPUStandardUpdaterController(
          startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
      }
    #endif
    let host = NSHostingController(rootView: Panel(model: model, updater: updates?.updater))
    host.sizingOptions = [.preferredContentSize, .minSize, .maxSize, .intrinsicContentSize]
    window = NSWindow(contentViewController: host)
    window.title = "QuietAX"
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.collectionBehavior = [.fullScreenNone, .fullScreenDisallowsTiling]
    window.tabbingMode = .disallowed
    window.isMovableByWindowBackground = true
    window.isReleasedWhenClosed = false
    window.delegate = self
    if !window.setFrameUsingName("QuietAXWindow") { window.center() }
    window.setFrameAutosaveName("QuietAXWindow")
    if !launchedAtLogin { show() }
    model.start(.check)
  }

  @objc private func recheck(_ sender: Any?) {
    guard !model.installNeedsMove else { return }
    model.start(.check)
  }

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if menuItem.action == #selector(recheck(_:)) {
      return !model.installNeedsMove && !model.busy
    }
    return true
  }

  @objc private func openHelp(_ sender: Any?) {
    let page: String
    switch Bundle.main.preferredLocalizations.first {
    case "ja": page = "README.ja.md"
    case "zh-Hans", "zh-Hant": page = "README.zh-CN.md"
    default: page = "README.md"
    }
    if let url = URL(string: "https://github.com/maxchang3/QuietAX/blob/main/\(page)") {
      NSWorkspace.shared.open(url)
    }
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    model.refreshLoginItem()
  }

  func show() {
    if NSApp.activationPolicy() != .regular {
      NSApp.setActivationPolicy(.regular)
    }
    if NSApp.mainMenu == nil {
      MainMenu.install(in: NSApp, recheck: #selector(recheck(_:)), help: #selector(openHelp(_:)))
    }
    NSApp.unhide(nil)
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show()
    return false
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if model.monitoring { return true }
    NSApp.terminate(nil)
    return false
  }

  func windowWillClose(_ notification: Notification) {
    if NSApp.activationPolicy() != .accessory {
      NSApp.setActivationPolicy(.accessory)
    }
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    model.prepareToQuit() ? .terminateLater : .terminateNow
  }
}
