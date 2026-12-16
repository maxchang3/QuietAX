import AppKit
import Combine
import Foundation
import os

final class PanelModel: ObservableObject {
  static let autoHideKey = "autoHideOnUnlock"
  static let pendingHideAfterGrantKey = "pendingHideAfterGrant"

  @Published private(set) var report = Report(detail: L("Checking…"))
  @Published private(set) var busy = false
  @Published private(set) var folderError: String?
  @Published private(set) var autoHide: Bool
  @Published private(set) var launchAtLogin = false
  @Published private(set) var loginItemError: String?
  @Published private(set) var menuBarRestartError: String?

  let installNeedsMove: Bool
  let coordinator: AutoHideCoordinator
  var monitoring: Bool { coordinator.monitoring }

  private let engine: Engine
  let preferences: ControlCenterPreferences
  private let loginItem: LoginItemControlling
  private let defaults: UserDefaults
  private let launchedAtLogin: Bool
  private let worker = DispatchQueue(label: "me.maxchang.quietax.worker", qos: .userInitiated)
  private var lastOperation = "none"
  private var quitting = false
  private var didInitialLoginCheck = false

  init(
    engine: Engine,
    preferences: ControlCenterPreferences,
    loginItem: LoginItemControlling,
    unlockProbe: UnlockProbing = SystemUnlockProbe(),
    statusItemObserver: StatusItemObserving = SystemStatusItemObserver(),
    defaults: UserDefaults = .standard,
    installNeedsMove: Bool = Installation.requiresMove,
    launchedAtLogin: Bool = LaunchSource.launchedAtLogin,
    unlockTimeout: TimeInterval = AutoHideCoordinator.unlockTimeoutSeconds,
    now: @escaping () -> Date = Date.init
  ) {
    self.engine = engine
    self.preferences = preferences
    self.loginItem = loginItem
    self.coordinator = AutoHideCoordinator(
      probe: unlockProbe, observer: statusItemObserver, timeout: unlockTimeout, now: now
    ) { [worker] reason in
      worker.async {
        let changed = engine.prearm()
        autoHideLog.notice("\(reason, privacy: .public) prearm, changed=\(changed)")
      }
    }
    self.defaults = defaults
    self.installNeedsMove = installNeedsMove
    self.launchedAtLogin = launchedAtLogin
    if defaults.object(forKey: Self.autoHideKey) == nil {
      self.autoHide = true
    } else {
      self.autoHide = defaults.bool(forKey: Self.autoHideKey)
    }
    refreshLoginItem()
  }

  var showsAccessGuide: Bool { report.accessIssue != nil }

  func authorizeFolder(_ url: URL) {
    guard showsAccessGuide, !busy, !quitting else { return }
    do {
      try preferences.authorize(url)
      folderError = nil
      start(.check)
    } catch {
      folderError =
        (error as? Problem)?.message ?? L("Couldn’t save folder access. Select the folder again.")
    }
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
      start(enabled ? .hide(.toggle) : .show)
    }
  }

  private func syncMonitoring() {
    if autoHide && report.ready && !quitting {
      coordinator.start { [weak self] reason in
        guard let self, !self.busy else { return false }
        self.start(.hide(reason))
        return true
      }
    } else {
      coordinator.stop()
    }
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
    coordinator.willApply(operation)
    busy = true
    worker.async { [engine] in
      let result = engine.run(operation)
      DispatchQueue.main.async {
        switch operation {
        case .check: self.lastOperation = "check"
        case .show: self.lastOperation = "show"
        case .hide(let reason): self.lastOperation = "hide (\(reason.rawValue))"
        }
        self.report = result
        self.refreshLoginItem()
        if self.showsAccessGuide {
          self.defaults.set(true, forKey: Self.pendingHideAfterGrantKey)
          if self.preferences.hasFolderGrant || result.accessIssue != .read {
            self.folderError = result.detail
          }
        } else {
          self.folderError = nil
        }
        self.syncMonitoring()
        if case .hide = operation, !result.failed {
          self.coordinator.didApplyHide()
          self.defaults.removeObject(forKey: Self.pendingHideAfterGrantKey)
        }
        self.finishOperation(
          hideAfterCheck: operation == .check ? self.hideReasonAfterCheck() : nil)
      }
    }
  }

  private func hideReasonAfterCheck() -> HideReason? {
    guard report.ready else { return nil }
    let initial = !didInitialLoginCheck
    didInitialLoginCheck = true
    if defaults.bool(forKey: Self.pendingHideAfterGrantKey) { return .accessGranted }
    guard autoHide else { return nil }
    if initial && launchedAtLogin && coordinator.lastStatusItemPresent { return .login }
    return report.needsHide ? .configuration : nil
  }

  private func finishOperation(hideAfterCheck: HideReason? = nil) {
    busy = false
    if quitting {
      NSApp.reply(toApplicationShouldTerminate: true)
    } else if let reason = hideAfterCheck {
      defaults.removeObject(forKey: Self.pendingHideAfterGrantKey)
      start(.hide(reason))
    } else {
      coordinator.resumeQueuedHide()
    }
  }

  func diagnostics(
    visibility: @escaping () -> IconVisibility = IconVisibility.read,
    completion: @escaping (String) -> Void
  ) {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    let summary = """
      QuietAX \(version ?? "unknown")
      macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
      Control Center file access: \(preferences.probeAccess())
      Folder bookmark active: \(preferences.hasFolderGrant)
      Auto-hide: \(autoHide)
      Monitoring: \(monitoring)
      Launch at login: \(launchAtLogin)
      Last settings operation: \(lastOperation)
      Settings result: \(report.failed ? "failed" : report.ready ? "succeeded" : "pending")
      """
    worker.async { [engine] in
      let text = """
        \(summary)
        \(engine.diagnosticSettings())
        Icon visibility: \(visibility().rawValue)
        """
      DispatchQueue.main.async { completion(text) }
    }
  }

  func prepareToQuit() -> Bool {
    coordinator.stop()
    if busy {
      quitting = true
      return true
    }
    return false
  }
}
