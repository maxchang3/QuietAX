import AppKit
import SwiftUI

struct Panel: View {
  @ObservedObject var model: PanelModel
  @State private var confirmingMenuBarRestart = false
  @State private var copying = false
  @State private var copyResult: LocalizedStringKey?
  private let previewStart = Date()

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if model.installNeedsMove {
        moveView
      } else if model.showsAccessGuide || model.needsRelaunchForAccess {
        accessView
      } else {
        mainView
      }
      if let copyResult {
        Text(copyResult).font(.caption).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(20)
    .frame(width: 320)
  }

  private var copyButton: some View {
    Button("Copy Diagnostics") {
      copyResult = nil
      copying = true
      model.diagnostics { text in
        let board = NSPasteboard.general
        board.prepareForNewContents(with: .currentHostOnly)
        copyResult =
          board.setString(text, forType: .string)
          ? "Diagnostics copied" : "Couldn't copy diagnostics"
        copying = false
      }
    }
    .disabled(copying || model.busy)
  }

  private var moveView: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Move QuietAX to Applications").font(.headline)
      Text("Reopen it from Applications so macOS keeps permissions and login items.")
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      HStack {
        Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
        Spacer()
        Button("Show in Finder") { revealApp() }
          .buttonStyle(.borderedProminent)
      }
    }
  }

  private var accessView: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Full Disk Access").font(.headline)
      if model.needsRelaunchForAccess {
        Text("Permission granted. Reopen QuietAX to apply.")
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        HStack {
          Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
          Spacer()
          Button("Quit & Reopen") { Relaunch.quitAndReopen() }
            .buttonStyle(.borderedProminent)
        }
      } else {
        Text(
          "To change Control Center settings, enable QuietAX in Full Disk Access."
        )
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        AccessRowPreview(start: previewStart)
        HStack(spacing: 8) {
          Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
          if model.busy { ProgressView().controlSize(.small) }
          Spacer()
          Button("Open System Settings…") { SettingsDeepLink.openFullDiskAccess() }
            .buttonStyle(.borderedProminent)
        }
      }
      copyButton.buttonStyle(.link)
    }
  }

  private var mainView: some View {
    VStack(spacing: 14) {
      Toggle(
        "Hide automatically after unlock",
        isOn: Binding(
          get: { model.autoHide },
          set: { model.setAutoHide($0, applyNow: true) })
      )
      .toggleStyle(.switch)
      .labelsHidden()
      .controlSize(.large)
      .disabled(!model.report.ready || model.busy)
      .frame(maxWidth: .infinity)
      .padding(.top, 8)

      if model.report.ready {
        Button("Icon still visible?") {
          copyResult = nil
          confirmingMenuBarRestart = true
        }
        .buttonStyle(.link)
        .disabled(model.busy)
        .alert("Restart the menu bar?", isPresented: $confirmingMenuBarRestart) {
          copyButton
          Button("Cancel", role: .cancel) {}
          Button("Restart Menu Bar", role: .destructive) {
            model.restartMenuBar(using: MenuBar.restart)
          }
        } message: {
          Text(
            "If Hide Once didn’t work, try restarting the menu bar. All menu bar icons may briefly disappear. This won’t hide the blue Live Activity."
          )
        }
        if let error = model.menuBarRestartError {
          Text(error)
            .font(.caption)
            .foregroundStyle(.orange)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
      }

      if model.report.failed {
        copyButton.buttonStyle(.link)
        Text(model.report.detail)
          .font(.caption)
          .foregroundStyle(.orange)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity)
      }

      Divider()

      VStack(alignment: .leading, spacing: 8) {
        Toggle(
          "Launch at Login",
          isOn: Binding(
            get: { model.launchAtLogin },
            set: { model.setLaunchAtLogin($0) })
        )
        .toggleStyle(.checkbox)
        if let error = model.loginItemError {
          Text(error)
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 20)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      HStack(spacing: 8) {
        Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
        Spacer()
        primaryAction
          .buttonStyle(.borderedProminent)
          .disabled(model.busy)
      }
    }
  }

  @ViewBuilder private var primaryAction: some View {
    if model.report.ready {
      Button("Hide Once") { model.start(.hide(.manual)) }
    } else {
      Button("Recheck") { model.start(.check) }
    }
  }

  private func revealApp() {
    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
  }
}

private struct AccessRowPreview: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let start: Date
  private let interval: TimeInterval = 0.9

  var body: some View {
    if reduceMotion {
      row(isOn: true)
    } else {
      TimelineView(.periodic(from: start, by: interval)) { context in
        let elapsed = max(0, context.date.timeIntervalSince(start))
        let step = Int((elapsed + 0.05) / interval)
        row(isOn: !step.isMultiple(of: 2))
      }
    }
  }

  private func row(isOn: Bool) -> some View {
    HStack(spacing: 10) {
      Image(nsImage: NSApp.applicationIconImage)
        .resizable()
        .frame(width: 24, height: 24)
      Text(verbatim: "QuietAX")
        .font(.body)
      Spacer()
      Capsule()
        .fill(isOn ? Color.accentColor : Color.primary.opacity(0.18))
        .frame(width: 30, height: 18)
        .overlay(alignment: isOn ? .trailing : .leading) {
          Circle()
            .fill(.white)
            .shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
            .frame(width: 14, height: 14)
            .padding(2)
        }
        .animation(.easeInOut(duration: 0.26), value: isOn)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(Color.primary.opacity(0.05))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
    )
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}
