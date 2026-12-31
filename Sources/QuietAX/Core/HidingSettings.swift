import Foundation

enum HidingMode: String, Codable {
  case off, all, apps
}

struct HidingState: Codable, Equatable {
  static let currentSchemaVersion = 1
  private(set) var schemaVersion = currentSchemaVersion
  var mode = HidingMode.off
  var last = HidingMode.all
  var selected = Set<String>()
  var autoHide = false
  var originalIcon: IconSettings?
  var needsMonitoring: Bool { mode == .apps && autoHide }
}

struct ActivityConflict: Error {
  let clients: Set<String>
}

/// All writes run on the same queue as icon recreation. A change of mode is
/// committed only once its constituent preferences have been verified.
final class HidingSettings {
  private let key = "hidingState"
  private let defaults: UserDefaults
  let menu: MenuBarPreferences
  let activities: LiveActivityPreferences
  let engine: Engine
  let restart: () throws -> Void

  init(
    defaults: UserDefaults, menu: MenuBarPreferences, activities: LiveActivityPreferences,
    engine: Engine, restart: @escaping () throws -> Void
  ) {
    self.defaults = defaults
    self.menu = menu
    self.activities = activities
    self.engine = engine
    self.restart = restart
  }

  var hasSavedMode: Bool { defaults.data(forKey: key) != nil }

  func loadState() throws -> HidingState {
    guard let raw = defaults.object(forKey: key) else { return HidingState() }
    var unreadable: Problem { Problem(L("QuietAX can’t read these settings. Check for updates.")) }
    guard let data = raw as? Data else { throw unreadable }
    let decoder = PropertyListDecoder()
    if let saved = try? decoder.decode(HidingState.self, from: data) {
      guard saved.schemaVersion == HidingState.currentSchemaVersion else { throw unreadable }
      return saved
    }

    // The first unversioned records already had the v1 layout. Stamp them
    // only after validation, preserving the original fields and restore data.
    guard var fields = try? unpack(data) as? [String: Any], fields["schemaVersion"] == nil
    else { throw unreadable }
    fields["schemaVersion"] = 1
    guard let encoded = try? binary(fields),
      let saved = try? decoder.decode(HidingState.self, from: encoded)
    else { throw unreadable }
    defaults.set(encoded, forKey: key)
    return saved
  }

  // A saved mode, including an explicit "off", always wins. The old
  // toggle defaulted to on and was only saved when the user changed it.
  var legacyAutoHide: Bool? {
    guard defaults.object(forKey: key) == nil else { return nil }
    if let value = boolean(defaults.object(forKey: "autoHideOnUnlock")) { return value }
    if defaults.bool(forKey: "indicatorGuideCompleted") { return true }
    if defaults.stringArray(forKey: "managedLiveActivityClients") != nil { return false }
    return nil
  }

  private func importLegacySettings(autoHide: Bool) throws {
    let hidden = try activities.hiddenClients()
    var imported = HidingState()
    if autoHide || !hidden.isEmpty {
      imported.mode = .apps
      imported.last = .apps
      imported.selected = hidden
      imported.autoHide = autoHide
      if autoHide { imported.originalIcon = try engine.iconSettings() }
    }
    let encoded = try PropertyListEncoder().encode(imported)
    // Only the old bulk switch recorded which clients QuietAX had changed.
    // Show other opt-outs in the list without undoing them on disable.
    let managed = defaults.stringArray(forKey: "managedLiveActivityClients") ?? []
    var originals = activities.originals
    for id in hidden.intersection(managed) where originals[id] == nil { originals[id] = false }
    activities.originals = originals
    defaults.set(encoded, forKey: key)
  }

  func check() throws {
    if let legacyAutoHide { try importLegacySettings(autoHide: legacyAutoHide) }
    let current = try loadState()
    if current.mode == .all {
      guard try menu.isHidden() else {
        throw Problem(L("The menu bar filter is missing. Apply Hide All again."))
      }
      if try !activities.hiddenClients().isEmpty {
        throw Problem(L("Some Live Activities are off. macOS shows a menu bar icon instead."))
      }
    }
    if current.needsMonitoring {
      let result = engine.run(.check)
      guard result.ready else { throw Problem(result.detail) }
      if result.needsHide { try applyIcon(.hide(.toggle)) }
    }
  }

  private func applyIcon(_ operation: Operation) throws {
    let result = engine.run(operation)
    if result.failed { throw Problem(result.detail) }
  }

  func apply(_ proposed: HidingState, edited: Set<String> = [], confirmed: Set<String> = []) throws
  {
    let old = try loadState()
    var next = proposed
    let togglingFilter = (old.mode == .all) != (next.mode == .all)
    let originals = activities.originals
    var changes: [String: Bool] = [:]
    let before: Set<String>
    if next.mode == .off {
      changes = originals
      for id in edited { changes[id] = false }
      before = changes.isEmpty ? [] : try activities.hiddenClients()
    } else if next.mode == .all {
      before = try activities.hiddenClients()
      let conflicts = before.subtracting(old.mode == .apps ? old.selected : [])
      if !conflicts.isSubset(of: confirmed) { throw ActivityConflict(clients: conflicts) }
      next.selected.formUnion(before)
      for id in before { changes[id] = false }
    } else if old.mode != .apps || old.selected != next.selected || !edited.isEmpty {
      before = try activities.hiddenClients()
      // Include inactive selections but never reset an unrelated, newly hidden client.
      for id in edited.union(next.selected).union(originals.keys) {
        changes[id] = next.selected.contains(id)
      }
    } else {
      before = []
    }

    let changingIcon = old.needsMonitoring != next.needsMonitoring
    if changingIcon {
      next.originalIcon = next.needsMonitoring ? try engine.iconSettings() : nil
    }
    let encoded = try PropertyListEncoder().encode(next)
    var addedFilter = false
    var undoIcon: Operation?
    var attemptedClients = false
    do {
      if togglingFilter && next.mode == .all {
        addedFilter = try menu.setHidden(true)
        guard addedFilter else {
          throw Problem(L("Another setting already hides this indicator."))
        }
      }
      attemptedClients = !changes.isEmpty
      try activities.apply(changes)
      if changingIcon, let original = next.originalIcon {
        undoIcon = .restore(original)
        try applyIcon(.hide(.toggle))
      } else if changingIcon, let original = old.originalIcon {
        undoIcon = .hide(.toggle)
        try applyIcon(.restore(original))
      }
      if togglingFilter && old.mode == .all { try menu.setHidden(false) }
      if next.mode == .off { activities.originals = [:] }
      defaults.set(encoded, forKey: key)
    } catch {
      // Undo only the entries touched by this operation. Leave the inverse on
      // disk when a partial write cannot be reverted immediately.
      if let undoIcon { try? applyIcon(undoIcon) }
      if attemptedClients {
        let undo = Dictionary(uniqueKeysWithValues: changes.keys.map { ($0, before.contains($0)) })
        if (try? activities.apply(undo)) != nil { activities.originals = originals }
      }
      if addedFilter { _ = try? menu.setHidden(false) }
      throw error
    }
    // A refresh failure does not undo a saved preference. The switch must
    // remain available to remove it, and Help can retry just the refresh.
    if addedFilter { try restart() }
  }
}
