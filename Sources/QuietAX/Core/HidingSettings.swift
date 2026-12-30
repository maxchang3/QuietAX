import Foundation

enum HidingMode: String, Codable {
  case off, all, apps
}

struct HidingState: Codable, Equatable {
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

  var state: HidingState {
    guard let data = defaults.data(forKey: key) else { return HidingState() }
    return (try? PropertyListDecoder().decode(HidingState.self, from: data)) ?? HidingState()
  }

  func check() throws {
    let current = state
    if current.mode == .all {
      guard try menu.isHidden() else {
        throw Problem(L("The menu bar filter is missing. Apply Hide All again."))
      }
      if try !activities.hiddenClients().isEmpty {
        throw Problem(L("Some Live Activities are off. A small icon may appear."))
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
    let old = state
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
