import Foundation
import Synchronization
import Testing

// Model the on-disk pairs independently of Table.withValue and the production identifiers.
func menuTable(allowed: Bool?, otherAllowed: Bool = true, extra: [String: Any] = [:]) throws
  -> Table
{
  let ax = ["bundle": ["_0": "com.apple.accessibility.AXVisualSupportAgent"]]
  let other = ["bundle": ["_0": "org.test.other"]]
  var rows: [[String: Any]] = []
  if let allowed {
    var item: [String: Any] = ["location": ax, "menuItemLocations": [ax], "isAllowed": allowed]
    item.merge(extra) { _, value in value }
    rows += [ax, item]
  }
  rows += [other, ["location": other, "menuItemLocations": [other], "isAllowed": otherAllowed]]
  return try Table(
    PropertyListSerialization.data(fromPropertyList: rows, format: .binary, options: 0))
}

final class MemoryStore: Store {
  var table: Table
  var visibility: Bool?
  var autosave: Bool? = false
  private(set) var autosaveWrites: [Bool?] = []
  // Prearming runs on the worker without setting PanelModel.busy.
  private let history = Mutex<[Bool?]>([])
  var allowedWrites: [Bool?] { history.withLock { $0 } }
  private(set) var hostWrites: [Bool?] = []
  var blocked: AccessIssue?
  var interruptNextWrite = false
  var afterNextWrite: ((MemoryStore) throws -> Void)?

  init(allowed: Bool? = false, host: Bool? = false) throws {
    table = try menuTable(allowed: allowed)
    visibility = host
  }

  func read() throws -> Table {
    if blocked == .read { throw AccessIssue.read }
    return table
  }

  func write(_ new: Table) throws {
    if blocked == .write { throw AccessIssue.write }
    if interruptNextWrite {
      interruptNextWrite = false
      throw Problem("Interrupted")
    }
    table = new
    history.withLock { $0.append(new.allowed) }
    let action = afterNextWrite
    afterNextWrite = nil
    try action?(self)
  }

  func visibility(_ host: VisibilityHost) throws -> Bool? {
    host == .current ? visibility : autosave
  }
  func setVisibility(_ value: Bool?, for host: VisibilityHost) throws {
    switch host {
    case .current:
      visibility = value
      hostWrites.append(value)
    case .any:
      autosave = value
      autosaveWrites.append(value)
    }
  }
}

final class StatusItemSource: StatusItemObserving {
  private var handler: ((StatusItemEvent) -> Void)?

  func start(handler: @escaping (StatusItemEvent) -> Void) { self.handler = handler }
  func stop() { handler = nil }
  func emit(_ event: StatusItemEvent) { handler?(event) }
}

@MainActor
func waitUntil(
  sourceLocation: SourceLocation = #_sourceLocation,
  _ condition: () -> Bool
) async throws {
  let deadline = ContinuousClock.now + .seconds(2)
  while !condition() {
    try #require(
      ContinuousClock.now < deadline, "Timed out waiting for condition",
      sourceLocation: sourceLocation)
    try await Task.sleep(for: .milliseconds(10))
  }
}

struct ActivityFile {
  let url: URL
  private let hiddenKey = "APIUsageLiveActivityHiddenClients"

  init(directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    url = directory.appendingPathComponent("com.apple.universalaccess.plist")
    try write(clients: [], hidden: [])
  }

  func write(clients: [String], hidden: [String]) throws {
    let entries = clients.map { ["client": ["identityKey": $0]] }
    let state = try binary(["clients": entries])
    try binary(["DisplayInUseState": state, hiddenKey: hidden, "unrelated": true] as [String: Any])
      .write(to: url, options: .atomic)
  }

  func read() throws -> [String: Any] {
    try NSDictionary(contentsOf: url, error: ()) as! [String: Any]
  }

  var hidden: [String]? {
    let values = try? NSDictionary(contentsOf: url, error: ())
    return values?[hiddenKey] as? [String]
  }

  func setHidden(_ id: String, _ disabled: Bool) throws {
    var values = try NSDictionary(contentsOf: url, error: ()) as! [String: Any]
    var ids = values[hiddenKey] as! [String]
    if disabled { ids.append(id) } else { ids.removeAll { $0 == id } }
    values[hiddenKey] = ids
    try binary(values).write(to: url, options: .atomic)
  }
}
