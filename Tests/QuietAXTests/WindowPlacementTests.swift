import SwiftUI
import Testing

@MainActor
@Suite("Panel window placement")
struct WindowPlacementTests {
  private func panel(height: CGFloat) -> NSWindow {
    _ = NSApplication.shared
    let host = NSHostingController(rootView: Color.clear.frame(width: 376, height: height))
    host.sizingOptions = [.preferredContentSize]
    let window = NSWindow(contentViewController: host)
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.isReleasedWhenClosed = false
    return window
  }

  @Test func centersUsingTheActualContentSizeBeforeFirstDisplay() throws {
    let name = UUID().uuidString
    let window = panel(height: 275)
    defer {
      window.close()
      NSWindow.removeFrame(usingName: name)
    }
    window.restorePanelPosition(usingName: name)
    let visible = try #require(window.screen?.visibleFrame)
    #expect(window.frame.width == 376)
    #expect(abs(window.frame.midX - visible.midX) <= 0.5)
    #expect(abs(window.frame.midY - visible.midY) <= 0.5)
  }

  @Test func restoresMovedWindowWithCurrentContentHeight() throws {
    let name = UUID().uuidString
    defer { NSWindow.removeFrame(usingName: name) }
    let first = panel(height: 275)
    first.restorePanelPosition(usingName: name)
    let visible = try #require(first.screen?.visibleFrame)
    let position = NSPoint(x: visible.minX + 60, y: visible.maxY - 80)
    first.setFrameTopLeftPoint(position)
    first.close()
    first.setFrameAutosaveName("")

    let next = panel(height: 340)
    defer { next.close() }
    next.restorePanelPosition(usingName: name)
    #expect(next.frame.minX == position.x)
    #expect(next.frame.maxY == position.y)
    #expect(next.contentView?.frame.size == NSSize(width: 376, height: 340))
  }

  @Test func swappingDynamicContentHeightDoesNotTriggerConstraintLoop() async throws {
    _ = NSApplication.shared
    final class State: ObservableObject {
      @Published var tall = false
    }
    struct SwitchingView: View {
      @ObservedObject var state: State
      var body: some View {
        VStack(alignment: .leading, spacing: 12) {
          Text(state.tall ? "Tall guide view with multiple lines of text." : "Compact main view")
            .fixedSize(horizontal: false, vertical: true)
          if state.tall {
            Color.clear.frame(height: 120)
          }
        }
        .padding(20)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 376)
      }
    }
    let name = UUID().uuidString
    defer { NSWindow.removeFrame(usingName: name) }
    let state = State()
    let host = NSHostingController(rootView: SwitchingView(state: state))
    host.sizingOptions = [.preferredContentSize]
    let window = NSWindow(contentViewController: host)
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.restorePanelPosition(usingName: name)
    window.layoutIfNeeded()
    let compactHeight = window.contentView?.frame.height ?? 0
    #expect(compactHeight > 0)
    state.tall = true
    try await waitUntil { (window.contentView?.frame.height ?? 0) > compactHeight + 50 }
    let tallHeight = window.contentView?.frame.height ?? 0
    state.tall = false
    try await waitUntil { (window.contentView?.frame.height ?? 0) < tallHeight - 50 }
  }
}
