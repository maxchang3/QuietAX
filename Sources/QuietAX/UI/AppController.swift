import AppKit
import Combine
import Sparkle
import SwiftUI

extension SPUUpdater: AppUpdater {}

@MainActor
final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
  let model: PanelModel
  var window: NSWindow!
  private var updates: SPUStandardUpdaterController?
  private lazy var menu = MainMenu(updater: updates?.updater)
  private var languageObservation: AnyCancellable?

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
    model.launch(atLogin: launchedAtLogin)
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
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(screenUnlocked), name: .init("com.apple.screenIsUnlocked"),
      object: nil, suspensionBehavior: .deliverImmediately)
    languageObservation = model.$language.dropFirst().sink { [weak self] _ in
      self?.installMenu()
    }
    if !launchedAtLogin { show() }
  }

  @objc private func screenUnlocked(_ note: Notification) {
    model.screenUnlocked()
  }

  @objc private func recheck(_ sender: Any?) {
    guard !model.installNeedsMove, !model.showingGuide else { return }
    model.start(.check)
  }

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if menuItem.action == #selector(showSettings(_:)) {
      return window.attachedSheet == nil
    }
    if menuItem.action == #selector(showGuide(_:)) {
      return !model.installNeedsMove && !model.showingGuide && window.attachedSheet == nil
    }
    if menuItem.action == #selector(recheck(_:)) {
      return !model.installNeedsMove && !model.showingGuide && !model.busy
    }
    return true
  }

  @objc private func showSettings(_ sender: Any?) {
    show()
    model.showingSettings = true
  }

  @objc private func showGuide(_ sender: Any?) {
    model.showGuide()
    show()
  }

  @objc private func openHelp(_ sender: Any?) {
    let page = model.language.helpPage
    if let url = URL(string: "https://github.com/maxchang3/QuietAX/blob/main/\(page)") {
      NSWorkspace.shared.open(url)
    }
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    model.refreshLoginItem()
    model.reloadActivityApps()
  }

  private func installMenu() {
    menu.install(
      in: NSApp, settings: #selector(showSettings(_:)), recheck: #selector(recheck(_:)),
      guide: #selector(showGuide(_:)), help: #selector(openHelp(_:)))
  }

  func show() {
    if NSApp.activationPolicy() != .regular {
      NSApp.setActivationPolicy(.regular)
    }
    if NSApp.mainMenu == nil { installMenu() }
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
