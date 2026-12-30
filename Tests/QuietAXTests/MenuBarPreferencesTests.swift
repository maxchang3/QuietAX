import Foundation
import Testing

@Suite("Menu bar filtering")
final class MenuBarPreferencesTests {
  let suite = "QuietAXTests." + UUID().uuidString
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let defaults: UserDefaults
  var file: URL { directory.appendingPathComponent("com.apple.MenuBar.plist") }
  var menu: MenuBarPreferences { MenuBarPreferences(directory: directory, defaults: defaults) }
  let key = "MenuBarDeniedLiveActivityBundleIDs"

  init() throws {
    defaults = UserDefaults(suiteName: suite)!
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  deinit {
    defaults.removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: directory)
  }

  @Test func roundTripPreservesOtherOwnersAndUnrelatedKeysAcrossLaunches() throws {
    try binary([key: ["other.app"], "untouched": true] as [String: Any]).write(to: file)
    let first = menu
    #expect(throws: Problem.self) { try first.setHidden(true) }
    try first.grant.authorize(directory)
    #expect(try first.setHidden(true))
    #expect(try !first.setHidden(true))
    let saved = try NSDictionary(contentsOf: file, error: ())
    #expect(
      saved[key] as? [String] == ["other.app", "com.apple.accessibility.AXVisualSupportAgent"])
    let relaunched = menu
    #expect(try relaunched.isHidden())
    #expect(try relaunched.setHidden(false))
    let restored = try NSDictionary(contentsOf: file, error: ())
    #expect(restored[key] as? [String] == ["other.app"])
    #expect(restored["untouched"] as? Bool == true)
  }

  @Test func absentKeyIsRemovedAgain() throws {
    let prefs = menu
    try prefs.grant.authorize(directory)
    try prefs.setHidden(true)
    try prefs.setHidden(false)
    #expect(try !prefs.isHidden())
    if FileManager.default.fileExists(atPath: file.path) {
      #expect(try NSDictionary(contentsOf: file, error: ())[key] == nil)
    }
  }

  @Test func invalidListIsNeverOverwritten() throws {
    let data = try binary([key: ["unexpected": 1]])
    try data.write(to: file)
    let prefs = menu
    try prefs.grant.authorize(directory)
    #expect(throws: Problem.self) { try prefs.setHidden(true) }
    #expect(try Data(contentsOf: file) == data)
  }
}
