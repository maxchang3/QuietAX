import AppKit
import Darwin
import notify

struct LiveActivityApp: Identifiable, Equatable {
  let id: String
  let name: String
  let isShown: Bool
  let isDetected: Bool
}

final class LiveActivityPreferences {
  private static let originalsKey = "originalActivityVisibility"
  private static let hiddenKey = "APIUsageLiveActivityHiddenClients"
  private let defaults: UserDefaults
  private let read: () throws -> [String: Any]
  private let requestRefresh: () -> Void
  private let setHidden: (String, Bool) throws -> Void
  let grant: PreferencesGrant

  // Only remember clients we actually changed. Never replace the system array.
  var originals: [String: Bool] {
    get { defaults.dictionary(forKey: Self.originalsKey) as? [String: Bool] ?? [:] }
    set {
      if newValue.isEmpty {
        defaults.removeObject(forKey: Self.originalsKey)
      } else {
        defaults.set(newValue, forKey: Self.originalsKey)
      }
    }
  }

  convenience init(defaults: UserDefaults = .standard) {
    let file = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Preferences/com.apple.universalaccess.plist")
    self.init(
      file: file, defaults: defaults, read: Self.readSystemPreferences,
      requestRefresh: {
        notify_post(SystemStatusItemObserver.hiddenClientsChangedNotification)
      },
      setHidden: { id, hidden in
        guard let setter = Self.setter else {
          throw Problem(L("This version of macOS doesn’t support changing Live Activities."))
        }
        // The system setter updates one client and notifies AXVisualSupportAgent.
        _ = setter(id as CFString, hidden)
      })
  }

  private typealias Setter = @convention(c) (CFString, Bool) -> Bool
  private static let setter: Setter? = {
    guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_LAZY),
      let symbol = dlsym(handle, "_AXAPIUsageSetLiveActivityHiddenForClient")
    else { return nil }
    return unsafeBitCast(symbol, to: Setter.self)
  }()

  init(
    file: URL, defaults: UserDefaults, read: @escaping () throws -> [String: Any],
    requestRefresh: @escaping () -> Void = {}, setHidden: @escaping (String, Bool) throws -> Void
  ) {
    self.defaults = defaults
    self.read = read
    self.requestRefresh = requestRefresh
    self.setHidden = setHidden
    grant = PreferencesGrant(url: file, key: "liveActivityFileBookmark", defaults: defaults)
  }

  @MainActor
  func chooseFile() -> URL? {
    let panel = NSOpenPanel()
    panel.directoryURL = grant.url
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.canCreateDirectories = false
    panel.showsHiddenFiles = true
    panel.prompt = L("Allow Access")
    panel.message = L(
      "Select com.apple.universalaccess.plist to let QuietAX manage Live Activity settings."
    )
    return panel.runModal() == .OK ? panel.url : nil
  }

  // A fresh process sees cfprefsd's accepted changes before the plist is flushed.
  // The setter's own process can also see writes that macOS rejected.
  private static func readSystemPreferences() throws -> [String: Any] {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
    process.arguments = ["export", "com.apple.universalaccess", "-"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0, let values = try? unpack(data) as? [String: Any] else {
      throw Problem(L("Could not read the Live Activity setting."))
    }
    return values
  }

  private func hiddenClients(_ values: [String: Any]) throws -> Set<String> {
    guard let raw = values[Self.hiddenKey] else { return [] }
    guard let ids = raw as? [String] else {
      throw Problem(L("Unexpected Live Activity settings format."))
    }
    return Set(ids)
  }

  private static func clientNames(in values: [String: Any]) throws -> [String: String] {
    guard let raw = values["DisplayInUseState"] else { return [:] }
    guard let data = raw as? Data, let state = try? unpack(data) as? [String: Any],
      let clients = state["clients"] as? [[String: Any]]
    else { throw Problem(L("Unexpected Live Activity settings format.")) }
    var names: [String: String] = [:]
    func record(_ client: [String: Any]) throws {
      guard var id = client["identityKey"] as? String else {
        throw Problem(L("Unexpected Live Activity settings format."))
      }
      for prefix in ["bundle:", "path:"] where id.hasPrefix(prefix) {
        id.removeFirst(prefix.count)
        break
      }
      guard !id.isEmpty else { return }
      let name = client["displayName"] as? String ?? ""
      if names[id] == nil || names[id] == "" { names[id] = name }
    }
    for entry in clients {
      guard let client = entry["client"] as? [String: Any] else {
        throw Problem(L("Unexpected Live Activity settings format."))
      }
      try record(client)
    }
    // The source uses the permission. The target can be an unrelated app.
    for usage in state["usage"] as? [[String: Any]] ?? [] {
      if let source = usage["source"] as? [String: Any], source["identityKey"] is String {
        try record(source)
      }
    }
    return names
  }

  func apps(including remembered: Set<String> = []) throws -> [LiveActivityApp] {
    let values = try read()
    let names = try Self.clientNames(in: values)
    let hidden = try hiddenClients(values)
    return Set(names.keys).union(hidden).union(remembered).map { id in
      var name = names[id] ?? ""
      if name.isEmpty { name = Self.displayName(for: id) }
      return LiveActivityApp(
        id: id, name: name, isShown: !hidden.contains(id),
        isDetected: names[id] != nil)
    }.sorted { lhs, rhs in
      if lhs.isDetected != rhs.isDetected { return lhs.isDetected }
      let order = lhs.name.localizedStandardCompare(rhs.name)
      return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
    }
  }

  private static func displayName(for id: String) -> String {
    if id.hasPrefix("/") {
      return URL(fileURLWithPath: id).deletingPathExtension().lastPathComponent
    }
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
      return id
    }
    return url.deletingPathExtension().lastPathComponent
  }

  func hiddenClients() throws -> Set<String> { try hiddenClients(read()) }

  // Persist the inverse before the first setter call so a partial write is recoverable.
  func apply(_ changes: [String: Bool]) throws {
    guard !changes.isEmpty else { return }
    guard grant.isActive else { throw Problem(L("Allow access to Live Activity settings.")) }
    let current = try hiddenClients()
    let edits = changes.filter { current.contains($0.key) != $0.value }
    var saved = originals
    for id in edits.keys where saved[id] == nil { saved[id] = current.contains(id) }
    originals = saved
    do {
      for hidden in [false, true] {
        let ids = Set(edits.filter { $0.value == hidden }.keys)
        if !ids.isEmpty { try write(ids, hidden: hidden) }
      }
    } catch {
      if let persisted = try? hiddenClients() {
        originals = saved.filter { persisted.contains($0.key) != $0.value }
      }
      throw error
    }
    originals = saved.filter { changes[$0.key] != $0.value }
  }

  private func write(_ changes: Set<String>, hidden: Bool) throws {
    for id in changes.sorted() { try setHidden(id, hidden) }
    for delay in [0, 50, 100, 200, 400, 800, 1000] {
      if delay > 0 { Thread.sleep(forTimeInterval: Double(delay) / 1000) }
      let saved = try hiddenClients(read()).intersection(changes)
      if hidden ? saved == changes : saved.isEmpty {
        // The setter can notify the agent before other processes see the change.
        requestRefresh()
        return
      }
    }
    throw Problem(L("Could not verify the Live Activity setting."))
  }

}
