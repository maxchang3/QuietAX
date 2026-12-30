import AppKit

/// The menu bar filters the activity's owner, independently of the clients using AX.
final class MenuBarPreferences {
  static let key = "MenuBarDeniedLiveActivityBundleIDs"
  let grant: PreferencesGrant
  private let domain: CFString
  private let file: URL
  private let user = kCFPreferencesCurrentUser
  private let host = kCFPreferencesAnyHost

  init(
    directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Group Containers/com.apple.MenuBar/Library/Preferences", isDirectory: true),
    defaults: UserDefaults = .standard
  ) {
    grant = PreferencesGrant(url: directory, key: "menuBarPreferencesBookmark", defaults: defaults)
    file = directory.appendingPathComponent("com.apple.MenuBar.plist")
    // The short domain would address the user's ungrouped Preferences directory.
    domain = file.deletingPathExtension().path as CFString
  }

  @MainActor func chooseFolder(hiding: Bool) -> URL? {
    let panel = NSOpenPanel()
    panel.directoryURL = grant.url
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = false
    panel.prompt = L("Allow Access")
    panel.message = L("Select the Preferences folder inside com.apple.MenuBar.")
    if hiding { panel.message += " " + L("The menu bar and Control Center will briefly restart.") }
    return panel.runModal() == .OK ? panel.url : nil
  }

  private func list(_ raw: Any?) throws -> [String]? {
    guard let raw else { return nil }
    guard let ids = raw as? [String], !ids.contains("") else {
      throw Problem(L("Unexpected menu bar settings format."))
    }
    return ids
  }

  // CFPreferences can return nil for both a missing key and a denied read.
  private func disk() throws -> [String]? {
    guard grant.isActive else { throw Problem(L("Allow access to menu bar settings.")) }
    let data: Data
    do {
      data = try Data(contentsOf: file)
    } catch CocoaError.fileReadNoSuchFile {
      _ = try FileManager.default.contentsOfDirectory(atPath: grant.url.path)
      return nil
    }
    guard let values = try unpack(data) as? [String: Any] else {
      throw Problem(L("Unexpected menu bar settings format."))
    }
    return try list(values[Self.key])
  }

  private func live() throws -> [String]? {
    guard CFPreferencesSynchronize(domain, user, host) else {
      throw Problem(L("Allow access to menu bar settings."))
    }
    return try list(CFPreferencesCopyValue(Self.key as CFString, domain, user, host))
  }

  private func read() throws -> [String]? {
    let saved = try disk()
    guard try live() == saved else { throw Problem(L("Menu bar settings changed. Try again.")) }
    return saved
  }

  func isHidden() throws -> Bool {
    try read()?.contains(agentID) == true
  }

  @discardableResult
  func setHidden(_ hidden: Bool) throws -> Bool {
    let before = try read()
    let ids = before ?? []
    guard ids.contains(agentID) != hidden else { return false }
    let updated = hidden ? ids + [agentID] : ids.filter { $0 != agentID }
    let after = updated.isEmpty ? nil : updated
    CFPreferencesSetValue(Self.key as CFString, after as CFArray?, domain, user, host)
    // cfprefsd can acknowledge the change well before the file is updated.
    let deadline = ProcessInfo.processInfo.systemUptime + 10
    repeat {
      let current = try live()
      let saved = try disk()
      if current == after && saved == after { return true }
      guard (current == before || current == after) && (saved == before || saved == after) else {
        throw Problem(L("Menu bar settings changed. Try again."))
      }
      Thread.sleep(forTimeInterval: 0.08)
    } while ProcessInfo.processInfo.systemUptime < deadline
    throw Problem(L("Could not verify menu bar settings."))
  }
}
