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
                PadActiveOverlay(transport: c.transport, index: index, trackID: track?.id, color: padColor)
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
                Button(isPinned ? "Odepnij (tylko w tym zestawie)" : "Przypnij — stały we wszystkich zestawach") {
                    c.setPinned(index, !isPinned)
                }
                Divider()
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

    var isPinned: Bool { c.project.isPinned(index) }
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
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 26, height: 22)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.3)))
                        .help("Pad stały — ten sam we wszystkich zestawach")
                }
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
    let trackID: UUID?
    let color: Color

    var body: some View {
        if transport.isActive, transport.source == .pad(index), trackID != nil, transport.trackID == trackID {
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

/// Pasek zestawów padów: ◀ zestawy ▶ (+ w trybie edycji). Przełączanie działa też w trybie meczu (← / →).
struct BankBar: View {
    @EnvironmentObject var c: AppController
    @State private var renaming: Int?
    @State private var newName = ""

    var body: some View {
        HStack(spacing: 8) {
            Text("ZESTAW").font(.system(size: 11, weight: .heavy)).tracking(1.2).foregroundStyle(Theme.dim)
            arrow("chevron.left", "←") { c.stepBank(-1) }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(c.project.banks.enumerated()), id: \.element.id) { i, b in
                            bankChip(i, b).id(b.id)
                        }
                        if !c.isLocked {
                            Button { c.addBank() } label: {
                                Label("Nowy zestaw", systemImage: "plus")
                                    .font(.system(size: 13, weight: .bold))
                                    .padding(.horizontal, 12).frame(height: 34)
                                    .background(RoundedRectangle(cornerRadius: 9).stroke(Theme.stroke, style: StrokeStyle(lineWidth: 1.5, dash: [4])))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.dim)
                        }
                    }
                }
                .onChange(of: c.project.currentBank) { _, v in
                    if c.project.banks.indices.contains(v) {
                        withAnimation { proxy.scrollTo(c.project.banks[v].id, anchor: .center) }
                    }
                }
            }
            arrow("chevron.right", "→") { c.stepBank(1) }
            if !c.project.pinnedSlots.isEmpty {
                Label("stałe: \(c.project.pinnedSlots.map { KeyMap.padKeyLabels[$0] }.joined(separator: " "))",
                      systemImage: "pin.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.dim)
                    .fixedSize()
            }
        }
        .frame(height: 38)
    }

    func arrow(_ icon: String, _ key: String, _ action: @escaping () -> Void) -> some View {
        PressArea(action: { _ in action() }) { pressed in
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 15, weight: .black))
                Text(key).font(.system(size: 11, weight: .bold, design: .monospaced)).opacity(0.6)
            }
            .foregroundStyle(.white)
            .frame(width: 58, height: 34)
            .background(RoundedRectangle(cornerRadius: 9).fill(Theme.panel2))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.stroke))
            .brightness(pressed ? 0.15 : 0)
        }
        .help(key == "←" ? "Poprzedni zestaw (←)" : "Następny zestaw (→)")
    }

    @ViewBuilder func bankChip(_ i: Int, _ b: PadBank) -> some View {
        let on = i == c.project.currentBank
        if renaming == i {
            TextField("Nazwa", text: $newName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 150)
                .onSubmit { c.renameBank(i, newName); renaming = nil }
                .onExitCommand { renaming = nil }
        } else {
            PressArea(action: { _ in c.selectBank(i) }) { pressed in
                HStack(spacing: 6) {
                    Text("\(i + 1)").font(.system(size: 12, weight: .black, design: .monospaced)).opacity(0.7)
                    Text(b.name).font(.system(size: 14, weight: .heavy)).lineLimit(1)
                }
                .foregroundStyle(on ? Color.black : Color.white)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 9).fill(on ? Theme.accent : Theme.panel2))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? Color.clear : Theme.stroke))
                .brightness(pressed ? 0.12 : 0)
            }
            .contextMenu {
                if !c.isLocked {
                    Button("Zmień nazwę") { newName = b.name; renaming = i }
                    Button("Usuń zestaw", role: .destructive) { c.removeBank(i) }
                        .disabled(c.project.banks.count < 2)
                }
            }
        }
    }
}
