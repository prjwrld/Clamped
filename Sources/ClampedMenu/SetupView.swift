import SwiftUI
import AppKit

/// Shows the app's progress and messages. Used at the bottom of both windows.
struct StatusFooter: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let b = model.busy {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(b).font(.callout) }
        } else if let e = model.errorText {
            Label(e, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.red)
                .lineLimit(4).textSelection(.enabled)
        } else if let m = model.message {
            Label(m, systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.green)
        }
    }
}

struct StepRow<Trailing: View>: View {
    let number: Int, title: String, detail: String, done: Bool
    @ViewBuilder let trailing: () -> Trailing
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(done ? Color.green : Color.secondary.opacity(0.2)).frame(width: 26, height: 26)
                if done { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) }
                else { Text("\(number)").font(.caption.bold()) }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            trailing()
        }
    }
}

struct SetupView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var showPhone = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "laptopcomputer.and.arrow.down").font(.system(size: 34)).foregroundStyle(.tint)
                VStack(alignment: .leading) {
                    Text("Set up Clamped").font(.title2.bold())
                    Text("Give Claude a task, close the lid, walk away. Three steps, about a minute.")
                        .foregroundStyle(.secondary)
                }
            }

            StepRow(number: 1, title: "Background service",
                    detail: "Watches Claude Code and keeps your Mac awake only while Claude is working.",
                    done: model.serviceOK) {
                if !model.serviceOK { Button("Install") { model.installService() } }
            }

            StepRow(number: 2, title: "Connect Claude Code",
                    detail: "Works for Terminal and the Claude desktop app. Your Claude settings are backed up first. Restart open Claude sessions afterwards.",
                    done: model.hooksConnected) {
                if !model.hooksConnected { Button("Connect") { model.connectClaude() }.disabled(!model.serviceOK) }
            }
            if model.hooksConnected && !model.otherAnswerers.isEmpty {
                LatteWarning()
            }

            StepRow(number: 3, title: "Keep working with the lid closed",
                    detail: "Installs a tiny helper that may switch lid sleep off while Claude works, and always back on. macOS asks for your password once.",
                    done: model.helperOK) {
                if !model.helperOK { Button("Allow…") { model.installHelper() } }
            }

            StepRow(number: 4, title: "Phone (optional)",
                    detail: "Approve or deny Claude's requests from your phone with the free ntfy app, and get a buzz when work is done.",
                    done: model.phoneOK) {
                Button(model.phoneOK ? "Show" : "Set Up") {
                    if !model.phoneOK { model.setUpPhone() }
                    showPhone.toggle()
                }
            }
            if showPhone && model.phoneOK { PhonePairing().padding(.leading, 38) }

            Divider()
            HStack {
                Toggle("Open Clamped at login", isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
                Spacer()
                if model.setupComplete {
                    Button("Done") { dismissWindow(id: "setup") }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Set Up Everything") { model.setUpEverything() }
                        .keyboardShortcut(.defaultAction).disabled(model.busy != nil)
                }
            }
            StatusFooter()
        }
        .padding(24)
        .frame(width: 560)
        .disabled(model.busy != nil && model.busy?.hasPrefix("Tap") == false)
        .onAppear { bringToFront() }
    }
}

struct LatteWarning: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Another app also answers Claude's permission requests.").font(.callout.bold())
                Text("Two apps answering the same request can clash. Disconnect the other one from Claude Code.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if Installer.latteCLI != nil { Button("Disconnect Latte") { model.disconnectLatte() } }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.1)))
    }
}

/// QR code + topic + test buttons. Scanning the code with the phone's camera opens ntfy and subscribes.
struct PhonePairing: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            if let link = model.phoneLink, let img = QRCode.image(for: link) {
                Image(nsImage: img).interpolation(.none).resizable().frame(width: 140, height: 140)
                    .padding(6).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 6))
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("1. Install **ntfy** on your phone (App Store or Google Play, free).")
                Text("2. Scan this code with the phone camera, or in ntfy tap **+** and enter:")
                HStack {
                    Text(model.settings.ntfy.alertTopic).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(model.settings.ntfy.alertTopic, forType: .string) }
                        label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless).help("Copy")
                }
                Text("3. Optional: in ntfy, open the topic → ⋮ → Subscription settings → Display name → \"Clamped\".")
                Text("Then type **status** in the channel any time to see Claude's progress.")
                Text("Keep it private: anyone with this name could approve Claude's requests.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Send Test") { model.sendTestAlert() }
                    Button("Test Approve/Deny") { model.sendTestApproval() }
                }
            }
            .font(.callout)
        }
    }
}
