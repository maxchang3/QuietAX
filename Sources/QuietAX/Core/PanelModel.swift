import AppKit
import Combine
import Foundation
import os

final class PanelModel: ObservableObject {
  private static let guideCompletedKey = "indicatorGuideCompleted"
  static let autoHideKey = "autoHideOnUnlock"
  static let pendingHideAfterGrantKey = "pendingHideAfterGrant"

  @Published var showingSettings = false
  @Published private(set) var language: AppLanguage
  @Published private(set) var showingGuide = false
  @Published private(set) var report = Report(detail: L("Checking…"))
  @Published private(set) var busy = false
  @Published private(set) var folderError: String?
  @Published private(set) var autoHide: Bool
  @Published private(set) var launchAtLogin = false
  @Published private(set) var loginItemError: String?
  @Published private(set) var liveActivityDisabled: Bool
  @Published private(set) var changingLiveActivity = false
  @Published private(set) var liveActivityError: String?
  @Published private(set) var activityApps: [LiveActivityApp]?
  @Published private(set) var appListError: String?
  @Published private(set) var menuBarRestartError: String?

  let installNeedsMove: Bool
  let coordinator: AutoHideCoordinator
  var monitoring: Bool { coordinator.monitoring || liveActivity.observer.isRunning }

  private let engine: Engine
  let preferences: ControlCenterPreferences
  private let loginItem: LoginItemControlling
  private let liveActivity: LiveActivityPreferences
  private let appListObserver: PreferencesFileObserver
  private var showingApps = false
  private let defaults: UserDefaults
  private let worker = DispatchQueue(label: "me.maxchang.quietax.worker", qos: .userInitiated)
  private let activityWorker = DispatchQueue(
    label: "me.maxchang.quietax.activities", qos: .userInitiated)
  private var lastOperation = "none"
  private var quitting = false
  private var refreshingClients = false
  private var clientsChanged = false

  init(
    engine: Engine,
    preferences: ControlCenterPreferences,
    loginItem: LoginItemControlling,
    liveActivity: LiveActivityPreferences = LiveActivityPreferences(),
    lockWindowVisible: @escaping () -> Bool = LockScreen.isVisible,
    statusItemObserver: StatusItemObserving = SystemStatusItemObserver(),
    defaults: UserDefaults = .standard,
    installNeedsMove: Bool = Installation.requiresMove
  ) {
    self.language = .selected(in: defaults)
    self.engine = engine
    self.preferences = preferences
    self.loginItem = loginItem
    self.liveActivity = liveActivity
    self.appListObserver = PreferencesFileObserver(file: liveActivity.grant.url)
    self.liveActivityDisabled = liveActivity.isEnabled
    self.coordinator = AutoHideCoordinator(
      readAutosave: { try engine.store.visibility(.any) }, lockWindowVisible: lockWindowVisible,
      observer: statusItemObserver,
      prearm: { [worker] reason in
        worker.async {
          let changed = engine.prearm()
          autoHideLog.notice("\(reason, privacy: .public) prearm, changed=\(changed)")
        }
      })
    self.defaults = defaults
    self.installNeedsMove = installNeedsMove
    if defaults.object(forKey: Self.autoHideKey) == nil {
      self.autoHide = true
    } else {
      self.autoHide = defaults.bool(forKey: Self.autoHideKey)
    }
    refreshLoginItem()
  }

  func launch(atLogin: Bool) {
    guard !installNeedsMove else { return }
    showingGuide = !defaults.bool(forKey: Self.guideCompletedKey)
    // A hidden login launch must keep monitoring even before the first window opens.
    if atLogin || !showingGuide { start(.check) }
  }

  func setLanguage(_ selection: AppLanguage) {
    guard selection != language else { return }
    selection.save(in: defaults)
    language = selection
  }

  func showGuide() {
    guard !installNeedsMove else { return }
    showingGuide = true
  }

  func finishGuide() {
    guard showingGuide else { return }
    defaults.set(true, forKey: Self.guideCompletedKey)
    showingGuide = false
    if !report.ready && !report.failed { start(.check) }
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

  func openActivityApps() {
    showingApps = true
    appListObserver.start { [weak self] in
      guard let self, !self.liveActivity.observer.isRunning else { return }
      self.reloadActivityApps()
    }
    reloadActivityApps()
  }

  func closeActivityApps() {
    showingApps = false
    appListObserver.stop()
    activityApps = nil
    appListError = nil
  }

  func reloadActivityApps() {
    guard showingApps, !quitting, !changingLiveActivity else { return }
    let previous = activityApps ?? []
    activityWorker.async { [liveActivity] in
      let result = Result { try liveActivity.apps(keeping: previous) }
      DispatchQueue.main.async {
        guard self.showingApps, !self.changingLiveActivity, !self.quitting else { return }
        switch result {
        case .success(let apps):
          self.activityApps = apps
          self.appListError = nil
        case .failure(let error):
          self.appListError = error.localizedDescription
        }
      }
    }
  }

  @MainActor
  private func authorizeActivityChange(_ chooseFile: (() -> URL?)?) -> Bool {
    guard !changingLiveActivity, !quitting else { return false }
    if liveActivity.grant.isActive && liveActivityError == nil { return true }
    guard let url = (chooseFile ?? liveActivity.chooseFile)() else { return false }
    do {
      try liveActivity.grant.authorize(url)
      return true
    } catch {
      liveActivityError = error.localizedDescription
      return false
    }
  }

  @MainActor
  func setActivityShown(_ shown: Bool, for id: String, chooseFile: (() -> URL?)? = nil) {
    guard !liveActivityDisabled, appListError == nil,
      activityApps?.contains(where: { $0.id == id && $0.isShown != shown }) == true,
      authorizeActivityChange(chooseFile)
    else { return }
    changeLiveActivity { try $0.setShown(shown, for: id) }
  }

  @MainActor
  func setLiveActivityDisabled(_ disabled: Bool, chooseFile: (() -> URL?)? = nil) {
    guard authorizeActivityChange(chooseFile) else { return }
    changeLiveActivity {
      try $0.apply(disabled: disabled && !$0.needsRestore, refreshIfUnchanged: true)
    }
  }

  private func changeLiveActivity(_ change: @escaping (LiveActivityPreferences) throws -> Void) {
    changingLiveActivity = true
    liveActivity.observer.stop()
    clientsChanged = false
    activityWorker.async { [liveActivity] in
      let result = Result { try change(liveActivity) }
      DispatchQueue.main.async {
        self.changingLiveActivity = false
        self.liveActivityDisabled = self.liveActivity.isEnabled
        switch result {
        case .success:
          self.liveActivityError = nil
          self.watchLiveActivityClients()
        case .failure(let error):
          self.liveActivityError = error.localizedDescription
        }
        self.reloadActivityApps()
        self.replyIfReadyToQuit()
      }
    }
  }

  private func watchLiveActivityClients() {
    guard liveActivityDisabled, !quitting, !changingLiveActivity, !installNeedsMove else { return }
    guard liveActivity.grant.isActive else {
      liveActivityError = L("Allow access to Live Activity settings.")
      return
    }
    if liveActivity.needsRestore {
      changeLiveActivity { try $0.apply(disabled: false) }
      return
    }
    if !liveActivity.observer.isRunning {
      liveActivity.observer.start { [weak self] in self?.refreshClients() }
      guard liveActivity.observer.isRunning else {
        liveActivityError = L("Could not monitor Live Activity settings.")
        return
      }
    }
    // Cover changes between applying the switch and starting the file observer.
    refreshClients()
  }

  func screenUnlocked() {
    if liveActivity.observer.isRunning {
      refreshClients(refreshIfUnchanged: true)
    } else {
      reloadActivityApps()
    }
  }

  private func refreshClients(refreshIfUnchanged: Bool = false) {
    guard liveActivity.observer.isRunning, !quitting else { return }
    if refreshingClients {
      clientsChanged = true
      return
    }
    refreshingClients = true
    clientsChanged = false
    activityWorker.async { [liveActivity] in
      let result = Result {
        try liveActivity.apply(disabled: true, refreshIfUnchanged: refreshIfUnchanged)
      }
      DispatchQueue.main.async {
        self.refreshingClients = false
        self.reloadActivityApps()
        self.replyIfReadyToQuit()
        guard self.liveActivity.observer.isRunning else { return }
        self.liveActivityDisabled = self.liveActivity.isEnabled
        if case .failure(let error) = result {
          self.liveActivity.observer.stop()
          self.liveActivityError = error.localizedDescription
        } else {
          self.liveActivityError = nil
          if self.clientsChanged { self.refreshClients() }
        }
      }
    }
  }

  func setLaunchAtLogin(_ enabled: Bool) {
    loginItemError = nil
    do {
      try loginItem.setEnabled(enabled)
    } catch {
      loginItemError = L("Cannot change Launch at Login.") + " " + error.localizedDescription
    }
    launchAtLogin = loginItem.isEnabled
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
        if operation == .check {
          self.refreshLoginItem()
          self.watchLiveActivityClients()
        }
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
    if defaults.bool(forKey: Self.pendingHideAfterGrantKey) { return .accessGranted }
    guard autoHide else { return nil }
    return report.needsHide ? .configuration : nil
  }

  private func finishOperation(hideAfterCheck: HideReason? = nil) {
    busy = false
    if quitting {
      replyIfReadyToQuit()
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
      Live Activity hiding: \(liveActivityDisabled)
      Live Activity monitoring: \(liveActivity.observer.isRunning)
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

  private func replyIfReadyToQuit() {
    if quitting && !busy && !changingLiveActivity && !refreshingClients {
      NSApp.reply(toApplicationShouldTerminate: true)
    }
  }

  func prepareToQuit() -> Bool {
    coordinator.stop()
    appListObserver.stop()
    liveActivity.observer.stop()
    if busy || changingLiveActivity || refreshingClients {
      quitting = true
      return true
    }
    return false
  }
}
