import AppKit
import SwiftUI

struct Panel: View {
  @ObservedObject var model: PanelModel

  var body: some View {
    VStack(spacing: 0) {
      if model.installNeedsMove {
        moveView.padding(20)
      } else {
        VStack(spacing: 0) {
          MenuBarPreview(model: model)
          Toggle(isOn: Binding(get: { model.enabled }, set: { model.setEnabled($0) })) {
            HStack {
              Text("Hide Menu Bar Alerts").font(.system(size: 15, weight: .semibold))
              if model.choosing {
                Text(model.pending == .apps ? "Choose Apps" : "Pending")
                  .font(.caption).foregroundStyle(.orange)
              }
            }.frame(maxWidth: .infinity, alignment: .leading)
          }
          .toggleStyle(.switch).padding(.vertical, 16)
          if model.enabled { options }
        }
        .padding(.horizontal, 19).padding(.top, 8)
        .disabled(model.busy || model.settingsUnavailable)
        Divider()
        footer.padding(.horizontal, 19).padding(.vertical, 12)
          .background(.quaternary.opacity(0.4))
      }
    }
    .frame(width: 410).fixedSize(horizontal: false, vertical: true)
    .toolbar {
      ToolbarItem(placement: .automatic) {
        Button {
          model.showingHelp = true
        } label: {
          Image(systemName: "questionmark.circle")
        }
        .help("Help").disabled(model.installNeedsMove)
      }.sharedBackgroundVisibility(.hidden)
    }
    .sheet(isPresented: $model.showingApps) { ActivityAppsView(model: model) }
    .sheet(isPresented: $model.showingHelp) { IndicatorHelp(model: model) }
    .sheet(isPresented: $model.showingSettings) { LanguageSettings(model: model) }
    .environment(\.locale, Locale(identifier: model.language.identifier))
  }

  @ViewBuilder private var options: some View {
    Divider()
    if model.state.mode == .off {
      Picker(
        "Hiding Mode",
        selection: Binding(
          get: { model.pending ?? model.state.mode }, set: model.choose)
      ) {
        choice("Hide All", "Includes new apps. No background process needed.").tag(HidingMode.all)
        choice("Manage by App", "macOS shows a menu bar icon. Auto-hide runs in the background.")
          .tag(HidingMode.apps)
      }
      .labelsHidden().pickerStyle(.radioGroup)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 12).padding(.leading, 12)
    } else {
      HStack {
        Text("Hiding Mode").fontWeight(.medium)
        Spacer()
        Picker("Hiding Mode", selection: Binding(get: { model.state.mode }, set: model.choose)) {
          Text("Hide All").tag(HidingMode.all)
          Text("Manage by App").tag(HidingMode.apps)
        }
        .labelsHidden().pickerStyle(.menu).fixedSize()
        .disabled(model.requestingIcon)
      }.frame(minHeight: 42)
    }
    if model.state.mode == .apps {
      if !model.requestingIcon {
        Divider()
        Button {
          model.showingApps = true
        } label: {
          HStack {
            Text("Manage Apps…").fontWeight(.medium)
            Spacer()
            Text(verbatim: String(format: L("Hidden: %lld"), Int64(model.state.selected.count)))
              .foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
          }.frame(minHeight: 41).contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
      Divider()
      Toggle(isOn: Binding(get: { model.autoHideEnabled }, set: { model.setAutoHide($0) })) {
        HStack {
          ProtectionIcon().frame(width: 17, height: 17)
          Text("Auto-Hide Menu Bar Icon")
        }.frame(maxWidth: .infinity, alignment: .leading)
      }
      .toggleStyle(.switch).controlSize(.small).padding(.vertical, 10)
      if model.state.autoHide {
        VStack(alignment: .leading, spacing: 6) {
          Text("The icon may briefly appear on wake or unlock.")
            .font(.caption).foregroundStyle(.secondary)
          Toggle(
            "Launch at Login",
            isOn: Binding(get: { model.launchAtLogin }, set: model.setLaunchAtLogin)
          )
          .toggleStyle(.checkbox)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 26).padding(.bottom, 12)
      } else if !model.requestingIcon {
        Text("When you turn off Live Activities, macOS shows a menu bar icon instead.")
          .font(.caption).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 26).padding(
            .bottom, 12)
      }
    }
  }

  private func choice(_ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(title).fontWeight(.medium)
      Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(
        horizontal: false, vertical: true)
    }.padding(.vertical, 5)
  }

  @ViewBuilder private var footer: some View {
    if model.busy {
      HStack {
        ProgressView().controlSize(.small)
        Text("Applying settings…").foregroundStyle(.secondary)
        Spacer()
      }
    } else if model.choosing {
      VStack(alignment: .leading, spacing: 10) {
        if let error = model.error {
          Text(verbatim: error).foregroundStyle(.orange)
        } else if model.requestingIcon {
          Text("Auto-hide needs Control Center access and runs in the background.")
        } else if model.pending == .apps {
          Text("New apps show alerts by default.")
        } else if !model.conflicts.isEmpty {
          Text(
            "Temporarily turn Live Activities back on to avoid the menu bar icon? Your settings will be restored when you turn off hiding."
          )
        } else {
          Text("This also hides alerts for apps you don’t trust.")
        }
        HStack {
          Spacer()
          Button("Cancel") { model.cancel() }.keyboardShortcut(.cancelAction)
          Button(confirmTitle) { model.confirm() }
            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
      }.font(.callout)
    } else {
      HStack {
        if let error = model.error {
          Text(verbatim: error).foregroundStyle(.orange)
          Spacer()
          if model.refreshFailed {
            Button("Restart Menu Bar…") { model.showingHelp = true }
          } else {
            Button("Recheck") { model.recheck() }
          }
        } else if model.state.mode == .off {
          Text(
            "Only hides System & App Protection Override alerts. App permissions stay unchanged."
          )
          .foregroundStyle(.secondary)
          Spacer(minLength: 0)
        } else {
          Image(systemName: "checkmark.circle").foregroundStyle(
            model.monitoring ? Color.accentColor : .green)
          Text(
            model.monitoring
              ? "Keeps running when the window closes." : "Applied. You can quit QuietAX."
          )
          .foregroundStyle(.secondary)
          Spacer()
          if model.monitoring {
            Button("Quit QuietAX") { NSApp.terminate(nil) }
          } else {
            Button("Still Visible?") { model.showingHelp = true }.buttonStyle(.link)
          }
        }
      }.font(.callout)
    }
  }

  private var confirmTitle: LocalizedStringKey {
    if model.requestingIcon { return "Allow & Enable…" }
    if model.pending == .apps { return "Choose Apps…" }
    if !model.conflicts.isEmpty { return "Restore & Hide…" }
    return model.settings.menu.grant.isActive ? "Hide All" : "Allow & Hide…"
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

  private func revealApp() {
    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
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

struct ActivityAppsView: View {
  @ObservedObject var model: PanelModel
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Hide Alerts for These Apps").font(.headline)
      Text("Turn on hiding only for trusted apps. New apps show alerts by default.")
        .foregroundStyle(.secondary).font(.callout)
      if let error = model.appListError {
        Text(verbatim: error).foregroundStyle(.orange)
        Button("Recheck") { model.openActivityApps() }
      } else if let apps = model.activityApps {
        if apps.isEmpty {
          Text("No apps detected yet.").foregroundStyle(.secondary)
        } else {
          ScrollView {
            ForEach(apps) { app in
              Toggle(
                isOn: Binding(
                  get: { model.selection.contains(app.id) },
                  set: {
                    if $0 { model.selection.insert(app.id) } else { model.selection.remove(app.id) }
                  })
              ) {
                HStack(spacing: 8) {
                  if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                      .resizable().frame(width: 26, height: 26).accessibilityHidden(true)
                  } else {
                    Image(systemName: "app.dashed").frame(width: 26, height: 26)
                  }
                  VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: app.name).fontWeight(.medium)
                    if app.name != app.id {
                      Text(verbatim: app.id).font(.caption).foregroundStyle(.secondary)
                    }
                  }.lineLimit(1).truncationMode(.middle).help(app.id)
                }.frame(maxWidth: .infinity, alignment: .leading)
              }.toggleStyle(.switch).controlSize(.small).frame(height: 42).padding(.trailing, 10)
            }
          }.frame(height: min(270, CGFloat(apps.count) * 51))
        }
      } else {
        ProgressView().controlSize(.small)
      }
      if model.state.mode == .all {
        Text("macOS shows a menu bar icon. Auto-hide runs in the background.")
          .font(.callout).foregroundStyle(.secondary)
      }
      if let error = model.error { Text(verbatim: error).foregroundStyle(.orange) }
      HStack {
        if model.busy { ProgressView().controlSize(.small) }
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(actionTitle) { model.saveApps() }.keyboardShortcut(.defaultAction)
          .disabled(
            model.activityApps == nil || (model.selection.isEmpty && model.state.mode != .apps))
      }
    }
    .padding(20).frame(width: 390).fixedSize(horizontal: false, vertical: true)
    .disabled(model.busy).interactiveDismissDisabled(model.busy)
    .environment(\.locale, Locale(identifier: model.language.identifier))
    .onAppear { model.openActivityApps() }
    .onDisappear { model.dismissActivityApps() }
  }
  private var actionTitle: LocalizedStringKey {
    if model.selection.isEmpty && model.state.mode == .apps { return "Turn Off Hiding" }
    return model.settings.activities.grant.isActive ? "Done" : "Allow & Hide…"
  }
}
