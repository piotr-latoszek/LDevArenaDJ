import SwiftUI
import ArenaCore

struct EditorPanel: View {
    let track: Track
    let selection: Selection
    @EnvironmentObject var c: AppController
    @State private var name: String = ""

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.system(size: 12, weight: .heavy)).tracking(1).foregroundStyle(Theme.dim)
                TextField("Nazwa", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 14, weight: .semibold))
                    .onSubmit { commitName() }
                    .onChange(of: name) { _, _ in commitName() }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(24), spacing: 6), count: 6), spacing: 6) {
                    ForEach(0..<Theme.palette.count, id: \.self) { i in
                        Circle().fill(Theme.color(i))
                            .frame(width: 24, height: 24)
                            .overlay(Circle().stroke(.white, lineWidth: track.colorIndex == i ? 3 : 0))
                            .onTapGesture { var t = track; t.colorIndex = i; c.updateTrack(t) }
                    }
                }
                HStack(spacing: 6) {
                    Image(systemName: "speaker.wave.2").foregroundStyle(Theme.dim)
                    Slider(value: Binding(get: { track.volume }, set: { v in var t = track; t.volume = v; c.updateTrack(t) }),
                           in: 0...1)
                    Text(volumeLabel).font(.system(size: 11, weight: .semibold, design: .monospaced)).frame(width: 58, alignment: .trailing)
                }
            }
            .frame(width: 250)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("FRAGMENT — przeciągnij uchwyty początku i końca")
                        .font(.system(size: 11, weight: .heavy)).tracking(0.5).foregroundStyle(Theme.dim)
                    Spacer()
                    Text(regionLabel).font(.system(size: 12, weight: .semibold, design: .monospaced))
                }
                RegionEditor(track: track,
                             peaks: c.peaksByTrack[track.id] ?? [],
                             fileDuration: c.fileDurations[track.id] ?? 0,
                             transport: c.transport,
                             source: playSource) { start, end in
                    var t = track
                    t.regionStart = start
                    t.regionEnd = end
                    c.updateTrack(t)
                }
                HStack {
                    Text(stateText).font(.system(size: 11, weight: .semibold)).foregroundStyle(stateColor)
                    Spacer()
                    Text(track.fileName).font(.system(size: 10)).foregroundStyle(Theme.faint).lineLimit(1)
                }
            }

            VStack(spacing: 8) {
                Button { c.preview(currentTrack) } label: {
                    Label("Odsłuchaj", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                Button { c.stopAll() } label: { Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity) }
                    .controlSize(.large)
                Button {
                    var t = track; t.regionStart = 0; t.regionEnd = nil; c.updateTrack(t)
                } label: { Label("Cały utwór", systemImage: "arrow.left.and.right").frame(maxWidth: .infinity) }
                Button(role: .destructive) { remove() } label: {
                    Label(isPad ? "Wyczyść pad" : "Usuń z playlisty", systemImage: "trash").frame(maxWidth: .infinity)
                }
                Spacer(minLength: 0)
                Button { c.selection = nil } label: { Text("Zamknij edytor").frame(maxWidth: .infinity) }
                    .buttonStyle(.plain).foregroundStyle(Theme.dim)
            }
            .frame(width: 150)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.color(track.colorIndex).opacity(0.6), lineWidth: 1.5))
        .onAppear { name = track.name }
    }

    var isPad: Bool { if case .pad = selection { return true } else { return false } }
    var currentTrack: Track { c.track(id: track.id) ?? track }
    var title: String {
        switch selection {
        case .pad(let i): return "EDYCJA PADU \(i + 1) · KLAWISZ \(KeyMap.padKeyLabels[i])"
        case .playlistItem: return "EDYCJA UTWORU PLAYLISTY"
        }
    }
    var playSource: PlaySource? {
        switch selection {
        case .pad(let i): return .pad(i)
        case .playlistItem(let pid, _):
            guard let idx = c.project.playlists.first(where: { $0.id == pid })?.tracks.firstIndex(where: { $0.id == track.id }) else { return nil }
            return .playlist(pid, idx)
        }
    }
    var volumeLabel: String {
        track.volume <= 0.0001 ? "-∞ dB" : String(format: "%.1f dB", 20 * log10(track.volume))
    }
    var regionLabel: String {
        let end = track.regionEnd ?? (c.fileDurations[track.id] ?? 0)
        return "\(formatTime(track.regionStart, tenths: true)) → \(formatTime(end, tenths: true))  (\(formatTime(max(0, end - track.regionStart), tenths: true)))"
    }
    var stateText: String {
        switch c.loadStates[track.id] {
        case .ready?:
            if let p = c.preparedAudio(for: track.id) {
                return p.isStreamed
                    ? "Gotowy · bufor startowy \(Int(Double(p.head.frameLength) / ArenaAudio.sampleRate)) s w RAM + strumień · \(formatBytes(UInt64(p.bytes)))"
                    : "Gotowy · całość w RAM · \(formatBytes(UInt64(p.bytes)))"
            }
            return "Gotowy"
        case .loading?: return "Dekodowanie do RAM…"
        case .failed(let m)?: return "Błąd: \(m)"
        case nil: return ""
        }
    }
    var stateColor: Color {
        switch c.loadStates[track.id] {
        case .ready?: return Theme.accent
        case .failed?: return Theme.danger
        default: return Theme.warn
        }
    }

    func commitName() {
        guard name != track.name, !name.isEmpty else { return }
        var t = currentTrack
        t.name = name
        c.updateTrack(t)
    }

    func remove() {
        switch selection {
        case .pad(let i): c.clearPad(i)
        case .playlistItem(let pid, let tid):
            if let idx = c.project.playlists.first(where: { $0.id == pid })?.tracks.firstIndex(where: { $0.id == tid }) {
                c.removePlaylistItems(pid, at: [idx])
            }
            c.selection = nil
        }
    }
}

struct RegionEditor: View {
    let track: Track
    let peaks: [Float]
    let fileDuration: Double
    @ObservedObject var transport: TransportModel
    let source: PlaySource?
    let onChange: (Double, Double?) -> Void
    @State private var dragging: Int? = nil   // 0 = początek, 1 = koniec

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let dur = max(0.001, fileDuration)
            let sx = CGFloat(track.regionStart / dur) * w
            let ex = CGFloat((track.regionEnd ?? dur) / dur) * w
            let color = Theme.color(track.colorIndex)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35))
                Canvas { ctx, size in
                    guard !peaks.isEmpty else { return }
                    let bars = min(peaks.count, Int(size.width / 2))
                    let bw = size.width / CGFloat(bars)
                    let mid = size.height / 2
                    for i in 0..<bars {
                        let lo = i * peaks.count / bars
                        let hi = max(lo + 1, (i + 1) * peaks.count / bars)
                        let v = CGFloat(peaks[lo..<min(hi, peaks.count)].max() ?? 0)
                        let h = max(1.5, v * size.height * 0.92)
                        let x = CGFloat(i) * bw
                        let inside = x >= sx && x <= ex
                        ctx.fill(Path(CGRect(x: x, y: mid - h / 2, width: max(1, bw - 0.6), height: h)),
                                 with: .color(inside ? color : Color.white.opacity(0.18)))
                    }
                }
                // poza fragmentem
                Rectangle().fill(Color.black.opacity(0.45)).frame(width: max(0, sx))
                Rectangle().fill(Color.black.opacity(0.45)).frame(width: max(0, w - ex)).offset(x: ex)
                handle(at: sx, label: "▶")
                handle(at: ex, label: "◀")
                if transport.isActive, transport.source == source, fileDuration > 0 {
                    let px = CGFloat((track.regionStart + transport.elapsed) / dur) * w
                    Rectangle().fill(.white).frame(width: 2).offset(x: px - 1)
                }
                if fileDuration <= 0 {
                    Text("Ładowanie wykresu fali…").font(.caption).foregroundStyle(Theme.dim)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard fileDuration > 0 else { return }
                        if dragging == nil {
                            dragging = abs(v.startLocation.x - sx) <= abs(v.startLocation.x - ex) ? 0 : 1
                        }
                        let t = Double(max(0, min(w, v.location.x)) / w) * dur
                        let endNow = track.regionEnd ?? dur
                        if dragging == 0 {
                            onChange(min(max(0, (t * 10).rounded() / 10), endNow - 0.1), track.regionEnd)
                        } else {
                            let e = max(track.regionStart + 0.1, (t * 10).rounded() / 10)
                            onChange(track.regionStart, e >= dur - 0.05 ? nil : e)
                        }
                    }
                    .onEnded { _ in dragging = nil }
            )
        }
    }

    func handle(at x: CGFloat, label: String) -> some View {
        ZStack(alignment: .top) {
            Rectangle().fill(.white).frame(width: 2)
            Text(label).font(.system(size: 9, weight: .black)).foregroundStyle(.black)
                .frame(width: 16, height: 16)
                .background(RoundedRectangle(cornerRadius: 3).fill(.white))
        }
        .frame(width: 16)
        .offset(x: x - 8)
        .allowsHitTesting(false)
    }
}
