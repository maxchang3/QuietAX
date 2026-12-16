import AppKit
import CoreFoundation
import CoreGraphics
import CoreServices
import Foundation

func L(_ key: String.LocalizationValue) -> String {
  String(localized: key)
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

enum SettingsDeepLink {
  private static let fullDiskAccessURLs: [URL] = [
    "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
    "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
    "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
  ].compactMap(URL.init(string:))

  @discardableResult
  static func openFullDiskAccess() -> Bool {
    for url in fullDiskAccessURLs where NSWorkspace.shared.open(url) {
      return true
    }
    return false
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
  static func restart() throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
    process.arguments = ["-u", NSUserName(), "-c", "MenuBarAgent"]
    try process.run()
    process.waitUntilExit()
    guard process.terminationReason == .exit, process.terminationStatus == 0 else {
      throw Problem(L("Could not restart the menu bar."))
    }
  }
}

enum Relaunch {
  static func quitAndReopen() {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", "sleep 0.6; /usr/bin/open \"$1\"", "sh", Bundle.main.bundlePath]
    try? process.run()
    NSApp.terminate(nil)
  }
}

struct UnlockSnapshot: Equatable {
  let lockWindowVisible: Bool
  let statusItemAutosavePresent: Bool
}

protocol UnlockProbing {
  func probeUnlock() -> UnlockSnapshot
}

struct SystemUnlockProbe: UnlockProbing {
  func probeUnlock() -> UnlockSnapshot {
    UnlockSnapshot(
      lockWindowVisible: Self.hasLockWindow(),
      statusItemAutosavePresent: Self.hasStatusItemAutosave())
  }

  private static func hasLockWindow() -> Bool {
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

  private static func hasStatusItemAutosave() -> Bool {
    let domain = agentID as CFString
    CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    return CFPreferencesCopyValue(
      hostKey as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) != nil
  }
}

enum StatusItemEvent: String {
  case agentLaunched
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

  private let preferencesDirectory: String
  private let targetFilePath: String
  private var stream: FSEventStreamRef?
  private var handler: ((StatusItemEvent) -> Void)?
  private var observingDarwin = false
  private var applicationsObservation: NSKeyValueObservation?
  private var agents = Set<NSRunningApplication>()

  init(
    preferencesDirectory: String = NSHomeDirectory() + "/Library/Preferences",
    targetFileName: String = agentID + ".plist"
  ) {
    let dirURL = URL(fileURLWithPath: preferencesDirectory, isDirectory: true)
      .resolvingSymlinksInPath()
      .standardizedFileURL
    self.preferencesDirectory = dirURL.path
    self.targetFilePath = dirURL.appendingPathComponent(targetFileName, isDirectory: false).path
  }

  deinit {
    stop()
  }

  func start(handler: @escaping (StatusItemEvent) -> Void) {
    stop()
    self.handler = handler
    // Both agents are LSUIElement apps, excluded from didLaunchApplicationNotification.
    let workspace = NSWorkspace.shared
    agents = Self.runningAgents()
    applicationsObservation = workspace.observe(\.runningApplications) { [weak self] _, _ in
      guard let self else { return }
      let current = Self.runningAgents()
      let launched = !current.isSubset(of: self.agents)
      self.agents = current
      if launched { self.handler?(.agentLaunched) }
    }
    startDarwinNotifications()
    startFSEvents()
  }

  func stop() {
    applicationsObservation = nil
    agents.removeAll()
    stopFSEvents()
    stopDarwinNotifications()
    handler = nil
  }

  private static func runningAgents() -> Set<NSRunningApplication> {
    Set(
      [agentID, "com.apple.MenuBarAgent"].flatMap {
        NSRunningApplication.runningApplications(withBundleIdentifier: $0)
      })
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

  private func startFSEvents() {
    var context = FSEventStreamContext(
      version: 0,
      info: Unmanaged.passUnretained(self).toOpaque(),
      retain: nil,
      release: nil,
      copyDescription: nil)
    let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
      guard let info, numEvents > 0 else { return }
      let instance = Unmanaged<SystemStatusItemObserver>.fromOpaque(info).takeUnretainedValue()
      let paths =
        Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
      let matched = paths.contains { path in
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
          == instance.targetFilePath
      }
      if matched {
        instance.handler?(.preferencesChanged)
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

  private func stopFSEvents() {
    guard let stream else { return }
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
    self.stream = nil
  }
}
