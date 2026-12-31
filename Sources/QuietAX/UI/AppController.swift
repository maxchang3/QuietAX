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
  private var operationObservation: AnyCancellable?
  private var modeObservation: AnyCancellable?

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
    if launchedAtLogin && !model.shouldLaunchAtLogin {
      NSApp.terminate(nil)
      return
    }
    model.launch()
    let host = NSHostingController(rootView: Panel(model: model))
    host.sizingOptions = [.preferredContentSize]
    window = NSWindow(contentViewController: host)
    window.title = "QuietAX"
    window.toolbarStyle = .unifiedCompact
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.collectionBehavior = [.fullScreenNone, .fullScreenDisallowsTiling]
    window.tabbingMode = .disallowed
    window.isMovableByWindowBackground = true
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.restorePanelPosition(usingName: "QuietAXWindow")
    languageObservation = model.$language.dropFirst().sink { [weak self] _ in
      self?.installMenu()
    }
    modeObservation = model.$pending.filter { $0 == .all }.receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self, model.state.mode == .apps, model.pending == .all else { return }
        confirmHideAll()
      }
    operationObservation = model.$busy.dropFirst().filter { !$0 }.receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self, !self.window.isVisible, !self.window.isMiniaturized,
          !self.model.monitoring, self.model.error != nil
        else { return }
        self.show()
      }
    if !launchedAtLogin { show() }
  }

  private func confirmHideAll() {
    let alert = NSAlert()
    alert.alertStyle = .informational
    alert.messageText = L("Switch to Hide All?")
    if model.conflicts.isEmpty {
      alert.informativeText =
        model.launchAtLogin
        ? L(
          "Alerts for new and untrusted apps will also be hidden. Your app choices will be saved and Launch at Login will turn off."
        )
        : L(
          "Alerts for new and untrusted apps will also be hidden. Your app choices will be saved.")
      alert.addButton(
        withTitle: model.settings.menu.grant.isActive ? L("Hide All") : L("Allow & Hide…"))
    } else {
      alert.informativeText = L(
        "Temporarily turn Live Activities back on to avoid the menu bar icon? Your settings will be restored when you turn off hiding."
      )
      alert.addButton(withTitle: L("Restore & Hide…"))
    }
    alert.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
    // An automatic icon hide can start while this sheet is open.
    let availability = model.$busy.map { !$0 }.assign(to: \.isEnabled, on: alert.buttons[0])
    alert.beginSheetModal(for: window) { [weak self] response in
      availability.cancel()
      guard let self else { return }
      if response == .alertFirstButtonReturn {
        model.confirm()
      } else {
        model.cancel()
      }
    }
  }

  @objc private func recheck(_ sender: Any?) {
    guard !model.installNeedsMove, window.attachedSheet == nil else { return }
    model.recheck()
  }

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if menuItem.action == #selector(showSettings(_:)) {
      return window.attachedSheet == nil
    }
    if menuItem.action == #selector(showGuide(_:)) {
      return !model.installNeedsMove && window.attachedSheet == nil
    }
    if menuItem.action == #selector(recheck(_:)) {
      return !model.installNeedsMove && window.attachedSheet == nil && !model.busy
    }
    return true
  }

  @objc private func showSettings(_ sender: Any?) {
    show()
    model.showingSettings = true
  }

  @objc private func showGuide(_ sender: Any?) {
    model.showingHelp = true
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
