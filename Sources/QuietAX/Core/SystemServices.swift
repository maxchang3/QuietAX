import AppKit
import CoreFoundation
import CoreGraphics
import CoreServices
import Foundation

enum AppLanguage: String {
  case system
  case english = "en"
  case simplifiedChinese = "zh-Hans"
  case traditionalChinese = "zh-Hant"
  case japanese = "ja"

  private static let preferenceKey = "appLanguage"

  static func selected(in defaults: UserDefaults = .standard) -> Self {
    Self(rawValue: defaults.string(forKey: preferenceKey) ?? "") ?? .system
  }

  func save(in defaults: UserDefaults) {
    if self == .system {
      defaults.removeObject(forKey: Self.preferenceKey)
    } else {
      defaults.set(rawValue, forKey: Self.preferenceKey)
    }
  }

  var identifier: String {
    self == .system ? Bundle.main.preferredLocalizations.first ?? "en" : rawValue
  }

  var helpPage: String {
    switch identifier {
    case "ja": "README.ja.md"
    case "zh-Hans", "zh-Hant": "README.zh-CN.md"
    default: "README.md"
    }
  }
}

// swift-format-ignore: AlwaysUseLowerCamelCase
func L(_ key: String) -> String {
  let language = Locale.Language(identifier: AppLanguage.selected().identifier)
  return Bundle.main.localizedString(forKey: key, value: nil, table: nil, localizations: [language])
}

protocol LoginItemControlling: AnyObject {
  var isEnabled: Bool { get }
  func setEnabled(_ enabled: Bool) throws
}

final class LaunchAgentLoginItem: LoginItemControlling {
  let label: String
  let executablePath: String?
  let directory: URL

  init(
    label: String = Bundle.main.bundleIdentifier ?? "me.maxchang.quietax",
    executablePath: String? = Bundle.main.executablePath,
    directory: URL = LaunchAgentLoginItem.defaultDirectory()
  ) {
    self.label = label
    self.executablePath = executablePath
    self.directory = directory
  }

  var plistURL: URL {
    directory.appendingPathComponent("\(label).plist", isDirectory: false)
  }

  var isEnabled: Bool {
    FileManager.default.fileExists(atPath: plistURL.path)
  }

  func setEnabled(_ enabled: Bool) throws {
    let fm = FileManager.default
    if enabled {
      guard let executablePath, !executablePath.isEmpty else {
        throw Problem(L("Cannot locate the QuietAX executable."))
      }
      try fm.createDirectory(at: directory, withIntermediateDirectories: true)
      let plist: [String: Any] = [
        "Label": label,
        "ProgramArguments": [executablePath, LaunchSource.loginArgument],
        "RunAtLoad": true,
        "LimitLoadToSessionType": "Aqua",
        "AssociatedBundleIdentifiers": label,
        "ProcessType": "Interactive",
      ]
      let data = try PropertyListSerialization.data(
        fromPropertyList: plist, format: .xml, options: 0)
      try data.write(to: plistURL, options: [.atomic])
    } else if fm.fileExists(atPath: plistURL.path) {
      try fm.removeItem(at: plistURL)
    }
  }

  private static func defaultDirectory() -> URL {
    let library =
      (try? FileManager.default.url(
        for: .libraryDirectory, in: .userDomainMask, appropriateFor: nil, create: false))
      ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
      .appendingPathComponent("Library", isDirectory: true)
    return library.appendingPathComponent("LaunchAgents", isDirectory: true)
  }
}

enum LaunchSource {
  static let loginArgument = "--launched-at-login"

  static var launchedAtLogin: Bool {
    if CommandLine.arguments.contains(loginArgument) { return true }
    let event = NSAppleEventManager.shared().currentAppleEvent
    return event?.eventID == kAEOpenApplication
      && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        == keyAELaunchedAsLogInItem
  }
}

enum Installation {
  static var requiresMove: Bool {
    needsMove(path: Bundle.main.bundlePath, quarantined: isQuarantined(Bundle.main.bundleURL))
  }

  static func needsMove(path: String, quarantined: Bool) -> Bool {
    if path.contains("/AppTranslocation/") { return true }
    let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
    let homeApps = NSHomeDirectory() + "/Applications/"
    let inApplications =
      standardized.hasPrefix("/Applications/") || standardized.hasPrefix(homeApps)
    return !inApplications && quarantined
  }

  private static func isQuarantined(_ url: URL) -> Bool {
    getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0
  }
}

enum MenuBar {
  static let bundleID = "com.apple.MenuBarAgent"

  static func isReady() -> Bool {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
      .contains(where: \.isFinishedLaunching)
  }

  static func restart() throws {
    // Control Center shares the connection used for the volume/brightness overlays.
    // Refresh only the current user's system instances, never a name match.
    for (id, name) in [(bundleID, "MenuBarAgent"), ("com.apple.controlcenter", "ControlCenter")] {
      let path = "/System/Library/CoreServices/\(name).app/Contents/MacOS/\(name)"
      let matches = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        .filter { !$0.isTerminated && $0.executableURL?.path == path }
      var info = proc_bsdinfo()
      let size = Int32(MemoryLayout<proc_bsdinfo>.size)
      guard matches.count == 1, let pid = matches.first?.processIdentifier, pid > 1,
        proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid(),
        kill(pid, SIGTERM) == 0
      else { throw Problem(L("Could not restart the menu bar.")) }
    }
  }
}

enum LockScreen {
  static func isVisible() -> Bool {
    guard
      let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
        as? [[String: Any]]
    else { return false }
    for w in list {
      guard let layer = w[kCGWindowLayer as String] as? Int, layer >= 1000,
        let owner = w[kCGWindowOwnerName as String] as? String
      else { continue }
      if owner == "loginwindow" || owner == "ScreenSaverEngine" || owner == "LockScreen" {
        return true
      }
    }
    return false
  }
}

enum StatusItemEvent: String {
  case agentLaunched
  case menuBarLaunched
  case preferencesChanged
  case hiddenClientsChanged
  case eventTapAdded
}

protocol StatusItemObserving: AnyObject {
  func start(handler: @escaping (StatusItemEvent) -> Void)
  func stop()
}

final class SystemStatusItemObserver: StatusItemObserving {
  static let hiddenClientsChangedNotification =
    "com.apple.accessibility.api-usage.live-activity-hidden-clients.changed"
  static let eventTapAddedNotification = "com.apple.coregraphics.eventTapAdded"

  private let fileObserver: PreferencesFileObserver
  private var handler: ((StatusItemEvent) -> Void)?
  private var observingDarwin = false
  private var applicationsObservation: NSKeyValueObservation?

  init(
    preferencesDirectory: String = NSHomeDirectory() + "/Library/Preferences",
    targetFileName: String = agentID + ".plist"
  ) {
    fileObserver = PreferencesFileObserver(
      file: URL(fileURLWithPath: preferencesDirectory, isDirectory: true)
        .appendingPathComponent(targetFileName))
  }

  deinit {
    stop()
  }

  func start(handler: @escaping (StatusItemEvent) -> Void) {
    stop()
    self.handler = handler
    // Both agents are LSUIElement apps, excluded from didLaunchApplicationNotification.
    // A bundle lookup during an unrelated removal can briefly return no agents.
    // Use the inserted applications themselves, never a diff of two lookups.
    applicationsObservation = NSWorkspace.shared.observe(\.runningApplications, options: .new) {
      [weak self] _, change in
      guard
        let event = Self.launchEvent(
          change.kind, bundleIDs: change.newValue?.compactMap(\.bundleIdentifier))
      else { return }
      self?.handler?(event)
    }
    startDarwinNotifications()
    fileObserver.start { [weak self] in self?.handler?(.preferencesChanged) }
  }

  func stop() {
    applicationsObservation = nil
    fileObserver.stop()
    stopDarwinNotifications()
    handler = nil
  }

  static func launchEvent(_ kind: NSKeyValueChange, bundleIDs: [String]?) -> StatusItemEvent? {
    guard kind == .insertion, let bundleIDs else { return nil }
    if bundleIDs.contains(MenuBar.bundleID) { return .menuBarLaunched }
    if bundleIDs.contains(agentID) { return .agentLaunched }
    return nil
  }

  private func startDarwinNotifications() {
    guard !observingDarwin else { return }
    let center = CFNotificationCenterGetDarwinNotifyCenter()
    let observer = Unmanaged.passUnretained(self).toOpaque()
    let callback: CFNotificationCallback = { _, observer, name, _, _ in
      guard let observer, let name else { return }
      let rawName = name.rawValue as String
      let event: StatusItemEvent?
      if rawName == SystemStatusItemObserver.hiddenClientsChangedNotification {
        event = .hiddenClientsChanged
      } else if rawName == SystemStatusItemObserver.eventTapAddedNotification {
        event = .eventTapAdded
      } else {
        event = nil
      }
      guard let event else { return }
      let instance = Unmanaged<SystemStatusItemObserver>.fromOpaque(observer).takeUnretainedValue()
      DispatchQueue.main.async { [weak instance] in
        instance?.handler?(event)
      }
    }
    CFNotificationCenterAddObserver(
      center, observer, callback, Self.hiddenClientsChangedNotification as CFString, nil,
      .deliverImmediately)
    CFNotificationCenterAddObserver(
      center, observer, callback, Self.eventTapAddedNotification as CFString, nil,
      .deliverImmediately)
    observingDarwin = true
  }

  private func stopDarwinNotifications() {
    guard observingDarwin else { return }
    let center = CFNotificationCenterGetDarwinNotifyCenter()
    let observer = Unmanaged.passUnretained(self).toOpaque()
    CFNotificationCenterRemoveObserver(center, observer, nil, nil)
    observingDarwin = false
  }
}

final class PreferencesFileObserver {
  private let preferencesDirectory: String
  private let targetFilePath: String
  private var stream: FSEventStreamRef?
  private var handler: (() -> Void)?
  var isRunning: Bool { stream != nil }

  init(file: URL) {
    let directory = file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
    preferencesDirectory = directory.path
    targetFilePath = directory.appendingPathComponent(file.lastPathComponent).path
  }

  deinit { stop() }

  func start(handler: @escaping () -> Void) {
    stop()
    self.handler = handler
    var context = FSEventStreamContext(
      version: 0,
      info: Unmanaged.passUnretained(self).toOpaque(),
      retain: nil,
      release: nil,
      copyDescription: nil)
    let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
      guard let info, numEvents > 0 else { return }
      let instance = Unmanaged<PreferencesFileObserver>.fromOpaque(info).takeUnretainedValue()
      let paths =
        Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
      let matched = paths.contains { path in
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
          == instance.targetFilePath
      }
      if matched {
        instance.handler?()
      }
    }
    let flags = FSEventStreamCreateFlags(
      kFSEventStreamCreateFlagFileEvents
        | kFSEventStreamCreateFlagNoDefer
        | kFSEventStreamCreateFlagUseCFTypes)
    guard
      let stream = FSEventStreamCreate(
        kCFAllocatorDefault,
        callback,
        &context,
        [preferencesDirectory] as CFArray,
        FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
        0.05,
        flags)
    else { return }
    FSEventStreamSetDispatchQueue(stream, .main)
    if FSEventStreamStart(stream) {
      self.stream = stream
    } else {
      FSEventStreamInvalidate(stream)
      FSEventStreamRelease(stream)
    }
  }

  func stop() {
    handler = nil
    guard let stream else { return }
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
    self.stream = nil
  }
}
