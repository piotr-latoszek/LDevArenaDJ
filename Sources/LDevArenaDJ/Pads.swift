import SwiftUI
import ArenaCore

struct PadGrid: View {
    @EnvironmentObject var c: AppController

    var body: some View {
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(0..<4, id: \.self) { col in
                        let i = row * 4 + col
                        PadView(index: i, track: c.project.pads[i])
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

struct PadView: View {
    let index: Int
    let track: Track?
    @EnvironmentObject var c: AppController
    @State private var dropTarget = false

    var body: some View {
        PressArea(action: press) { pressed in
            ZStack(alignment: .topLeading) {
                background
                PadActiveOverlay(transport: c.transport, index: index, color: padColor)
                content
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(borderColor, lineWidth: isSelected || dropTarget ? 3 : 1)
            )
            .scaleEffect(pressed ? 0.965 : 1)
            .brightness(pressed ? 0.12 : 0)
            .animation(.easeOut(duration: 0.07), value: pressed)
        }
        .dropDestination(for: URL.self) { urls, _ in
            c.assignFiles(urls, toPad: index)
            return true
        } isTargeted: { dropTarget = $0 }
        .contextMenu {
            if !c.isLocked {
                if track != nil {
                    Button("Edytuj") { c.selection = .pad(index) }
                    Button("Odsłuchaj") { if let t = track { c.preview(t) } }
                    Menu("Zamień z padem") {
                        ForEach(0..<Project.padCount, id: \.self) { j in
                            if j != index {
                                Button("Pad \(j + 1) (\(KeyMap.padKeyLabels[j]))") { c.movePad(from: index, to: j) }
                            }
                        }
                    }
                    Divider()
                    Button("Wyczyść pad", role: .destructive) { c.clearPad(index) }
                } else {
                    Button("Importuj plik…") {
                        let urls = ProjectPanels.pickAudio()
                        if !urls.isEmpty { c.assignFiles(urls, toPad: index) }
                    }
                }
            }
        }
    }

    var isSelected: Bool { !c.isLocked && c.selection == .pad(index) }
    var padColor: Color { track.map { Theme.color($0.colorIndex) } ?? Theme.panel2 }
    var borderColor: Color {
        if dropTarget { return Theme.accent }
        if isSelected { return .white }
        return Theme.stroke
    }
    var state: LoadState? { track.flatMap { c.loadStates[$0.id] } }

    func press(_ ts: TimeInterval?) {
        if c.isLocked {
            c.triggerPad(index, eventTime: ts)
        } else {
            c.selection = .pad(index)
        }
    }

    @ViewBuilder var background: some View {
        if track != nil {
            LinearGradient(colors: [padColor.opacity(0.95), padColor.opacity(0.62)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        } else {
            Theme.panel
        }
    }

    var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(KeyMap.padKeyLabels[index])
                    .font(.system(size: 15, weight: .black, design: .monospaced))
                    .frame(width: 30, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.3)))
                Text("\(index + 1)").font(.system(size: 12, weight: .bold)).opacity(0.6)
                Spacer()
                statusDot
            }
            Spacer(minLength: 0)
            if let t = track {
                Text(t.name)
                    .font(.system(size: 21, weight: .heavy))
                    .lineLimit(2)
                    .minimumScaleFactor(0.55)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                HStack {
                    Text(c.durations[t.id].map { formatTime($0, tenths: true) } ?? "…")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                    if let p = c.preparedAudio(for: t.id), p.isStreamed {
                        Image(systemName: "dot.radiowaves.right").font(.system(size: 11)).help("Długi utwór: bufor startowy w RAM + strumień")
                    }
                    Spacer()
                    if t.volume < 0.995 {
                        Text("\(Int(t.volume * 100))%").font(.system(size: 12, weight: .bold)).opacity(0.75)
                    }
                }
                .opacity(0.9)
            } else {
                Text(c.isLocked ? "—" : "Przeciągnij tu plik\n(lub ⌘I)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.faint)
            }
        }
        .foregroundStyle(.white)
        .padding(12)
    }

    @ViewBuilder var statusDot: some View {
        switch state {
        case .ready?: EmptyView()
        case .loading?: ProgressView().controlSize(.mini).tint(.white)
        case .failed(let m)?:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).help(m)
        case nil: EmptyView()
        }
    }
}

/// Podświetlenie i pasek postępu grającego padu (obserwuje TransportModel, 30 Hz).
struct PadActiveOverlay: View {
    @ObservedObject var transport: TransportModel
    let index: Int
    let color: Color

    var body: some View {
        if transport.isActive, transport.source == .pad(index) {
            GeometryReader { g in
                let f = transport.duration > 0 ? min(1, transport.elapsed / transport.duration) : 0
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 16).stroke(.white, lineWidth: 4)
                    Rectangle().fill(.white.opacity(transport.isPaused ? 0.25 : 0.55))
                        .frame(width: g.size.width * f, height: 7)
                }
            }
            .allowsHitTesting(false)
        }
    }
}
