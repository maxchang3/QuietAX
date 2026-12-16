import CoreFoundation
import Foundation
import Testing

@Suite("System services")
struct SystemServicesTests {
  @Test @MainActor func systemStatusItemObserverDetectsTargetPlistWrites() async throws {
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
    #expect(!events.contains(.preferencesChanged))

    // Writing the target plist atomically should trigger .preferencesChanged.
    try Data("target".utf8).write(
      to: dir.appendingPathComponent(agentID + ".plist"), options: [.atomic])
    try await waitUntil { events.contains(.preferencesChanged) }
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
    let ready = try menuTable(allowed: false)
    let domain = base.appendingPathComponent("dummy")
    let plist = domain.appendingPathExtension("plist")
    try binary(["trackedApplications": ready.data, "control": "check"]).write(to: plist)
    let store = DefaultsStore(domain: domain.path)
    #expect(store.probeAccess() == .granted)
    #expect(try store.read().data == ready.data)
    let changed = try menuTable(allowed: true)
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
    for empty: [String: Any]? in [nil, [:]] {
      #expect(throws: AccessIssue.read) {
        try store.decodePreferences(empty) { throw AccessIssue.read }
      }
      #expect(throws: AccessIssue.emptyExport) {
        try store.decodePreferences(empty) {}
      }
    }
    for invalid: [String: Any] in [["other": true], ["trackedApplications": "not data"]] {
      #expect(throws: Problem.self) { try store.decodePreferences(invalid) {} }
    }
  }
}
