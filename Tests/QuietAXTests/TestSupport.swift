import Foundation

enum TestFixtures {
  static let other: [String: Any] = ["bundle": ["_0": "org.test.fake"]]
  static let otherItem: [String: Any] = [
    "isAllowed": true, "location": other, "menuItemLocations": [other],
  ]

  static func tables() throws -> (empty: Table, ready: Table) {
    let empty = try Table(binary([other, otherItem]))
    return (empty, try empty.withValue(false))
  }
}

final class MockStore: Store {
  var t: Table
  var h: Bool?
  var blocked: AccessIssue?
  var writes = 0
  var fail = false
  var failOnWriteNumber: Int?
  var onWrite: ((Int, MockStore) throws -> Void)?

  init(_ t: Table, _ h: Bool?) {
    self.t = t
    self.h = h
  }

  func read() throws -> Table {
    if blocked == .read { throw AccessIssue.read }
    return t
  }

  func write(_ new: Table) throws {
    if blocked == .write { throw AccessIssue.write }
    if fail { throw Problem("write denied") }
    let nextWrite = writes + 1
    if failOnWriteNumber == nextWrite {
      failOnWriteNumber = nil
      throw Problem("interrupted")
    }
    t = new
    writes = nextWrite
    try onWrite?(writes, self)
  }

  func host() throws -> Bool? { h }
  func setHost(_ value: Bool?) throws { h = value }
}

final class MockProbe: AccessProbing {
  var state: AccessState
  init(_ state: AccessState = .granted) { self.state = state }
  func probeAccess() -> AccessState { state }
}

final class MockLoginItem: LoginItemControlling {
  var isEnabled = false
  var enableError: Error?
  var disableError: Error?
  private(set) var enableCalls = 0
  private(set) var disableCalls = 0

  func setEnabled(_ enabled: Bool) throws {
    if enabled {
      enableCalls += 1
      if let enableError { throw enableError }
      isEnabled = true
    } else {
      disableCalls += 1
      if let disableError { throw disableError }
      isEnabled = false
    }
  }
}

final class MockUnlockProbe: UnlockProbing {
  var snapshot: UnlockSnapshot

  init(
    snapshot: UnlockSnapshot = UnlockSnapshot(
      lockWindowVisible: false, statusItemAutosavePresent: true)
  ) {
    self.snapshot = snapshot
  }

  func probeUnlock() -> UnlockSnapshot { snapshot }
}

final class MockStatusItemObserver: StatusItemObserving {
  private var handler: ((StatusItemEvent) -> Void)?
  private(set) var startCalls = 0
  private(set) var stopCalls = 0
  var active: Bool { handler != nil }

  func start(handler: @escaping (StatusItemEvent) -> Void) {
    startCalls += 1
    self.handler = handler
  }

  func stop() {
    if handler != nil { stopCalls += 1 }
    handler = nil
  }

  func emit(_ event: StatusItemEvent) {
    handler?(event)
  }
}
