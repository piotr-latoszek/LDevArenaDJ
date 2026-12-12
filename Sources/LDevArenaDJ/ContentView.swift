import SwiftUI
import ArenaCore

struct ContentView: View {
    @EnvironmentObject var c: AppController
    @State private var showHelp = false

    var body: some View {
        VStack(spacing: 10) {
            HeaderBar(showHelp: $showHelp)
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 10) {
                    NowPlayingPanel(transport: c.transport)
                    BankBar()
                    PadGrid()
                    TransportBar()
                }
                PlaylistPanel()
                    .frame(width: 350)
            }
            if !c.isLocked, let sel = c.selection, let t = selectedTrack(sel) {
                EditorPanel(track: t, selection: sel)
                    .id(t.id)
                    .frame(height: 210)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(12)
        .background(Theme.bg.ignoresSafeArea())
        .overlay(alignment: .top) { BannerView() }
        .sheet(isPresented: $showHelp) { HelpSheet() }
        .animation(.easeOut(duration: 0.15), value: c.isLocked)
        .navigationTitle("LDev Arena DJ — \(c.projectName)")
    }

    func selectedTrack(_ s: Selection) -> Track? {
        switch s {
        case .pad(let i): return c.project.pads.indices.contains(i) ? c.project.pads[i] : nil
        case .playlistItem(let pid, let tid):
            return c.project.playlists.first { $0.id == pid }?.tracks.first { $0.id == tid }
        }
    }
}

// MARK: - Nagłówek

struct HeaderBar: View {
    @EnvironmentObject var c: AppController
    @Binding var showHelp: Bool

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 0) {
                    Text("LDEV ARENA DJ").font(.system(size: 15, weight: .black)).tracking(1.5)
                    Text(c.projectName).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.dim)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            bufferChip
            Chip(text: "RAM: bufory \(formatBytes(UInt64(c.bufferBytes))) · proces \(formatBytes(c.processBytes))",
                 systemImage: "memorychip")
            if let l = c.lastLatencyMs {
                Chip(text: String(format: "Opóźnienie: %.1f ms", l), systemImage: "timer",
                     color: l < 20 ? Theme.accent : Theme.warn)
                    .help("Od naciśnięcia (klawisz/klik) do oddania próbki do urządzenia wyjściowego. Nie obejmuje deklarowanej latencji samego urządzenia.")
            }
            OutputMenu()
            Button { c.testOutput() } label: {
                Label("Test audio", systemImage: "speaker.wave.2.fill")
            }
            .buttonStyle(.bordered)
            .help("1 kHz: lewy, prawy, oba kanały (⌘T)")
            Button { showHelp = true } label: { Image(systemName: "keyboard") }
                .buttonStyle(.bordered)
                .help("Skróty klawiaturowe")
            LockButton()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
    }

    @ViewBuilder var bufferChip: some View {
        let total = c.totalCount
        let ready = c.readyCount
        let failed = c.failedCount
        if failed > 0 {
            Chip(text: "Bufory \(ready)/\(total) · błędy: \(failed)", systemImage: "exclamationmark.triangle.fill", color: Theme.danger)
        } else if ready < total {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Chip(text: "Ładowanie buforów \(ready)/\(total)", color: Theme.warn)
            }
        } else {
            Chip(text: "Bufory gotowe \(ready)/\(total)", systemImage: "checkmark.circle.fill", color: Theme.accent)
        }
    }
}

struct OutputMenu: View {
    @EnvironmentObject var c: AppController

    var body: some View {
        Menu {
            Section("Wyjście audio") {
                Button {
                    c.selectOutputDevice(uid: nil)
                } label: {
                    Label("Domyślne systemowe", systemImage: c.outputDeviceUID == nil ? "checkmark" : "")
                }
                ForEach(c.outputDevices) { d in
                    Button {
                        c.selectOutputDevice(uid: d.uid)
                    } label: {
                        Label(d.name, systemImage: c.outputDeviceUID == d.uid ? "checkmark" : "")
                    }
                }
            }
            Section("Bufor IO (mniejszy = mniejsze opóźnienie)") {
                ForEach([128, 256, 512] as [UInt32], id: \.self) { n in
                    Button {
                        c.setIOBuffer(n)
                    } label: {
                        Label("\(n) ramek (\(String(format: "%.1f", Double(n) / 48)) ms)\(n == 256 ? " — zalecane" : "")",
                              systemImage: c.ioBufferFrames == n ? "checkmark" : "")
                    }
                }
            }
            Divider()
            Button("Odśwież listę urządzeń") { c.refreshDevices() }
            Button("Pomiar opóźnienia (30 kliknięć)") { c.runLatencyMeasurement() }
        } label: {
            Label(c.engine.currentDeviceName, systemImage: "hifispeaker.fill")
                .lineLimit(1)
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .frame(maxWidth: 230)
        .help(outputHelp)
    }

    var outputHelp: String {
        let i = c.engine.outputInfo
        return String(format: "%@ · %.0f Hz · bufor %d ramek · deklarowana latencja urządzenia %.1f ms",
                      c.engine.currentDeviceName, i.sampleRate, i.bufferFrames, i.latencyMs)
    }
}

struct LockButton: View {
    @EnvironmentObject var c: AppController

    var body: some View {
        Button {
            c.setLocked(!c.isLocked)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: c.isLocked ? "lock.fill" : "lock.open.fill")
                Text(c.isLocked ? "MECZ · zablokowane" : "EDYCJA").font(.system(size: 13, weight: .heavy))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9).fill(c.isLocked ? Theme.accent.opacity(0.85) : Theme.warn.opacity(0.9)))
        }
        .buttonStyle(.plain)
        .help("⌘L — blokada edycji na czas meczu")
    }
}

struct BannerView: View {
    @EnvironmentObject var c: AppController

    var body: some View {
        if let b = c.banner {
            Text(b)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(Capsule().fill(Color.black.opacity(0.85)))
                .overlay(Capsule().stroke(Theme.stroke))
                .padding(.top, 70)
                .onTapGesture { c.banner = nil }
                .task(id: b) {
                    try? await Task.sleep(for: .seconds(5))
                    if c.banner == b { c.banner = nil }
                }
        }
    }
}

struct HelpSheet: View {
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Skróty klawiaturowe").font(.title2.bold())
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
                ForEach(Array(KeyMap.legend.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        Text(row.0).font(.system(size: 13, weight: .bold, design: .monospaced))
                        Text(row.1).foregroundStyle(Theme.dim)
                    }
                }
            }
            Text("Pady i przyciski reagują już na wciśnięcie (nie na puszczenie). Nowy dźwięk wycisza poprzedni w 40 ms — dźwięki nie nakładają się.")
                .font(.callout).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Zamknij") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
    }
}
