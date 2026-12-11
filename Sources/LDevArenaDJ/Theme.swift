import SwiftUI
import ArenaCore

enum Theme {
    static let bg = Color(red: 0.047, green: 0.053, blue: 0.068)
    static let panel = Color(red: 0.082, green: 0.090, blue: 0.114)
    static let panel2 = Color(red: 0.118, green: 0.129, blue: 0.161)
    static let stroke = Color.white.opacity(0.08)
    static let dim = Color.white.opacity(0.55)
    static let faint = Color.white.opacity(0.3)
    static let accent = Color(red: 0.20, green: 0.86, blue: 0.56)
    static let danger = Color(red: 0.93, green: 0.20, blue: 0.24)
    static let warn = Color(red: 1.0, green: 0.62, blue: 0.16)
    static let duck = Color(red: 0.35, green: 0.62, blue: 1.0)

    static let palette: [Color] = [
        Color(red: 0.93, green: 0.26, blue: 0.27),   // czerwony
        Color(red: 0.98, green: 0.50, blue: 0.16),   // pomarańczowy
        Color(red: 0.98, green: 0.76, blue: 0.18),   // żółty
        Color(red: 0.55, green: 0.82, blue: 0.22),   // limonkowy
        Color(red: 0.16, green: 0.76, blue: 0.44),   // zielony
        Color(red: 0.11, green: 0.74, blue: 0.70),   // morski
        Color(red: 0.16, green: 0.67, blue: 0.95),   // błękitny
        Color(red: 0.25, green: 0.43, blue: 0.96),   // niebieski
        Color(red: 0.47, green: 0.36, blue: 0.95),   // indygo
        Color(red: 0.70, green: 0.33, blue: 0.93),   // fiolet
        Color(red: 0.93, green: 0.29, blue: 0.70),   // magenta
        Color(red: 0.62, green: 0.65, blue: 0.70),   // szary
    ]

    static func color(_ i: Int) -> Color { palette[((i % palette.count) + palette.count) % palette.count] }
}

func formatTime(_ t: Double, tenths: Bool = false) -> String {
    let t = max(0, t)
    let m = Int(t) / 60
    let s = Int(t) % 60
    if tenths {
        let d = Int((t - floor(t)) * 10)
        return String(format: "%d:%02d.%d", m, s, d)
    }
    return String(format: "%d:%02d", m, s)
}

func formatBytes(_ b: UInt64) -> String {
    let mb = Double(b) / 1_048_576
    return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
}

/// Przycisk reagujący na wciśnięcie (mouse-down), a nie na puszczenie — niższe opóźnienie.
struct PressArea<Content: View>: View {
    let action: (TimeInterval?) -> Void
    @ViewBuilder let content: (Bool) -> Content
    @State private var pressed = false

    var body: some View {
        content(pressed)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !pressed {
                            pressed = true
                            action(NSApp.currentEvent?.timestamp)
                        }
                    }
                    .onEnded { _ in pressed = false }
            )
    }
}

struct ConsoleButton: View {
    let title: String
    let key: String
    var systemImage: String? = nil
    var color: Color = Theme.panel2
    var active = false
    var height: CGFloat = 64
    let action: () -> Void

    var body: some View {
        PressArea(action: { _ in action() }) { pressed in
            VStack(spacing: 3) {
                HStack(spacing: 8) {
                    if let s = systemImage { Image(systemName: s).font(.system(size: 18, weight: .bold)) }
                    Text(title).font(.system(size: 16, weight: .heavy)).tracking(0.5)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                Text(key).font(.system(size: 11, weight: .semibold, design: .monospaced)).opacity(0.65)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .frame(minWidth: 100, maxWidth: .infinity, minHeight: height, maxHeight: height)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(active ? color : color.opacity(color == Theme.panel2 ? 1 : 0.85))
            )
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(active ? Color.white.opacity(0.7) : Theme.stroke, lineWidth: active ? 2 : 1))
            .brightness(pressed ? 0.15 : 0)
            .scaleEffect(pressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.08), value: pressed)
        }
    }
}

struct Chip: View {
    let text: String
    var systemImage: String? = nil
    var color: Color = Theme.dim

    var body: some View {
        HStack(spacing: 5) {
            if let s = systemImage { Image(systemName: s) }
            Text(text)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(Theme.panel2))
        .overlay(Capsule().stroke(Theme.stroke))
    }
}
