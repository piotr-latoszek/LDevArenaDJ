import SwiftUI
import ArenaCore

struct TransportBar: View {
    @EnvironmentObject var c: AppController

    var body: some View {
        HStack(spacing: 10) {
            ConsoleButton(title: "STOP", key: "SPACJA / ESC", systemImage: "stop.fill", color: Theme.danger, height: 76) {
                c.stopAll()
            }
            .frame(minWidth: 180, maxWidth: 300)
            .layoutPriority(1)
            PauseButton(transport: c.transport)
            ConsoleButton(title: "FADE-OUT", key: "T · \(String(format: "%.1f", c.project.settings.fadeOutSeconds)) s → pauza",
                          systemImage: "speaker.wave.1.fill", height: 76) { c.fadeOut() }
            ConsoleButton(title: "PRZYCISZ", key: "B · \(Int(c.project.settings.duckLevel * 100))%",
                          systemImage: "mic.fill", color: c.isDucked ? Theme.duck : Theme.panel2, active: c.isDucked, height: 76) { c.toggleDuck() }
            ConsoleButton(title: "NASTĘPNY", key: "N · playlista", systemImage: "forward.fill", height: 76) {
                c.playlistNext()
            }
            VStack(alignment: .leading, spacing: 6) {
                sliderRow("Master", value: Binding(
                    get: { c.project.settings.masterVolume },
                    set: { c.project.settings.masterVolume = $0 }), range: 0...1, label: "\(Int(c.project.settings.masterVolume * 100))%")
                sliderRow("Przycisz.", value: Binding(
                    get: { c.project.settings.duckLevel },
                    set: {
                        c.project.settings.duckLevel = $0
                        if c.isDucked { c.setDuck(true) }
                    }), range: 0.05...0.8, label: "\(Int(c.project.settings.duckLevel * 100))%")
                sliderRow("Fade", value: Binding(
                    get: { c.project.settings.fadeOutSeconds },
                    set: { c.project.settings.fadeOutSeconds = ($0 * 2).rounded() / 2 }), range: 0.5...8,
                    label: String(format: "%.1f s", c.project.settings.fadeOutSeconds))
            }
            .frame(width: 230)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.panel))
        }
        .frame(height: 96)
    }

    func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, label: String) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim).frame(width: 54, alignment: .leading)
            Slider(value: value, in: range).controlSize(.small)
            Text(label).font(.system(size: 11, weight: .semibold, design: .monospaced)).frame(width: 40, alignment: .trailing)
        }
    }
}

struct PauseButton: View {
    @ObservedObject var transport: TransportModel
    @EnvironmentObject var c: AppController

    var body: some View {
        let resume = transport.parkedTitle != nil
        ConsoleButton(title: resume ? "WZNÓW" : "PAUZA",
                      key: resume ? "G · \(transport.parkedTitle ?? "")" : "G",
                      systemImage: resume ? "play.fill" : "pause.fill",
                      color: resume ? Theme.warn : Theme.panel2, active: resume, height: 76) {
            c.togglePause()
        }
    }
}
