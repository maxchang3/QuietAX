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

  private func makeModel(
    loginItem: LaunchAgentLoginItem? = nil, restart: @escaping () throws -> Void = {}
  )
    -> PanelModel
  {
    PanelModel(
      engine: Engine(store, cycleSettle: 0),
      preferences: ControlCenterPreferences(directory: directory, defaults: defaults),
      loginItem: loginItem ?? login,
      liveActivity: LiveActivityPreferences(
        file: activities.url, defaults: defaults, read: activities.read,
        setHidden: activities.setHidden),
      menu: MenuBarPreferences(directory: directory, defaults: defaults), restart: restart,
      lockWindowVisible: { false }, statusItemObserver: source, defaults: defaults,
      installNeedsMove: false)
  }

  private func selectApps(_ model: PanelModel, _ ids: Set<String>) async throws {
    try model.settings.activities.grant.authorize(activities.url)
    model.choose(.apps)
    model.confirm()
    model.openActivityApps()
    try await waitUntil { model.activityApps != nil }
    model.selection = ids
    model.saveApps()
    try await waitUntil { !model.busy }
    try #require(model.state.mode == .apps)
  }

  private func savedSettings() throws -> [String: Any] {
    let data = try #require(defaults.data(forKey: "hidingState"))
    return try #require(try unpack(data) as? [String: Any])
  }

  private func open(
    loginItem: LaunchAgentLoginItem? = nil, restart: @escaping () throws -> Void = {}
  ) async throws -> PanelModel {
    let model = makeModel(loginItem: loginItem, restart: restart)
    try activities.write(clients: ["bundle:example"], hidden: [])
    try await selectApps(model, ["example"])
    try model.preferences.authorize(directory)
    model.setAutoHide(true)
    try await waitUntil { !model.busy }
    try #require(model.monitoring)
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

  @Test func firstLaunchAndCancellationDoNotTouchSystemPreferences() throws {
    try activities.write(clients: [], hidden: ["external"])
    let model = makeModel()
    model.launch()
    #expect(!model.enabled && !model.choosing && !model.monitoring && !model.busy)
    model.setEnabled(true)
    #expect(model.choosing && model.pending == .all && model.state.mode == .off)
    model.choose(.apps)
    model.cancel()
    #expect(!model.enabled && !model.choosing)
    #expect(store.allowedWrites.isEmpty && activities.hidden == ["external"])
    #expect(!model.settings.hasSavedMode)
    #expect(!login.isEnabled && !model.settings.menu.grant.isActive)
  }

  @Test(arguments: ["off", "apps"])
  func unversionedSettingsKeepTheirModeAndRestoreData(mode: String) async throws {
    var fields: [String: Any] = [
      "mode": mode, "last": "apps", "selected": ["inactive"], "autoHide": true,
    ]
    if mode == "apps" { fields["originalIcon"] = ["allowed": true, "current": false] }
    defaults.set(try binary(fields), forKey: "hidingState")
    defaults.set(false, forKey: "autoHideOnUnlock")
    defaults.set(["inactive": false], forKey: "originalActivityVisibility")
    let model = makeModel()
    model.launch()
    try await waitUntil { !model.busy }
    fields["schemaVersion"] = 1
    let saved = try savedSettings()
    #expect((saved as NSDictionary).isEqual(to: fields))
    #expect(model.monitoring == (mode == "apps") && model.error == nil)
    #expect(model.settings.activities.originals == ["inactive": false])
    #expect(store.allowedWrites.isEmpty && activities.hidden == [])
  }

  @Test(arguments: [2, 0])
  func unsupportedSettingsBlockChangesAndPreserveLogin(version: Int) async throws {
    let data = try binary(
      [
        "schemaVersion": version, "mode": "apps", "last": "apps", "selected": ["saved"],
        "autoHide": true,
      ] as [String: Any])
    defaults.set(data, forKey: "hidingState")
    defaults.set(true, forKey: "autoHideOnUnlock")
    try login.setEnabled(true)
    let model = makeModel()
    model.launch()
    try await waitUntil { !model.busy }
    #expect(model.settingsUnavailable && !model.shouldLaunchAtLogin && !model.monitoring)
    model.setEnabled(true)
    model.setLaunchAtLogin(false)
    #expect(!model.choosing && model.error != nil)
    #expect(throws: (any Error).self) { try model.settings.apply(HidingState()) }
    #expect(defaults.data(forKey: "hidingState") == data && login.isEnabled)
    #expect(store.allowedWrites.isEmpty && activities.hidden == [])
  }

  @Test func runtimeUnsupportedSettingsResetInMemoryState() async throws {
    let model = try await open()
    let future = try binary(
      [
        "schemaVersion": 2, "mode": "apps", "last": "apps", "selected": ["example"],
        "autoHide": true,
      ] as [String: Any])
    defaults.set(future, forKey: "hidingState")
    model.recheck()
    try await waitUntil { !model.busy }
    #expect(model.settingsUnavailable && !model.monitoring && model.state == HidingState())
    #expect(!model.shouldLaunchAtLogin && model.error != nil)
  }

  @Test func malformedUnversionedSettingsRemainUntouchedUntilRepaired() async throws {
    let invalid = try binary(["mode": "apps"])
    defaults.set(invalid, forKey: "hidingState")
    let model = makeModel()
    model.launch()
    #expect(model.error != nil && defaults.data(forKey: "hidingState") == invalid)
    defaults.set(
      try binary(
        [
          "mode": "apps", "last": "apps", "selected": ["saved"], "autoHide": false,
        ] as [String: Any]), forKey: "hidingState")
    model.recheck()
    try await waitUntil { !model.busy }
    #expect(!model.settingsUnavailable && model.error == nil)
    #expect(model.enabled && model.state.selected == ["saved"])
    #expect(try savedSettings()["schemaVersion"] as? Int == 1)
  }

  @Test func upgradeImportsExistingAppsAndMonitoringOnce() async throws {
    defaults.set(true, forKey: "autoHideOnUnlock")
    try login.setEnabled(true)
    let hidden = ["one", "two", "three", "inactive"]
    try activities.write(clients: ["bundle:one"], hidden: hidden)
    let model = makeModel()
    #expect(model.shouldLaunchAtLogin)
    model.launch()
    try await waitUntil { !model.busy }
    #expect(model.state.mode == .apps && model.state.last == .apps)
    #expect(try savedSettings()["schemaVersion"] as? Int == 1)
    #expect(model.state.selected == Set(hidden))
    #expect(model.autoHideEnabled && model.monitoring && model.launchAtLogin)
    #expect(
      model.state.originalIcon == IconSettings(allowed: false, current: false, autosave: false))
    #expect(activities.hidden == hidden && model.settings.activities.originals.isEmpty)
    #expect(store.allowedWrites.isEmpty && store.hostWrites.isEmpty)
    _ = model.prepareToQuit()

    try activities.write(clients: [], hidden: ["external"])
    let relaunched = makeModel()
    relaunched.launch()
    try await waitUntil { !relaunched.busy }
    #expect(relaunched.state == model.state && relaunched.monitoring)
    #expect(activities.hidden == ["external"])
  }

  @Test func upgradeKeepsAutoHideOffAndRestoresOnlyPreviouslyManagedApps() async throws {
    defaults.set(true, forKey: "indicatorGuideCompleted")
    defaults.set(false, forKey: "autoHideOnUnlock")
    defaults.set(["owned", "removed"], forKey: "managedLiveActivityClients")
    try activities.write(clients: [], hidden: ["owned", "manual"])
    let model = makeModel()
    #expect(!model.shouldLaunchAtLogin)
    try model.settings.activities.grant.authorize(activities.url)
    model.launch()
    try await waitUntil { !model.busy }
    #expect(model.state.mode == .apps && model.state.selected == ["owned", "manual"])
    #expect(!model.monitoring && !model.autoHideEnabled && !model.launchAtLogin)
    #expect(model.settings.activities.originals == ["owned": false])
    model.setEnabled(false)
    try await waitUntil { !model.busy }
    #expect(activities.hidden == ["manual"] && !model.enabled)

    defaults.set(true, forKey: "autoHideOnUnlock")
    let relaunched = makeModel()
    #expect(!relaunched.shouldLaunchAtLogin)
    relaunched.launch()
    #expect(!relaunched.enabled && !relaunched.busy && !relaunched.monitoring)
  }

  @Test func disabledUpgradeDoesNotAdoptLaterSystemChanges() async throws {
    defaults.set(false, forKey: "autoHideOnUnlock")
    let model = makeModel()
    model.launch()
    try await waitUntil { !model.busy }
    #expect(model.settings.hasSavedMode && !model.enabled)
    try activities.write(clients: [], hidden: ["external"])
    let relaunched = makeModel()
    relaunched.launch()
    #expect(!relaunched.busy && !relaunched.enabled && relaunched.state.selected.isEmpty)
  }

  @Test func failedUpgradeCanRetryWithoutReplacingMissingSettings() async throws {
    defaults.set(true, forKey: "indicatorGuideCompleted")
    store.blocked = .read
    let model = makeModel()
    model.launch()
    try await waitUntil { !model.busy }
    #expect(model.error != nil && !model.settings.hasSavedMode && !model.monitoring)
    store.blocked = nil
    model.recheck()
    try await waitUntil { !model.busy }
    #expect(model.error == nil && model.monitoring && model.state.selected.isEmpty)
    #expect(!model.launchAtLogin && !login.isEnabled)
  }

  @Test func globalFilterPersistsWithoutObserversOrPerAppWrites() async throws {
    var restarts = 0
    let model = makeModel { restarts += 1 }
    store.blocked = .read
    try activities.write(clients: ["bundle:first"], hidden: [])
    model.setEnabled(true)
    try model.settings.menu.grant.authorize(directory)
    model.confirm()
    try await waitUntil { !model.busy }
    #expect(model.state.mode == .all && !model.choosing && model.error == nil)
    #expect(try savedSettings()["schemaVersion"] as? Int == 1)
    #expect(try model.settings.menu.isHidden())
    #expect(!model.settings.activities.grant.isActive && !model.monitoring)
    #expect(!model.prepareToQuit() && restarts == 1)
    try activities.write(clients: ["bundle:first", "bundle:new"], hidden: [])
    let relaunched = makeModel()
    relaunched.launch()
    try await waitUntil { !relaunched.busy }
    #expect(relaunched.state.mode == .all && !relaunched.monitoring && relaunched.error == nil)
    #expect(store.allowedWrites.isEmpty && activities.hidden == [])
    relaunched.setEnabled(false)
    try await waitUntil { !relaunched.busy }
    #expect(try !relaunched.settings.menu.isHidden())
    #expect(!relaunched.enabled && !login.isEnabled)
  }

  @Test func existingOptOutRequiresConsentAndIsRestoredAcrossLaunches() async throws {
    let model = makeModel()
    try activities.write(clients: [], hidden: ["manual"])
    try model.settings.menu.grant.authorize(directory)
    model.choose(.all)
    model.confirm()
    try await waitUntil { !model.busy }
    #expect(model.conflicts == ["manual"] && model.state.mode == .off)
    #expect(try !model.settings.menu.isHidden())
    #expect(activities.hidden == ["manual"])
    try model.settings.activities.grant.authorize(activities.url)
    model.confirm()
    try await waitUntil { !model.busy }
    #expect(model.state.mode == .all && activities.hidden == [])
    try activities.write(clients: [], hidden: ["external"])
    let after = makeModel()
    after.setEnabled(false)
    try await waitUntil { !after.busy }
    #expect(activities.hidden == ["external", "manual"])
    #expect(try !after.settings.menu.isHidden())
  }

  @Test func cancellingHideAllKeepsTheActiveModeAndBackgroundSettings() async throws {
    let model = try await open()
    model.setLaunchAtLogin(true)
    let state = model.state
    let writes = store.allowedWrites
    model.choose(.all)
    #expect(model.pending == .all && !model.choosing && !model.busy)
    #expect(model.state == state && model.monitoring && login.isEnabled)
    model.cancel()
    #expect(model.pending == nil && model.state == state && model.monitoring)
    #expect(login.isEnabled && store.allowedWrites == writes && activities.hidden == ["example"])
  }

  @Test func switchWithAdditionalOptOutRequiresSeparateConsent() async throws {
    let model = try await open()
    try model.settings.menu.grant.authorize(directory)
    try activities.write(clients: [], hidden: ["example", "external"])
    model.choose(.all)
    model.confirm()
    try await waitUntil { !model.busy }
    #expect(model.pending == .all && model.conflicts == ["external"] && !model.choosing)
    #expect(model.state.mode == .apps && model.monitoring)
    model.cancel()
    #expect(model.conflicts.isEmpty && activities.hidden == ["example", "external"])
    model.choose(.all)
    model.confirm()
    try await waitUntil { !model.busy }
    #expect(model.conflicts == ["external"])
    model.confirm()
    try await waitUntil { !model.busy }
    #expect(model.state.mode == .all && model.pending == nil && activities.hidden == [])
  }

  @Test func perAppChoicesSurviveGlobalModeAndLoginItemIsRemoved() async throws {
    let model = try await open()
    model.setLaunchAtLogin(true)
    try model.settings.menu.grant.authorize(directory)
    model.choose(.all)
    model.confirm()
    try await waitUntil { !model.busy }
    #expect(!model.monitoring && !login.isEnabled && model.state.mode == .all)
    #expect(activities.hidden == [] && store.table.allowed == false)
    try activities.write(clients: ["bundle:new"], hidden: [])
    let reopened = makeModel()
    reopened.choose(.apps)
    #expect(reopened.showingApps && !reopened.choosing && reopened.state.mode == .all)
    reopened.showingApps = false
    reopened.dismissActivityApps()
    #expect(reopened.pending == nil && reopened.state.mode == .all)
    #expect(try reopened.settings.menu.isHidden())
    reopened.choose(.apps)
    reopened.openActivityApps()
    try await waitUntil { reopened.activityApps != nil }
    #expect(reopened.selection == ["example"])
    reopened.saveApps()
    try await waitUntil { !reopened.busy }
    #expect(activities.hidden == ["example"] && reopened.monitoring)
    #expect(try !reopened.settings.menu.isHidden())
    reopened.setEnabled(false)
    try await waitUntil { !reopened.busy }
    #expect(activities.hidden == [] && !reopened.monitoring)
    reopened.setEnabled(true)
    try await waitUntil { !reopened.busy }
    #expect(activities.hidden == ["example"] && reopened.monitoring)
  }

  @Test func noBackgroundUntilAutoHideIsExplicitlyEnabled() async throws {
    let model = makeModel()
    try activities.write(clients: ["bundle:app"], hidden: [])
    try await selectApps(model, ["app"])
    #expect(activities.hidden == ["app"] && !model.monitoring)
    model.setAutoHide(true)
    #expect(model.requestingIcon && model.autoHideEnabled && !model.monitoring)
    model.setAutoHide(false)
    #expect(!model.requestingIcon && !model.autoHideEnabled && !model.busy)
    #expect(!model.state.autoHide && store.allowedWrites.isEmpty)
    model.showingApps = true
    model.openActivityApps()
    try await waitUntil { model.activityApps != nil }
    model.selection = []
    model.saveApps()
    try await waitUntil { !model.busy }
    #expect(!model.enabled && activities.hidden == [])
  }

  @Test func uncheckingPreHiddenLastAppTurnsOffHidingAndUnhidesIt() async throws {
    let model = makeModel()
    try activities.write(clients: ["bundle:manual"], hidden: ["manual"])
    try await selectApps(model, ["manual"])
    #expect(activities.hidden == ["manual"] && model.settings.activities.originals.isEmpty)
    model.showingApps = true
    model.openActivityApps()
    try await waitUntil { model.activityApps != nil }
    #expect(model.selection == ["manual"])
    model.selection = []
    model.saveApps()
    try await waitUntil { !model.busy }
    #expect(!model.enabled && model.state.mode == .off)
    #expect(activities.hidden == [] && model.settings.activities.originals.isEmpty)
  }

  @Test func diagnosticsOmitEmptyDetailSectionWhenNotMonitoring() async throws {
    let model = makeModel()
    var result: String?
    model.diagnostics(visibility: { .unknown }, completion: { result = $0 })
    try await waitUntil { result != nil }
    let text = try #require(result)
    #expect(text.contains("Settings schema: 1"))
    #expect(!text.contains("\n\n") && text.hasSuffix("\nIcon visibility: unknown"))
  }

  @Test func restartFailurePreservesVerifiedSwitchAndAllowsRetry() async throws {
    var calls = 0
    let model = makeModel {
      calls += 1
      if calls == 1 { throw Problem("restart failed") }
    }
    try model.settings.menu.grant.authorize(directory)
    model.choose(.all)
    model.confirm()
    try await waitUntil { !model.busy }
    #expect(
      model.error == "restart failed" && model.refreshFailed && model.state.mode == .all
        && !model.monitoring)
    model.restartMenuBar()
    model.restartMenuBar()
    try await waitUntil { !model.busy }
    #expect(calls == 2 && model.error == nil && !model.refreshFailed)
    model.setEnabled(false)
    try await waitUntil { !model.busy }
    #expect(!model.enabled)
  }

  @Test func failedSwitchRollsBackFilterAndClientEdits() async throws {
    let model = try await open()
    try model.settings.menu.grant.authorize(directory)
    store.table = try menuTable(allowed: true)
    store.interruptNextWrite = true
    model.choose(.all)
    model.confirm()
    try await waitUntil { !model.busy }
    #expect(model.error != nil && model.state.mode == .apps)
    #expect(model.pending == nil && !model.choosing)
    #expect(try !model.settings.menu.isHidden())
    #expect(activities.hidden == ["example"] && model.monitoring)
  }

  @Test func cancellingConflictKeepsPriorPreferencesAndRequiresNewConfirmation() async throws {
    let model = makeModel()
    try activities.write(clients: [], hidden: ["manual"])
    try model.settings.menu.grant.authorize(directory)
    model.setEnabled(true)
    #expect(!model.busy && model.pending == .all)
    model.confirm()
    try await waitUntil { !model.busy }
    model.cancel()
    #expect(!model.enabled && !model.choosing && activities.hidden == ["manual"])
    model.setEnabled(true)
    #expect(!model.busy && model.pending == .all)
    #expect(try !model.settings.menu.isHidden())
  }

  @Test func doesNotTakeOverAnotherToolsFilter() async throws {
    let model = makeModel()
    try model.settings.menu.grant.authorize(directory)
    try model.settings.menu.setHidden(true)
    model.choose(.all)
    model.confirm()
    try await waitUntil { !model.busy }
    #expect(model.error != nil && model.state.mode == .off)
    #expect(try model.settings.menu.isHidden())
    #expect(activities.hidden == [] && !model.monitoring)
  }

  @Test func autoHideCanBeStoppedIndependentlyAndRemovedFromLogin() async throws {
    let model = try await open()
    model.setLaunchAtLogin(true)
    model.setAutoHide(false)
    try await waitUntil { !model.busy }
    #expect(!model.monitoring && !login.isEnabled && !model.launchAtLogin)
    #expect(model.state.mode == .apps && activities.hidden == ["example"])
    let writes = store.allowedWrites
    source.emit(.menuBarLaunched)
    #expect(!model.busy && store.allowedWrites == writes)
  }

  @Test func restartFailureAllowsQueuedIconHide() async throws {
    let model = try await open { throw Problem("restart failed") }
    model.restartMenuBar()
    store.autosave = true
    source.emit(.preferencesChanged)
    try await waitUntil { !model.busy && self.store.allowedWrites.count == 4 }
    #expect(model.monitoring && model.error == nil)
  }

  @Test(arguments: [IconVisibility.visible, .hidden, .unknown])
  func diagnosticsSeparateConfigurationFromVisibility(_ visibility: IconVisibility) async throws {
    let model = try await open()
    model.hideIcon(.manual)
    try await waitUntil { !model.busy }
    store.table = try menuTable(allowed: false, extra: ["private": "sensitive-data"])
    var result: String?
    model.diagnostics(visibility: { visibility }, completion: { result = $0 })
    try await waitUntil { result != nil }
    let text = try #require(result)
    #expect(text.contains("Last settings operation: hide"))
    #expect(text.contains("Settings result: succeeded"))
    #expect(text.contains("Control Center isAllowed: false"))
    #expect(text.contains("Current host visibility: false"))
    #expect(text.contains("Any host visibility: false"))
    #expect(text.contains("Icon visibility: \(visibility.rawValue)"))
    #expect(!text.contains("sensitive-data") && !text.contains("org.test.other"))
    #expect(store.allowedWrites == [true, false, true, false] && store.hostWrites.isEmpty)
    #expect(model.monitoring && !model.busy && model.error == nil)
  }

  @Test func diagnosticsDistinguishMissingAndUnreadableSettings() throws {
    let engine = Engine(try MemoryStore(allowed: nil, host: nil))
    #expect(engine.diagnosticSettings().contains("Control Center isAllowed: missing"))
    #expect(engine.diagnosticSettings().contains("Current host visibility: unset"))
    store.blocked = .read
    #expect(Engine(store).diagnosticSettings().contains("Control Center isAllowed: unknown"))
  }

  @Test func appListUsesSourcesAndHiddenAppsWithoutChangingSettings() async throws {
    let model = makeModel()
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
    model.choose(.apps)
    model.confirm()
    model.openActivityApps()
    try await waitUntil { model.activityApps != nil }
    #expect(
      model.activityApps == [
        LiveActivityApp(id: "test.first", name: "First", isShown: false, isDetected: true),
        LiveActivityApp(id: "/tmp/Tool", name: "Tool", isShown: true, isDetected: true),
        LiveActivityApp(id: "old", name: "old", isShown: false, isDetected: false),
      ])
    #expect(model.selection == ["old", "test.first"])
    #expect(activities.hidden == ["old", "test.first"])
  }

  @Test(arguments: [nil, false, true] as [Bool?])
  func startupConsumesOnlyAnAssertedAutosave(autosave: Bool?) async throws {
    let initial = try await open()
    _ = initial.prepareToQuit()
    store.autosave = autosave
    let model = makeModel()
    model.launch()
    try await waitUntil { !model.busy }
    #expect(model.monitoring)
    let expected: [Bool?] = autosave == true ? [true, false, true, false] : [true, false]
    #expect(store.allowedWrites == expected)
    model.recheck()
    try await waitUntil { !model.busy }
    #expect(store.allowedWrites == expected)
  }

  @Test func recreationAndPreferenceBurstProduceOneFallingEdge() async throws {
    let model = try await open()
    store.autosave = nil
    source.emit(.preferencesChanged)
    try await waitUntil { self.store.allowedWrites.count == 3 }
    #expect(store.allowedWrites == [true, false, true])
    store.autosave = true
    for _ in 0..<5 { source.emit(.preferencesChanged) }
    try await waitUntil { !model.busy && self.store.allowedWrites.count == 4 }
    #expect(model.error == nil && model.monitoring)
    #expect(store.allowedWrites == [true, false, true, false])
  }

  @Test func launchAtLoginTracksTheActualLaunchAgent() async throws {
    let model = try await open()
    #expect(!model.launchAtLogin)
    model.setLaunchAtLogin(true)
    #expect(model.launchAtLogin && model.error == nil)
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

  @Test func missingExecutableSurfacesLoginItemError() async throws {
    let item = LaunchAgentLoginItem(executablePath: nil, directory: directory)
    let model = try await open(loginItem: item)
    model.setLaunchAtLogin(true)
    #expect(!model.launchAtLogin && model.error != nil)
    #expect(!item.isEnabled)
    model.setLaunchAtLogin(false)
    #expect(model.error == nil)
  }
}
