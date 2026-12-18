import AppKit
import Sparkle
import SwiftUI

final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate {
  let model: PanelModel
  var window: NSWindow!
  private var updates: SPUStandardUpdaterController?

  init(model: PanelModel) {
    self.model = model
    super.init()
  }

  func applicationDidFinishLaunching(_ note: Notification) {
    setupMenu()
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
    window.styleMask = [.titled, .closable]
    window.isMovableByWindowBackground = true
    window.isReleasedWhenClosed = false
    window.delegate = self
    if !window.setFrameUsingName("QuietAXWindow") { window.center() }
    window.setFrameAutosaveName("QuietAXWindow")
    if !launchedAtLogin { show() }
    model.start(.check)
  }

  private func setupMenu() {
    let main = NSMenu()
    let appItem = NSMenuItem()
    let appMenu = NSMenu()
    appMenu.addItem(
      withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    appMenu.addItem(
      withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appItem.submenu = appMenu
    main.addItem(appItem)
    NSApp.mainMenu = main
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    model.refreshLoginItem()
  }

  func show() {
    NSApp.unhide(nil)
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show()
    return true
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if model.monitoring { NSApp.hide(nil) } else { NSApp.terminate(nil) }
    return false
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    model.prepareToQuit() ? .terminateLater : .terminateNow
  }
}
