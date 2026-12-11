import SwiftUI
import AppKit
import ClampedCore
import ClampedSafety

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        TabView {
            GeneralTab().tabItem { Label("General", systemImage: "gearshape") }
            PowerTab().tabItem { Label("Sleep & Safety", systemImage: "moon.zzz") }
            PhoneTab().tabItem { Label("Phone", systemImage: "iphone") }
            AboutTab().tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 580, height: 470)
        .onChange(of: model.settings) { model.settingsChanged() }
        .onAppear { bringToFront() }
    }
}

struct GeneralTab: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Form {
            Section {
                Toggle("Clamped is on", isOn: $model.settings.enabled)
                Toggle("Open at login", isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
            } footer: { Text("When off, your Mac sleeps normally and nothing is sent to your phone.") }

            Section("Parts") {
                row("Background service", ok: model.serviceOK, okText: "Running", badText: "Not running") {
                    Button(model.serviceOK ? "Restart" : "Install") { model.installService() }
                }
                row("Claude Code", ok: model.hooksConnected, okText: "Connected", badText: "Not connected") {
                    if model.hooksConnected { Button("Disconnect") { model.disconnectClaude() } }
                    else { Button("Connect") { model.connectClaude() } }
                }
                row("Lid helper", ok: model.helperOK && !model.helperOutdated,
                    okText: "Installed", badText: model.helperOutdated ? "Update available" : "Not installed") {
                    Button(model.helperOK && !model.helperOutdated ? "Reinstall…" : (model.helperOutdated ? "Update…" : "Install…")) {
                        model.installHelper()
                    }
                }
                if model.hooksConnected && !model.otherAnswerers.isEmpty { LatteWarning() }
            }
            Section { StatusFooter() }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    func row<B: View>(_ title: String, ok: Bool, okText: String, badText: String, @ViewBuilder button: () -> B) -> some View {
        HStack {
            Text(title)
            Spacer()
            Label(ok ? okText : badText, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(ok ? .green : .orange).font(.callout)
            button().controlSize(.small)
        }
    }
}

struct PowerTab: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            Section {
                Toggle("Put the Mac to sleep when Claude finishes", isOn: $model.settings.sleepWhenDone)
            } header: { Text("When work is done") } footer: {
                Text("Lid closed: sleeps right away. Lid open while you're away (screen locked or no typing for 2 min): sleeps \(Messages.duration(model.settings.sleepWhenDoneDelay)) after the last work, in case Claude carries on. If you're at the Mac, nothing happens.")
            }

            Section {
                Toggle("Keep working with the lid closed on battery (backpack mode)", isOn: $model.settings.lidClosedOnBattery)
                Stepper(value: Binding(get: { Int(model.settings.bagLimitSeconds / 60) },
                                       set: { model.settings.bagLimitSeconds = Double($0) * 60 }), in: 15...480, step: 15) {
                    Text("Stop after **\(Messages.duration(model.settings.bagLimitSeconds))** in the bag")
                }
                .disabled(!model.settings.lidClosedOnBattery)
            } header: { Text("Lid closed") } footer: {
                Text("On the charger, a closed Mac always keeps working while Claude does. In a bag there's little air, so Clamped is stricter: shorter time, lower heat limit.")
            }

            Section {
                Stepper(value: $model.settings.batteryFloorPercent, in: HelperConstants.hardBatteryFloor...90, step: 5) {
                    Text("Stop at **\(model.settings.batteryFloorPercent)%** battery")
                }
            } header: { Text("Battery") } footer: {
                Text("Below this, Clamped stops keeping the Mac awake and, if you're away, puts it to sleep. The lid helper also has its own hard stop at \(HelperConstants.hardBatteryFloor)%.")
            }

            Section {
                Picker("On the charger, sleep if it stays", selection: $model.settings.maxThermal) {
                    Text("Warm").tag(Thermal.fair); Text("Hot").tag(Thermal.serious)
                }
                Picker("On battery, sleep if it stays", selection: $model.settings.maxThermalOnBattery) {
                    Text("Warm").tag(Thermal.fair); Text("Hot").tag(Thermal.serious)
                }
            } header: { Text("Heat") } footer: {
                Text("…for \(Messages.duration(model.settings.thermalSleepAfter)) while you're away. \"Critical\" always means sleep right away.")
            }
        }
        .formStyle(.grouped)
    }
}

struct PhoneTab: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmNew = false
    var body: some View {
        Form {
            if model.phoneOK {
                Section("Pair your phone") { PhonePairing() }
                Section {
                    Toggle("Ask me on my phone when Claude needs permission", isOn: $model.settings.phoneApprovals)
                    Toggle("Tell me when Claude finishes", isOn: $model.settings.notifyOnFinish)
                } footer: {
                    Text("In the Clamped channel on your phone, type \"status\" to see progress or \"sleep\" to put the Mac to sleep right away (Claude pauses until you're back). Approvals only come while you're away: lid closed, screen locked, or 2 minutes without typing. Requests expire after \(Messages.duration(model.settings.approvalTimeout)); then Claude asks on the Mac as usual.")
                }
                Section {
                    HStack {
                        Button("New Pairing…") { confirmNew = true }
                        Spacer()
                        Button("Turn Off Phone", role: .destructive) { model.turnOffPhone() }
                    }
                }
            } else {
                Section {
                    Text("Approve or deny Claude's requests from your phone, and get a buzz when work is done. Uses the free ntfy app; no account needed.")
                    Button("Set Up Phone") { model.setUpPhone() }.buttonStyle(.borderedProminent)
                }
            }
            Section { StatusFooter() }
        }
        .formStyle(.grouped)
        .confirmationDialog("Make a new private channel?", isPresented: $confirmNew) {
            Button("New Pairing") { model.setUpPhone(newPairing: true) }
        } message: { Text("Your phone stops getting alerts until you scan the new code.") }
    }
}

struct AboutTab: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var confirmUninstall = false
    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: ClampedVersion.current)
                LabeledContent("Logs") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Installer.logFolder]) }
                }
                Text("Clamped keeps your Mac working while Claude Code works, then lets it sleep. Everything stays on your Mac; logs hold event names only, never your prompts or commands.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section {
                Button("Run Setup Again…") { openWindow(id: "setup"); bringToFront() }
                Button("Uninstall Clamped…", role: .destructive) { confirmUninstall = true }
            }
            Section { StatusFooter() }
        }
        .formStyle(.grouped)
        .confirmationDialog("Remove Clamped from this Mac?", isPresented: $confirmUninstall) {
            Button("Remove, keep my settings", role: .destructive) { model.uninstall(forgetSettings: false) }
            Button("Remove everything", role: .destructive) { model.uninstall(forgetSettings: true) }
        } message: {
            Text("Disconnects Claude Code, stops the service and removes the lid helper (asks for your password). Normal sleep is restored.")
        }
    }
}
