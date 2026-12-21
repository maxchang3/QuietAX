import AppKit
import Testing

@MainActor
@Suite("MainMenu")
struct MainMenuTests {
  private final class SpyDelegate: NSObject, NSApplicationDelegate, AppUpdater {
    var canCheckForUpdates = true
    var automaticallyChecksForUpdates = true
    var automaticallyDownloadsUpdates = false
    var allowsAutomaticUpdates: Bool { automaticallyChecksForUpdates }
    var checkCount = 0
    var settingsCount = 0

    func checkForUpdates() { checkCount += 1 }
    @objc func showSettings(_ sender: Any?) { settingsCount += 1 }

    var recheckCount = 0
    var helpCount = 0
    var guideCount = 0

    @objc func recheck(_ sender: Any?) { recheckCount += 1 }
    @objc func showGuide(_ sender: Any?) { guideCount += 1 }
    @objc func openHelp(_ sender: Any?) { helpCount += 1 }
  }

  @Test func installConfiguresStandardMenusAndShortcutsWithoutZoom() throws {
    let app = NSApplication.shared
    let previousMain = app.mainMenu
    let previousServices = app.servicesMenu
    let previousWindows = app.windowsMenu
    let previousHelp = app.helpMenu
    let previousDelegate = app.delegate
    defer {
      app.mainMenu = previousMain
      app.servicesMenu = previousServices
      app.windowsMenu = previousWindows
      app.helpMenu = previousHelp
      app.delegate = previousDelegate
    }

    let spy = SpyDelegate()
    app.delegate = spy
    let menu = MainMenu(updater: spy)
    menu.install(
      in: app, settings: #selector(SpyDelegate.showSettings(_:)),
      recheck: #selector(SpyDelegate.recheck(_:)),
      guide: #selector(SpyDelegate.showGuide(_:)), help: #selector(SpyDelegate.openHelp(_:)))

    let main = try #require(app.mainMenu)
    #expect(main.items.count == 6)

    let application = try #require(main.items[0].submenu)
    let file = try #require(main.items[1].submenu)
    let edit = try #require(main.items[2].submenu)
    let view = try #require(main.items[3].submenu)
    let window = try #require(main.items[4].submenu)
    let help = try #require(main.items[5].submenu)

    #expect(app.servicesMenu != nil)
    #expect(app.windowsMenu === window)
    #expect(app.helpMenu === help)

    let settings = try #require(
      application.items.first { $0.action == #selector(SpyDelegate.showSettings(_:)) })
    #expect(settings.keyEquivalent == "," && settings.keyEquivalentModifierMask == .command)
    #expect(app.sendAction(settings.action!, to: settings.target, from: settings))
    #expect(spy.settingsCount == 1)

    let check = try #require(application.item(withTitle: L("Check for Updates…")))
    let auto = try #require(application.item(withTitle: L("Automatically Check for Updates")))
    let downloads = try #require(
      application.item(withTitle: L("Automatically Download and Install Updates")))
    application.update()
    #expect(check.isEnabled && auto.state == .on)
    #expect(downloads.isEnabled && downloads.state == .off)
    application.performActionForItem(at: application.index(of: check))
    #expect(spy.checkCount == 1)
    spy.canCheckForUpdates = false
    application.performActionForItem(at: application.index(of: downloads))
    application.update()
    #expect(!check.isEnabled && spy.automaticallyDownloadsUpdates && downloads.state == .on)
    application.performActionForItem(at: application.index(of: auto))
    application.update()
    #expect(!spy.automaticallyChecksForUpdates && auto.state == .off && !downloads.isEnabled)
    spy.automaticallyChecksForUpdates = true
    spy.automaticallyDownloadsUpdates = false
    application.update()
    #expect(auto.state == .on && downloads.state == .off && downloads.isEnabled)
    #expect(menu.validateMenuItem(check) == false)

    let hide = try #require(
      application.items.first { $0.action == #selector(NSApplication.hide(_:)) })
    #expect(hide.keyEquivalent == "h" && hide.keyEquivalentModifierMask == .command)

    let hideOthers = try #require(
      application.items.first { $0.action == #selector(NSApplication.hideOtherApplications(_:)) })
    #expect(hideOthers.keyEquivalent == "h")
    #expect(hideOthers.keyEquivalentModifierMask == [.option, .command])

    let quit = try #require(
      application.items.first { $0.action == #selector(NSApplication.terminate(_:)) })
    #expect(quit.keyEquivalent == "q" && quit.keyEquivalentModifierMask == .command)

    let close = try #require(file.items.first { $0.action == #selector(NSWindow.performClose(_:)) })
    #expect(close.keyEquivalent == "w" && close.keyEquivalentModifierMask == .command)

    #expect(
      edit.items.contains { $0.action == NSSelectorFromString("undo:") && $0.keyEquivalent == "z" })
    #expect(
      edit.items.contains { $0.action == NSSelectorFromString("redo:") && $0.keyEquivalent == "Z" })
    #expect(
      edit.items.contains { $0.action == #selector(NSText.cut(_:)) && $0.keyEquivalent == "x" })
    #expect(
      edit.items.contains { $0.action == #selector(NSText.copy(_:)) && $0.keyEquivalent == "c" })
    #expect(
      edit.items.contains { $0.action == #selector(NSText.paste(_:)) && $0.keyEquivalent == "v" })
    #expect(
      edit.items.contains {
        $0.action == #selector(NSText.selectAll(_:)) && $0.keyEquivalent == "a"
      })

    let minimize = try #require(
      window.items.first { $0.action == #selector(NSWindow.performMiniaturize(_:)) })
    #expect(minimize.keyEquivalent == "m" && minimize.keyEquivalentModifierMask == .command)
    #expect(!window.items.contains { $0.action == #selector(NSWindow.performZoom(_:)) })

    let recheck = try #require(view.items.first { $0.action == #selector(SpyDelegate.recheck(_:)) })
    #expect(recheck.keyEquivalent == "r" && recheck.target === spy)
    #expect(app.sendAction(recheck.action!, to: recheck.target, from: recheck))
    #expect(spy.recheckCount == 1)

    let guide = try #require(help.items.first { $0.action == #selector(SpyDelegate.showGuide(_:)) })
    #expect(guide.target === spy && app.sendAction(guide.action!, to: guide.target, from: guide))
    #expect(spy.guideCount == 1 && spy.helpCount == 0)

    let openHelp = try #require(
      help.items.first { $0.action == #selector(SpyDelegate.openHelp(_:)) })
    #expect(openHelp.keyEquivalent == "?" && openHelp.target === spy)
    #expect(app.sendAction(openHelp.action!, to: openHelp.target, from: openHelp))
    #expect(spy.helpCount == 1)
  }
}
