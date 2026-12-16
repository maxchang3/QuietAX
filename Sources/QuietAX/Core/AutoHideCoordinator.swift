import AppKit
import os

// Notification handlers and timers run on the main queue. Only one watch or hide
// can be pending, and ordinary hints never replace a stronger request.
final class AutoHideCoordinator: NSObject {
  static let unlockTimeoutSeconds: TimeInterval = 1.5
  private static let recentHideEchoWindow: TimeInterval = 10

  // Only these events justify reapplying when the old autosave entry never disappeared.
  private func fallbackDelay(for reason: HideReason) -> TimeInterval? {
    switch reason {
    case .unlock: return 0.275
    case .agentLaunch: return 1
    default: return nil
    }
  }

  private enum Phase {
    case idle, armed
    case watching(HideReason, since: Date, sawAbsent: Bool)
    case pendingHide(HideReason)
    case queued(HideReason)
  }

  private let probe: UnlockProbing
  private let observer: StatusItemObserving
  private let timeout: TimeInterval
  private let now: () -> Date
  private let prearm: (String) -> Void
  private var tryHide: ((HideReason) -> Bool)?
  private var activity: NSObjectProtocol?
  private var timer: DispatchSourceTimer?
  private var phase = Phase.idle
  private var lastHideAt: Date?
  private(set) var lastStatusItemPresent = false

  init(
    probe: UnlockProbing, observer: StatusItemObserving, timeout: TimeInterval,
    now: @escaping () -> Date, prearm: @escaping (String) -> Void
  ) {
    self.probe = probe
    self.observer = observer
    self.timeout = timeout
    self.now = now
    self.prearm = prearm
  }

  deinit { stop() }

  var monitoring: Bool { tryHide != nil }

  // A busy worker declines the request. Keep its reason until resumeQueuedHide().
  func start(tryHide: @escaping (HideReason) -> Bool) {
    guard !monitoring else { return }
    self.tryHide = tryHide
    activity = ProcessInfo.processInfo.beginActivity(
      options: .userInitiatedAllowingIdleSystemSleep,
      reason: "Monitor screen unlock and status item changes to hide AXVisualSupportAgent")
    lastStatusItemPresent = probe.probeUnlock().statusItemAutosavePresent
    observer.start { [weak self] event in self?.handle(event) }
    let center = DistributedNotificationCenter.default()
    center.addObserver(
      self, selector: #selector(lock), name: .init("com.apple.screenIsLocked"), object: nil,
      suspensionBehavior: .deliverImmediately)
    center.addObserver(
      self, selector: #selector(unlock), name: .init("com.apple.screenIsUnlocked"), object: nil,
      suspensionBehavior: .deliverImmediately)
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
  }

  func stop() {
    guard monitoring else { return }
    tryHide = nil
    lastHideAt = nil
    DistributedNotificationCenter.default().removeObserver(self)
    NSWorkspace.shared.notificationCenter.removeObserver(self)
    observer.stop()
    cancelPending(cause: "stop")
    phase = .idle
    if let activity {
      ProcessInfo.processInfo.endActivity(activity)
      self.activity = nil
    }
  }

  func willApply(_ operation: Operation) {
    switch operation {
    case .check: break
    case .show:
      cancelPending(cause: "show")
      lastHideAt = nil
    case .hide(let reason):
      cancelPending(cause: reason.rawValue)
      // A preferences echo can arrive before the worker finishes writing.
      lastHideAt = now()
    }
  }

  private func cancelPending(cause: String) {
    switch phase {
    case .idle, .armed: return
    case .watching(let reason, _, _), .pendingHide(let reason), .queued(let reason):
      autoHideLog.notice(
        "cancel reason=\(reason.rawValue, privacy: .public) cause=\(cause, privacy: .public)")
      clearTimer()
      phase = .idle
    }
  }

  private var isRecentHide: Bool {
    guard let lastHideAt else { return false }
    return now().timeIntervalSince(lastHideAt) < Self.recentHideEchoWindow
  }

  func didApplyHide() {
    lastHideAt = now()
    lastStatusItemPresent = probe.probeUnlock().statusItemAutosavePresent
  }

  @objc func lock(_ notification: Notification) {
    guard monitoring else { return }
    cancelPending(cause: "lock")
    phase = .armed
    autoHideLog.notice("screen locked, armed=true")
    prearm("screen locked")
  }

  @objc func sleep(_ notification: Notification) {
    guard monitoring else { return }
    cancelPending(cause: "sleep")
    phase = .armed
    autoHideLog.notice("system sleep, armed=true")
  }

  @objc func unlock(_ notification: Notification) {
    guard case .armed = phase else { return }
    autoHideLog.notice("screen unlocked, monitoring=true armed=true")
    // A pre-lock sample can't establish a fresh disappearance on unlock.
    watch(.unlock, sawAbsent: false)
  }

  private func handle(_ event: StatusItemEvent) {
    guard monitoring else { return }
    switch phase {
    case .armed, .pendingHide, .queued:
      autoHideLog.debug("coalesced event=\(event.rawValue, privacy: .public)")
      return
    case .watching(let reason, _, _):
      if event == .agentLaunched && fallbackDelay(for: reason) == nil {
        cancelPending(cause: event.rawValue)
        break
      }
      // Sample the existing watch without losing its deadline or unlock fallback.
      autoHideLog.debug(
        "coalesced event=\(event.rawValue, privacy: .public) reason=\(reason.rawValue, privacy: .public)"
      )
      poll(preferencesChanged: event == .preferencesChanged)
      return
    case .idle: break
    }

    let snap = probe.probeUnlock()
    guard !snap.lockWindowVisible else { return }
    let present = snap.statusItemAutosavePresent
    let wasPresent = lastStatusItemPresent
    lastStatusItemPresent = present
    if !present && wasPresent && event != .agentLaunched { prearm(event.rawValue) }

    switch event {
    case .agentLaunched:
      watch(.agentLaunch, sawAbsent: !present)
    case .preferencesChanged:
      guard present, !wasPresent || !isRecentHide else { return }
      requestHide(.preferencesChanged)
    case .hiddenClientsChanged:
      if present && !wasPresent {
        scheduleHide(.liveActivity)
      } else {
        watch(.liveActivity, sawAbsent: !present)
      }
    case .eventTapAdded:
      if !present {
        watch(.eventTap, sawAbsent: true)
      } else if !wasPresent {
        scheduleHide(.eventTap)
      }
    }
  }

  private func watch(_ reason: HideReason, sawAbsent: Bool) {
    phase = .watching(reason, since: now(), sawAbsent: sawAbsent)
    autoHideLog.notice("watch started reason=\(reason.rawValue, privacy: .public)")
    let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
    timer.schedule(deadline: .now(), repeating: .milliseconds(15), leeway: .milliseconds(1))
    timer.setEventHandler { [weak self] in self?.poll() }
    self.timer = timer
    timer.resume()
  }

  private func poll(preferencesChanged: Bool = false) {
    guard case .watching(let reason, let since, let sawAbsent) = phase else { return }
    let snap = probe.probeUnlock()
    let elapsed = now().timeIntervalSince(since)
    if !snap.statusItemAutosavePresent {
      if fallbackDelay(for: reason) == nil && lastStatusItemPresent {
        prearm("status item cleared")
      }
      lastStatusItemPresent = false
      if !sawAbsent { phase = .watching(reason, since: since, sawAbsent: true) }
    } else if !snap.lockWindowVisible {
      if sawAbsent {
        lastStatusItemPresent = true
        autoHideLog.notice("status item appeared at +\(Int(elapsed * 1000))ms")
        scheduleHide(reason)
        return
      }
      if let delay = fallbackDelay(for: reason) {
        if elapsed >= min(delay, timeout) {
          autoHideLog.notice("fallback trigger at +\(Int(elapsed * 1000))ms")
          requestHide(reason)
          return
        }
      } else if preferencesChanged && !isRecentHide {
        requestHide(.preferencesChanged)
        return
      }
    }
    if elapsed >= timeout {
      autoHideLog.notice("watch timed out reason=\(reason.rawValue, privacy: .public)")
      clearTimer()
      phase = .idle
    }
  }

  private func scheduleHide(_ reason: HideReason) {
    clearTimer()
    phase = .pendingHide(reason)
    let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
    timer.schedule(deadline: .now() + .milliseconds(30), leeway: .milliseconds(1))
    timer.setEventHandler { [weak self] in
      guard let self, case .pendingHide(let pending) = self.phase else { return }
      self.requestHide(pending)
    }
    self.timer = timer
    timer.resume()
  }

  private func clearTimer() {
    timer?.cancel()
    timer = nil
  }

  private func requestHide(_ reason: HideReason) {
    clearTimer()
    phase = .idle
    if let tryHide, !tryHide(reason) {
      phase = .queued(reason)
      autoHideLog.notice("hide queued reason=\(reason.rawValue, privacy: .public)")
    }
  }

  func resumeQueuedHide() {
    if case .queued(let reason) = phase { requestHide(reason) }
  }
}
