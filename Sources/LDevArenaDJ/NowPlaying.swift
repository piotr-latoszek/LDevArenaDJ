import SwiftUI
import ArenaCore

struct NowPlayingPanel: View {
    @ObservedObject var transport: TransportModel
    @EnvironmentObject var c: AppController

    var body: some View {
        let color = transport.isActive ? Theme.color(transport.colorIndex) : Theme.faint
        HStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 4).fill(color).frame(width: 8)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(transport.isActive ? transport.subtitle : "CISZA")
                        .font(.system(size: 12, weight: .bold)).tracking(1)
                        .foregroundStyle(Theme.dim)
                    if transport.isPaused { badge("PAUZA", Theme.warn) }
                    if transport.isFading { badge("FADE-OUT", Theme.warn) }
                    if c.isDucked { badge("PRZYCISZENIE", Theme.duck) }
                }
                Text(transport.isActive ? transport.title : "Nic nie gra")
                    .font(.system(size: 30, weight: .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(transport.isActive ? .white : Theme.faint)
                WaveformProgress(peaks: transport.peaks, region: transport.regionFraction,
                                 progress: transport.duration > 0 ? transport.elapsed / transport.duration : 0,
                                 color: color, active: transport.isActive)
                    .frame(height: 54)
            }
            VStack(alignment: .trailing, spacing: 2) {
                Text(transport.isActive ? "-" + formatTime(transport.remaining, tenths: true) : "-:--")
                    .font(.system(size: 58, weight: .bold, design: .monospaced))
                    .foregroundStyle(remainingColor)
                    .monospacedDigit()
                Text(transport.isActive ? "\(formatTime(transport.elapsed)) / \(formatTime(transport.duration))" : " ")
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.dim)
            }
            .frame(width: 270, alignment: .trailing)
            LevelMeter(l: transport.levelL, r: transport.levelR)
                .frame(width: 34)
        }
        .padding(14)
        .frame(height: 150)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
    }

    var remainingColor: Color {
        guard transport.isActive else { return Theme.faint }
        if transport.remaining < 5 { return Theme.danger }
        if transport.remaining < 15 { return Theme.warn }
        return .white
    }

    func badge(_ t: String, _ col: Color) -> some View {
        Text(t).font(.system(size: 11, weight: .heavy)).foregroundStyle(.black)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(col))
    }
}

struct WaveformProgress: View {
    let peaks: [Float]
    let region: (Double, Double)
    let progress: Double
    let color: Color
    let active: Bool

    var body: some View {
        Canvas { ctx, size in
            guard !peaks.isEmpty else {
                ctx.fill(Path(CGRect(x: 0, y: size.height / 2 - 1, width: size.width, height: 2)), with: .color(Theme.stroke))
                return
            }
            // Pokazujemy tylko odtwarzany fragment pliku.
            let a = Int(Double(peaks.count) * region.0)
            let b = max(a + 1, Int(Double(peaks.count) * region.1))
            let slice = peaks[min(a, peaks.count - 1)..<min(b, peaks.count)]
            let n = slice.count
            let bars = min(Int(size.width / 3), n)
            guard bars > 0 else { return }
            let w = size.width / CGFloat(bars)
            let mid = size.height / 2
            let px = size.width * CGFloat(min(1, max(0, progress)))
            for i in 0..<bars {
                let lo = slice.startIndex + i * n / bars
                let hi = max(lo + 1, slice.startIndex + (i + 1) * n / bars)
                let v = CGFloat(slice[lo..<min(hi, slice.endIndex)].max() ?? 0)
                let h = max(2, v * size.height * 0.95)
                let x = CGFloat(i) * w
                let rect = CGRect(x: x, y: mid - h / 2, width: max(1, w - 1), height: h)
                let played = active && x < px
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1),
                         with: .color(played ? color : color.opacity(active ? 0.35 : 0.2)))
            }
            if active {
                ctx.fill(Path(CGRect(x: px - 1, y: 0, width: 2, height: size.height)), with: .color(.white))
            }
        }
    }
}

struct LevelMeter: View {
    let l: Float
    let r: Float

    var body: some View {
        HStack(spacing: 4) {
            bar(l)
            bar(r)
        }
        .help("Poziom wyjścia (dBFS)")
    }

    func bar(_ db: Float) -> some View {
        GeometryReader { g in
            let f = CGFloat(max(0, min(1, (db + 60) / 60)))
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.5))
                LinearGradient(colors: [Theme.accent, Theme.accent, .yellow, Theme.danger],
                               startPoint: .bottom, endPoint: .top)
                    .mask(alignment: .bottom) {
                        Rectangle().frame(height: g.size.height * f)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                if db > -0.5 {
                    Rectangle().fill(Theme.danger).frame(height: 4).frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
    }
}
