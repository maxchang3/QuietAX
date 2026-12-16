import CoreFoundation
import Darwin
import Foundation
import os

let agentID = "com.apple.accessibility.AXVisualSupportAgent"
let hostKey = "NSStatusItem VisibleCC Item-0"
let tableKey = "trackedApplications"
let target: [String: Any] = ["bundle": ["_0": agentID]]

enum AccessState: Equatable {
  case granted, denied, missing, unavailable
}

protocol AccessProbing {
  func probeAccess() -> AccessState
}

struct Problem: LocalizedError {
  var message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

enum AccessIssue: LocalizedError {
  case read, write, emptyExport
  var errorDescription: String? {
    switch self {
    case .read: return L("Cannot read Control Center's menu bar settings.")
    case .write: return L("Cannot write Control Center's menu bar settings.")
    case .emptyExport:
      return L("Control Center returned no settings. Check access permissions.")
    }
  }
}

func binary(_ obj: Any) throws -> Data {
  try PropertyListSerialization.data(fromPropertyList: obj, format: .binary, options: 0)
}

func unpack(_ data: Data) throws -> Any {
  try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
}

func boolean(_ obj: Any?) -> Bool? {
  guard let n = obj as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
  return n.boolValue
}

struct Table {
  let data: Data
  private(set) var entries: [[String: Any]]
  private(set) var position: Int?
  var allowed: Bool? { position.flatMap { boolean(entries[$0]["isAllowed"]) } }

  init(_ raw: Data) throws {
    guard !raw.isEmpty, raw.count < 60000, let list = try unpack(raw) as? [[String: Any]],
      list.count >= 2, list.count % 2 == 0
    else { throw Problem(L("The menu bar list is not recognized. Stopped.")) }
    data = raw
    entries = list
    for i in stride(from: 0, to: list.count, by: 2) {
      guard boolean(list[i + 1]["isAllowed"]) != nil else {
        throw Problem(L("The menu bar record format has changed."))
      }
      if (list[i] as NSDictionary).isEqual(to: target) {
        guard position == nil else {
          throw Problem(L("Duplicate targets detected. Nothing was changed."))
        }
        position = i + 1
      }
    }
  }

  func withValue(_ value: Bool) throws -> Table {
    var a = entries
    if let i = position {
      a[i]["isAllowed"] = value
    } else {
      let row: [String: Any] = [
        "location": target, "isAllowed": value, "menuItemLocations": [target],
      ]
      a.insert(contentsOf: [target, row], at: 0)
    }
    return try Table(binary(a))
  }

  func matches(_ other: Table) -> Bool {
    (entries as NSArray).isEqual(to: other.entries)
  }
}

protocol Store: AnyObject {
  func read() throws -> Table
  func write(_ new: Table) throws
  func host() throws -> Bool?
  func setHost(_ value: Bool?) throws
}

final class DefaultsStore: Store, AccessProbing {
  let domain: String
  private var domainCF: CFString { domain as CFString }

  init(
    domain: String = NSHomeDirectory()
      + "/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter"
  ) {
    self.domain = domain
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

  // CFPreferences may return an empty dictionary when macOS denies access.
  // Probe only the affected file, without reading or writing its contents.
  private func checkFileAccess() throws {
    switch probeAccess() {
    case .granted: return
    case .denied: throw AccessIssue.read
    case .missing:
      throw Problem(
        L("Control Center preferences file not found. Check the menu bar settings first."))
    case .unavailable:
      throw Problem(L("Could not open the Control Center preferences file. Try again later."))
    }
  }

  func read() throws -> Table {
    CFPreferencesSynchronize(domainCF, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    let dict =
      CFPreferencesCopyMultiple(nil, domainCF, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
      as? [String: Any]
    return try decodePreferences(dict, checkAccess: checkFileAccess)
  }

  func decodePreferences(_ dict: [String: Any]?, checkAccess: () throws -> Void) throws -> Table {
    guard let raw = dict?[tableKey] else {
      try checkAccess()
      if dict == nil || dict?.isEmpty == true { throw AccessIssue.emptyExport }
      throw Problem(L("No valid menu bar list found. Check the menu bar settings."))
    }
    guard let data = raw as? Data else {
      throw Problem(L("No valid menu bar list found. Check the menu bar settings."))
    }
    return try Table(data)
  }

  func write(_ new: Table) throws {
    CFPreferencesSetValue(
      tableKey as CFString, new.data as CFData, domainCF, kCFPreferencesCurrentUser,
      kCFPreferencesAnyHost)
    guard CFPreferencesSynchronize(domainCF, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    else {
      throw AccessIssue.write
    }
  }

  func host() throws -> Bool? {
    guard
      let v = CFPreferencesCopyValue(
        hostKey as CFString, agentID as CFString, kCFPreferencesCurrentUser,
        kCFPreferencesCurrentHost)
    else { return nil }
    guard let b = boolean(v) else {
      throw Problem(L("The host visibility preference has an unexpected format."))
    }
    return b
  }

  func setHost(_ value: Bool?) throws {
    CFPreferencesSetValue(
      hostKey as CFString, value.map { NSNumber(value: $0) }, agentID as CFString,
      kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
    guard
      CFPreferencesSynchronize(
        agentID as CFString, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost),
      try host() == value
    else { throw Problem(L("The host preference write could not be verified.")) }
  }
}

let autoHideLog = Logger(subsystem: "me.maxchang.quietax", category: "autoHide")

enum HideReason: String {
  case manual, toggle, login, accessGranted, configuration
  case unlock, preferencesChanged, eventTap, liveActivity, agentLaunch
}

enum Operation: Equatable {
  case check
  case hide(HideReason)
  case show
}

struct Report {
  var ready = false
  var needsHide = false
  var detail: String
  var failed = false
  var accessIssue: AccessIssue?
}

final class Engine {
  let store: Store
  let cycleSettle: TimeInterval

  init(_ store: Store, cycleSettle: TimeInterval = 0.04) {
    self.store = store
    self.cycleSettle = cycleSettle
  }

  private func execute(_ op: Operation) throws -> Report {
    let t = try store.read()
    let h = try store.host()
    switch op {
    case .check:
      return Report(ready: true, needsHide: t.allowed != false || h != false, detail: L("Ready."))
    case .show:
      if h != nil {
        try store.setHost(nil)
      }
      if t.allowed != true {
        try store.write(try t.withValue(true))
      }
      guard try store.read().allowed == true else {
        throw Problem(L("Could not verify menu bar settings."))
      }
      return Report(ready: true, detail: L("Shown."))
    case .hide(let reason):
      let allowed = t.allowed.map(String.init) ?? "missing"
      autoHideLog.notice(
        "hide started reason=\(reason.rawValue, privacy: .public) allowed=\(allowed, privacy: .public)"
      )
    }
    if h != false {
      try store.setHost(false)
    }
    if t.allowed != true {
      try store.write(try t.withValue(true))
      do {
        if cycleSettle > 0 { Thread.sleep(forTimeInterval: cycleSettle) }
        // Re-read before writing false to preserve other apps' concurrent updates.
        let current = try store.read()
        try store.write(try current.withValue(false))
      } catch {
        if let latest = try? store.read(), let off = try? latest.withValue(false) {
          try? store.write(off)
        }
        throw error
      }
    } else {
      try store.write(try t.withValue(false))
    }
    guard try store.read().allowed == false else {
      throw Problem(L("Could not verify menu bar settings."))
    }
    return Report(ready: true, detail: L("Done."))
  }

  func run(_ op: Operation) -> Report {
    let started = DispatchTime.now()
    let result: Report
    do {
      result = try execute(op)
    } catch {
      result = Report(
        detail: error.localizedDescription,
        failed: true, accessIssue: error as? AccessIssue)
    }
    if case .hide(let reason) = op {
      let ms = (DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
      autoHideLog.notice(
        "hide finished, failed=\(result.failed) reason=\(reason.rawValue, privacy: .public) durationMs=\(ms) detail=\(result.detail, privacy: .public)"
      )
    } else if op == .show {
      autoHideLog.notice(
        "show finished, failed=\(result.failed) detail=\(result.detail, privacy: .public)")
    }
    return result
  }

  @discardableResult
  func prearm() -> Bool {
    guard let t = try? store.read(), t.allowed == false,
      let armed = try? t.withValue(true),
      (try? store.write(armed)) != nil
    else { return false }
    return true
  }
}
