import CoreFoundation
import Foundation
import Testing

@Suite("System services")
struct SystemServicesTests {
  @Test func liveActivityNormalizesClientsAndOnlyRestoresItsOwnChanges() throws {
    let suite = "QuietAXTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    let file = try ActivityFile(directory: directory)
    try file.write(
      clients: ["bundle:a", "bundle:b", "path:/tmp/Tool", "b", "bundle:"], hidden: ["a"])
    let prefs = LiveActivityPreferences(
      file: file.url, defaults: defaults, read: file.read, setHidden: file.setHidden)
    #expect(throws: Problem.self) { try prefs.apply(["b": true, "/tmp/Tool": true]) }
    try prefs.grant.authorize(file.url)
    try prefs.apply(["b": true, "/tmp/Tool": true])
    try prefs.apply(["b": true, "/tmp/Tool": true])
    #expect(file.hidden == ["a", "/tmp/Tool", "b"])
    try file.write(clients: [], hidden: ["a", "b", "new"])
    try prefs.apply(prefs.originals)
    #expect(file.hidden == ["a", "new"])
    #expect(try NSDictionary(contentsOf: file.url, error: ())["unrelated"] as? Bool == true)
    #expect(prefs.originals.isEmpty)
  }

  @Test func delayedLiveActivityWriteIsVerifiedAndCanBeUndone() throws {
    let suite = "QuietAXTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    let file = try ActivityFile(directory: directory)
    try file.write(clients: ["bundle:late"], hidden: ["manual"])
    var notifications = 0
    let prefs = LiveActivityPreferences(
      file: file.url, defaults: defaults, read: file.read, requestRefresh: { notifications += 1 },
      setHidden: { id, hidden in
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(600)) {
          try? file.setHidden(id, hidden)
        }
      })
    try prefs.grant.authorize(file.url)
    try prefs.apply(["late": true])
    #expect(file.hidden == ["manual", "late"] && !prefs.originals.isEmpty)
    try prefs.apply(["late": true])
    #expect(notifications == 1)
    try prefs.apply(prefs.originals)
    #expect(file.hidden == ["manual"] && prefs.originals.isEmpty)
    #expect(notifications == 2)
  }

  @Test func liveActivityPartialWritesRemainRecoverableAndDeniedWritesDoNotClaimOwnership() throws {
    let suite = "QuietAXTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    let file = try ActivityFile(directory: directory)
    try file.write(clients: ["bundle:a", "bundle:b"], hidden: [])
    let prefs = LiveActivityPreferences(file: file.url, defaults: defaults, read: file.read) {
      id, hidden in
      if id == "a" && hidden { try file.setHidden(id, hidden) } else { throw Problem("Denied") }
    }
    try prefs.grant.authorize(file.url)
    #expect(throws: Problem.self) { try prefs.apply(["a": true, "b": true]) }
    #expect(file.hidden == ["a"] && !prefs.originals.isEmpty)
    try file.write(clients: [], hidden: ["a", "b"])
    #expect(throws: Problem.self) { try prefs.apply(prefs.originals) }
    #expect(!prefs.originals.isEmpty)
    let retry = LiveActivityPreferences(
      file: file.url, defaults: defaults, read: file.read, setHidden: file.setHidden)
    try retry.apply(retry.originals)
    #expect(file.hidden == ["b"])
  }

  @Test func malformedActivityStateDoesNotBlockRestoring() throws {
    let suite = "QuietAXTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    let file = try ActivityFile(directory: directory)
    try file.write(clients: ["bundle:first"], hidden: ["manual"])
    let prefs = LiveActivityPreferences(
      file: file.url, defaults: defaults, read: file.read, setHidden: file.setHidden)
    try prefs.grant.authorize(file.url)
    try prefs.apply(["first": true])
    try binary(
      ["DisplayInUseState": Data(), "APIUsageLiveActivityHiddenClients": ["manual", "first"]]
        as [String: Any]
    )
    .write(to: file.url, options: .atomic)
    #expect(throws: Problem.self) { try prefs.apps() }
    try prefs.apply(prefs.originals)
    #expect(file.hidden == ["manual"])
  }

  @Test func onlyTargetInsertionsSignalAnAgentLaunch() {
    let launch = SystemStatusItemObserver.launchEvent
    let other = "org.test.accessory"
    let menu = "com.apple.MenuBarAgent"
    #expect(launch(.removal, nil) == nil)
    #expect(launch(.insertion, [other]) == nil)
    #expect(launch(.setting, [menu, agentID, other]) == nil)
    #expect(launch(.removal, [agentID]) == nil)
    #expect(launch(.insertion, [other, agentID]) == .agentLaunched)
    #expect(launch(.insertion, [menu]) == .menuBarLaunched)
    #expect(launch(.insertion, [agentID, menu]) == .menuBarLaunched)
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

  @Test func dualHostRoundTripUsesIndependentPreferences() throws {
    let domain = "me.maxchang.quietax.tests." + UUID().uuidString
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(domain)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let preferences = ControlCenterPreferences(directory: base)
    let store = DefaultsStore(preferences: preferences, agentDomain: domain)
    let engine = Engine(store, cycleSettle: 0)
    let user = kCFPreferencesCurrentUser
    let key = "NSStatusItem VisibleCC Item-0" as CFString
    func write(_ value: AnyObject?, _ host: CFString) {
      CFPreferencesSetValue(key, value, domain as CFString, user, host)
      #expect(CFPreferencesSynchronize(domain as CFString, user, host))
    }
    defer {
      write(nil, kCFPreferencesAnyHost)
      write(nil, kCFPreferencesCurrentHost)
      try? FileManager.default.removeItem(at: base)
    }
    try binary(["trackedApplications": menuTable(allowed: true).data]).write(
      to: URL(fileURLWithPath: preferences.domain + ".plist"))
    write(kCFBooleanFalse, kCFPreferencesCurrentHost)
    write(kCFBooleanTrue, kCFPreferencesAnyHost)
    #expect(try store.visibility(.current) == false)
    #expect(try store.visibility(.any) == true)
    #expect(engine.run(.hide(.unlock)).ready)
    #expect(try store.read().allowed == false)
    #expect(try store.visibility(.any) == false)
    #expect(!engine.run(.check).needsHide)
    write(kCFBooleanTrue, kCFPreferencesAnyHost)
    #expect(engine.run(.check).needsHide)
    #expect(try store.visibility(.current) == false)
    #expect(engine.run(.hide(.preferencesChanged)).ready)
    #expect(engine.run(.restore(IconSettings(allowed: true, current: nil, autosave: nil))).ready)
    #expect(try store.visibility(.current) == nil)
    #expect(try store.visibility(.any) == nil)
    write("invalid" as NSString, kCFPreferencesAnyHost)
    #expect(engine.run(.hide(.manual)).failed)
    #expect(try store.read().allowed == true)
    #expect(try store.visibility(.current) == nil)
  }

  @Test func missingPreferencesAreReportedAsMissing() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let preferences = ControlCenterPreferences(directory: base)
    #expect(preferences.probeAccess() == .missing)
    let result = Engine(DefaultsStore(preferences: preferences)).run(.check)
    #expect(
      result.failed && !result.ready
        && result.detail
          == L("Control Center preferences file not found. Check the menu bar settings first.")
    )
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
