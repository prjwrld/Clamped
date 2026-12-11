import SwiftUI
import AppKit
import ClampedCore
import ClampedSafety

struct Tile: View {
    let symbol: String, text: String
    var body: some View {
        VStack(spacing: 4) { Image(systemName: symbol).font(.title3); Text(text).font(.caption) }
            .frame(maxWidth: .infinity).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12)))
    }
}

struct MenuView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Clamped").font(.headline)
                    Text(model.status?.headline ?? (model.serviceDown ? "Not running yet" : "Loading…"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { model.settings.enabled }, set: { model.setEnabled($0) }))
                    .toggleStyle(.switch).labelsHidden().disabled(model.status == nil)
            }

            if !model.setupComplete {
                Button { open("setup") } label: {
                    Label("Finish setting up Clamped", systemImage: "exclamationmark.circle.fill")
                }
                .buttonStyle(.borderedProminent).controlSize(.small)
            }

            if let s = model.status {
                HStack(spacing: 6) {
                    Tile(symbol: s.onBattery ? "battery.75percent" : "battery.100percent.bolt",
                         text: s.batteryPercent.map { "\($0)%" } ?? "Power")
                    Tile(symbol: "thermometer.medium", text: s.thermal.description.capitalized)
                    Tile(symbol: s.preventIdleSleep ? "sun.max" : "moon", text: s.preventIdleSleep ? "Awake" : "Can sleep")
                    Tile(symbol: model.phoneOK ? "iphone" : "iphone.slash", text: model.phoneOK ? "Phone on" : "Phone off")
                }
                Divider()
                Text("Claude sessions").font(.caption).foregroundStyle(.secondary)
                if s.runs.isEmpty { Text("None yet").font(.callout).foregroundStyle(.secondary) }
                ForEach(s.runs.prefix(6), id: \.sessionID) { r in
                    HStack {
                        Circle().fill(color(r.status)).frame(width: 8, height: 8)
                        VStack(alignment: .leading) {
                            Text(r.project).lineLimit(1)
                            Text("\(label(r.status)) · \(r.edits) edits").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Messages.duration(r.workedSeconds(now: Date()))).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if s.pendingApprovals > 0 {
                    Label("\(s.pendingApprovals) waiting for your phone", systemImage: "iphone.radiowaves.left.and.right")
                        .font(.caption).foregroundStyle(.orange)
                }
                if !s.reasons.isEmpty {
                    Divider()
                    ForEach(s.reasons, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                }
            }

            Divider()
            HStack {
                Button("Settings…") { open("settings") }
                Spacer()
                Button("Sleep Now") { model.sleepNow() }.disabled(model.status == nil)
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(14).frame(width: 330)
    }

    func open(_ id: String) { openWindow(id: id); bringToFront() }
    func color(_ s: Run.Status) -> Color { s == .working ? .green : s == .waiting ? .orange : .gray }
    func label(_ s: Run.Status) -> String {
        switch s { case .working: return "Working"; case .waiting: return "Needs you"; case .idle: return "Finished"; case .ended: return "Closed" }
    }
}
