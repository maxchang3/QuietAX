import AppKit
import os

// Signals arrive on the main queue. MenuBarAgent can recreate the icon
// without writing true to AnyHost, so retain its launch until a hide is accepted.
final class AutoHideCoordinator: NSObject {
  private static let watchDuration = 1.5
  private static let fastInterval = 0.4

  private enum Phase {
    case idle, sleeping, locked
    case watching(HideReason, until: TimeInterval)
    case settling(HideReason, until: TimeInterval)
    case queued(HideReason)
  }

  private let readAutosave: () throws -> Bool?
  private let lockWindowVisible: () -> Bool
  private let menuBarReady: () -> Bool
  private let observer: StatusItemObserving
  private let now: () -> TimeInterval
  private let prearm: (String) -> Void
  private var tryHide: ((HideReason) -> Bool)?
  private var timer: DispatchSourceTimer?
  private var phase = Phase.idle
  private var hadItem = false
  private var hiding = false
  private var pendingMenuBarLaunch = false

  init(
    readAutosave: @escaping () throws -> Bool?, lockWindowVisible: @escaping () -> Bool,
    menuBarReady: @escaping () -> Bool = MenuBar.isReady,
    observer: StatusItemObserving,
    now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
    prearm: @escaping (String) -> Void
  ) {
    self.readAutosave = readAutosave
    self.lockWindowVisible = lockWindowVisible
    self.menuBarReady = menuBarReady
    self.observer = observer
    self.now = now
    self.prearm = prearm
  }

  deinit { stop() }

  var monitoring: Bool { tryHide != nil }

  func start(tryHide: @escaping (HideReason) -> Bool) {
    guard !monitoring else { return }
    self.tryHide = tryHide
    observer.start { [weak self] event in self?.handle(event) }
    let center = DistributedNotificationCenter.default()
    center.addObserver(
      self, selector: #selector(lock), name: .init("com.apple.screenIsLocked"), object: nil,
      suspensionBehavior: .deliverImmediately)
    center.addObserver(
      self, selector: #selector(unlock), name: .init("com.apple.screenIsUnlocked"), object: nil,
      suspensionBehavior: .deliverImmediately)
    let workspace = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
      workspace.addObserver(self, selector: #selector(sleep), name: name, object: nil)
    }
    for name in [
      NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
      NSWorkspace.sessionDidBecomeActiveNotification,
    ] {
      workspace.addObserver(self, selector: #selector(wake), name: name, object: nil)
    }
    // Close the gap between the worker's initial check and observer registration.
    let initial = try? readAutosave()
    hadItem = initial != nil
    if initial == true { handle(.preferencesChanged) }
  }

  func stop() {
    tryHide = nil
    hiding = false
    pendingMenuBarLaunch = false
    DistributedNotificationCenter.default().removeObserver(self)
    NSWorkspace.shared.notificationCenter.removeObserver(self)
    observer.stop()
    transition(to: .idle)
  }

  private func transition(to next: Phase) {
    timer?.cancel()
    timer = nil
    phase = next
  }

  func willApply(_ operation: Operation) {
    if operation == .check { return }
    if case .hide = operation { hiding = true }
    switch phase {
    case .locked, .sleeping: break
    default: transition(to: .idle)
    }
  }

  func didApplyHide() {
    hiding = false
    guard monitoring else { return }
    // The worker consumed the signal before writing the allowlist. A new true
    // while it was busy belongs to another creation, even milliseconds later.
    handle(pendingMenuBarLaunch ? .menuBarLaunched : .preferencesChanged)
  }

  @objc func lock(_ notification: Notification) {
    guard monitoring else { return }
    if case .locked = phase { return }
    transition(to: .locked)
    hadItem = false
    prearm("screen locked")
  }

  @objc func sleep(_ notification: Notification) {
    guard monitoring else { return }
    if case .locked = phase { return }
    transition(to: .sleeping)
  }

  @objc func wake(_ notification: Notification) {
    guard monitoring else { return }
    switch phase {
    case .sleeping, .idle: watch(.wake)
    default: break
    }
  }

  @objc func unlock(_ notification: Notification) {
    guard monitoring else { return }
    switch phase {
    case .locked, .sleeping: watch(.unlock)
    default: break
    }
  }

  private func handle(_ event: StatusItemEvent) {
    guard monitoring else { return }
    if event == .menuBarLaunched { pendingMenuBarLaunch = true }
    guard !hiding else { return }
    switch phase {
    case .locked, .sleeping, .queued: return
    case .settling:
      if event == .menuBarLaunched { watch(.menuBarLaunch) }
    case .watching:
      if event == .menuBarLaunched {
        watch(.menuBarLaunch)
      } else {
        sample()
      }
    case .idle:
      switch event {
      case .agentLaunched: watch(.agentLaunch)
      case .menuBarLaunched: watch(.menuBarLaunch)
      case .hiddenClientsChanged: watch(.liveActivity)
      case .eventTapAdded: watch(.eventTap)
      case .preferencesChanged: watch(.preferencesChanged)
      }
    }
  }

  private func watch(_ hint: HideReason) {
    let reason: HideReason = pendingMenuBarLaunch ? .menuBarLaunch : hint
    transition(to: .watching(reason, until: now() + Self.watchDuration))
    sample()
  }

  private func sample() {
    guard case .watching(let reason, let deadline) = phase else { return }
    let value: Bool?
    do {
      value = try readAutosave()
    } catch {
      // A failed read is not evidence of removal.
      transition(to: .idle)
      return
    }
    let disappeared = hadItem && value == nil
    let appeared = !hadItem && value != nil
    hadItem = value != nil
    if disappeared { prearm("status item cleared") }

    let readyToHide = reason == .menuBarLaunch ? menuBarReady() : value == true
    if readyToHide && !hiding && !lockWindowVisible() {
      // Give MenuBarAgent time to register the new scene, then verify the
      // signal again before committing, including after a busy worker.
      transition(to: .settling(reason, until: deadline))
      schedule(after: 30)
      return
    }

    let remaining = deadline - now()
    // During recreation the initial false and subsequent true can be only
    // milliseconds apart. Recheck once even if FSEvents coalesces the writes.
    if remaining <= 0 || (reason == .preferencesChanged && value != true && !appeared) {
      transition(to: .idle)
      return
    }
    // Poll quickly only during the usual unlock/restart interval. Other hints
    // use a sparse check in case the on-disk notification is delayed.
    let fast =
      (reason == .unlock || reason == .wake || reason == .menuBarLaunch)
      && remaining > Self.watchDuration - Self.fastInterval
    if timer == nil { schedule(after: fast || appeared ? 30 : 150) }
  }

  private func schedule(after milliseconds: Int) {
    let timer = DispatchSource.makeTimerSource(queue: .main)
    timer.schedule(deadline: .now() + .milliseconds(milliseconds), leeway: .milliseconds(2))
    timer.setEventHandler { [weak self] in
      guard let self else { return }
      self.timer = nil
      if case .settling(let reason, let deadline) = self.phase {
        self.requestHide(reason, until: deadline)
      } else {
        self.sample()
      }
    }
    self.timer = timer
    timer.resume()
  }

  private func requestHide(_ reason: HideReason, until deadline: TimeInterval) {
    let value = try? readAutosave()
    let ready = reason == .menuBarLaunch ? menuBarReady() : value == true
    guard ready, !lockWindowVisible() else {
      transition(to: .watching(reason, until: deadline))
      sample()
      return
    }
    transition(to: .idle)
    guard let tryHide else { return }
    if tryHide(reason) {
      if reason == .menuBarLaunch { pendingMenuBarLaunch = false }
    } else {
      phase = .queued(reason)
      autoHideLog.notice("hide queued reason=\(reason.rawValue, privacy: .public)")
    }
  }

  func resumeQueuedHide() {
    guard case .queued(let reason) = phase else { return }
    if pendingMenuBarLaunch {
      watch(.menuBarLaunch)
    } else {
      requestHide(reason, until: now())
    }
  }
}
