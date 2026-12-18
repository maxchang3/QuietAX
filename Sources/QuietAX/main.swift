import AppKit

let store = DefaultsStore()
let engine = Engine(store)
if CommandLine.arguments.contains("--check") {
  let r = engine.run(.check)
  print(r.detail)
  exit(r.ready ? 0 : 1)
}
MainActor.assumeIsolated {
  let app = NSApplication.shared
  let model = PanelModel(
    engine: engine, preferences: store.preferences, loginItem: LaunchAgentLoginItem(),
    defaults: .standard)
  let controller = Controller(model: model)
  app.delegate = controller
  app.setActivationPolicy(.accessory)
  app.run()
}
