import CoreFoundation
import Foundation
import Testing

@Suite("System services")
struct SystemServicesTests {
  @Test func onlyTargetInsertionsSignalAnAgentLaunch() {
    let inserted = SystemStatusItemObserver.agentInserted
    let other = "org.test.accessory"
    let menu = "com.apple.MenuBarAgent"
    #expect(!inserted(.removal, nil))
    #expect(!inserted(.insertion, [other]))
    #expect(!inserted(.setting, [menu, agentID, other]))
    #expect(!inserted(.removal, [agentID]))
    #expect(inserted(.insertion, [other, agentID]))
    #expect(inserted(.insertion, [menu]))
  }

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

  @Test func folderGrantSurvivesReopeningButNeverFollowsAMovedDirectory() throws {
    let suite = "QuietAXTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: root)
    }
    let folder = root.appendingPathComponent("Preferences", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    do {
      let preferences = ControlCenterPreferences(directory: folder, defaults: defaults)
      #expect(!preferences.hasFolderGrant)
      try preferences.authorize(folder)
      #expect(preferences.hasFolderGrant)
      #expect(throws: Problem.self) { try preferences.authorize(root) }
    }
    #expect(ControlCenterPreferences(directory: folder, defaults: defaults).hasFolderGrant)
    try FileManager.default.moveItem(at: folder, to: root.appendingPathComponent("Moved"))
    #expect(!ControlCenterPreferences(directory: folder, defaults: defaults).hasFolderGrant)
  }

  @Test func temporaryPreferencesRoundTrip() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let ready = try menuTable(allowed: false)
    let preferences = ControlCenterPreferences(directory: base)
    let domain = URL(fileURLWithPath: preferences.domain)
    let plist = domain.appendingPathExtension("plist")
    try binary(["trackedApplications": ready.data, "control": "check"]).write(to: plist)
    let store = DefaultsStore(preferences: preferences)
    #expect(preferences.probeAccess() == .granted)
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
    let preferences = ControlCenterPreferences(directory: base)
    #expect(preferences.probeAccess() == .missing)
    let result = Engine(DefaultsStore(preferences: preferences)).run(.check)
    #expect(result.failed && result.accessIssue == nil)
  }

  @Test func rejectsInvalidPreferencesWithoutMisreportingAccessDenial() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = DefaultsStore(preferences: ControlCenterPreferences(directory: base))
    for empty: [String: Any]? in [nil, [:]] {
      #expect(throws: AccessIssue.emptyExport) { try store.decodePreferences(empty) }
    }
    for invalid: [String: Any] in [["other": true], ["trackedApplications": "not data"]] {
      #expect(throws: Problem.self) { try store.decodePreferences(invalid) }
    }
  }
}
