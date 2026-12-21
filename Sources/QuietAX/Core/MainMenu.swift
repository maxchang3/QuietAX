import AppKit

@MainActor
protocol AppUpdater: AnyObject {
  var canCheckForUpdates: Bool { get }
  var automaticallyChecksForUpdates: Bool { get set }
  var automaticallyDownloadsUpdates: Bool { get set }
  var allowsAutomaticUpdates: Bool { get }
  func checkForUpdates()
}

@MainActor
final class MainMenu: NSObject, NSMenuItemValidation {
  private let updater: AppUpdater?

  init(updater: AppUpdater?) {
    self.updater = updater
  }

  func install(
    in app: NSApplication, settings: Selector, recheck: Selector, guide: Selector, help: Selector
  ) {
    let main = NSMenu()
    func submenu(_ title: String) -> NSMenu {
      let menu = NSMenu(title: title)
      main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
      return menu
    }

    let application = submenu("QuietAX")
    application.addItem(
      withTitle: L("About QuietAX"),
      action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
      keyEquivalent: "")
    application.addItem(.separator())
    application.addItem(withTitle: L("Settings…"), action: settings, keyEquivalent: ",").target =
      app.delegate
    application.addItem(.separator())
    if updater != nil {
      application.addItem(
        withTitle: L("Check for Updates…"), action: #selector(checkForUpdates), keyEquivalent: ""
      ).target = self
      application.addItem(
        withTitle: L("Automatically Check for Updates"), action: #selector(toggleAutomaticChecks),
        keyEquivalent: ""
      ).target = self
      application.addItem(
        withTitle: L("Automatically Download and Install Updates"),
        action: #selector(toggleAutomaticDownloads), keyEquivalent: ""
      ).target = self
      application.addItem(.separator())
    }

    let services = NSMenu(title: L("Services"))
    let servicesItem = application.addItem(
      withTitle: services.title, action: nil, keyEquivalent: "")
    servicesItem.submenu = services
    application.addItem(.separator())
    application.addItem(
      withTitle: L("Hide QuietAX"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    application.addItem(
      withTitle: L("Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)),
      keyEquivalent: "h"
    ).keyEquivalentModifierMask = [.option, .command]
    application.addItem(
      withTitle: L("Show All"), action: #selector(NSApplication.unhideAllApplications(_:)),
      keyEquivalent: "")
    application.addItem(.separator())
    application.addItem(
      withTitle: L("Quit QuietAX"), action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")

    submenu(L("File")).addItem(
      withTitle: L("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

    let edit = submenu(L("Edit"))
    edit.addItem(withTitle: L("Undo"), action: NSSelectorFromString("undo:"), keyEquivalent: "z")
    edit.addItem(withTitle: L("Redo"), action: NSSelectorFromString("redo:"), keyEquivalent: "Z")
    edit.addItem(.separator())
    edit.addItem(withTitle: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(
      withTitle: L("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

    submenu(L("View")).addItem(
      withTitle: L("Recheck"), action: recheck, keyEquivalent: "r"
    ).target = app.delegate

    let window = submenu(L("Window"))
    window.addItem(
      withTitle: L("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)),
      keyEquivalent: "m")
    window.addItem(.separator())
    window.addItem(
      withTitle: L("Bring All to Front"), action: #selector(NSApplication.arrangeInFront(_:)),
      keyEquivalent: "")

    let helpMenu = submenu(L("Help"))
    helpMenu.addItem(withTitle: L("Menu Bar Guide"), action: guide, keyEquivalent: "").target =
      app.delegate
    helpMenu.addItem(withTitle: L("QuietAX Help"), action: help, keyEquivalent: "?").target =
      app.delegate

    app.mainMenu = main
    app.servicesMenu = services
    app.windowsMenu = window
    app.helpMenu = helpMenu
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    guard let updater else { return false }
    switch item.action {
    case #selector(checkForUpdates):
      return updater.canCheckForUpdates
    case #selector(toggleAutomaticChecks):
      item.state = updater.automaticallyChecksForUpdates ? .on : .off
      return true
    case #selector(toggleAutomaticDownloads):
      item.state = updater.automaticallyDownloadsUpdates ? .on : .off
      return updater.allowsAutomaticUpdates
    default:
      return false
    }
  }

  @objc private func checkForUpdates(_ sender: NSMenuItem) {
    guard let updater, updater.canCheckForUpdates else { return }
    updater.checkForUpdates()
  }

  @objc private func toggleAutomaticChecks(_ sender: NSMenuItem) {
    updater?.automaticallyChecksForUpdates.toggle()
  }

  @objc private func toggleAutomaticDownloads(_ sender: NSMenuItem) {
    guard let updater, updater.allowsAutomaticUpdates else { return }
    updater.automaticallyDownloadsUpdates.toggle()
  }
}
