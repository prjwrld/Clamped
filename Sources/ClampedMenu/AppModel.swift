import Foundation
import SwiftUI
import AppKit
import CoreImage.CIFilterBuiltins
import ClampedCore
import ClampedSystem
import ClampedSafety

/// Everything the windows show. Talks to the background service; holds no rules of its own.
@MainActor
final class AppModel: ObservableObject {
    @Published var status: StatusSnapshot?
    @Published var serviceDown = false
    @Published var settings = Paths.loadSettings()
    @Published var hooksConnected = Installer.hooksConnected
    @Published var otherAnswerers = Installer.otherAnswerers
    @Published var helperInstalled = HelperClient.isInstalled
    @Published var opensAtLogin = Installer.opensAtLogin
    /// What the app is doing right now ("Installing…"), shown as a spinner.
    @Published var busy: String?
    @Published var message: String?
    @Published var errorText: String?

    private var timer: Timer?
    private var applyingDiskSettings = false

    init() {
        Task.detached {
            if Installer.syncIfOutdated() { await MainActor.run { self.message = "Updated Clamped's background parts." } }
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    // MARK: state

    var serviceOK: Bool { status != nil }
    var helperOK: Bool { status?.helperAvailable ?? helperInstalled }
    var helperOutdated: Bool {
        guard let v = status?.helperVersion, status?.helperAvailable == true else { return false }
        return v != ClampedVersion.current
    }
    var phoneOK: Bool { settings.ntfy.isConfigured }
    var setupComplete: Bool { serviceOK && hooksConnected && helperOK }

    var menuIcon: String {
        guard let s = status, s.enabled else { return "laptopcomputer" }
        if s.runs.contains(where: { $0.status == .waiting }) { return "hand.raised.fill" }
        if s.preventIdleSleep { return s.holdLid ? "laptopcomputer.and.arrow.down" : "bolt.fill" }
        return "laptopcomputer"
    }

    func refresh() {
        hooksConnected = Installer.hooksConnected
        otherAnswerers = Installer.otherAnswerers
        helperInstalled = HelperClient.isInstalled
        opensAtLogin = Installer.opensAtLogin
        let disk = Paths.loadSettings()
        if disk != settings { applyingDiskSettings = true; settings = disk; applyingDiskSettings = false }
        Task {
            let r = await Self.request(DaemonRequest(op: .status))
            self.status = r?.status
            self.serviceDown = r == nil
        }
    }

    // MARK: settings

    /// Called whenever a setting changes in the window: save it and tell the service.
    func settingsChanged() {
        guard !applyingDiskSettings else { return }
        do { try Paths.saveSettings(settings) } catch { errorText = "Couldn't save settings: \(error.localizedDescription)" }
        Task { _ = await Self.request(DaemonRequest(op: .reloadSettings)); refresh() }
    }

    func setEnabled(_ on: Bool) {
        settings.enabled = on
        settingsChanged()
    }

    func sleepNow() { Task { _ = await Self.request(DaemonRequest(op: .sleepNow)) } }

    // MARK: setup steps

    func installService() { perform("Installing the background service…") { try Installer.installService() } }
    func connectClaude() { perform("Connecting Claude Code…") { try Installer.connectClaude() } }
    func disconnectClaude() { perform("Disconnecting Claude Code…") { try Installer.disconnectClaude() } }
    func disconnectLatte() { perform("Disconnecting Latte from Claude Code…") { try Installer.disconnectLatte() } }
    func installHelper() { performOnMain("Waiting for your password…") { try Installer.installHelper() } }

    func setUpEverything() {
        Task {
            if !serviceOK || !Installer.serviceInstalled { await run("Installing the background service…") { try Installer.installService() } }
            if errorText == nil, !Installer.hooksConnected { await run("Connecting Claude Code…") { try Installer.connectClaude() } }
            if errorText == nil, !HelperClient.isInstalled {
                busy = "Waiting for your password…"
                do { try Installer.installHelper() } catch { errorText = error.localizedDescription }
                busy = nil
            }
            if errorText == nil, !opensAtLogin { setOpensAtLogin(true) }
            try? await Task.sleep(for: .seconds(1))
            refresh()
        }
    }

    func setOpensAtLogin(_ on: Bool) {
        do { try Installer.setOpensAtLogin(on) } catch { errorText = "Couldn't change Open at Login: \(error.localizedDescription)" }
        opensAtLogin = Installer.opensAtLogin
    }

    func uninstall(forgetSettings: Bool) {
        busy = "Removing Clamped…"
        do { try Installer.uninstallEverything(forgetSettings: forgetSettings); message = "Clamped is removed. You can quit the app and delete it." }
        catch { errorText = error.localizedDescription }
        busy = nil
        refresh()
    }

    // MARK: phone

    /// Creates the secret channel (keeps the existing one, so your phone stays paired).
    func setUpPhone(newPairing: Bool = false) {
        if newPairing || settings.ntfy.alertTopic.isEmpty { settings.ntfy.alertTopic = NtfyClient.randomTopic() }
        if newPairing || settings.ntfy.replyTopic.isEmpty { settings.ntfy.replyTopic = NtfyClient.randomTopic(prefix: "clamped-reply") }
        settingsChanged()
    }

    func turnOffPhone() {
        settings.ntfy = NtfySettings()
        settingsChanged()
    }

    /// Link the ntfy app understands: scanning it subscribes the phone.
    var phoneLink: String? {
        guard phoneOK, let host = URL(string: settings.ntfy.server)?.host else { return nil }
        return "ntfy://\(host)/\(settings.ntfy.alertTopic)"
    }

    func sendTestAlert() {
        Task {
            busy = "Sending…"
            let r = await Self.request(DaemonRequest(op: .testPhone))
            busy = nil
            if r?.ok == true { message = "Sent. Check your phone." } else { errorText = r?.error ?? "The background service isn't running." }
        }
    }

    func sendTestApproval() {
        Task {
            busy = "Tap Approve or Deny on your phone…"
            let r = await Self.request(DaemonRequest(op: .testApproval), timeout: settings.approvalTimeout + 30)
            busy = nil
            switch r?.hookOutput {
            case let out? where out.contains("\"allow\""): message = "You tapped Approve. Phone approvals work."
            case let out? where out.contains("\"deny\""): message = "You tapped Deny. Phone approvals work."
            default: errorText = r?.error ?? "No tap arrived in time."
            }
        }
    }

    // MARK: plumbing

    private func perform(_ label: String, _ work: @escaping @Sendable () throws -> Void) {
        Task { await run(label, work); try? await Task.sleep(for: .seconds(1)); refresh() }
    }

    private func performOnMain(_ label: String, _ work: () throws -> Void) {
        busy = label; errorText = nil
        do { try work() } catch { errorText = error.localizedDescription }
        busy = nil
        Task { try? await Task.sleep(for: .seconds(1)); refresh() }
    }

    private func run(_ label: String, _ work: @escaping @Sendable () throws -> Void) async {
        busy = label; errorText = nil
        let err: String? = await Task.detached {
            do { try work(); return nil } catch { return error.localizedDescription }
        }.value
        errorText = err
        busy = nil
    }

    nonisolated static func request(_ req: DaemonRequest, timeout: TimeInterval = 5) async -> DaemonResponse? {
        await Task.detached {
            guard let body = try? JSONEncoder().encode(req),
                  let data = try? UnixSocketClient.send(body, to: Paths.socket, timeout: timeout) else { return nil }
            return try? JSONDecoder().decode(DaemonResponse.self, from: data)
        }.value
    }
}

enum QRCode {
    static func image(for text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else { return nil }
        let rep = NSCIImageRep(ciImage: out)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }
}
