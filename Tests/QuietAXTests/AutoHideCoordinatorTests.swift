import Foundation
import Testing

@MainActor
@Suite("AutoHideCoordinator")
final class AutoHideCoordinatorTests {
  private let source = StatusItemSource()
  private let event = Notification(name: .init("test"))
  private var now = Date()
  private var busy = false
  private var hides: [HideReason] = []
  private var prearms = 0

  private lazy var coordinator = AutoHideCoordinator(
    probe: source, observer: source, timeout: 1.5, now: { [unowned self] in self.now },
    prearm: { [unowned self] _ in self.prearms += 1 })

  private func start() {
    coordinator.start { [unowned self] reason in
      guard !self.busy else { return false }
      self.hides.append(reason)
      return true
    }
  }

  @Test func unpairedUnlockDoesNotHide() {
    start()
    defer { coordinator.stop() }
    coordinator.unlock(event)
    now.addTimeInterval(0.4)
    source.emit(.hiddenClientsChanged)
    #expect(hides.isEmpty && prearms == 0)
  }

  @Test func liveActivityChangeCannotReplaceUnlockFallback() async throws {
    start()
    coordinator.lock(event)
    coordinator.unlock(event)
    now.addTimeInterval(0.2)
    source.emit(.hiddenClientsChanged)
    #expect(hides.isEmpty && prearms == 1)

    // No further notifications. The polling timer must still own the original deadline.
    now.addTimeInterval(0.1)
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.unlock])
  }

  @Test func agentLaunchReappliesOnceEvenWhenThePreviousHideWasRecent() {
    start()
    coordinator.didApplyHide()
    source.emit(.hiddenClientsChanged)
    source.emit(.agentLaunched)
    now.addTimeInterval(0.6)
    source.emit(.agentLaunched)
    #expect(hides.isEmpty)
    now.addTimeInterval(0.5)
    source.emit(.preferencesChanged)
    #expect(hides == [.agentLaunch])
  }

  @Test func agentLaunchWithNoItemDoesNotChangeSettingsOrPreemptUnlock() {
    start()
    source.present = false
    source.emit(.agentLaunched)
    now.addTimeInterval(2)
    source.emit(.preferencesChanged)
    #expect(hides.isEmpty && prearms == 0)

    coordinator.lock(event)
    source.emit(.agentLaunched)
    coordinator.unlock(event)
    source.present = true
    now.addTimeInterval(0.3)
    source.emit(.agentLaunched)
    #expect(hides == [.unlock])
  }

  @Test func liveActivityChangeCannotReplaceScheduledEventTapHide() async throws {
    source.present = false
    start()
    source.present = true
    source.emit(.eventTapAdded)
    source.emit(.hiddenClientsChanged)
    #expect(hides.isEmpty)
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.eventTap])
  }

  @Test func sleepArmsUnlockAndBusyWorkerResumesItOnce() {
    start()
    coordinator.sleep(event)
    coordinator.unlock(event)
    busy = true
    now.addTimeInterval(0.3)
    source.emit(.preferencesChanged)
    source.emit(.hiddenClientsChanged)
    busy = false
    coordinator.resumeQueuedHide()
    coordinator.resumeQueuedHide()
    #expect(hides == [.unlock])
  }

  @Test func relockDropsQueuedHideAndIgnoresHintsWhileLocked() {
    start()
    busy = true
    source.emit(.preferencesChanged)
    coordinator.lock(event)
    source.emit(.preferencesChanged)
    busy = false
    coordinator.resumeQueuedHide()
    #expect(hides.isEmpty && prearms == 1)
  }

  enum Interruption { case stop, relock, sleep, manual }

  @Test(arguments: [Interruption.stop, .relock, .sleep, .manual])
  func interruptedUnlockDoesNotHideLater(_ interruption: Interruption) {
    start()
    defer { coordinator.stop() }
    coordinator.lock(event)
    coordinator.unlock(event)
    switch interruption {
    case .stop: coordinator.stop()
    case .relock: coordinator.lock(event)
    case .sleep: coordinator.sleep(event)
    case .manual: coordinator.willApply(.hide(.manual))
    }
    now.addTimeInterval(0.4)
    source.emit(.hiddenClientsChanged)
    #expect(hides.isEmpty)
  }

  // Freeze the clock on either side of the unlock fallback. An early recreation
  // must trigger the hide even if the fallback deadline is never reached.
  @Test(arguments: [0.1, 0.4])
  func unlockWaitsForBothLockWindowDismissalAndItemRecreation(elapsed: TimeInterval) async throws {
    start()
    coordinator.lock(event)
    coordinator.unlock(event)
    source.locked = true
    now.addTimeInterval(elapsed)
    source.emit(.preferencesChanged)
    source.locked = false
    source.present = false
    source.emit(.preferencesChanged)
    #expect(hides.isEmpty && prearms == 1)
    source.present = true
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [.unlock])
  }

  @Test func repeatedHintsDoNotExtendWatchIndefinitely() {
    start()
    source.present = false
    source.emit(.eventTapAdded)
    now.addTimeInterval(1)
    source.emit(.eventTapAdded)
    now.addTimeInterval(0.6)
    source.emit(.hiddenClientsChanged)
    #expect(prearms == 1 && hides.isEmpty)
    // After expiry the new event owns the hide.
    source.present = true
    source.emit(.preferencesChanged)
    #expect(hides == [.preferencesChanged])
  }

  @Test func missingItemAtUnlockTimesOutWithoutHiding() {
    source.present = false
    start()
    coordinator.lock(event)
    coordinator.unlock(event)
    now.addTimeInterval(2)
    source.emit(.hiddenClientsChanged)
    #expect(hides.isEmpty)
    source.present = true
    source.emit(.preferencesChanged)
    #expect(hides == [.preferencesChanged])
  }

  @Test func watchRemembersBriefDisappearanceBetweenPolls() async throws {
    start()
    source.emit(.hiddenClientsChanged)
    now.addTimeInterval(0.4)
    source.emit(.hiddenClientsChanged)
    #expect(hides.isEmpty && prearms == 0)
    source.present = false
    source.emit(.preferencesChanged)
    source.present = true
    source.emit(.eventTapAdded)
    try await waitUntil { !self.hides.isEmpty }
    #expect(prearms == 1 && hides == [.liveActivity])
  }

  @Test(arguments: [StatusItemEvent.eventTapAdded, .hiddenClientsChanged])
  func hintWaitsForRecreation(_ hint: StatusItemEvent) async throws {
    start()
    source.emit(hint)
    source.present = false
    source.emit(hint)
    #expect(prearms == 1 && hides.isEmpty)
    source.present = true
    try await waitUntil { !self.hides.isEmpty }
    #expect(hides == [hint == .eventTapAdded ? .eventTap : .liveActivity])
  }

  @Test func preferenceEchoSuppressionStartsBeforeWriteAndExpiresAfterCompletion() {
    start()
    coordinator.willApply(.hide(.manual))
    source.emit(.preferencesChanged)
    now.addTimeInterval(2)
    coordinator.didApplyHide()
    now.addTimeInterval(9)
    source.emit(.preferencesChanged)
    #expect(hides.isEmpty)
    now.addTimeInterval(2)
    source.emit(.preferencesChanged)
    #expect(hides == [.preferencesChanged])
  }
}
