import AppKit
import SwiftUI

struct Panel: View {
  @ObservedObject var model: PanelModel
  @State private var confirmingMenuBarRestart = false
  @State private var copying = false
  @State private var copyResult: LocalizedStringKey?

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if model.installNeedsMove {
        moveView
      } else if model.showsAccessGuide {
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
      Label("Control Center Access", systemImage: "folder")
        .font(.headline)
      Text(
        "QuietAX needs access to the Control Center Preferences folder to change the menu bar icon."
      )
      .font(.callout)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      if let error = model.folderError {
        Text(error)
          .font(.caption)
          .foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
        Spacer()
        if model.busy { ProgressView().controlSize(.small) }
        Button("Choose Folder…") {
          if let folder = model.preferences.chooseFolder() {
            model.authorizeFolder(folder)
          }
        }
        .disabled(model.busy || copying)
        .buttonStyle(.borderedProminent)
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
        HStack(spacing: 0) {
          Toggle(
            "Launch at Login",
            isOn: Binding(
              get: { model.launchAtLogin },
              set: { model.setLaunchAtLogin($0) })
          )
          .toggleStyle(.checkbox)
          Spacer(minLength: 8)
          if model.report.ready {
            iconHelpButton
          }
        }
        if let error = model.loginItemError {
          Text(error)
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 20)
        }
        if model.report.ready, let error = model.menuBarRestartError {
          Text(error)
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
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

  private var iconHelpButton: some View {
    Button("Icon still visible?") {
      copyResult = nil
      confirmingMenuBarRestart = true
    }
    .buttonStyle(.link)
    .font(.callout)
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
