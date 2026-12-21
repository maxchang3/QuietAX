import SwiftUI

struct IndicatorRow: View {
  enum Indicator {
    case activity, icon
  }

  let indicator: Indicator
  let title: LocalizedStringKey
  let detail: LocalizedStringKey

  init(_ indicator: Indicator, title: LocalizedStringKey, detail: LocalizedStringKey) {
    self.indicator = indicator
    self.title = title
    self.detail = detail
  }

  var body: some View {
    HStack(spacing: 10) {
      Group {
        switch indicator {
        case .activity:
          HStack(spacing: 7) {
            ProtectionIcon()
              .frame(width: 16, height: 16)
              .foregroundStyle(Color(red: 0.05, green: 0.56, blue: 1))
            Text(verbatim: "5").fontWeight(.semibold).foregroundStyle(.white)
          }
          .padding(.horizontal, 9)
          .frame(height: 24)
          .background(Color(red: 0.08, green: 0.12, blue: 0.21), in: Capsule())
        case .icon:
          ProtectionIcon().frame(width: 20, height: 20)
        }
      }
      .frame(width: 54)
      .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text(title).fontWeight(.medium)
        Text(detail).font(.callout).foregroundStyle(.secondary)
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct IndicatorGuide: View {
  let continueAction: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 7) {
        Text("Two menu bar indicators").font(.title2.bold())
        Text(
          "When apps use System & App Protection Override, macOS can show two menu bar indicators."
        )
        .foregroundStyle(.secondary)
      }

      Divider()

      IndicatorRow(
        .activity, title: "Live Activity",
        detail: "A numbered pill showing active apps. Turn it off per app or for all apps."
      )
      IndicatorRow(
        .icon, title: "Menu Bar Icon",
        detail:
          "A standalone icon that can appear when Live Activities are off. Grant access to auto-hide it."
      )

      Divider()

      Label {
        Text(
          "Hiding an indicator does not change app permissions. Only hide alerts for apps you trust."
        )
        .font(.callout)
        .foregroundStyle(.secondary)
      } icon: {
        Image(systemName: "hand.raised").foregroundStyle(.secondary)
      }

      HStack {
        Spacer()
        Button("Get Started", action: continueAction)
          .keyboardShortcut(.defaultAction)
          .buttonStyle(.borderedProminent)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}

struct IndicatorHelp: View {
  @ObservedObject var model: PanelModel
  let manageApps: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var confirmingMenuBarRestart = false
  @State private var copying = false
  @State private var copied = false
  @State private var copyFailed = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Which indicator is still visible?").font(.headline)
      VStack(alignment: .leading, spacing: 8) {
        IndicatorRow(
          .activity, title: "Live Activity",
          detail:
            "Check which apps can still show alerts. After a change, give macOS a moment to refresh."
        )
        Button("Manage Apps…", action: manageApps)
          .controlSize(.small)
          .disabled(model.changingLiveActivity)
          .padding(.leading, 64)
      }

      Divider()

      VStack(alignment: .leading, spacing: 8) {
        if model.report.ready {
          IndicatorRow(
            .icon, title: "Menu Bar Icon",
            detail:
              "Try hiding the icon once. If it stays visible, restart the menu bar and try again.")
          HStack {
            Button("Hide Icon Once") { model.start(.hide(.manual)) }
            Button("Restart Menu Bar…") { confirmingMenuBarRestart = true }
          }
          .controlSize(.small)
          .disabled(model.busy)
          .padding(.leading, 64)
        } else {
          IndicatorRow(
            .icon, title: "Menu Bar Icon",
            detail: "Finish setting up the menu bar icon in the main window first.")
        }
        if let error = model.menuBarRestartError {
          Text(error).font(.caption).foregroundStyle(.orange)
        }
      }
      Divider()
      HStack {
        copyButton.buttonStyle(.link)
        Spacer()
        if model.busy { ProgressView().controlSize(.small) }
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }
    .padding(20)
    .frame(width: 392)
    .fixedSize(horizontal: false, vertical: true)
    .alert("Couldn't copy diagnostics", isPresented: $copyFailed) {}
    .alert("Restart the menu bar?", isPresented: $confirmingMenuBarRestart) {
      Button("Cancel", role: .cancel) {}
      Button("Restart Menu Bar", role: .destructive) {
        model.restartMenuBar(using: MenuBar.restart)
      }
    } message: {
      Text("All menu bar icons may briefly disappear. This won’t hide Live Activities.")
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
private struct ProtectionIcon: Shape {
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
