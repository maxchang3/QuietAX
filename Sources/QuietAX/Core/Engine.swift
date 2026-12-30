import CoreFoundation
import Foundation
import os

let agentID = "com.apple.accessibility.AXVisualSupportAgent"
let hostKey = "NSStatusItem VisibleCC Item-0"
let tableKey = "trackedApplications"
let target: [String: Any] = ["bundle": ["_0": agentID]]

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
      list.count % 2 == 0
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

  func withValue(_ value: Bool?) throws -> Table {
    var a = entries
    guard let value else {
      guard let i = position else { return self }
      a.removeSubrange((i - 1)...i)
      return try Table(binary(a))
    }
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

enum VisibilityHost {
  case current, any

  var domain: CFString {
    self == .current ? kCFPreferencesCurrentHost : kCFPreferencesAnyHost
  }
}

protocol Store: AnyObject {
  func read() throws -> Table
  func write(_ new: Table) throws
  func visibility(_ host: VisibilityHost) throws -> Bool?
  func setVisibility(_ value: Bool?, for host: VisibilityHost) throws
}

final class DefaultsStore: Store {
  let preferences: ControlCenterPreferences
  private let agentDomain: CFString
  private var domainCF: CFString { preferences.domain as CFString }

  init(
    preferences: ControlCenterPreferences = ControlCenterPreferences(),
    agentDomain: String = agentID
  ) {
    self.agentDomain = agentDomain as CFString
    self.preferences = preferences
  }

  // CFPreferences may return an empty dictionary when macOS denies access.
  // Probe only the affected file, without reading or writing its contents.
  private func checkFileAccess() throws {
    switch preferences.probeAccess() {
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
    // Allow macOS to request App Data access before consulting the preferences cache.
    try checkFileAccess()
    CFPreferencesSynchronize(domainCF, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    let dict =
      CFPreferencesCopyMultiple(nil, domainCF, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
      as? [String: Any]
    return try decodePreferences(dict)
  }

  func decodePreferences(_ dict: [String: Any]?) throws -> Table {
    guard let raw = dict?[tableKey] else {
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

  func visibility(_ host: VisibilityHost) throws -> Bool? {
    guard CFPreferencesSynchronize(agentDomain, kCFPreferencesCurrentUser, host.domain) else {
      throw Problem(L("Could not read the icon visibility setting."))
    }
    guard
      let value = CFPreferencesCopyValue(
        hostKey as CFString, agentDomain, kCFPreferencesCurrentUser, host.domain)
    else { return nil }
    guard let flag = boolean(value) else {
      throw Problem(L("The host visibility preference has an unexpected format."))
    }
    return flag
  }

  func setVisibility(_ value: Bool?, for host: VisibilityHost) throws {
    CFPreferencesSetValue(
      hostKey as CFString, value.map { NSNumber(value: $0) }, agentDomain,
      kCFPreferencesCurrentUser, host.domain)
    guard try visibility(host) == value else {
      throw Problem(L("The host preference write could not be verified."))
    }
  }
}

let autoHideLog = Logger(subsystem: "me.maxchang.quietax", category: "autoHide")

enum HideReason: String {
  case manual, toggle, menuBarLaunch
  case unlock, wake, preferencesChanged, eventTap, liveActivity, agentLaunch

  var requiresRecreation: Bool {
    switch self {
    case .manual, .toggle, .menuBarLaunch: return false
    case .unlock, .wake, .preferencesChanged, .eventTap, .liveActivity, .agentLaunch: return true
    }
  }
}

struct IconSettings: Codable, Equatable {
  let allowed: Bool?
  let current: Bool?
  let autosave: Bool?
}

enum Operation: Equatable {
  case check
  case hide(HideReason)
  case restore(IconSettings)
}

struct Report {
  var ready = false
  var needsHide = false
  var detail: String
  var failed = false
}

final class Engine {
  let store: Store
  let cycleSettle: TimeInterval

  init(_ store: Store, cycleSettle: TimeInterval = 0.04) {
    self.store = store
    self.cycleSettle = cycleSettle
  }

  func iconSettings() throws -> IconSettings {
    try IconSettings(
      allowed: store.read().allowed, current: store.visibility(.current),
      autosave: store.visibility(.any))
  }

  private func execute(_ op: Operation) throws -> Report {
    let t = try store.read()
    let current = try store.visibility(.current)
    let autosave = try store.visibility(.any)
    switch op {
    case .check:
      return Report(
        ready: true, needsHide: t.allowed != false || current != false || autosave == true,
        detail: L("Ready."))
    case .restore(let original):
      if current != original.current { try store.setVisibility(original.current, for: .current) }
      // AppKit removes the autosave key when the item goes away.
      if autosave == false && original.autosave != false {
        try store.setVisibility(original.autosave, for: .any)
      }
      if t.allowed != original.allowed {
        try store.write(try t.withValue(original.allowed))
      }
      guard try store.read().allowed == original.allowed else {
        throw Problem(L("Could not verify menu bar settings."))
      }
      return Report(ready: true, detail: L("Done."))
    case .hide(let reason):
      // The item may have gone away while this operation waited for the worker.
      if reason.requiresRecreation && autosave != true {
        return Report(ready: true, detail: L("Ready."))
      }
      let allowed = t.allowed.map(String.init) ?? "missing"
      autoHideLog.notice(
        "hide started reason=\(reason.rawValue, privacy: .public) allowed=\(allowed, privacy: .public)"
      )
    }
    if current != false { try store.setVisibility(false, for: .current) }
    // Consume the recreation signal before the allowlist transition. AppKit removes
    // the key when there is no status item. Never manufacture a missing entry.
    if autosave == true { try store.setVisibility(false, for: .any) }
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
      result = Report(detail: error.localizedDescription, failed: true)
    }
    if case .hide(let reason) = op {
      let ms = (DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
      autoHideLog.notice(
        "hide finished, failed=\(result.failed) reason=\(reason.rawValue, privacy: .public) durationMs=\(ms) detail=\(result.detail, privacy: .public)"
      )
    } else if case .restore = op {
      autoHideLog.notice(
        "restore finished, failed=\(result.failed) detail=\(result.detail, privacy: .public)")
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
