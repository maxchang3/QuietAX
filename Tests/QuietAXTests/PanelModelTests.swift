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

  init() throws {
    defaults = UserDefaults(suiteName: suite)!
    store = try MemoryStore()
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
