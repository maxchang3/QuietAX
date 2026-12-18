import AppKit
import ApplicationServices

enum IconVisibility: String {
  case visible, hidden, unknown

  // Only run on a user-requested diagnostic. Never request Accessibility access.
  static func read() -> Self {
    guard AXIsProcessTrusted(),
      let agent = NSRunningApplication.runningApplications(withBundleIdentifier: agentID).first
    else { return .unknown }

    let pid = agent.processIdentifier
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.2)
    guard let bar = attribute(app, kAXExtrasMenuBarAttribute),
      CFGetTypeID(bar) == AXUIElementGetTypeID()
    else { return .unknown }
    let menu = bar as! AXUIElement
    guard
      let items =
        (attribute(menu, kAXVisibleChildrenAttribute)
        ?? attribute(menu, kAXChildrenAttribute)) as? [AXUIElement]
    else { return .unknown }
    if items.isEmpty { return .hidden }

    let system = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(system, 0.2)
    for item in items {
      var point = CGPoint.zero
      var size = CGSize.zero
      guard let position = attribute(item, kAXPositionAttribute),
        let dimensions = attribute(item, kAXSizeAttribute),
        CFGetTypeID(position) == AXValueGetTypeID(),
        CFGetTypeID(dimensions) == AXValueGetTypeID(),
        AXValueGetValue(position as! AXValue, .cgPoint, &point),
        AXValueGetValue(dimensions as! AXValue, .cgSize, &size),
        size.width > 0, size.height > 0
      else { continue }
      var hit: AXUIElement?
      var owner: pid_t = 0
      if AXUIElementCopyElementAtPosition(
        system, Float(point.x + size.width / 2),
        Float(point.y + size.height / 2), &hit) == .success,
        let hit, AXUIElementGetPid(hit, &owner) == .success, owner == pid
      {
        return .visible
      }
    }
    // Occlusion and failed hit tests cannot confirm that the icon is hidden.
    return .unknown
  }

  private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else {
      return nil
    }
    return value
  }
}

extension Engine {
  // Include only known fields. Errors, raw preferences and app identities can contain user data.
  func diagnosticSettings() -> String {
    func visibility(_ host: VisibilityHost) -> String {
      do {
        return try store.visibility(host).map(String.init) ?? "unset"
      } catch {
        return "unknown"
      }
    }
    let allowed: String
    do {
      allowed = try store.read().allowed.map(String.init) ?? "missing"
    } catch {
      allowed = "unknown"
    }
    return """
      Current host visibility: \(visibility(.current))
      Any host visibility: \(visibility(.any))
      Control Center isAllowed: \(allowed)
      """
  }
}
