import Foundation
import Testing

@Suite("Engine")
struct EngineTests {
  @Test func staleAutomaticRequestLeavesBothDomainsAndAllowlistAlone() throws {
    for autosave: Bool? in [nil, false] {
      let store = try MemoryStore(allowed: true)
      store.autosave = autosave
      let result = Engine(store).run(.hide(.unlock))
      #expect(result.ready && !result.failed)
      #expect(
        store.allowedWrites.isEmpty && store.hostWrites.isEmpty && store.autosaveWrites.isEmpty)
    }
  }

  @Test func menuBarLaunchHidesWithoutRecreationSignal() throws {
    let store = try MemoryStore(allowed: false)
    store.autosave = false
    let result = Engine(store, cycleSettle: 0).run(.hide(.menuBarLaunch))
    #expect(result.ready && !result.failed)
    #expect(store.allowedWrites == [true, false])
    #expect(store.autosaveWrites.isEmpty)
  }

  @Test func automaticHideConsumesEachSignalOnceAndPreservesTheNextOne() throws {
    let store = try MemoryStore(allowed: true)
    let engine = Engine(store, cycleSettle: 0)
    store.autosave = true
    store.afterNextWrite = { store in
      #expect(store.autosave == false)
      store.autosave = true
    }
    #expect(engine.run(.hide(.unlock)).ready)
    #expect(store.autosave == true)
    #expect(engine.run(.hide(.preferencesChanged)).ready)
    #expect(engine.run(.hide(.eventTap)).ready)
    #expect(store.allowedWrites == [false, true, false])
    #expect(store.autosaveWrites == [false, false] && store.hostWrites.isEmpty)
  }

  @Test func missingAutosaveIsNeverSynthesized() throws {
    let store = try MemoryStore()
    store.autosave = nil
    let engine = Engine(store, cycleSettle: 0)
    #expect(engine.run(.hide(.manual)).ready)
    #expect(engine.run(.restore(IconSettings(allowed: true, current: nil, autosave: nil))).ready)
    #expect(store.autosaveWrites.isEmpty)
  }

  @Test(
    arguments: [
      (false, false, false), (true, false, true), (false, true, true),
      (false, nil, true), (nil, false, true),
    ] as [(Bool?, Bool?, Bool)])
  func checkReportsDriftWithoutWriting(allowed: Bool?, host: Bool?, needsHide: Bool) throws {
    let store = try MemoryStore(allowed: allowed, host: host)
    let report = Engine(store).run(.check)
    #expect(report.ready && !report.failed)
    #expect(report.needsHide == needsHide)
    #expect(store.allowedWrites.isEmpty && store.hostWrites.isEmpty)
  }

  @Test(arguments: [nil, false, true] as [Bool?])
  func hideProducesFallingEdgeAndCompleteRecord(allowed: Bool?) throws {
    let store = try MemoryStore(allowed: allowed, host: nil)
    let report = Engine(store, cycleSettle: 0).run(.hide(.manual))
    #expect(report.ready && !report.failed)
    #expect(store.allowedWrites == (allowed == true ? [false] : [true, false]))
    #expect(store.visibility == false)
    #expect(try store.table.matches(menuTable(allowed: false)))
  }

  @Test func showClearsHostOverrideAndIsIdempotent() throws {
    let store = try MemoryStore()
    let engine = Engine(store)
    for _ in 0..<2 {
      let report = engine.run(.restore(IconSettings(allowed: true, current: nil, autosave: nil)))
      #expect(report.ready && !report.failed)
      #expect(store.table.allowed == true && store.visibility == nil)
    }
    #expect(store.allowedWrites == [true])
    #expect(store.hostWrites == [nil])
    #expect(store.autosaveWrites == [nil])
  }

  @Test func prearmOnlyChangesAnExistingOffRecordOnce() throws {
    let store = try MemoryStore()
    let engine = Engine(store)
    #expect(engine.prearm())
    #expect(!engine.prearm())
    #expect(store.allowedWrites == [true] && store.hostWrites.isEmpty)
  }

  @Test(arguments: [nil, AccessIssue.read, .write])
  func prearmLeavesMissingOrInaccessibleSettingsAlone(issue: AccessIssue?) throws {
    let store = try MemoryStore(allowed: issue == nil ? nil : false)
    store.blocked = issue
    #expect(!Engine(store).prearm())
    #expect(store.allowedWrites.isEmpty && store.hostWrites.isEmpty)
  }

  @Test func hidePreservesUnknownFieldsAndConcurrentEdits() throws {
    let store = try MemoryStore()
    let extra = ["futureField": "preserve"]
    store.table = try menuTable(allowed: false, extra: extra)
    store.afterNextWrite = { store in
      #expect(try store.table.matches(menuTable(allowed: true, extra: extra)))
      store.table = try menuTable(allowed: true, otherAllowed: false, extra: extra)
    }
    let report = Engine(store, cycleSettle: 0).run(.hide(.manual))
    #expect(report.ready && !report.failed)
    #expect(try store.table.matches(menuTable(allowed: false, otherAllowed: false, extra: extra)))
  }

  @Test func interruptedHideRestoresOffAndReportsFailure() throws {
    let store = try MemoryStore()
    store.afterNextWrite = { store in
      store.interruptNextWrite = true
    }
    let report = Engine(store, cycleSettle: 0).run(.hide(.manual))
    #expect(report.failed)
    #expect(store.allowedWrites == [true, false])
    #expect(store.table.allowed == false)
  }

  @Test func deniedFirstWriteReportsAccessIssueWithoutChangingSettings() throws {
    let store = try MemoryStore()
    store.blocked = .write
    let report = Engine(store, cycleSettle: 0).run(.hide(.manual))
    #expect(report.failed && report.detail == AccessIssue.write.localizedDescription)
    #expect(store.allowedWrites.isEmpty && store.hostWrites.isEmpty)
  }

  @Test func rejectsDuplicateTargetsAndNonBooleanFlags() throws {
    let rows = try menuTable(allowed: false).entries
    #expect(throws: Problem.self) { try Table(binary(rows + rows)) }
    #expect(throws: Problem.self) { try Table(binary([rows[0], ["isAllowed": 1]])) }
  }
}

extension EngineTests {
  @Test(arguments: [nil, true, false] as [Bool?])
  func restorePreservesOriginalIconChoiceAndOtherApplications(_ allowed: Bool?) throws {
    let store = try MemoryStore(allowed: allowed, host: true)
    store.autosave = true
    let engine = Engine(store, cycleSettle: 0)
    let before = try engine.iconSettings()
    #expect(engine.run(.hide(.toggle)).ready)
    store.table = try menuTable(allowed: false, otherAllowed: false)
    #expect(engine.run(.restore(before)).ready)
    #expect(try engine.iconSettings() == before)
    #expect(try store.table.matches(menuTable(allowed: allowed, otherAllowed: false)))
  }

  @Test func restoreAllowsRemovingOnlyTrackedApplication() throws {
    let onlyAgent = try Table(
      binary([
        target,
        ["location": target, "isAllowed": false, "menuItemLocations": [target]],
      ]))
    let store = try MemoryStore(allowed: false)
    store.table = onlyAgent
    let report = Engine(store, cycleSettle: 0)
      .run(.restore(IconSettings(allowed: nil, current: nil, autosave: nil)))
    #expect(report.ready && !report.failed)
    #expect(store.table.entries.isEmpty && store.table.allowed == nil)
  }
}
