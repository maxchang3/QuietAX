import Foundation
import Testing

@MainActor
@Suite("PanelModel")
final class PanelModelTests {
  private let suite = "QuietAXTests." + UUID().uuidString
  private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString)
  private let source = StatusItemSource()
  private let store: MemoryStore
  private let defaults: UserDefaults
  private let login: LaunchAgentLoginItem
  private let activities: ActivityFile

  init() throws {
    defaults = UserDefaults(suiteName: suite)!
    store = try MemoryStore()
    activities = try ActivityFile(directory: directory)
    login = LaunchAgentLoginItem(
      label: "me.maxchang.quietax.test",
      executablePath: "/Applications/QuietAX.app/Contents/MacOS/QuietAX", directory: directory)
  }

  deinit {
    defaults.removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: directory)
  }

  private func makeModel(loginItem: LaunchAgentLoginItem? = nil)
    -> PanelModel
  {
    PanelModel(
      engine: Engine(store, cycleSettle: 0),
      preferences: ControlCenterPreferences(directory: directory, defaults: defaults),
      loginItem: loginItem ?? login,
      liveActivity: LiveActivityPreferences(
        file: activities.url, defaults: defaults, read: activities.read,
        setHidden: activities.setHidden),
      lockWindowVisible: { false }, statusItemObserver: source, defaults: defaults,
      installNeedsMove: false)
  }

  private func open() async throws -> PanelModel {
    let model = makeModel()
    model.start(.check)
    try await waitUntil { !model.busy }
    try #require(model.report.ready)
    return model
  }

  @Test func languageDefaultsToSystemAndPersistsOnlyAnExplicitChoice() throws {
    let model = makeModel()
    #expect(model.language == .system)
    #expect(model.language.identifier == (Bundle.main.preferredLocalizations.first ?? "en"))
    for language in [AppLanguage.simplifiedChinese, .traditionalChinese, .japanese, .english] {
      model.setLanguage(language)
      #expect(model.language == language && makeModel().language == language)
      #expect(model.language.identifier == language.rawValue)
    }
    #expect(AppLanguage.simplifiedChinese.helpPage == "README.zh-CN.md")
    #expect(AppLanguage.traditionalChinese.helpPage == "README.zh-CN.md")
    #expect(AppLanguage.japanese.helpPage == "README.ja.md")
    #expect(AppLanguage.english.helpPage == "README.md")
    model.setLanguage(.system)
    #expect(makeModel().language == .system)
    #expect(!model.busy && !model.monitoring && store.allowedWrites.isEmpty)
  }

  @Test func firstLaunchExplainsIndicatorsBeforeChangingSettings() async throws {
    store.table = try menuTable(allowed: true)
    let model = makeModel()
    model.launch(atLogin: false)
    #expect(model.showingGuide && !model.busy && !model.monitoring)
    #expect(store.allowedWrites.isEmpty && !model.liveActivityDisabled)
    let reopened = makeModel()
    reopened.launch(atLogin: false)
    #expect(reopened.showingGuide)
    reopened.finishGuide()
    try await waitUntil { !reopened.busy }
    #expect(!reopened.showingGuide && reopened.monitoring && reopened.report.ready)
    #expect(store.allowedWrites == [false] && activities.hidden == [])
    _ = reopened.prepareToQuit()

    let later = makeModel()
    later.launch(atLogin: false)
    try await waitUntil { !later.busy }
    #expect(!later.showingGuide && later.monitoring)
    later.showGuide()
    #expect(later.showingGuide && later.monitoring)
    later.finishGuide()
    #expect(!later.showingGuide && !later.busy && store.allowedWrites == [false])
  }

  @Test func loginLaunchRunsMonitoringWithoutMarkingTheGuideAsRead() async throws {
    let model = makeModel()
    model.launch(atLogin: true)
    try await waitUntil { !model.busy }
    #expect(model.monitoring && model.report.ready)
    _ = model.prepareToQuit()
    let manual = makeModel()
    manual.launch(atLogin: false)
    #expect(manual.showingGuide && !manual.busy)
  }

  @Test(arguments: [IconVisibility.visible, .hidden, .unknown])
  func diagnosticsSeparateConfigurationFromVisibility(_ visibility: IconVisibility) async throws {
    let model = try await open()
    model.start(.hide(.manual))
    try await waitUntil { !model.busy }
    store.table = try menuTable(allowed: false, extra: ["private": "sensitive-data"])
    var result: String?
    model.diagnostics(visibility: { visibility }, completion: { result = $0 })
    try await waitUntil { result != nil }
    let text = try #require(result)
    #expect(text.contains("Last settings operation: hide (manual)"))
    #expect(text.contains("Settings result: succeeded"))
    #expect(text.contains("Control Center isAllowed: false"))
    #expect(text.contains("Current host visibility: false"))
    #expect(text.contains("Any host visibility: false"))
    #expect(text.contains("Icon visibility: \(visibility.rawValue)"))
    #expect(!text.contains("sensitive-data") && !text.contains("org.test.other"))
    #expect(store.allowedWrites == [true, false] && store.hostWrites.isEmpty)
    #expect(model.monitoring && !model.busy && model.menuBarRestartError == nil)
  }

  @Test func diagnosticsDistinguishMissingAndUnreadableSettings() throws {
    let engine = Engine(try MemoryStore(allowed: nil, host: nil))
    #expect(engine.diagnosticSettings().contains("Control Center isAllowed: missing"))
    #expect(engine.diagnosticSettings().contains("Current host visibility: unset"))
    store.blocked = .read
    #expect(Engine(store).diagnosticSettings().contains("Control Center isAllowed: unknown"))
  }

  @Test func menuBarRestartRunsOnceWithoutChangingVisibilityOrMonitoring() async throws {
    let model = try await open()
    var requests = 0
    model.restartMenuBar { requests += 1 }
    #expect(model.busy)
    model.restartMenuBar { requests += 1 }
    try await waitUntil { !model.busy }
    #expect(requests == 1 && model.menuBarRestartError == nil)
    #expect(model.autoHide && model.monitoring)
    #expect(store.allowedWrites.isEmpty && store.hostWrites.isEmpty)
  }

  @Test func menuBarRestartFailureAllowsRetryAndPreservesQueuedHide() async throws {
    let model = try await open()
    model.restartMenuBar { throw Problem("restart failed") }
    try await waitUntil { !model.busy }
    #expect(model.menuBarRestartError == "restart failed")
    #expect(model.report.ready && model.monitoring && !model.showsAccessGuide)

    model.restartMenuBar {}
    store.autosave = true
    source.emit(.preferencesChanged)
    try await waitUntil { !model.busy && self.store.allowedWrites.count == 2 }
    #expect(model.menuBarRestartError == nil)
    #expect(store.allowedWrites == [true, false])
  }

  @Test(arguments: [false, true])
  func accessGrantHidesOnceEvenWithAutoHideDisabled(relaunch: Bool) async throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    store.blocked = .read
    var model = makeModel()
    model.setAutoHide(false)
    model.start(.check)
    try await waitUntil { !model.busy }
    #expect(model.showsAccessGuide && model.report.accessIssue == .read)
    model.restartMenuBar { Issue.record("Unexpected restart during access setup") }
    model.authorizeFolder(directory.deletingLastPathComponent())
    #expect(model.folderError != nil && model.showsAccessGuide)
    #expect(!model.busy && store.allowedWrites.isEmpty)

    store.blocked = nil
    if relaunch {
      model = try await open()
    } else {
      model.authorizeFolder(directory)
      try await waitUntil { !model.busy }
      #expect(model.folderError == nil)
    }
    #expect(model.report.ready && !model.showsAccessGuide && !model.monitoring)
    #expect(store.allowedWrites == [true, false])
    let later = try await open()
    #expect(!later.autoHide && store.allowedWrites == [true, false])
  }

  @Test func autoHideDefaultsOnAndBothSwitchPositionsPersist() async throws {
    var model = try await open()
    #expect(model.autoHide && model.monitoring)
    model.setAutoHide(false, applyNow: true)
    try await waitUntil { !model.busy }
    #expect(!model.autoHide && !model.monitoring)
    #expect(store.table.allowed == true && store.visibility == nil)

    model = try await open()
    #expect(!model.autoHide && !model.monitoring)
    #expect(store.allowedWrites == [true] && store.hostWrites == [nil])
    model.setAutoHide(true, applyNow: true)
    try await waitUntil { !model.busy }
    #expect(model.autoHide && model.monitoring)
    #expect(store.table.allowed == false && store.visibility == false)
    #expect(!model.prepareToQuit())

    model = try await open()
    #expect(model.autoHide && model.monitoring)
    #expect(store.allowedWrites == [true, false])
  }

  @Test func failureStopsMonitoringUntilRecovery() async throws {
    let model = try await open()
    store.blocked = .write
    model.start(.hide(.manual))
    try await waitUntil { !model.busy }
    #expect(model.report.failed && !model.monitoring && model.autoHide)
    store.blocked = nil
    model.start(.check)
    try await waitUntil { !model.busy }
    #expect(model.report.ready && model.monitoring)
  }

  @Test func firstLaunchConfiguresMissingPreferences() async throws {
    store.table = try menuTable(allowed: nil)
    store.visibility = nil
    let model = try await open()
    #expect(model.monitoring && store.visibility == false)
    #expect(store.allowedWrites == [true, false])
  }

  @Test func liveActivitySettingsStayAvailableWithoutControlCenterAccess() async throws {
    store.blocked = .read
    try activities.write(clients: ["bundle:one"], hidden: [])
    let model = makeModel()
    model.start(.check)
    try await waitUntil { !model.busy }
    try #require(model.showsAccessGuide)
    model.openActivityApps()
    try await waitUntil { model.activityApps?.first?.isShown == true }
    model.setActivityShown(false, for: "one") { self.activities.url }
    try await waitUntil { model.activityApps?.first?.isShown == false }
    #expect(model.showsAccessGuide && !model.preferences.hasFolderGrant)
    #expect(activities.hidden == ["one"] && store.allowedWrites.isEmpty)
    model.closeActivityApps()
  }

  @Test func appListUsesSourcesAndHiddenAppsWithoutChangingSettings() async throws {
    let model = try await open()
    let state = try binary([
      "clients": [["client": ["identityKey": "bundle:test.first", "displayName": "First"]]],
      "usage": [
        ["source": ["identityKey": "test.first"]],
        ["source": ["identityKey": "path:/tmp/Tool"], "target": ["identityKey": "bundle:other"]],
      ],
    ])
    try binary(
      ["DisplayInUseState": state, "APIUsageLiveActivityHiddenClients": ["old", "test.first"]]
        as [String: Any]
    ).write(to: activities.url)
    model.openActivityApps()
    try await waitUntil { model.activityApps != nil }
    #expect(
      model.activityApps == [
        LiveActivityApp(id: "test.first", name: "First", isShown: false, isDetected: true),
        LiveActivityApp(id: "/tmp/Tool", name: "Tool", isShown: true, isDetected: true),
        LiveActivityApp(id: "old", name: "old", isShown: false, isDetected: false),
      ])
    model.setActivityShown(true, for: "test.first") { nil }
    #expect(!model.changingLiveActivity && !model.liveActivityDisabled)
    #expect(activities.hidden == ["old", "test.first"])
    try activities.write(clients: ["bundle:next"], hidden: [])
    try await waitUntil { model.activityApps?.first?.id == "next" }
    #expect(model.activityApps?.allSatisfy(\.isShown) == true)
    model.closeActivityApps()
    #expect(model.activityApps == nil)
  }

  @Test func appChoicesSurviveGlobalHidingAndNewAppsRemainVisible() async throws {
    let model = try await open()
    model.setAutoHide(false)
    try activities.write(clients: ["bundle:a", "bundle:b"], hidden: ["manual"])
    model.openActivityApps()
    try await waitUntil { model.activityApps?.count == 3 }
    model.setActivityShown(false, for: "a") { self.activities.url }
    try await waitUntil { model.activityApps?.first?.isShown == false }
    #expect(activities.hidden == ["manual", "a"] && !model.monitoring)
    model.setLiveActivityDisabled(true)
    try await waitUntil { model.liveActivityDisabled && !model.changingLiveActivity }
    model.setActivityShown(true, for: "a")
    #expect(!model.changingLiveActivity && activities.hidden == ["manual", "a", "b"])
    model.setLiveActivityDisabled(false)
    try await waitUntil { !model.changingLiveActivity && !model.liveActivityDisabled }
    #expect(activities.hidden == ["manual", "a"])
    model.setActivityShown(true, for: "manual")
    try await waitUntil { model.activityApps?.last?.isShown == true }
    #expect(activities.hidden == ["a"])
    model.setActivityShown(false, for: "manual")
    try await waitUntil { !model.changingLiveActivity }
    #expect(activities.hidden == ["a", "manual"])
    try activities.write(clients: ["bundle:new"], hidden: ["a", "manual"])
    model.screenUnlocked()
    try await waitUntil { model.activityApps?.first?.id == "new" }
    #expect(model.activityApps?.first?.isShown == true && !model.monitoring)
    model.closeActivityApps()
  }

  @Test func hidingAlreadyHiddenAppsDoesNotClaimThemWhenSwitchingBack() async throws {
    let model = try await open()
    try activities.write(clients: ["bundle:existing"], hidden: ["existing"])
    model.setLiveActivityDisabled(true) { self.activities.url }
    try await waitUntil { !model.changingLiveActivity }
    model.screenUnlocked()
    model.setLiveActivityDisabled(false)
    try await waitUntil { !model.changingLiveActivity }
    model.openActivityApps()
    try await waitUntil { model.activityApps?.first?.isShown == false }
    #expect(activities.hidden == ["existing"] && !model.liveActivityDisabled)
    model.setActivityShown(true, for: "existing")
    try await waitUntil { model.activityApps?.first?.isShown == true }
    #expect(activities.hidden == [])
    model.closeActivityApps()
  }

  @Test func liveActivityRequestsAccessOnlyWhenConfirmedAndCancellationDoesNothing() async throws {
    try activities.write(clients: ["bundle:app"], hidden: [])
    let model = try await open()
    #expect(!model.liveActivityDisabled && model.liveActivityError == nil)
    model.setLiveActivityDisabled(true) { nil }
    #expect(!model.liveActivityDisabled && !model.changingLiveActivity)
    model.setLiveActivityDisabled(true) { self.directory }
    #expect(model.liveActivityError != nil && !model.liveActivityDisabled)
    #expect(activities.hidden == [] && model.monitoring)
  }

  @Test func liveActivityFollowsNewClientsWithoutIconMonitoringAndRestoresAfterRelaunch()
    async throws
  {
    try activities.write(clients: [], hidden: ["original"])
    var model = try await open()
    model.setAutoHide(false)
    model.setLiveActivityDisabled(true) { self.activities.url }
    try await waitUntil { !model.changingLiveActivity }
    #expect(model.liveActivityDisabled && model.monitoring && !model.coordinator.monitoring)
    try activities.write(clients: ["bundle:first"], hidden: ["original"])
    try await waitUntil { self.activities.hidden == ["original", "first"] }
    try await waitUntil { !model.changingLiveActivity }
    _ = model.prepareToQuit()
    try activities.write(clients: ["bundle:second"], hidden: ["original", "first", "manual"])
    model = try await open()
    try await waitUntil { self.activities.hidden == ["original", "first", "manual", "second"] }
    model.setLiveActivityDisabled(false) {
      Issue.record("Unexpected second permission request")
      return nil
    }
    try await waitUntil { !model.changingLiveActivity }
    #expect(!model.liveActivityDisabled && !model.monitoring)
    #expect(self.activities.hidden == ["original", "manual"])
    #expect(store.allowedWrites.isEmpty && store.hostWrites.isEmpty)
    try activities.write(clients: ["bundle:third"], hidden: [])
    try await Task.sleep(for: .milliseconds(200))
    #expect(activities.hidden == [])
  }

  @Test func failedRestoreResumesOnRelaunchWithoutHidingNewClients() async throws {
    try activities.write(clients: ["bundle:first", "bundle:second"], hidden: ["manual"])
    let file = activities
    let prefs = LiveActivityPreferences(file: file.url, defaults: defaults, read: file.read) {
      id, hidden in
      if id == "second" && !hidden { throw Problem("write denied") }
      try file.setHidden(id, hidden)
    }
    try prefs.grant.authorize(file.url)
    try prefs.apply(disabled: true)
    #expect(throws: Problem.self) { try prefs.apply(disabled: false) }
    #expect(prefs.needsRestore && file.hidden == ["manual", "second"])
    try file.write(clients: ["bundle:new", "bundle:first"], hidden: ["manual", "second"])
    let model = try await open()
    try await waitUntil { !model.changingLiveActivity }
    #expect(!model.liveActivityDisabled && !prefs.needsRestore)
    #expect(file.hidden == ["manual"])
  }

  @Test func missingFileGrantCanBeRecoveredWithoutLosingOriginalOptOuts() async throws {
    try activities.write(clients: ["bundle:first"], hidden: ["manual"])
    let prefs = LiveActivityPreferences(
      file: activities.url, defaults: defaults, read: activities.read,
      setHidden: activities.setHidden)
    try prefs.grant.authorize(activities.url)
    try prefs.apply(disabled: true)
    defaults.removeObject(forKey: "liveActivityFileBookmark")
    let model = try await open()
    #expect(model.liveActivityDisabled && model.liveActivityError != nil)
    model.setLiveActivityDisabled(false) { nil }
    #expect(activities.hidden == ["manual", "first"])
    model.setLiveActivityDisabled(false) { self.activities.url }
    try await waitUntil { !model.changingLiveActivity }
    #expect(!model.liveActivityDisabled && model.liveActivityError == nil)
    #expect(activities.hidden == ["manual"])
  }

  @Test func invalidLiveActivityListLeavesIconMonitoringUsable() async throws {
    let model = try await open()
    try binary(["APIUsageLiveActivityHiddenClients": "invalid"]).write(to: activities.url)
    model.setLiveActivityDisabled(true) { self.activities.url }
    try await waitUntil { !model.changingLiveActivity }
    #expect(!model.liveActivityDisabled && model.liveActivityError != nil)
    #expect(model.report.ready && model.coordinator.monitoring)
    #expect(activities.hidden == nil)
  }

  @Test(arguments: [nil, false, true] as [Bool?])
  func startupConsumesOnlyAnAssertedAutosave(autosave: Bool?) async throws {
    store.autosave = autosave
    let model = try await open()
    #expect(model.monitoring)
    let expected: [Bool?] = autosave == true ? [true, false] : []
    #expect(store.allowedWrites == expected)
    model.start(.check)
    try await waitUntil { !model.busy }
    #expect(store.allowedWrites == expected)
  }

  @Test func recreationAndPreferenceBurstProduceOneFallingEdge() async throws {
    let model = try await open()
    store.autosave = nil
    source.emit(.preferencesChanged)
    try await waitUntil { !self.store.allowedWrites.isEmpty }
    #expect(store.allowedWrites == [true])
    store.autosave = true
    for _ in 0..<5 { source.emit(.preferencesChanged) }
    try await waitUntil { !model.busy && self.store.allowedWrites.count == 2 }
    #expect(model.report.ready && model.monitoring)
    #expect(store.allowedWrites == [true, false])
  }

  @Test func launchAtLoginTracksTheActualLaunchAgent() throws {
    let model = makeModel()
    #expect(!model.launchAtLogin)
    model.setLaunchAtLogin(true)
    #expect(model.launchAtLogin && model.loginItemError == nil)
    let data = try Data(contentsOf: login.plistURL)
    let plist = try #require(
      PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
    )
    #expect(plist["Label"] as? String == "me.maxchang.quietax.test")
    #expect(
      plist["ProgramArguments"] as? [String] == [
        "/Applications/QuietAX.app/Contents/MacOS/QuietAX", LaunchSource.loginArgument,
      ])
    #expect(plist["RunAtLoad"] as? Bool == true)
    #expect(plist["LimitLoadToSessionType"] as? String == "Aqua")
    #expect(plist["AssociatedBundleIdentifiers"] as? String == "me.maxchang.quietax.test")
    #expect(plist["ProcessType"] as? String == "Interactive")

    model.setLaunchAtLogin(false)
    #expect(!model.launchAtLogin && !FileManager.default.fileExists(atPath: login.plistURL.path))
    try data.write(to: login.plistURL)
    model.refreshLoginItem()
    #expect(model.launchAtLogin)
  }

  @Test func missingExecutableSurfacesLoginItemError() {
    let item = LaunchAgentLoginItem(executablePath: nil, directory: directory)
    let model = makeModel(loginItem: item)
    model.setLaunchAtLogin(true)
    #expect(!model.launchAtLogin && model.loginItemError != nil)
    #expect(!item.isEnabled)
  }
}
