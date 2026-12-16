import Foundation
import Testing

@MainActor
@Suite("AutoHideCoordinator")
struct AutoHideCoordinatorTests {
  @Test func queuedUnlockRetainsItsReasonAndOriginalDeadline() {
    let observer = MockStatusItemObserver()
    var now = Date()
    let coordinator = AutoHideCoordinator(
      probe: MockUnlockProbe(), observer: observer, timeout: 1.5, now: { now },
      prearm: { _ in })
    var busy = true
    var attempts: [HideReason] = []
    coordinator.start { reason in
      attempts.append(reason)
      return !busy
    }

    let event = Notification(name: .init("test"))
    coordinator.sleep(event)
    coordinator.unlock(event)
    now.addTimeInterval(0.2)
    observer.emit(.hiddenClientsChanged)
    #expect(attempts.isEmpty)
    now.addTimeInterval(0.1)
    observer.emit(.preferencesChanged)
    #expect(attempts == [.unlock])

    observer.emit(.preferencesChanged)
    observer.emit(.hiddenClientsChanged)
    busy = false
    coordinator.resumeQueuedHide()
    coordinator.resumeQueuedHide()
    #expect(attempts == [.unlock, .unlock])
  }

  @Test func repeatedHintsDoNotExtendWatchIndefinitely() {
    let observer = MockStatusItemObserver()
    let probe = MockUnlockProbe()
    var now = Date()
    var prearms = 0
    let coordinator = AutoHideCoordinator(
      probe: probe, observer: observer, timeout: 1.5, now: { now },
      prearm: { _ in prearms += 1 })
    var hides: [HideReason] = []
    coordinator.start { reason in
      hides.append(reason)
      return true
    }

    probe.snapshot = UnlockSnapshot(lockWindowVisible: false, statusItemAutosavePresent: false)
    observer.emit(.eventTapAdded)
    now.addTimeInterval(1)
    observer.emit(.eventTapAdded)
    now.addTimeInterval(0.6)
    observer.emit(.hiddenClientsChanged)
    #expect(prearms == 1 && hides.isEmpty)
    // After expiry, the new event owns the hide instead of the original event tap.
    probe.snapshot = UnlockSnapshot(lockWindowVisible: false, statusItemAutosavePresent: true)
    observer.emit(.preferencesChanged)
    #expect(hides == [.preferencesChanged])
    coordinator.stop()
    #expect(!observer.active)
  }
}
