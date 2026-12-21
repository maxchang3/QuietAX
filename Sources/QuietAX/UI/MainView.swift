import AppKit
import Sparkle
import SwiftUI

struct Panel: View {
  @ObservedObject var model: PanelModel
  let updater: SPUUpdater?
  private enum Dialog: Int, Identifiable {
    case help, apps
    var id: Int { rawValue }
  }

  @State private var dialog: Dialog?
  @State private var confirmingLiveActivityDisable = false

  var body: some View {
    VStack(spacing: 0) {
      Group {
        if model.installNeedsMove {
          moveView
        } else if model.showingGuide {
          IndicatorGuide(continueAction: model.finishGuide)
        } else {
          mainView
        }
      }
      .padding(20)

      if !model.installNeedsMove && !model.showingGuide {
        Divider()
        PanelFooter(updater: updater, showGuide: model.showGuide)
          .padding(.horizontal, 20)
          .padding(.vertical, 6)
          .background(.quaternary.opacity(0.4))
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(width: 376)
    .sheet(item: $dialog) { page in
      switch page {
      case .apps: ActivityAppsView(model: model)
      case .help: IndicatorHelp(model: model) { dialog = .apps }
      }
    }
    .sheet(isPresented: $model.showingSettings) {
      LanguageSettings(model: model)
    }
    .environment(\.locale, Locale(identifier: model.language.identifier))
  }

  private func errorText(_ message: String) -> some View {
    Text(message)
      .font(.caption)
      .foregroundStyle(.orange)
      .fixedSize(horizontal: false, vertical: true)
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
        Button("Quit") { NSApp.terminate(nil) }
        Spacer()
        Button("Show in Finder") { revealApp() }
          .buttonStyle(.borderedProminent)
      }
      .padding(.top, 4)
    }
  }

  private var chooseFolderButton: some View {
    Button("Grant Access…") {
      if let folder = model.preferences.chooseFolder() {
        model.authorizeFolder(folder)
      }
    }
    .disabled(model.busy)
  }

  private var mainView: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        liveActivityToggle
        Button("Manage Apps…") { dialog = .apps }
          .buttonStyle(.link)
          .font(.callout)
          .padding(.leading, 64)
          .disabled(model.changingLiveActivity)
      }
      if let error = model.liveActivityError {
        errorText(error)
        if model.liveActivityDisabled {
          Button("Allow Access…") { model.setLiveActivityDisabled(true) }
            .buttonStyle(.link)
            .disabled(model.changingLiveActivity)
        }
      }

      Divider()

      if model.showsAccessGuide {
        IndicatorRow(
          .icon, title: "Menu Bar Icon",
          detail:
            "Grant access to hide this icon automatically. Click Allow Access in the window that opens."
        )
        if let error = model.folderError { errorText(error) }
      } else {
        Toggle(
          isOn: Binding(
            get: { model.autoHide },
            set: { model.setAutoHide($0, applyNow: true) })
        ) {
          IndicatorRow(
            .icon, title: "Auto-Hide Menu Bar Icon",
            detail: "Hides on unlock or icon recreation")
        }
        .toggleStyle(.switch)
        .disabled(!model.report.ready || model.busy)

        if model.report.failed { errorText(model.report.detail) }
      }

      HStack {
        Button("Still Visible?") { dialog = .help }
          .buttonStyle(.link)
        Spacer()
        if model.busy || model.changingLiveActivity { ProgressView().controlSize(.small) }
        if model.showsAccessGuide {
          chooseFolderButton.buttonStyle(.borderedProminent)
        } else if model.report.ready {
          Button("Hide Icon Once") { model.start(.hide(.manual)) }
            .disabled(model.busy)
        } else {
          Button("Recheck") { model.start(.check) }
            .disabled(model.busy)
        }
      }

      Divider()

      HStack {
        Toggle(
          "Launch at Login",
          isOn: Binding(
            get: { model.launchAtLogin },
            set: { model.setLaunchAtLogin($0) })
        )
        .toggleStyle(.checkbox)
        Spacer()
        Button("Quit") { NSApp.terminate(nil) }
      }
      if let error = model.loginItemError { errorText(error) }
    }
  }

  private var liveActivityToggle: some View {
    Toggle(
      isOn: Binding(
        get: { model.liveActivityDisabled },
        set: { disabled in
          if disabled {
            confirmingLiveActivityDisable = true
          } else {
            model.setLiveActivityDisabled(false)
          }
        })
    ) {
      IndicatorRow(
        .activity, title: "Turn Off All Live Activities",
        detail: "Applies to current and future apps")
    }
    .toggleStyle(.switch)
    .disabled(model.changingLiveActivity)
    .alert("Turn off Live Activities for all apps?", isPresented: $confirmingLiveActivityDisable) {
      Button("Cancel", role: .cancel) {}
      Button("Manage Apps…") { dialog = .apps }
      Button("Turn Off for All Apps", role: .destructive) {
        model.setLiveActivityDisabled(true)
      }
    } message: {
      Text(
        "This hides System & App Protection Override Live Activities even for apps you don’t trust. Use Manage Apps to hide alerts only for trusted apps."
      )
    }
  }

  private func revealApp() {
    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
  }
}

struct ActivityAppsView: View {
  @ObservedObject var model: PanelModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Show Live Activities").font(.headline)
      if model.liveActivityDisabled {
        Text("All apps are hidden. Switch back to restore your per-app settings.")
          .font(.callout).foregroundStyle(.secondary)
        Button("Use Per-App Settings") { model.setLiveActivityDisabled(false) }
          .disabled(model.changingLiveActivity)
      } else if let apps = model.activityApps, apps.contains(where: \.isDetected),
        !apps.contains(where: { $0.isDetected && $0.isShown })
      {
        Text("Alerts are off for every detected app. Turn one on to allow the Live Activity.")
          .font(.callout).foregroundStyle(.secondary)
      } else {
        Text(
          "Turn off a switch to hide that app’s pill. New apps are on by default—only hide trusted apps."
        )
        .font(.callout).foregroundStyle(.secondary)
      }

      if let error = model.appListError {
        Text(error).foregroundStyle(.orange)
        Button("Recheck") { model.reloadActivityApps() }
      } else if let apps = model.activityApps {
        if apps.isEmpty {
          Text("No apps detected yet.").foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 80)
        } else {
          ScrollView {
            VStack(alignment: .leading, spacing: 12) {
              appSection("Detected Apps", apps: apps.filter(\.isDetected))
              appSection("Hidden (Inactive)", apps: apps.filter { !$0.isDetected })
            }
            .padding(.trailing, 8)
          }
          .frame(height: 280)
          .disabled(model.liveActivityDisabled || model.changingLiveActivity)
        }
      } else {
        ProgressView().frame(maxWidth: .infinity, minHeight: 280)
      }

      if let error = model.liveActivityError {
        Text(error).font(.caption).foregroundStyle(.orange)
      }
      HStack {
        if model.changingLiveActivity { ProgressView().controlSize(.small) }
        Spacer()
        Button("Done") { dismiss() }
          .keyboardShortcut(.defaultAction)
          .disabled(model.changingLiveActivity)
      }
    }
    .padding(20)
    .frame(width: 376)
    .fixedSize(horizontal: false, vertical: true)
    .interactiveDismissDisabled(model.changingLiveActivity)
    .onAppear { model.openActivityApps() }
    .onDisappear { model.closeActivityApps() }
  }

  @ViewBuilder
  private func appSection(_ title: LocalizedStringKey, apps: [LiveActivityApp]) -> some View {
    if !apps.isEmpty {
      VStack(alignment: .leading, spacing: 0) {
        Text(title).font(.caption).fontWeight(.semibold).foregroundStyle(.secondary)
          .accessibilityAddTraits(.isHeader)
          .padding(.bottom, 4)
        ForEach(apps) { app in
          if app.id != apps.first?.id { Divider().padding(.leading, 36) }
          Toggle(
            isOn: Binding(
              get: { app.isShown },
              set: { model.setActivityShown($0, for: app.id) })
          ) {
            HStack(spacing: 8) {
              if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                  .resizable().frame(width: 28, height: 28).accessibilityHidden(true)
              } else {
                Image(systemName: "app.dashed").font(.title2).foregroundStyle(.secondary)
                  .frame(width: 28, height: 28).accessibilityHidden(true)
              }
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: app.name).fontWeight(.medium)
                if app.name != app.id {
                  Text(verbatim: app.id).font(.caption).foregroundStyle(.secondary)
                }
              }
              .lineLimit(1).truncationMode(.middle)
              .help(app.id)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
          .toggleStyle(.switch)
          .controlSize(.small)
          .padding(.vertical, 8)
        }
      }
    }
  }
}

struct LanguageSettings: View {
  @ObservedObject var model: PanelModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      Text("Settings").font(.headline)
      Picker("Language", selection: Binding(get: { model.language }, set: model.setLanguage)) {
        Text("Follow System").tag(AppLanguage.system)
        Text(verbatim: "English").tag(AppLanguage.english)
        Text(verbatim: "简体中文").tag(AppLanguage.simplifiedChinese)
        Text(verbatim: "繁體中文").tag(AppLanguage.traditionalChinese)
        Text(verbatim: "日本語").tag(AppLanguage.japanese)
      }
      .id(model.language)
      HStack {
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }
    .padding(20)
    .frame(width: 320)
    .environment(\.locale, Locale(identifier: model.language.identifier))
  }
}

private struct PanelFooter: View {
  let updater: SPUUpdater?
  let showGuide: () -> Void
  @State private var canCheck = false

  var body: some View {
    HStack(spacing: 5) {
      if let updater {
        Button {
          updater.checkForUpdates()
        } label: {
          Image(systemName: "arrow.triangle.2.circlepath")
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .help("Check for Updates…")
        .accessibilityLabel("Check for Updates…")
        .disabled(!canCheck)
        .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
      }
      if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
        as? String, !version.isEmpty
      {
        Text(verbatim: "v\(version)")
          .font(.callout)
          .monospacedDigit()
      }
      Spacer()
      Button(action: showGuide) {
        Image(systemName: "questionmark.circle")
          .frame(width: 24, height: 24)
          .contentShape(Rectangle())
      }
      .help("Menu Bar Guide")
      .accessibilityLabel("Menu Bar Guide")
    }
    .font(.system(size: 15))
    .foregroundStyle(.secondary)
    .buttonStyle(.plain)
  }
}
