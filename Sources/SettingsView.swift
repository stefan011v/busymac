import AppKit
import SwiftUI
import ServiceManagement

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(settings: .shared))
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        updateTitle()
        if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        window?.makeKeyAndOrderFront(nil)
    }

    func updateTitle() { window?.title = tr("settings.title") }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        TabView {
            GeneralTab(settings: settings)
                .tabItem { Label(tr("tab.general"), systemImage: "gearshape") }
            MenuBarTab(settings: settings)
                .tabItem { Label(tr("tab.menubar"), systemImage: "menubar.rectangle") }
            ColorsTab(settings: settings)
                .tabItem { Label(tr("tab.colors"), systemImage: "paintpalette") }
            AboutTab(settings: settings)
                .tabItem { Label(tr("tab.about"), systemImage: "info.circle") }
        }
        .frame(width: 500, height: 400)
        .padding(.top, 8)
    }
}

private struct GeneralTab: View {
    @ObservedObject var settings: AppSettings
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Picker(tr("general.language"), selection: $settings.language) {
                Text(tr("general.systemLanguage")).tag("system")
                Divider()
                ForEach(L10n.languages, id: \.code) { Text($0.name).tag($0.code) }
            }
            Picker(tr("general.refresh"), selection: $settings.interval) {
                ForEach(AppSettings.intervals, id: \.self) { Text(tr("general.seconds", Int($0))).tag($0) }
            }
            Toggle(tr("general.launchAtLogin"), isOn: Binding(
                get: { launchAtLogin },
                set: { setLaunchAtLogin($0) }
            ))
            if let loginError {
                Text(loginError).font(.caption).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled { try service.register() } else { try service.unregister() }
            loginError = nil
        } catch {
            loginError = tr("login.error", error.localizedDescription)
        }
        launchAtLogin = service.status == .enabled
    }
}

private struct MenuBarTab: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section(tr("menubar.metrics")) {
                ForEach(Metric.allCases) { metric in
                    Toggle(metric.name, isOn: Binding(
                        get: { settings.isVisible(metric) },
                        set: { settings.setVisible(metric, $0) }
                    ))
                }
            }
            Section(tr("menubar.appearance")) {
                Picker(tr("menubar.style"), selection: $settings.style) {
                    ForEach(DisplayStyle.allCases) { Text($0.title).tag($0) }
                }
                Picker(tr("menubar.textSize"), selection: $settings.textSize) {
                    ForEach(TextSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section {
                Picker(tr("menubar.diskMode"), selection: $settings.diskMode) {
                    ForEach(DiskMode.allCases) { Text($0.title).tag($0) }
                }
                Picker(tr("menubar.memoryMode"), selection: $settings.memoryMode) {
                    ForEach(MemoryMode.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text(tr("memory.pressureHint")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ColorsTab: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Toggle(tr("colors.enable"), isOn: $settings.colorize)
            Section {
                thresholdRow(tr("colors.warning"), value: $settings.warningThreshold, range: 30...95, color: .orange)
                thresholdRow(tr("colors.critical"), value: $settings.criticalThreshold, range: 35...100, color: .red)
            } footer: {
                Text(tr("colors.hint")).font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!settings.colorize)
        }
        .formStyle(.grouped)
    }

    private func thresholdRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, color: Color) -> some View {
        HStack {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(title)
            Slider(value: value, in: range, step: 5)
            Text("\(Int(value.wrappedValue))%")
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)
        }
    }
}

private struct AboutTab: View {
    @ObservedObject var settings: AppSettings

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("BusyMac").font(.title).bold()
            Text(tr("about.version", version)).foregroundStyle(.secondary)
            Text(tr("about.description"))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            Spacer()
            Button(tr("about.reset")) { settings.resetToDefaults() }
            Spacer().frame(height: 12)
        }
        .frame(maxWidth: .infinity)
    }
}
