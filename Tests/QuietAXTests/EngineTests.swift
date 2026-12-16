import CoreFoundation
import Foundation
import Testing

@Suite("Engine")
struct EngineTests {
  private func makeEngine() throws -> (Engine, MockStore, Table, Table) {
    let (empty, ready) = try TestFixtures.tables()
    let store = MockStore(empty, nil)
    return (Engine(store, cycleSettle: 0), store, empty, ready)
  }

  @Test func preflightIsReadOnly() throws {
    let (engine, store, _, _) = try makeEngine()
    let report = engine.run(.check)
    #expect(report.ready && !report.failed)
    #expect(store.writes == 0)
  }

  @Test func hideInsertsMissingRecordAndSetsHostOff() throws {
    let (engine, store, _, _) = try makeEngine()
    let report = engine.run(.hide(.manual))
    #expect(report.ready && !report.failed)
    #expect(store.h == false && store.t.allowed == false)
    #expect(store.writes == 2)
  }

  @Test func hideRoundTripsExistingOffRecord() throws {
    let (engine, store, _, ready) = try makeEngine()
    store.t = ready
    store.h = false
    let report = engine.run(.hide(.manual))
    #expect(report.ready && !report.failed)
    #expect(store.t.matches(ready) && store.t.allowed == false)
    #expect(store.writes == 2)
  }

  @Test func hideTurnsOffAllowedRecordDirectly() throws {
    let (engine, store, _, ready) = try makeEngine()
    store.t = try ready.withValue(true)
    store.h = false
    let report = engine.run(.hide(.manual))
    #expect(report.ready && !report.failed)
    #expect(store.t.allowed == false)
    #expect(store.writes == 1)
  }

  @Test func showRestoresAllowedAndClearsHostOverride() throws {
    let (engine, store, _, ready) = try makeEngine()
    store.t = ready
    store.h = false
    let report = engine.run(.show)
    #expect(report.ready && !report.failed)
    #expect(store.t.allowed == true && store.h == nil)
    #expect(store.writes == 1)

    // Calling show when already visible is a no-op.
    let second = engine.run(.show)
    #expect(second.ready && !second.failed)
    #expect(store.writes == 1)
  }

  @Test func launchAgentLoginItemWritesAndRemovesPlist() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let item = LaunchAgentLoginItem(
      label: "me.maxchang.quietax.test",
      executablePath: "/Applications/QuietAX.app/Contents/MacOS/QuietAX",
      directory: dir)
    #expect(!item.isEnabled)

    try item.setEnabled(true)
    #expect(item.isEnabled)
    let data = try Data(contentsOf: item.plistURL)
    let plist = try #require(
      PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        as? [String: Any])
    #expect(plist["Label"] as? String == "me.maxchang.quietax.test")
    #expect(
      plist["ProgramArguments"] as? [String] == [
        "/Applications/QuietAX.app/Contents/MacOS/QuietAX",
        LaunchSource.loginArgument,
      ])
    #expect(plist["RunAtLoad"] as? Bool == true)
    #expect(plist["LimitLoadToSessionType"] as? String == "Aqua")
    #expect(plist["AssociatedBundleIdentifiers"] as? String == "me.maxchang.quietax.test")
    #expect(plist["ProcessType"] as? String == "Interactive")

    try item.setEnabled(false)
    #expect(!item.isEnabled)
    #expect(!FileManager.default.fileExists(atPath: item.plistURL.path))

    let missingExecutable = LaunchAgentLoginItem(
      label: "me.maxchang.quietax.test", executablePath: nil, directory: dir)
    #expect(throws: Error.self) {
      try missingExecutable.setEnabled(true)
    }
  }

  @Test func systemStatusItemObserverDetectsTargetPlistWrites() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let observer = SystemStatusItemObserver(
      preferencesDirectory: dir.path, targetFileName: agentID + ".plist")
    var events: [StatusItemEvent] = []
    observer.start { event in
      events.append(event)
    }
    defer { observer.stop() }

    // Unrelated file writes should be ignored.
    try Data("other".utf8).write(
      to: dir.appendingPathComponent("com.example.other.plist"), options: [.atomic])
    try await Task.sleep(for: .milliseconds(150))
    #expect(events.isEmpty)

    // Writing the target plist atomically should trigger .preferencesChanged.
    try Data("target".utf8).write(
      to: dir.appendingPathComponent(agentID + ".plist"), options: [.atomic])
    let deadline = ContinuousClock.now + .seconds(2)
    while events.isEmpty && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(25))
    }
    #expect(events.contains(.preferencesChanged))
  }

  @Test func prearmFlipsExistingOffRecordToTrue() throws {
    let (engine, store, _, ready) = try makeEngine()
    store.t = ready
    #expect(engine.prearm())
    #expect(store.t.allowed == true && store.writes == 1)
    #expect(!engine.prearm())
    #expect(store.writes == 1)
  }

  @Test func prearmSkipsMissingRecordAndErrors() throws {
    let (engine, store, _, ready) = try makeEngine()
    #expect(!engine.prearm())
    #expect(store.t.allowed == nil && store.writes == 0)

    store.t = ready
    store.fail = true
    #expect(!engine.prearm())
    #expect(store.t.allowed == false && store.writes == 0)
  }

  @Test func concurrentChangesArePreservedDuringHide() throws {
    let (engine, store, _, ready) = try makeEngine()
    store.t = ready
    store.h = false
    store.onWrite = { writeIndex, s in
      guard writeIndex == 1 else { return }
      var rows = s.t.entries
      rows[3]["isAllowed"] = false
      s.t = try Table(binary(rows))
    }
    let report = engine.run(.hide(.manual))
    #expect(report.ready && !report.failed)
    #expect(store.t.allowed == false)
    #expect(boolean(store.t.entries[3]["isAllowed"]) == false)
  }

  @Test func failedSecondWriteRollsBackToOff() throws {
    let (engine, store, _, ready) = try makeEngine()
    store.t = ready
    store.h = false
    store.failOnWriteNumber = 2
    let report = engine.run(.hide(.manual))
    #expect(report.failed)
    #expect(store.t.allowed == false)
  }

  @Test func failedFirstWriteLeavesStateUnchanged() throws {
    let (engine, store, _, ready) = try makeEngine()
    store.t = ready
    store.h = false
    store.fail = true
    let report = engine.run(.hide(.manual))
    #expect(report.failed)
    #expect(store.t.data == ready.data && store.writes == 0)
  }

  @Test func rejectsMalformedTables() throws {
    let (_, _, _, ready) = try makeEngine()
    #expect((try? Table(binary(ready.entries + ready.entries))) == nil)
    #expect((try? Table(binary([TestFixtures.other, ["isAllowed": 1]]))) == nil)
  }

  @Test func installationLocationRules() {
    #expect(
      Installation.needsMove(
        path: "/private/var/folders/x/AppTranslocation/ABC/QuietAX.app", quarantined: false))
    #expect(Installation.needsMove(path: "/Users/me/Downloads/QuietAX.app", quarantined: true))
    #expect(!Installation.needsMove(path: "/Applications/QuietAX.app", quarantined: true))
    #expect(
      !Installation.needsMove(
        path: NSHomeDirectory() + "/Applications/QuietAX.app", quarantined: true))
    #expect(
      !Installation.needsMove(
        path: "/Users/me/Develop/QuietAX/build/QuietAX.app", quarantined: false))
  }

  @Test func temporaryPreferencesRoundTrip() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let (_, ready) = try TestFixtures.tables()
    let domain = base.appendingPathComponent("dummy")
    let plist = domain.appendingPathExtension("plist")
    try binary([tableKey: ready.data, "control": "check"]).write(to: plist)
    let store = DefaultsStore(domain: domain.path)
    #expect(store.probeAccess() == .granted)
    let changed = try ready.withValue(true)
    try store.write(changed)
    #expect(try store.read().allowed == true)
    try store.write(ready)
    let values =
      CFPreferencesCopyMultiple(
        nil, domain.path as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
      as? [String: Any]
    #expect(try store.read().data == ready.data)
    #expect(values?["control"] as? String == "check")
  }

  @Test func missingPreferencesAreReportedAsMissing() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    #expect(
      DefaultsStore(domain: base.appendingPathComponent("absent").path).probeAccess() == .missing)
  }

  @Test func accessDenialIsDistinguishedFromInvalidExport() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let store = DefaultsStore(domain: base.path)
    func issue(_ dict: [String: Any]?, blocked: Bool) -> AccessIssue? {
      do {
        _ = try store.decodePreferences(dict) { if blocked { throw AccessIssue.read } }
        Issue.record("unexpectedly accepted invalid preferences")
        return nil
      } catch {
        return error as? AccessIssue
      }
    }
    #expect(issue([:], blocked: true) == .read)
    #expect(issue([:], blocked: false) == .emptyExport)
    #expect(issue(nil, blocked: true) == .read)
    #expect(issue(nil, blocked: false) == .emptyExport)
    #expect(issue(["other": true], blocked: false) == nil)
    #expect(issue([tableKey: "not data"], blocked: false) == nil)
    let (_, ready) = try TestFixtures.tables()
    let valid = try store.decodePreferences([tableKey: ready.data]) {
      Issue.record("normal read should not probe the file")
    }
    #expect(valid.matches(ready))
  }
}
