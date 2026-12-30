import Foundation
import Testing

@MainActor
@Suite("AutoHideCoordinator")
final class AutoHideCoordinatorTests {
  private let source = StatusItemSource()
  private let event = Notification(name: .init("test"))
  private var now: TimeInterval = 0
  private var autosave: Bool? = false
  private var unreadable = false
  private var locked = false
  private var menuBarReady = true
  private var busy = false
  private var attempts = 0
  private var reads = 0
  private var windowScans = 0
  private var hides: [HideReason] = []
  private var prearms = 0

  private lazy var coordinator = AutoHideCoordinator(
    readAutosave: { [unowned self] in
      self.reads += 1
      if self.unreadable { throw Problem("read failed") }
      return self.autosave
    },
    lockWindowVisible: { [unowned self] in
      self.windowScans += 1
      return self.locked
    },
    menuBarReady: { [unowned self] in self.menuBarReady },
    observer: source, now: { [unowned self] in self.now },
    prearm: { [unowned self] _ in self.prearms += 1 })

  private func start() {
    coordinator.start { [unowned self] reason in
      self.attempts += 1
      guard !self.busy else { return false }
      self.hides.append(reason)
      self.autosave = false
      return true
    }
  }

  @Test func unpairedUnlockDoesNotHide() {
    start()
    autosave = true
    coordinator.unlock(event)
    #expect(reads == 1 && prearms == 0)
  }

  @Test func recreationDuringObserverRegistrationIsDetected() async throws {
    autosave = true
    start()
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.preferencesChanged])
  }

  @Test func firstFalseAfterRemovalGetsRecheckedWithoutASecondFileEvent() async throws {
    autosave = nil
    start()
    autosave = false
    source.emit(.preferencesChanged)
    #expect(windowScans == 0)
    autosave = true
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.preferencesChanged])
  }

  @Test func wakeWithoutUnlockResumesMonitoringAndCoalescesDuplicateWakes() async throws {
    start()
    coordinator.sleep(event)
    coordinator.sleep(event)
    autosave = true
    source.emit(.preferencesChanged)
    #expect(reads == 1)
    coordinator.wake(event)
    coordinator.wake(event)
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.wake] && prearms == 0)
    autosave = true
    source.emit(.preferencesChanged)
    try await waitUntil { self.hides.count == 2 }
    #expect(hides.last == .preferencesChanged)
  }

  @Test func sleepAndWakeCannotConsumeALockedSession() async throws {
    start()
    coordinator.lock(event)
    coordinator.lock(event)
    coordinator.sleep(event)
    coordinator.wake(event)
    autosave = true
    source.emit(.agentLaunched)
    #expect(reads == 1 && prearms == 1)
    coordinator.unlock(event)
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.unlock])
  }

  @Test func unlockWaitsForTrueAndLockWindowDismissal() async throws {
    start()
    coordinator.lock(event)
    autosave = nil
    coordinator.unlock(event)
    now = 0.27
    autosave = false
    source.emit(.preferencesChanged)
    now = 0.28
    source.emit(.hiddenClientsChanged)
    #expect(windowScans == 0)
    locked = true
    autosave = true
    source.emit(.agentLaunched)
    #expect(hides.isEmpty && prearms == 1 && windowScans == 1)
    locked = false
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.unlock])
  }

  @Test(arguments: [nil, false] as [Bool?])
  func agentLaunchWithoutAnAssertedSignalDoesNotReapply(value: Bool?) async throws {
    autosave = value
    start()
    source.emit(.agentLaunched)
    now = 1.1
    source.emit(.agentLaunched)
    now = 1.6
    source.emit(.preferencesChanged)
    try await Task.sleep(for: .milliseconds(50))
    #expect(windowScans == 0 && prearms == 0 && hides.isEmpty)
  }

  @Test func sleepArmsUnlockAndBusyWorkerResumesItOnce() async throws {
    start()
    coordinator.sleep(event)
    coordinator.unlock(event)
    busy = true
    autosave = true
    source.emit(.preferencesChanged)
    try await waitUntil { self.attempts == 1 }
    source.emit(.hiddenClientsChanged)
    busy = false
    coordinator.resumeQueuedHide()
    coordinator.resumeQueuedHide()
    #expect(hides == [.unlock])
  }

  @Test(arguments: [true, false])
  func queuedHideIsDroppedOnRelockOrSignalLoss(relock: Bool) async throws {
    start()
    busy = true
    autosave = true
    source.emit(.preferencesChanged)
    try await waitUntil { self.attempts == 1 }
    if relock { coordinator.lock(event) } else { autosave = false }
    busy = false
    coordinator.resumeQueuedHide()
    #expect(hides.isEmpty && attempts == 1)
  }

  enum Interruption { case stop, relock, sleep, manual, signalLoss }

  @Test(arguments: [Interruption.stop, .relock, .sleep, .manual, .signalLoss])
  func interruptedSettlementDoesNotHideLater(_ interruption: Interruption) async throws {
    start()
    coordinator.lock(event)
    autosave = true
    coordinator.unlock(event)
    switch interruption {
    case .stop: coordinator.stop()
    case .relock: coordinator.lock(event)
    case .sleep: coordinator.sleep(event)
    case .manual: coordinator.willApply(.hide(.manual))
    case .signalLoss: autosave = false
    }
    try await Task.sleep(for: .milliseconds(75))
    #expect(hides.isEmpty)
  }

  @Test func repeatedHintsDoNotExtendWatchIndefinitely() async throws {
    start()
    source.emit(.eventTapAdded)
    now = 1
    source.emit(.eventTapAdded)
    now = 1.6
    source.emit(.hiddenClientsChanged)
    #expect(prearms == 0 && windowScans == 0)
    autosave = true
    source.emit(.preferencesChanged)
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.preferencesChanged])
  }

  @Test func missingItemAtUnlockTimesOutWithoutHiding() async throws {
    start()
    coordinator.lock(event)
    autosave = nil
    coordinator.unlock(event)
    now = 2
    source.emit(.hiddenClientsChanged)
    #expect(hides.isEmpty && prearms == 1)
    autosave = true
    source.emit(.preferencesChanged)
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.preferencesChanged])
  }

  @Test(arguments: [StatusItemEvent.eventTapAdded, .hiddenClientsChanged, .agentLaunched])
  func hintWaitsForRecreation(_ hint: StatusItemEvent) async throws {
    start()
    source.emit(hint)
    autosave = nil
    source.emit(.preferencesChanged)
    source.emit(.preferencesChanged)
    #expect(prearms == 1 && hides.isEmpty)
    autosave = true
    try await waitUntil { !self.hides.isEmpty }
    let expected: HideReason =
      switch hint {
      case .eventTapAdded: .eventTap
      case .hiddenClientsChanged: .liveActivity
      default: .agentLaunch
      }
    #expect(hides == [expected])
  }

  @Test func coalescedRecreationIsNotSuppressedByAnEarlierHide() async throws {
    start()
    coordinator.willApply(.hide(.manual))
    autosave = true
    source.emit(.preferencesChanged)
    #expect(windowScans == 0)
    autosave = false
    coordinator.didApplyHide()
    source.emit(.preferencesChanged)
    #expect(windowScans == 0)
    autosave = true
    for _ in 0..<5 { source.emit(.preferencesChanged) }
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.preferencesChanged])
    now = 60
    source.emit(.preferencesChanged)
    #expect(windowScans == 2)
  }

  @Test func newSignalDuringWriteIsRecheckedAfterCompletion() async throws {
    start()
    coordinator.willApply(.hide(.manual))
    autosave = true
    source.emit(.preferencesChanged)
    coordinator.didApplyHide()
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.preferencesChanged])
  }

  @Test func failedReadDoesNotPrearmOrHide() {
    start()
    unreadable = true
    source.emit(.preferencesChanged)
    #expect(hides.isEmpty && prearms == 0 && windowScans == 0)
  }

  @Test func menuBarLaunchWaitsForMenuBarReadinessAndHidesWhenAutosaveIsFalse() async throws {
    autosave = false
    menuBarReady = false
    start()
    source.emit(.menuBarLaunched)
    try await Task.sleep(for: .milliseconds(50))
    #expect(hides.isEmpty)
    menuBarReady = true
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.menuBarLaunch])
  }

  @Test func menuBarLaunchHidesEvenWhenAutosaveIsNil() async throws {
    autosave = nil
    start()
    source.emit(.menuBarLaunched)
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.menuBarLaunch])
  }

  @Test func menuBarLaunchUpgradesActiveWatch() async throws {
    autosave = false
    start()
    source.emit(.eventTapAdded)
    source.emit(.menuBarLaunched)
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.menuBarLaunch])
  }

  enum LaunchPhase: CaseIterable { case locked, sleeping, settling, queued, hiding }

  @Test(arguments: LaunchPhase.allCases, [nil, false] as [Bool?])
  func menuBarLaunchSurvivesBlockedPhase(_ phase: LaunchPhase, autosave value: Bool?) async throws {
    start()
    switch phase {
    case .locked: coordinator.lock(event)
    case .sleeping: coordinator.sleep(event)
    case .settling, .queued:
      busy = phase == .queued
      autosave = true
      source.emit(.preferencesChanged)
      if busy { try await waitUntil { self.attempts == 1 } }
    case .hiding: coordinator.willApply(.hide(.manual))
    }

    autosave = value
    source.emit(.menuBarLaunched)
    source.emit(.menuBarLaunched)
    switch phase {
    case .locked: coordinator.unlock(event)
    case .sleeping: coordinator.wake(event)
    case .settling: break
    case .queued:
      busy = false
      coordinator.resumeQueuedHide()
    case .hiding: coordinator.didApplyHide()
    }
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.menuBarLaunch])

    // A successful request consumes all launches received before it.
    coordinator.didApplyHide()
    autosave = true
    source.emit(.preferencesChanged)
    try await waitUntil { self.hides.count == 2 }
    #expect(hides.last == .preferencesChanged)
  }

  @Test func interruptedMenuBarLaunchWaitsForUnlockAndReadiness() async throws {
    start()
    source.emit(.menuBarLaunched)
    coordinator.lock(event)
    locked = true
    coordinator.unlock(event)
    try await Task.sleep(for: .milliseconds(75))
    #expect(attempts == 0)
    menuBarReady = false
    locked = false
    try await Task.sleep(for: .milliseconds(75))
    #expect(attempts == 0)
    menuBarReady = true
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.menuBarLaunch])
  }

  @Test func rejectedMenuBarHideRechecksReadinessAfterWorkerResumes() async throws {
    start()
    busy = true
    source.emit(.menuBarLaunched)
    try await waitUntil { self.attempts == 1 }
    busy = false
    menuBarReady = false
    now = 2
    coordinator.resumeQueuedHide()
    coordinator.resumeQueuedHide()
    #expect(attempts == 1)
    menuBarReady = true
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.menuBarLaunch] && attempts == 2)
  }

  @Test func stopDiscardsPendingMenuBarLaunch() async throws {
    start()
    coordinator.sleep(event)
    source.emit(.menuBarLaunched)
    coordinator.stop()
    start()
    autosave = true
    source.emit(.preferencesChanged)
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.preferencesChanged])
  }
}
