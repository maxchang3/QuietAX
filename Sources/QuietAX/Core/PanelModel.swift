import AppKit
import Combine

final class PanelModel: ObservableObject {
  @Published var showingSettings = false
  @Published var showingHelp = false
  @Published var showingApps = false
  @Published private(set) var language: AppLanguage
  @Published private(set) var state = HidingState()
  @Published private(set) var settingsUnavailable = false
  @Published private(set) var pending: HidingMode?
  @Published private(set) var requestingIcon = false
  @Published private(set) var conflicts = Set<String>()
  @Published private(set) var busy = false
  @Published private(set) var error: String?
  @Published private(set) var refreshFailed = false
  @Published private(set) var launchAtLogin = false
  @Published private(set) var activityApps: [LiveActivityApp]?
  @Published var selection = Set<String>()
  @Published private(set) var appListError: String?

  let installNeedsMove: Bool
  let coordinator: AutoHideCoordinator
  let preferences: ControlCenterPreferences
  let settings: HidingSettings
  var monitoring: Bool { coordinator.monitoring }
  var choosing: Bool { (state.mode == .off && pending != nil) || requestingIcon }
  var enabled: Bool { state.mode != .off || pending != nil }
  var autoHideEnabled: Bool { state.autoHide || requestingIcon }
  var shouldLaunchAtLogin: Bool {
    !installNeedsMove && (state.needsMonitoring || settings.legacyAutoHide == true)
  }
  private var canResume: Bool {
    guard settings.hasSavedMode else { return false }
    return state.last == .all
      ? settings.menu.grant.isActive : settings.activities.grant.isActive && !state.selected.isEmpty
  }
  private let loginItem: LoginItemControlling
  private let defaults: UserDefaults
  private let worker = DispatchQueue(label: "me.maxchang.quietax.worker", qos: .userInitiated)
  private var quitting = false
  private var initialSelection = Set<String>()
  private enum TaskKind: String { case apply, check, hide, restart }
  private var lastOperation = "none"

  init(
    engine: Engine, preferences: ControlCenterPreferences, loginItem: LoginItemControlling,
    liveActivity: LiveActivityPreferences = LiveActivityPreferences(),
    menu: MenuBarPreferences = MenuBarPreferences(),
    restart: @escaping () throws -> Void = MenuBar.restart,
    lockWindowVisible: @escaping () -> Bool = LockScreen.isVisible,
    statusItemObserver: StatusItemObserving = SystemStatusItemObserver(),
    defaults: UserDefaults = .standard, installNeedsMove: Bool = Installation.requiresMove
  ) {
    self.language = .selected(in: defaults)
    self.preferences = preferences
    self.loginItem = loginItem
    self.defaults = defaults
    self.installNeedsMove = installNeedsMove
    let settings = HidingSettings(
      defaults: defaults, menu: menu, activities: liveActivity,
      engine: engine, restart: restart)
    self.settings = settings
    coordinator = AutoHideCoordinator(
      readAutosave: { try engine.store.visibility(.any) }, lockWindowVisible: lockWindowVisible,
      observer: statusItemObserver,
      prearm: { [worker] _ in worker.async { engine.prearm() } })
    if !installNeedsMove { reloadState() }
    refreshLoginItem()
  }

  private func reloadState() {
    do {
      state = try settings.loadState()
      settingsUnavailable = false
    } catch {
      coordinator.stop()
      state = HidingState()
      cancel()
      showingApps = false
      refreshFailed = false
      settingsUnavailable = true
      self.error = error.localizedDescription
    }
  }

  func launch() {
    guard !installNeedsMove, !settingsUnavailable else { return }
    if state.mode != .off || settings.legacyAutoHide != nil { recheck() }
  }

  func setLanguage(_ selection: AppLanguage) {
    selection.save(in: defaults)
    language = selection
  }

  func refreshLoginItem() { launchAtLogin = loginItem.isEnabled }

  func setLaunchAtLogin(_ enabled: Bool) {
    guard !settingsUnavailable, !enabled || state.needsMonitoring else { return }
    do {
      try loginItem.setEnabled(enabled)
      error = nil
    } catch {
      self.error = L("Cannot change Launch at Login.") + " " + error.localizedDescription
    }
    refreshLoginItem()
  }

  func choose(_ mode: HidingMode) {
    guard !busy, !quitting, !settingsUnavailable else { return }
    cancel()
    guard mode != state.mode else { return }
    if state.mode == .all && mode == .apps {
      showingApps = true
    } else {
      pending = mode
    }
  }

  func cancel() {
    pending = nil
    requestingIcon = false
    conflicts = []
    error = nil
  }

  @MainActor func setEnabled(_ enabled: Bool) {
    guard !busy, !quitting, !settingsUnavailable else { return }
    if enabled {
      choose(state.last)
      if canResume { change(to: state.last) }
    } else if state.mode == .off {
      cancel()
    } else {
      cancel()
      change(to: .off)
    }
  }

  @MainActor func setAutoHide(_ enabled: Bool) {
    guard state.mode == .apps, !busy, !quitting, !settingsUnavailable else { return }
    if enabled && !preferences.hasFolderGrant {
      cancel()
      requestingIcon = true
      return
    }
    if !enabled && requestingIcon {
      cancel()
      return
    }
    change(to: .apps, autoHide: enabled)
  }

  @MainActor func confirm() {
    if requestingIcon {
      change(to: .apps, autoHide: true)
    } else if pending == .apps {
      showingApps = true
    } else if pending == .all {
      if state.mode == .apps { pending = nil }
      change(to: .all)
    }
  }

  @MainActor private func change(
    to mode: HidingMode, selected: Set<String>? = nil,
    autoHide: Bool? = nil
  ) {
    guard !busy, !quitting, !installNeedsMove, !settingsUnavailable else { return }
    var next = state
    next.mode = mode
    if mode != .off { next.last = mode }
    if let autoHide { next.autoHide = autoHide }
    if let selected { next.selected = selected }
    let acts = settings.activities
    let menu = settings.menu
    do {
      if (state.mode == .all || mode == .all) && !menu.grant.isActive {
        guard let url = menu.chooseFolder(hiding: mode == .all) else {
          if !showingApps { cancel() }
          return
        }
        try menu.grant.authorize(url)
      }
      let editsActivities =
        selected != nil || !conflicts.isEmpty || (mode == .all && state.mode == .apps)
        || (mode != state.mode && !acts.originals.isEmpty)
      if editsActivities && !acts.grant.isActive {
        guard let url = acts.chooseFile() else {
          if !showingApps { cancel() }
          return
        }
        try acts.grant.authorize(url)
      }
      if (next.needsMonitoring || state.needsMonitoring) && !preferences.hasFolderGrant {
        guard let url = preferences.chooseFolder() else {
          if !showingApps { cancel() }
          return
        }
        try preferences.authorize(url)
      }
    } catch {
      self.error = error.localizedDescription
      return
    }
    let edited = selected.map { initialSelection.symmetricDifference($0) } ?? []
    let confirmed = conflicts
    let target = next
    coordinator.stop()
    perform(.apply) { [settings] in
      try settings.apply(target, edited: edited, confirmed: confirmed)
    }
  }

  func openActivityApps() {
    activityApps = nil
    appListError = nil
    error = nil
    let remembered = state.selected
    worker.async { [settings] in
      let result = Result { try settings.activities.apps(including: remembered) }
      DispatchQueue.main.async {
        guard self.showingApps else { return }
        switch result {
        case .success(let apps):
          self.activityApps = apps
          let hidden = Set(apps.filter { !$0.isShown }.map(\.id))
          self.initialSelection = self.state.mode == .apps ? hidden : remembered.union(hidden)
          self.selection = self.initialSelection
        case .failure(let error):
          self.appListError = error.localizedDescription
        }
      }
    }
  }

  func dismissActivityApps() {
    if !busy { error = nil }
  }

  @MainActor func saveApps() {
    guard activityApps != nil else { return }
    if selection.isEmpty {
      guard state.mode == .apps else { return }
      change(to: .off, selected: [])
    } else {
      change(to: .apps, selected: selection)
    }
  }

  func recheck() {
    guard !refreshFailed else {
      showingHelp = true
      return
    }
    perform(.check) { [settings] in try settings.check() }
  }

  func restartMenuBar() {
    perform(.restart, work: settings.restart)
  }

  func hideIcon(_ reason: HideReason) {
    guard !busy, !quitting, !settingsUnavailable, state.needsMonitoring else { return }
    coordinator.willApply(.hide(reason))
    perform(.hide) { [settings] in
      let report = settings.engine.run(.hide(reason))
      if report.failed { throw Problem(report.detail) }
    }
  }

  private func perform(_ task: TaskKind, work: @escaping () throws -> Void) {
    guard !busy, !quitting else { return }
    busy = true
    error = nil
    lastOperation = task.rawValue
    worker.async {
      let result = Result { try work() }
      DispatchQueue.main.async {
        self.finish(task, result)
      }
    }
  }

  private func finish(_ task: TaskKind, _ result: Result<Void, Error>) {
    defer { if quitting { NSApp.reply(toApplicationShouldTerminate: true) } }
    let previous = state
    reloadState()
    busy = false
    guard !settingsUnavailable else { return }
    let succeeded: Bool
    switch result {
    case .success: succeeded = true
    case .failure: succeeded = false
    }
    if task == .apply && (succeeded || state != previous) {
      cancel()
      showingApps = false
      if !state.needsMonitoring && loginItem.isEnabled { setLaunchAtLogin(false) }
    }
    if task == .restart || (task == .apply && state != previous) {
      refreshFailed = !succeeded && state.mode == .all
    }
    if case .failure(let failure) = result {
      if let conflict = failure as? ActivityConflict {
        conflicts = conflict.clients
        pending = .all
      } else {
        error = failure.localizedDescription
      }
    }
    guard !quitting, state.needsMonitoring else { return }
    if task == .apply || (task == .check && succeeded) {
      coordinator.start { [weak self] reason in
        guard let self, !self.busy else { return false }
        self.hideIcon(reason)
        return true
      }
    } else if !succeeded && task != .restart {
      coordinator.stop()
    }
    if task == .hide { coordinator.didApplyHide() }
    coordinator.resumeQueuedHide()
  }

  func diagnostics(
    visibility: @escaping () -> IconVisibility = IconVisibility.read,
    completion: @escaping (String) -> Void
  ) {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    let summary = """
      QuietAX \(version ?? "unknown")
      macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
      Settings schema: \(settingsUnavailable ? "unavailable" : String(state.schemaVersion))
      Mode: \(state.mode.rawValue)
      Menu bar bookmark active: \(settings.menu.grant.isActive)
      Auto-hide: \(state.needsMonitoring)
      Monitoring: \(monitoring)
      Launch at login: \(launchAtLogin)
      Last settings operation: \(lastOperation)
      Settings result: \(error == nil ? "succeeded" : "failed")
      """
    let inspectIcon = state.needsMonitoring
    worker.async { [settings] in
      var lines = [summary]
      if inspectIcon { lines.append(settings.engine.diagnosticSettings()) }
      lines.append("Icon visibility: \(visibility().rawValue)")
      let text = lines.joined(separator: "\n")
      DispatchQueue.main.async { completion(text) }
    }
  }

  func prepareToQuit() -> Bool {
    coordinator.stop()
    quitting = true
    return busy
  }
}
