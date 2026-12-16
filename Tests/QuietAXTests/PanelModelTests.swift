import Foundation
import Testing

@MainActor
private func waitUntil(
  _ timeout: Duration = .seconds(2), _ condition: @escaping @MainActor () -> Bool
) async throws {
  let deadline = ContinuousClock.now + timeout
  while !condition() && ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(20))
  }
}

private final class ModelRig {
  let suiteName: String
  let defaults: UserDefaults
  let store: MockStore
  let probe: MockProbe
  let login: MockLoginItem
  let unlockProbe: MockUnlockProbe
  let statusObserver: MockStatusItemObserver
  let engine: Engine
  let model: PanelModel

  init(
    autoHide: Bool? = false,
    fileAccess: AccessState = .granted,
    launchedAtLogin: Bool = false,
    unlockSnapshot: UnlockSnapshot = UnlockSnapshot(
      lockWindowVisible: false, statusItemAutosavePresent: true),
    unlockTimeout: TimeInterval = AutoHideCoordinator.unlockTimeoutSeconds,
    cycleSettle: TimeInterval = 0,
    now: @escaping () -> Date = Date.init
  ) throws {
    let (_, ready) = try TestFixtures.tables()
    suiteName = "QuietAXTests." + UUID().uuidString
    defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    if let autoHide {
      defaults.set(autoHide, forKey: PanelModel.autoHideKey)
    }
    store = MockStore(ready, false)
    probe = MockProbe(fileAccess)
    login = MockLoginItem()
    unlockProbe = MockUnlockProbe(snapshot: unlockSnapshot)
    statusObserver = MockStatusItemObserver()
    engine = Engine(store, cycleSettle: cycleSettle)
    model = PanelModel(
      engine: engine, probe: probe, loginItem: login, unlockProbe: unlockProbe,
      statusItemObserver: statusObserver, defaults: defaults, installNeedsMove: false,
      launchedAtLogin: launchedAtLogin, unlockTimeout: unlockTimeout,
      now: now)
  }

  deinit {
    defaults.removePersistentDomain(forName: suiteName)
  }

  var event: Notification { Notification(name: .init("test")) }
}

@MainActor
private func readyRig(autoHide: Bool = false) async throws -> ModelRig {
  let rig = try ModelRig(autoHide: autoHide)
  rig.model.start(.check)
  try await waitUntil { !rig.model.busy && rig.model.report.ready }
  return rig
}

@MainActor
@Suite("PanelModel")
struct PanelModelTests {
  @Test func menuBarRestartRunsOnceWithoutChangingVisibilityOrMonitoring() async throws {
    let rig = try await readyRig(autoHide: true)
    let writes = rig.store.writes
    var requests = 0
    rig.model.restartMenuBar { requests += 1 }
    #expect(rig.model.busy)
    rig.model.restartMenuBar { requests += 1 }
    try await waitUntil { !rig.model.busy }
    #expect(requests == 1 && rig.model.menuBarRestartError == nil)
    #expect(rig.model.autoHide && rig.model.monitoring && rig.statusObserver.active)
    #expect(rig.store.writes == writes)
  }

  @Test func menuBarRestartFailureAllowsRetryAndPreservesQueuedHide() async throws {
    let rig = try await readyRig(autoHide: true)
    rig.model.restartMenuBar { throw Problem("restart failed") }
    try await waitUntil { !rig.model.busy }
    #expect(rig.model.menuBarRestartError == "restart failed")
    #expect(rig.model.report.ready && rig.model.monitoring && !rig.model.showsAccessGuide)

    let writes = rig.store.writes
    rig.model.restartMenuBar {}
    rig.statusObserver.emit(.preferencesChanged)
    try await waitUntil { !rig.model.busy && rig.store.writes > writes }
    #expect(rig.model.menuBarRestartError == nil)
    #expect(rig.store.writes == writes + 2 && rig.store.t.allowed == false)
  }

  @Test func menuBarRestartUnavailableDuringAccessSetup() async throws {
    let rig = try ModelRig(fileAccess: .denied)
    rig.store.blocked = .read
    rig.model.start(.check)
    try await waitUntil { !rig.model.busy }
    #expect(rig.model.showsAccessGuide)
    rig.model.restartMenuBar { Issue.record("Unexpected menu bar restart") }
    #expect(!rig.model.busy)
  }

  @Test func autoHideEnabledByDefaultAndCanBeDisabled() async throws {
    let rig = try ModelRig(autoHide: nil)
    rig.model.start(.check)
    try await waitUntil { !rig.model.busy && rig.model.report.ready }
    #expect(rig.model.report.ready)
    #expect(rig.model.autoHide && rig.model.monitoring)
    #expect(!rig.model.showsAccessGuide)

    rig.model.setAutoHide(false)
    #expect(!rig.model.autoHide && !rig.model.monitoring)
  }

  @Test func pendingHideAfterGrantSurvivesManualRelaunch() async throws {
    let rig = try ModelRig(autoHide: false, fileAccess: .denied)
    rig.store.blocked = .read
    rig.model.start(.check)
    try await waitUntil { !rig.model.busy && rig.model.showsAccessGuide }
    #expect(rig.defaults.bool(forKey: PanelModel.pendingHideAfterGrantKey))

    // Simulate System Settings "Quit Now" followed by manual reopen with FDA granted.
    rig.probe.state = .granted
    rig.store.blocked = nil
    let reopened = PanelModel(
      engine: rig.engine, probe: rig.probe, loginItem: rig.login, unlockProbe: rig.unlockProbe,
      statusItemObserver: rig.statusObserver, defaults: rig.defaults, installNeedsMove: false,
      launchedAtLogin: false)
    reopened.start(.check)
    try await waitUntil { !reopened.busy && rig.store.writes == 2 }
    #expect(reopened.report.ready && rig.store.writes == 2)
    #expect(!rig.defaults.bool(forKey: PanelModel.pendingHideAfterGrantKey))

    // Subsequent reopen should stay read-only.
    let later = PanelModel(
      engine: rig.engine, probe: rig.probe, loginItem: rig.login, unlockProbe: rig.unlockProbe,
      statusItemObserver: rig.statusObserver, defaults: rig.defaults, installNeedsMove: false,
      launchedAtLogin: false)
    later.start(.check)
    try await waitUntil { !later.busy && later.report.ready }
    #expect(rig.store.writes == 2)
  }

  @Test func autoHidePersistsAndResumesAfterRelaunch() async throws {
    let rig = try ModelRig()
    rig.model.start(.check)
    try await waitUntil { !rig.model.busy && rig.model.report.ready }
    rig.model.setAutoHide(true)
    #expect(rig.model.autoHide && rig.model.monitoring)
    #expect(rig.defaults.bool(forKey: PanelModel.autoHideKey))

    let relaunched = PanelModel(
      engine: rig.engine, probe: rig.probe, loginItem: rig.login, unlockProbe: rig.unlockProbe,
      statusItemObserver: rig.statusObserver, defaults: rig.defaults, installNeedsMove: false,
      launchedAtLogin: false)
    #expect(relaunched.autoHide && !relaunched.monitoring)
    relaunched.start(.check)
    try await waitUntil {
      !relaunched.busy && relaunched.report.ready && relaunched.monitoring
    }
    #expect(relaunched.monitoring)
  }

  @Test func unpairedUnlockIsIgnored() async throws {
    let rig = try await readyRig()
    rig.model.setAutoHide(true)
    let initial = rig.store.writes
    rig.model.coordinator.unlock(rig.event)
    try await Task.sleep(for: .milliseconds(450))
    #expect(rig.store.writes == initial)
  }

  @Test func disablingAutoHideCancelsPendingWork() async throws {
    let rig = try await readyRig()
    rig.model.setAutoHide(true)
    let initial = rig.store.writes
    rig.model.coordinator.lock(rig.event)
    rig.model.coordinator.unlock(rig.event)
    rig.model.setAutoHide(false)
    try await Task.sleep(for: .milliseconds(450))
    #expect(!rig.model.monitoring && rig.store.writes == initial + 1 && rig.store.t.allowed == true)
  }

  @Test func relockCancelsPendingWork() async throws {
    let rig = try await readyRig()
    rig.model.setAutoHide(true)
    let initial = rig.store.writes
    rig.model.coordinator.lock(rig.event)
    rig.model.coordinator.unlock(rig.event)
    rig.model.coordinator.lock(rig.event)
    try await Task.sleep(for: .milliseconds(450))
    #expect(rig.store.writes == initial + 1 && rig.store.t.allowed == true)
  }

  @Test func sleepCancelsPendingTimer() async throws {
    let rig = try await readyRig()
    rig.model.setAutoHide(true)
    let initial = rig.store.writes
    rig.model.coordinator.lock(rig.event)
    rig.model.coordinator.unlock(rig.event)
    rig.model.coordinator.sleep(rig.event)
    try await Task.sleep(for: .milliseconds(450))
    #expect(rig.store.writes == initial + 1 && rig.store.t.allowed == true)
  }

  @Test func unlockRunsOneRoundTripAfterDelay() async throws {
    let rig = try await readyRig()
    let ready = rig.store.t
    rig.model.setAutoHide(true)
    let initial = rig.store.writes
    let start = ContinuousClock.now
    rig.model.coordinator.lock(rig.event)
    rig.model.coordinator.unlock(rig.event)
    try await waitUntil { rig.store.writes == initial + 2 && !rig.model.busy }
    let elapsed = start.duration(to: ContinuousClock.now)
    #expect(elapsed >= .milliseconds(250))
    #expect(rig.store.writes == initial + 2)
    #expect(rig.store.t.matches(ready) && rig.model.report.ready)
    try await Task.sleep(for: .milliseconds(350))
    #expect(rig.store.writes == initial + 2)
    #expect(rig.model.monitoring)
  }

  @Test func liveActivityChangeCannotReplaceUnlockFallback() async throws {
    let rig = try await readyRig(autoHide: true)
    rig.model.coordinator.lock(rig.event)
    rig.model.coordinator.unlock(rig.event)
    // The autosave entry stays present, so only the unlock fallback can hide it.
    rig.statusObserver.emit(.hiddenClientsChanged)

    try await waitUntil(.seconds(1)) { rig.store.writes == 2 && !rig.model.busy }
    #expect(rig.store.writes == 2 && rig.store.t.allowed == false)
  }

  @Test func liveActivityChangeCannotReplaceScheduledEventTapHide() async throws {
    let rig = try ModelRig(
      autoHide: true,
      unlockSnapshot: UnlockSnapshot(lockWindowVisible: false, statusItemAutosavePresent: false))
    rig.model.start(.check)
    try await waitUntil { rig.model.monitoring && !rig.model.busy }
    rig.unlockProbe.snapshot = UnlockSnapshot(
      lockWindowVisible: false, statusItemAutosavePresent: true)
    rig.statusObserver.emit(.eventTapAdded)
    // Deliver both notifications on the same main actor turn, before the settle delay.
    rig.statusObserver.emit(.hiddenClientsChanged)

    try await waitUntil(.seconds(1)) { rig.store.writes == 2 && !rig.model.busy }
    #expect(rig.store.writes == 2 && rig.store.t.allowed == false)
  }

  @Test func preferencesBurstDuringHideProducesOnlyOneRoundTrip() async throws {
    let rig = try await readyRig(autoHide: true)
    for _ in 0..<5 { rig.statusObserver.emit(.preferencesChanged) }
    try await waitUntil { !rig.model.busy }
    #expect(rig.store.writes == 2 && rig.store.t.allowed == false)
  }

  @Test func watchRemembersBriefDisappearanceBetweenPolls() async throws {
    let rig = try await readyRig(autoHide: true)
    rig.statusObserver.emit(.hiddenClientsChanged)
    rig.unlockProbe.snapshot = UnlockSnapshot(
      lockWindowVisible: false, statusItemAutosavePresent: false)
    rig.statusObserver.emit(.preferencesChanged)
    rig.unlockProbe.snapshot = UnlockSnapshot(
      lockWindowVisible: false, statusItemAutosavePresent: true)
    rig.statusObserver.emit(.eventTapAdded)

    try await waitUntil { rig.store.writes == 2 && !rig.model.busy }
    #expect(rig.store.writes == 2 && rig.store.t.allowed == false)
  }

  @Test func relockCancelsHideQueuedBehindMenuBarRestart() async throws {
    let rig = try await readyRig(autoHide: true)
    rig.model.restartMenuBar {}
    rig.statusObserver.emit(.preferencesChanged)
    rig.model.coordinator.lock(rig.event)
    rig.statusObserver.emit(.preferencesChanged)
    try await waitUntil { !rig.model.busy && rig.store.writes >= 1 }
    #expect(rig.store.writes == 1 && rig.store.t.allowed == true)
  }

  @Test func manualActionReplacesPendingTimer() async throws {
    let rig = try await readyRig()
    rig.model.setAutoHide(true)
    let initial = rig.store.writes
    rig.model.coordinator.lock(rig.event)
    rig.model.coordinator.unlock(rig.event)
    rig.model.start(.hide(.manual))
    try await waitUntil { rig.store.writes == initial + 2 && !rig.model.busy }
    try await Task.sleep(for: .milliseconds(450))
    #expect(rig.store.writes == initial + 2)
  }

  @Test func failureStopsMonitoringUntilRecovery() async throws {
    let rig = try await readyRig()
    rig.model.setAutoHide(true)
    rig.store.fail = true
    rig.model.start(.hide(.manual))
    try await waitUntil { !rig.model.busy && rig.model.report.failed }
    #expect(rig.model.report.failed && !rig.model.monitoring)
    #expect(rig.model.autoHide)
    rig.store.fail = false
    rig.model.start(.check)
    try await waitUntil {
      !rig.model.busy && rig.model.report.ready && rig.model.monitoring
    }
    #expect(rig.model.report.ready && rig.model.monitoring)
  }

  @Test func accessGuideFlowAutoHidesOnceGranted() async throws {
    let rig = try ModelRig(fileAccess: .denied)
    rig.store.blocked = .read
    #expect(rig.model.showsAccessGuide && !rig.model.needsRelaunchForAccess)
    rig.model.start(.check)
    try await waitUntil { !rig.model.busy && rig.model.report.accessIssue == .read }
    #expect(rig.model.showsAccessGuide && !rig.model.report.ready)
    let writesBefore = rig.store.writes
    rig.model.recheckAccess()
    try await waitUntil { !rig.model.busy }
    #expect(rig.model.report.accessIssue == .read && rig.store.writes == writesBefore)

    rig.probe.state = .granted
    rig.model.refreshAccess()
    #expect(rig.model.needsRelaunchForAccess)

    rig.store.blocked = nil
    rig.model.recheckAccess()
    try await waitUntil { !rig.model.busy && rig.store.writes == writesBefore + 2 }
    #expect(rig.model.report.ready && !rig.model.showsAccessGuide)
    #expect(rig.store.writes == writesBefore + 2 && !rig.model.monitoring)
  }

  @Test func firstLaunchWithUnconfiguredPrefsAutoHidesOnce() async throws {
    let (empty, _) = try TestFixtures.tables()
    let rig = try ModelRig(autoHide: nil)
    rig.store.t = empty
    rig.store.h = nil
    rig.model.start(.check)
    try await waitUntil { !rig.model.busy && rig.store.writes == 2 }
    #expect(rig.model.report.ready && rig.store.h == false && rig.store.t.allowed == false)
  }

  @Test func launchAtLoginFollowsLaunchAgentState() throws {
    let rig = try ModelRig()
    #expect(!rig.model.launchAtLogin)

    rig.model.setLaunchAtLogin(true)
    #expect(rig.login.enableCalls == 1 && rig.model.launchAtLogin)
    #expect(rig.model.loginItemError == nil)

    rig.model.setLaunchAtLogin(false)
    #expect(rig.login.disableCalls == 1 && !rig.model.launchAtLogin)

    rig.login.isEnabled = true
    rig.model.refreshLoginItem()
    #expect(rig.model.launchAtLogin)
  }

  @Test func togglingAutoHideAppliesHideAndShowImmediately() async throws {
    let rig = try await readyRig()
    let initial = rig.store.writes
    rig.model.setAutoHide(true, applyNow: true)
    try await waitUntil { !rig.model.busy && rig.store.writes == initial + 2 }
    #expect(rig.model.autoHide && rig.model.monitoring && rig.store.writes == initial + 2)
    #expect(rig.store.t.allowed == false && rig.store.h == false)

    // Turning the switch off immediately restores the icon and stops monitoring.
    rig.model.setAutoHide(false, applyNow: true)
    try await waitUntil { !rig.model.busy && rig.store.writes == initial + 3 }
    #expect(!rig.model.autoHide && !rig.model.monitoring)
    #expect(rig.store.t.allowed == true && rig.store.h == nil)

    // Reopening with autoHide disabled keeps the icon visible instead of auto-hiding again.
    let reopened = PanelModel(
      engine: rig.engine, probe: rig.probe, loginItem: rig.login, unlockProbe: rig.unlockProbe,
      statusItemObserver: rig.statusObserver, defaults: rig.defaults, installNeedsMove: false,
      launchedAtLogin: false)
    reopened.start(.check)
    try await waitUntil { !reopened.busy && reopened.report.ready }
    #expect(rig.store.writes == initial + 3 && rig.store.t.allowed == true && rig.store.h == nil)
  }

  @Test func sleepArmsUnlockWithoutPriorLock() async throws {
    let rig = try await readyRig()
    rig.model.setAutoHide(true)
    let initial = rig.store.writes
    rig.model.coordinator.sleep(rig.event)
    rig.model.coordinator.unlock(rig.event)
    try await waitUntil { rig.store.writes == initial + 2 && !rig.model.busy }
    #expect(rig.store.writes == initial + 2 && rig.model.monitoring)
  }

  @Test func adaptiveUnlockTriggersRightAfterStatusItemRecreates() async throws {
    let rig = try ModelRig(
      unlockSnapshot: UnlockSnapshot(lockWindowVisible: true, statusItemAutosavePresent: false),
      cycleSettle: 0.4)
    rig.model.start(.check)
    try await waitUntil { !rig.model.busy && rig.model.report.ready }
    rig.model.setAutoHide(true)
    let initial = rig.store.writes

    rig.model.coordinator.lock(rig.event)
    try await waitUntil { rig.store.writes == initial + 1 && rig.store.t.allowed == true }
    rig.model.coordinator.unlock(rig.event)
    try await Task.sleep(for: .milliseconds(60))
    #expect(rig.store.writes == initial + 1 && rig.store.t.allowed == true)

    // Lock screen disappears, then AXVisualSupportAgent recreates its autosave entry.
    rig.unlockProbe.snapshot = UnlockSnapshot(
      lockWindowVisible: false, statusItemAutosavePresent: false)
    try await Task.sleep(for: .milliseconds(30))
    #expect(rig.store.writes == initial + 1 && rig.store.t.allowed == true)

    // Because lock pre-armed isAllowed=true, unlock hides in a single write without cycleSettle.
    let recreatedAt = ContinuousClock.now
    rig.unlockProbe.snapshot = UnlockSnapshot(
      lockWindowVisible: false, statusItemAutosavePresent: true)
    try await waitUntil { rig.store.writes == initial + 2 && !rig.model.busy }
    let afterRecreate = recreatedAt.duration(to: ContinuousClock.now)
    #expect(afterRecreate >= .milliseconds(25) && afterRecreate < .milliseconds(200))
    #expect(rig.store.writes == initial + 2 && rig.store.t.allowed == false)
  }

  @Test func adaptiveUnlockSkipsHideWhenNoStatusItemAppears() async throws {
    let rig = try ModelRig(
      unlockSnapshot: UnlockSnapshot(lockWindowVisible: false, statusItemAutosavePresent: false),
      unlockTimeout: 0.12)
    rig.model.start(.check)
    try await waitUntil { !rig.model.busy && rig.model.report.ready }
    rig.model.setAutoHide(true)
    let initial = rig.store.writes

    rig.model.coordinator.lock(rig.event)
    try await waitUntil { rig.store.writes == initial + 1 && rig.store.t.allowed == true }
    rig.model.coordinator.unlock(rig.event)
    try await Task.sleep(for: .milliseconds(220))
    #expect(rig.store.writes == initial + 1 && rig.store.t.allowed == true)
  }

  @Test func launchAtLoginErrorsAreSurfaced() throws {
    let rig = try ModelRig()
    rig.login.enableError = Problem("denied")
    rig.model.setLaunchAtLogin(true)
    #expect(!rig.model.launchAtLogin)
    #expect(rig.model.loginItemError != nil)

    rig.model.setLaunchAtLogin(true)
    #expect(rig.login.enableCalls == 2)
  }

  @Test func prefsChangeAfterLiveActivityEndPrearmsAndRehidesInOneWrite() async throws {
    let rig = try await readyRig(autoHide: true)
    #expect(rig.statusObserver.active)
    let initial = rig.store.writes

    // Live Activity takes over -> menu extra removed -> prefs change with absent autosave.
    rig.unlockProbe.snapshot = UnlockSnapshot(
      lockWindowVisible: false, statusItemAutosavePresent: false)
    rig.statusObserver.emit(.preferencesChanged)
    try await waitUntil { rig.store.writes == initial + 1 && rig.store.t.allowed == true }
    #expect(rig.store.t.allowed == true)

    // 60s later Live Activity ends -> menu extra recreated -> hides in 1 single write.
    rig.unlockProbe.snapshot = UnlockSnapshot(
      lockWindowVisible: false, statusItemAutosavePresent: true)
    rig.statusObserver.emit(.preferencesChanged)
    try await waitUntil { rig.store.writes == initial + 2 && !rig.model.busy }
    #expect(rig.store.t.allowed == false && rig.store.writes == initial + 2)
  }

  @Test func prefsFlushEchoAfterHideIsIgnoredUntilWindowExpires() async throws {
    var now = Date()
    let rig = try ModelRig(autoHide: true, now: { now })
    rig.model.start(.check)
    try await waitUntil { !rig.model.busy && rig.model.monitoring }
    let initial = rig.store.writes

    // Simulate a fast unlock hide completing at t=0.
    rig.model.start(.hide(.manual))
    try await waitUntil { rig.store.writes == initial + 2 && !rig.model.busy }

    // 5s later cfprefsd flushes AXVisualSupportAgent.plist -> ignored as echo of our own hide.
    now.addTimeInterval(5)
    rig.statusObserver.emit(.preferencesChanged)
    try await Task.sleep(for: .milliseconds(80))
    #expect(rig.store.writes == initial + 2)

    // Later (>10s), a coalesced <5s Live Activity cycle rewrites the plist -> triggers hide.
    now.addTimeInterval(10)
    rig.statusObserver.emit(.preferencesChanged)
    try await waitUntil { rig.store.writes == initial + 4 && !rig.model.busy }
    #expect(rig.store.t.allowed == false && rig.store.writes == initial + 4)
  }

  @Test func hiddenClientsChangedWaitsForRecreationWithoutUnlockFallback() async throws {
    let rig = try await readyRig(autoHide: true)
    let initial = rig.store.writes
    rig.statusObserver.emit(.hiddenClientsChanged)
    try await Task.sleep(for: .milliseconds(400))
    #expect(rig.store.writes == initial)

    rig.unlockProbe.snapshot = UnlockSnapshot(
      lockWindowVisible: false, statusItemAutosavePresent: false)
    try await waitUntil { rig.store.writes == initial + 1 }
    #expect(rig.store.t.allowed == true)

    rig.unlockProbe.snapshot = UnlockSnapshot(
      lockWindowVisible: false, statusItemAutosavePresent: true)
    try await waitUntil { rig.store.writes == initial + 2 && !rig.model.busy }
    #expect(rig.store.writes == initial + 2 && rig.store.t.allowed == false)
  }

  @Test func hiddenClientsChangedTriggersFastHideWhenStatusItemAppears() async throws {
    let rig = try ModelRig(
      autoHide: true,
      unlockSnapshot: UnlockSnapshot(lockWindowVisible: false, statusItemAutosavePresent: false))
    rig.model.start(.check)
    try await waitUntil { !rig.model.busy && rig.model.monitoring }
    let initial = rig.store.writes

    rig.statusObserver.emit(.hiddenClientsChanged)
    try await Task.sleep(for: .milliseconds(30))
    #expect(rig.store.writes == initial)

    rig.unlockProbe.snapshot = UnlockSnapshot(
      lockWindowVisible: false, statusItemAutosavePresent: true)
    try await waitUntil { rig.store.writes == initial + 2 && !rig.model.busy }
    #expect(rig.store.t.allowed == false)
  }

  @Test func eventTapAddedIgnoresSteadyStateAndHidesWhenPreviouslyAbsent() async throws {
    let rig = try await readyRig(autoHide: true)
    let initial = rig.store.writes

    // Steady state (status item already present) -> event tap added does nothing.
    rig.statusObserver.emit(.eventTapAdded)
    try await Task.sleep(for: .milliseconds(80))
    #expect(rig.store.writes == initial)

    // Status item disappears (e.g. Live Activity took over or all AX apps quit).
    rig.unlockProbe.snapshot = UnlockSnapshot(
      lockWindowVisible: false, statusItemAutosavePresent: false)
    rig.statusObserver.emit(.preferencesChanged)
    try await waitUntil { rig.store.writes == initial + 1 && rig.store.t.allowed == true }

    // Later an AX app starts an event tap -> menu extra appears -> fast hide in 1 write.
    rig.statusObserver.emit(.eventTapAdded)
    rig.unlockProbe.snapshot = UnlockSnapshot(
      lockWindowVisible: false, statusItemAutosavePresent: true)
    try await waitUntil { rig.store.writes == initial + 2 && !rig.model.busy }
    #expect(rig.store.t.allowed == false && rig.store.writes == initial + 2)
  }

  @Test func launchedAtLoginWithAutoHideHidesAlreadyPresentStatusItem() async throws {
    let rig = try ModelRig(
      autoHide: true,
      launchedAtLogin: true,
      unlockSnapshot: UnlockSnapshot(lockWindowVisible: false, statusItemAutosavePresent: true))
    rig.model.start(.check)
    try await waitUntil { !rig.model.busy && rig.store.writes == 2 }
    #expect(rig.model.monitoring && rig.store.t.allowed == false && rig.store.writes == 2)
  }
}
