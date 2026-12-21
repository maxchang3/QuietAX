import AppKit

extension NSWindow {
  func restorePanelPosition(usingName name: NSWindow.FrameAutosaveName) {
    // A hosting controller can still have a 1-point content width before first display.
    // Size it before positioning so the first layout won't overwrite the saved origin.
    if let contentView { setContentSize(contentView.fittingSize) }
    if !setFrameUsingName(name, force: true), let visible = (screen ?? NSScreen.main)?.visibleFrame
    {
      setFrameOrigin(
        NSPoint(
          x: (visible.midX - frame.width / 2).rounded(),
          y: (visible.midY - frame.height / 2).rounded()))
    }
    setFrameAutosaveName(name)
  }
}
