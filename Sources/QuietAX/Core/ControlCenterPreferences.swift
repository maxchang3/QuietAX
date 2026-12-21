import AppKit
import Darwin

enum AccessState: Equatable {
  case granted, denied, missing, unavailable
}

final class ControlCenterPreferences {
  let directory: URL
  var domain: String { directory.appendingPathComponent("group.com.apple.controlcenter").path }
  private let grant: PreferencesGrant
  var hasFolderGrant: Bool { grant.isActive }

  init(
    directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Group Containers/group.com.apple.controlcenter/Library/Preferences",
      isDirectory: true),
    defaults: UserDefaults = .standard
  ) {
    self.directory = directory.standardizedFileURL
    grant = PreferencesGrant(
      url: directory, key: "controlCenterPreferencesBookmark", defaults: defaults)
  }

  @MainActor
  func chooseFolder() -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = false
    panel.allowsMultipleSelection = false
    panel.directoryURL = directory
    panel.message = L("Select the Preferences folder inside group.com.apple.controlcenter.")
    panel.prompt = L("Allow Access")
    return panel.runModal() == .OK ? panel.url : nil
  }

  func authorize(_ url: URL) throws {
    try grant.authorize(url)
  }

  func probeAccess() -> AccessState {
    let fd = open(domain + ".plist", O_RDONLY | O_CLOEXEC | O_NONBLOCK)
    if fd >= 0 {
      close(fd)
      return .granted
    }
    switch errno {
    case EPERM, EACCES: return .denied
    case ENOENT: return .missing
    default: return .unavailable
    }
  }
}

final class PreferencesGrant {
  let url: URL
  private let bookmarkKey: String
  private let defaults: UserDefaults
  private var scopedURL: URL?
  var isActive: Bool { scopedURL != nil }

  init(url: URL, key: String, defaults: UserDefaults) {
    self.url = url.standardizedFileURL
    self.bookmarkKey = key
    self.defaults = defaults
    if let data = defaults.data(forKey: bookmarkKey) {
      do {
        try activate(data)
      } catch {
        defaults.removeObject(forKey: bookmarkKey)
      }
    }
  }

  deinit { scopedURL?.stopAccessingSecurityScopedResource() }

  func authorize(_ url: URL) throws {
    guard matches(url) else {
      throw Problem(L("Choose the requested settings file or folder."))
    }
    try activate(bookmark(for: url))
  }

  private func matches(_ url: URL) -> Bool {
    url.isFileURL && url.standardizedFileURL.path == self.url.path
  }

  private func bookmark(for url: URL) throws -> Data {
    try url.bookmarkData(
      options: .withSecurityScope, includingResourceValuesForKeys: nil,
      relativeTo: nil)
  }

  private func activate(_ data: Data) throws {
    var stale = false
    let url = try URL(
      resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
      relativeTo: nil, bookmarkDataIsStale: &stale)
    guard matches(url), url.startAccessingSecurityScopedResource() else {
      throw Problem(L("Could not save access to the settings."))
    }
    do {
      let current = stale ? try bookmark(for: url) : data
      if defaults.data(forKey: bookmarkKey) != current {
        defaults.set(current, forKey: bookmarkKey)
      }
      scopedURL?.stopAccessingSecurityScopedResource()
      scopedURL = url
    } catch {
      url.stopAccessingSecurityScopedResource()
      throw error
    }
  }
}
