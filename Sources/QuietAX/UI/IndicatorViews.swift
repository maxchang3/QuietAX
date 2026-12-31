import AppKit
import SwiftUI

struct MenuBarPreview: View {
  @ObservedObject var model: PanelModel
  // This is an illustration with three example apps, not a live process count.
  private var sampleCount: Int {
    switch model.state.mode {
    case .off: return 3
    case .all: return 0
    case .apps: return max(0, 3 - model.state.selected.count)
    }
  }

  var body: some View {
    HStack(spacing: 13) {
      Spacer()
      if sampleCount > 0 {
        HStack(spacing: 5) {
          ProtectionIcon().frame(width: 16, height: 16).foregroundStyle(Color.blue)
          Text(verbatim: String(sampleCount)).fontWeight(.semibold)
        }.padding(.horizontal, 9).frame(height: 23).background(
          Color.black.opacity(0.72), in: Capsule())
      } else if model.state.mode == .apps && !model.state.autoHide {
        ProtectionIcon().frame(width: 17, height: 17)
      }
      Image(systemName: "battery.75percent")
      Image(systemName: "wifi")
      Image(systemName: "magnifyingglass")
      Image(systemName: "switch.2")
      Text(verbatim: "9:41").fontWeight(.medium)
    }
    .foregroundStyle(.white).padding(.horizontal, 14).frame(height: 38)
    .background(
      LinearGradient(
        colors: [
          Color(red: 0.29, green: 0.4, blue: 0.65), Color(red: 0.39, green: 0.47, blue: 0.7),
          Color(red: 0.22, green: 0.29, blue: 0.5),
        ], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 10)
    )
    .accessibilityElement(children: .ignore).accessibilityLabel("Menu Bar Preview")
  }
}

struct IndicatorHelp: View {
  @ObservedObject var model: PanelModel
  @Environment(\.dismiss) private var dismiss
  @State private var copied = false
  @State private var copying = false
  @State private var copyFailed = false
  @State private var confirming = false
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Live Activity").font(.headline)
      Text(
        "The number counts apps using System & App Protection Override. Hiding alerts does not change permissions."
      )
      Text("Menu Bar Icon").font(.headline)
      Text(
        "When an app’s Live Activity is off, macOS shows a menu bar icon instead. Turn the Live Activity back on in System Settings or enable auto-hide in Manage by App. Auto-hide requires QuietAX to run in the background."
      )
      if model.monitoring {
        Button("Hide Icon Once") { model.hideIcon(.manual) }.disabled(model.busy)
      }
      Button("Restart Menu Bar…") { confirming = true }.disabled(model.busy)
      if let error = model.error { Text(verbatim: error).foregroundStyle(.orange) }
      Divider()
      HStack {
        copyButton.buttonStyle(.link)
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }
    .padding(20).frame(width: 392).fixedSize(horizontal: false, vertical: true)
    .alert("Couldn't copy diagnostics", isPresented: $copyFailed) {}
    .alert("Restart the menu bar?", isPresented: $confirming) {
      Button("Cancel", role: .cancel) {}
      Button("Restart Menu Bar", role: .destructive) { model.restartMenuBar() }
    } message: {
      Text("The menu bar and Control Center will briefly restart.")
    }
  }

  private var copyButton: some View {
    Button(copied ? "Diagnostics copied" : "Copy Diagnostics") {
      copying = true
      model.diagnostics { text in
        let board = NSPasteboard.general
        board.prepareForNewContents(with: .currentHostOnly)
        if board.setString(text, forType: .string) {
          copied = true
          AccessibilityNotification.Announcement(L("Diagnostics copied")).post()
          DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
        } else {
          copyFailed = true
        }
        copying = false
      }
    }
    .disabled(copying || model.busy)
  }
}

// The same layered cursor as the banner, shared by both menu bar examples.
struct ProtectionIcon: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.addLines([
      CGPoint(x: 1, y: 5), CGPoint(x: 10, y: 0.5), CGPoint(x: 19, y: 5),
      CGPoint(x: 10, y: 9.5),
    ])
    path.closeSubpath()
    for y: CGFloat in [8, 11.5] {
      path.move(to: CGPoint(x: 1, y: y))
      path.addLine(to: CGPoint(x: 8.5, y: y + 3.75))
      path.addLine(to: CGPoint(x: 8.5, y: y + 6))
      path.addLine(to: CGPoint(x: 1, y: y + 2.25))
      path.closeSubpath()
    }
    path.addLines([
      CGPoint(x: 10, y: 10.5), CGPoint(x: 19.5, y: 14), CGPoint(x: 15, y: 14.5),
      CGPoint(x: 17, y: 18.5), CGPoint(x: 15, y: 19.5), CGPoint(x: 13, y: 15.5),
      CGPoint(x: 10, y: 18.5),
    ])
    path.closeSubpath()
    return path.applying(CGAffineTransform(scaleX: rect.width / 20, y: rect.height / 20))
  }
}
