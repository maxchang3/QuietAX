import AppKit
import Combine
import Foundation
import os

final class PanelModel: NSObject, ObservableObject {
  static let autoHideKey = "autoHideOnUnlock"
  static let pendingHideAfterGrantKey = "pendingHideAfterGrant"
  private static let pollInterval: DispatchTimeInterval = .milliseconds(15)
  private static let settleDelay: DispatchTimeInterval = .milliseconds(30)
  private static let unlockFallbackDelay: TimeInterval = 0.275
  static let unlockTimeoutSeconds: TimeInterval = 1.5
  private static let recentHideEchoWindow: TimeInterval = 10

  @Published private(set) var report = Report(detail: L("Checking…"))
  @Published private(set) var busy = false
  @Published private(set) var monitoring = false
  @Published private(set) var fileAccess: AccessState
  @Published private(set) var autoHide: Bool
  @Published private(set) var launchAtLogin = false
  @Published private(set) var loginItemError: String?
  @Published private(set) var menuBarRestartError: String?

  let installNeedsMove: Bool

  private let engine: Engine
  private let probe: AccessProbing
  private let loginItem: LoginItemControlling
  private let unlockProbe: UnlockProbing
  private let statusItemObserver: StatusItemObserving
  private let defaults: UserDefaults
  private let launchedAtLogin: Bool
  private let unlockTimeout: TimeInterval
  private let now: () -> Date
  private let logger = Logger(subsystem: "me.maxchang.quietax", category: "autoHide")
  private let worker = DispatchQueue(label: "me.maxchang.quietax.worker", qos: .userInitiated)
  private var armed = false
  private var alarm: DispatchSourceTimer?
  private var activity: NSObjectProtocol?
  private var queued = false
  private var quitting = false
  private var lastStatusItemPresent = false
  private var lastHideCompletedAt: Date?
  private var didInitialLoginCheck = false

  init(
    engine: Engine,
    probe: AccessProbing,
    loginItem: LoginItemControlling,
    unlockProbe: UnlockProbing = SystemUnlockProbe(),
    statusItemObserver: StatusItemObserving = SystemStatusItemObserver(),
    defaults: UserDefaults = .standard,
    installNeedsMove: Bool = Installation.requiresMove,
    launchedAtLogin: Bool = LaunchSource.launchedAtLogin,
    unlockTimeout: TimeInterval = PanelModel.unlockTimeoutSeconds,
    now: @escaping () -> Date = Date.init
  ) {
    self.engine = engine
    self.probe = probe
    self.loginItem = loginItem
    self.unlockProbe = unlockProbe
    self.statusItemObserver = statusItemObserver
    self.defaults = defaults
    self.installNeedsMove = installNeedsMove
    self.launchedAtLogin = launchedAtLogin
    self.unlockTimeout = unlockTimeout
    self.now = now
    if defaults.object(forKey: Self.autoHideKey) == nil {
      self.autoHide = true
    } else {
      self.autoHide = defaults.bool(forKey: Self.autoHideKey)
    }
    self.fileAccess = probe.probeAccess()
    super.init()
    if self.fileAccess == .denied {
      defaults.set(true, forKey: Self.pendingHideAfterGrantKey)
    }
    refreshLoginItem()
  }

  deinit {
    statusItemObserver.stop()
    alarm?.cancel()
    if let activity {
      ProcessInfo.processInfo.endActivity(activity)
    }
  }

  var showsAccessGuide: Bool {
    report.accessIssue != nil || fileAccess == .denied
  }

  var needsRelaunchForAccess: Bool {
    report.accessIssue != nil && fileAccess == .granted
  }

  func refreshAccess() {
    fileAccess = probe.probeAccess()
  }

  func refreshLoginItem() {
    launchAtLogin = loginItem.isEnabled
  }

  func setLaunchAtLogin(_ enabled: Bool) {
    loginItemError = nil
    do {
      try loginItem.setEnabled(enabled)
    } catch {
      loginItemError = L("Cannot change Launch at Login.") + " " + error.localizedDescription
    }
    refreshLoginItem()
  }

  func setAutoHide(_ enabled: Bool, applyNow: Bool = false) {
    autoHide = enabled
    defaults.set(enabled, forKey: Self.autoHideKey)
    syncMonitoring()
    if applyNow && report.ready && !busy {
      start(enabled ? .hide : .show)
    }
  }

  func recheckAccess() {
    let wasBlocked = showsAccessGuide
    refreshAccess()
    guard wasBlocked else { return }
    defaults.set(true, forKey: Self.pendingHideAfterGrantKey)
    start(.check)
  }

  private func syncMonitoring() {
    let shouldMonitor = autoHide && report.ready && !quitting
    guard shouldMonitor != monitoring else { return }
    monitoring = shouldMonitor
    updateObservers()
  }

  private func updateObservers() {
    let center = DistributedNotificationCenter.default()
    let workspace = NSWorkspace.shared.notificationCenter
    center.removeObserver(self)
    workspace.removeObserver(self)
    statusItemObserver.stop()
    cancel()
    if let activity {
      ProcessInfo.processInfo.endActivity(activity)
      self.activity = nil
    }
    guard monitoring else { return }
    // Prevent App Nap from delaying unlock and status item notifications while hidden in the background.
    activity = ProcessInfo.processInfo.beginActivity(
      options: .userInitiatedAllowingIdleSystemSleep,
      reason: "Monitor screen unlock and status item changes to hide AXVisualSupportAgent")
    lastStatusItemPresent = unlockProbe.probeUnlock().statusItemAutosavePresent
    statusItemObserver.start { [weak self] event in
      self?.handleStatusItemEvent(event)
    }
    center.addObserver(
      self, selector: #selector(lock), name: .init("com.apple.screenIsLocked"), object: nil,
      suspensionBehavior: .deliverImmediately)
    center.addObserver(
      self, selector: #selector(unlock), name: .init("com.apple.screenIsUnlocked"), object: nil,
      suspensionBehavior: .deliverImmediately)
    workspace.addObserver(
      self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
  }

  private func cancel(keepLock: Bool = false) {
    alarm?.cancel()
    alarm = nil
    if !keepLock { armed = false }
    queued = false
  }

  private func isRecentHide() -> Bool {
    guard let lastHideCompletedAt else { return false }
    return now().timeIntervalSince(lastHideCompletedAt) < Self.recentHideEchoWindow
  }

  private func prearmInBackground(reason: String) {
    worker.async { [engine, logger] in
      let changed = engine.prearm()
      logger.notice("\(reason, privacy: .public) prearm, changed=\(changed)")
    }
  }

  @objc func lock(_ notification: Notification) {
    cancel()
    armed = monitoring
    logger.notice("screen locked, armed=\(self.armed)")
    if armed {
      prearmInBackground(reason: "screen locked")
    }
  }

  @objc func sleep(_ notification: Notification) {
    cancel(keepLock: true)
    if monitoring { armed = true }
    logger.notice("system sleep, armed=\(self.armed)")
  }

  @objc func unlock(_ notification: Notification) {
    logger.notice("screen unlocked, monitoring=\(self.monitoring) armed=\(self.armed)")
    guard monitoring, armed else { return }
    armed = false
    watchForStatusItemAppearance(afterUnlock: true)
  }

  func handleStatusItemEvent(_ event: StatusItemEvent) {
    guard monitoring else { return }
    let snap = unlockProbe.probeUnlock()
    switch event {
    case .preferencesChanged:
      if !snap.statusItemAutosavePresent {
        let wasPresent = lastStatusItemPresent
        lastStatusItemPresent = false
        if wasPresent {
          logger.notice("status item removed (prefs)")
          prearmInBackground(reason: "status item removed")
        }
        return
      }
      guard !snap.lockWindowVisible else { return }
      let recreated = !lastStatusItemPresent
      lastStatusItemPresent = true
      if recreated {
        logger.notice("status item recreated (prefs); hiding")
        triggerHideNow()
      } else if !isRecentHide() {
        logger.notice("status item prefs rewritten; hiding")
        triggerHideNow()
      }

    case .hiddenClientsChanged:
      guard !snap.lockWindowVisible else { return }
      logger.notice("live activity hidden clients changed; watching status item")
      watchForStatusItemAppearance()

    case .eventTapAdded:
      guard !snap.lockWindowVisible else { return }
      if !snap.statusItemAutosavePresent {
        let wasPresent = lastStatusItemPresent
        lastStatusItemPresent = false
        if wasPresent {
          prearmInBackground(reason: "event tap switched away")
        }
        logger.notice("event tap added while status item absent; watching")
        watchForStatusItemAppearance()
      } else if !lastStatusItemPresent {
        lastStatusItemPresent = true
        logger.notice("event tap added and status item present; hiding")
        scheduleHide()
      }
    }
  }

  private func watchForStatusItemAppearance(afterUnlock: Bool = false) {
    let startedAt = now()
    // Unlock must observe a fresh disappearance. Other events may have already reported it.
    var sawAbsent = !afterUnlock && !lastStatusItemPresent

    let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
    timer.schedule(deadline: .now(), repeating: Self.pollInterval, leeway: .milliseconds(1))
    timer.setEventHandler { [weak self] in
      guard let self, self.monitoring else { return }
      let snap = self.unlockProbe.probeUnlock()
      let elapsed = self.now().timeIntervalSince(startedAt)
      if !snap.statusItemAutosavePresent {
        if !afterUnlock && self.lastStatusItemPresent {
          self.prearmInBackground(reason: "status item cleared")
        }
        self.lastStatusItemPresent = false
        sawAbsent = true
      }

      if !snap.lockWindowVisible && sawAbsent && snap.statusItemAutosavePresent {
        self.lastStatusItemPresent = true
        self.logger.notice("status item appeared at +\(Int(elapsed * 1000))ms")
        self.scheduleHide()
      } else if afterUnlock && !snap.lockWindowVisible && !sawAbsent
        && elapsed >= min(Self.unlockFallbackDelay, self.unlockTimeout)
      {
        self.logger.notice("fallback trigger at +\(Int(elapsed * 1000))ms")
        self.triggerHideNow()
      } else if elapsed >= self.unlockTimeout {
        self.alarm?.cancel()
        self.alarm = nil
      }
    }
    alarm?.cancel()
    alarm = timer
    timer.resume()
  }

  private func scheduleHide() {
    alarm?.cancel()
    let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
    timer.schedule(deadline: .now() + Self.settleDelay, leeway: .milliseconds(1))
    timer.setEventHandler { [weak self] in
      guard let self, self.monitoring else { return }
      self.alarm = nil
      self.triggerHideNow()
    }
    alarm = timer
    timer.resume()
  }

  private func triggerHideNow() {
    alarm?.cancel()
    alarm = nil
    if busy { queued = true } else { start(.hide) }
  }

  func restartMenuBar(using restart: @escaping () throws -> Void) {
    guard report.ready, !showsAccessGuide, !busy, !quitting else { return }
    busy = true
    menuBarRestartError = nil
    worker.async {
      let result = Result { try restart() }
      DispatchQueue.main.async {
        if case .failure(let error) = result {
          self.menuBarRestartError = error.localizedDescription
        }
        self.finishOperation()
      }
    }
  }

  func start(_ operation: Operation) {
    guard !busy, !quitting else { return }
    if operation != .check { cancel(keepLock: true) }
    busy = true
    worker.async { [engine] in
      let result = engine.run(operation)
      DispatchQueue.main.async {
        self.report = result
        self.refreshAccess()
        self.refreshLoginItem()
        if self.showsAccessGuide {
          self.defaults.set(true, forKey: Self.pendingHideAfterGrantKey)
        }
        self.syncMonitoring()
        if operation == .hide {
          self.logger.notice(
            "hide finished, failed=\(result.failed) detail=\(result.detail, privacy: .public)")
          if !result.failed {
            self.lastHideCompletedAt = self.now()
            self.lastStatusItemPresent = self.unlockProbe.probeUnlock().statusItemAutosavePresent
            self.defaults.removeObject(forKey: Self.pendingHideAfterGrantKey)
          }
        } else if operation == .show {
          self.logger.notice(
            "show finished, failed=\(result.failed) detail=\(result.detail, privacy: .public)")
        }
        var needsLoginHide = false
        if operation == .check && result.ready && !self.didInitialLoginCheck {
          self.didInitialLoginCheck = true
          if self.launchedAtLogin && self.autoHide
            && self.unlockProbe.probeUnlock().statusItemAutosavePresent
          {
            needsLoginHide = true
          }
        }
        let shouldHideAfterCheck =
          operation == .check && result.ready
          && ((self.autoHide && (result.needsHide || needsLoginHide))
            || self.defaults.bool(forKey: Self.pendingHideAfterGrantKey))
        self.finishOperation(shouldHideAfterCheck: shouldHideAfterCheck)
      }
    }
  }

  private func finishOperation(shouldHideAfterCheck: Bool = false) {
    busy = false
    if quitting {
      NSApp.reply(toApplicationShouldTerminate: true)
    } else if shouldHideAfterCheck {
      defaults.removeObject(forKey: Self.pendingHideAfterGrantKey)
      start(.hide)
    } else if queued && monitoring {
      start(.hide)
    }
  }

  func prepareToQuit() -> Bool {
    if monitoring {
      monitoring = false
      updateObservers()
    }
    if busy {
      quitting = true
      return true
    }
    return false
  }
}
