import AppKit
import Sparkle
import SwiftUI

struct Panel: View {
  @ObservedObject var model: PanelModel
  let updater: SPUUpdater?
  @State private var confirmingMenuBarRestart = false
  @State private var copying = false
  @State private var copyFailed = false

  var body: some View {
    VStack(spacing: 0) {
      Group {
        if model.installNeedsMove {
          moveView
        } else if model.showsAccessGuide {
          accessView
        } else {
          mainView
        }
      }
      .padding(20)

      if let updater {
        Divider()
        UpdateControls(updater: updater)
          .padding(.horizontal, 20)
          .padding(.vertical, 10)
          .background(.quaternary.opacity(0.4))
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(width: 340)
    .alert("Couldn't copy diagnostics", isPresented: $copyFailed) {}
  }

  private func errorText(_ message: String) -> some View {
    Text(message)
      .font(.caption)
      .foregroundStyle(.orange)
      .fixedSize(horizontal: false, vertical: true)
  }

  private var copyButton: some View {
    Button("Copy Diagnostics") {
      copying = true
      model.diagnostics { text in
        let board = NSPasteboard.general
        board.prepareForNewContents(with: .currentHostOnly)
        if board.setString(text, forType: .string) {
          AccessibilityNotification.Announcement(L("Diagnostics copied")).post()
        } else {
          copyFailed = true
        }
        copying = false
      }
    }
    .disabled(copying || model.busy)
  }

  private var moveView: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("Move QuietAX to Applications", systemImage: "arrow.up.forward.app")
        .font(.headline)
      Text("Reopen it from Applications so macOS keeps permissions and login items.")
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 8) {
        Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
        Spacer()
        Button("Show in Finder") { revealApp() }
          .buttonStyle(.borderedProminent)
          .keyboardShortcut(.defaultAction)
      }
      .padding(.top, 4)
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
        errorText(error)
      }
      copyButton
        .buttonStyle(.link)
        .font(.callout)
      HStack(spacing: 8) {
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
        .keyboardShortcut(.defaultAction)
      }
      .padding(.top, 4)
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
      .padding(.vertical, 8)

      if model.report.failed {
        VStack(spacing: 6) {
          errorText(model.report.detail)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
          copyButton
            .buttonStyle(.link)
            .font(.callout)
        }
      }

      Divider()

      VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Toggle(
            "Launch at Login",
            isOn: Binding(
              get: { model.launchAtLogin },
              set: { model.setLaunchAtLogin($0) })
          )
          .toggleStyle(.checkbox)
          .lineLimit(1)
          Spacer(minLength: 8)
          if model.report.ready {
            iconHelpButton
          }
        }
        if let error = model.loginItemError {
          errorText(error)
            .padding(.leading, 20)
        }
        if model.report.ready, let error = model.menuBarRestartError {
          errorText(error)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      HStack(spacing: 8) {
        Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
        Spacer()
        if model.busy { ProgressView().controlSize(.small) }
        primaryAction
          .buttonStyle(.borderedProminent)
          .keyboardShortcut(.defaultAction)
          .disabled(model.busy)
      }
    }
  }

  private var iconHelpButton: some View {
    Button("Icon still visible?") {
      confirmingMenuBarRestart = true
    }
    .buttonStyle(.link)
    .font(.callout)
    .lineLimit(1)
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

private struct UpdateControls: View {
  let updater: SPUUpdater
  @State private var canCheck = false
  @State private var checks = false
  @State private var downloads = false

  private var versionLabel: String {
    guard
      let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
        as? String, !version.isEmpty
    else { return "" }
    return "v\(version)"
  }

  var body: some View {
    HStack(spacing: 8) {
      if !versionLabel.isEmpty {
        Text(versionLabel)
          .foregroundStyle(.secondary)
          .monospacedDigit()
      }
      Spacer(minLength: 8)
      Button("Check for Updates…") { updater.checkForUpdates() }
        .buttonStyle(.link)
        .lineLimit(1)
        .disabled(!canCheck)
      Menu {
        Toggle(
          "Automatically Check for Updates",
          isOn: Binding(get: { checks }, set: { updater.automaticallyChecksForUpdates = $0 }))
        Toggle(
          "Automatically Download and Install Updates",
          isOn: Binding(get: { downloads }, set: { updater.automaticallyDownloadsUpdates = $0 })
        )
        .disabled(!checks)
      } label: {
        Label("Update Settings", systemImage: "gearshape")
          .labelStyle(.iconOnly)
          .foregroundStyle(.secondary)
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .fixedSize()
      .help("Update Settings")
    }
    .font(.callout)
    .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
    .onReceive(updater.publisher(for: \.automaticallyChecksForUpdates)) { checks = $0 }
    .onReceive(updater.publisher(for: \.automaticallyDownloadsUpdates)) { downloads = $0 }
  }
}
