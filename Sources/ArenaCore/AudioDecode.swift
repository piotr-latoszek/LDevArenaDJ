import AVFoundation

/// Wspólny format wewnętrzny: 48 kHz, stereo, Float32 (non-interleaved).
public enum ArenaAudio {
    public static let sampleRate: Double = 48_000
    public static let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
}

public enum DecodeError: LocalizedError {
    case open(String)
    case convert(String)
    case empty

    public var errorDescription: String? {
        switch self {
        case .open(let m): return "Nie można otworzyć pliku: \(m)"
        case .convert(let m): return "Błąd konwersji audio: \(m)"
        case .empty: return "Plik nie zawiera dźwięku"
        }
    }
}

/// Sekwencyjny dekoder: zwraca kolejne bufory w formacie wewnętrznym (48 kHz, stereo).
/// Używany wyłącznie poza ścieżką wyzwalania (ładowanie, streaming w tle).
final class ChunkDecoder {
    private let file: AVAudioFile
    private let srcFormat: AVAudioFormat
    private let midFormat: AVAudioFormat
    private let converter: AVAudioConverter?
    private var srcEOF = false
    private var convEnded = false
    /// Ile ramek (48 kHz) jeszcze dostarczyć. Int64.max = do końca pliku.
    private(set) var remaining: AVAudioFramePosition
    let fileDuration: Double

    init(url: URL, startSeconds: Double = 0, durationSeconds: Double? = nil) throws {
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw DecodeError.open(url.lastPathComponent)
        }
        srcFormat = file.processingFormat
        guard srcFormat.sampleRate > 0, file.length > 0 else { throw DecodeError.empty }
        fileDuration = Double(file.length) / srcFormat.sampleRate
        let ch: AVAudioChannelCount = srcFormat.channelCount >= 2 ? 2 : 1
        midFormat = AVAudioFormat(standardFormatWithSampleRate: ArenaAudio.sampleRate, channels: ch)!
        if srcFormat.sampleRate == ArenaAudio.sampleRate && srcFormat.channelCount == ch {
            converter = nil
        } else {
            guard let c = AVAudioConverter(from: srcFormat, to: midFormat) else {
                throw DecodeError.convert("\(srcFormat)")
            }
            if srcFormat.channelCount > 2 { c.downmix = true }
            c.sampleRateConverterQuality = AVAudioQuality.high.rawValue
            converter = c
        }
        let startFrame = AVAudioFramePosition((max(0, startSeconds) * srcFormat.sampleRate).rounded())
        file.framePosition = min(startFrame, file.length)
        if let d = durationSeconds {
            remaining = max(0, AVAudioFramePosition((d * ArenaAudio.sampleRate).rounded()))
        } else {
            remaining = .max
        }
    }

    /// Zwraca nil na końcu danych.
    func read(maxFrames: AVAudioFrameCount) throws -> AVAudioPCMBuffer? {
        if remaining <= 0 { return nil }
        let want = AVAudioFrameCount(min(AVAudioFramePosition(maxFrames), remaining))
        guard let mid = AVAudioPCMBuffer(pcmFormat: midFormat, frameCapacity: want) else {
            throw DecodeError.convert("alokacja")
        }
        if let conv = converter {
            if convEnded { return nil }
            var err: NSError?
            let status = conv.convert(to: mid, error: &err) { [self] packets, outStatus in
                if srcEOF || file.framePosition >= file.length {
                    srcEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                let n = max(AVAudioFrameCount(1), packets)
                guard let src = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: n) else {
                    srcEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                do { try file.read(into: src, frameCount: n) } catch { srcEOF = true }
                if src.frameLength == 0 {
                    srcEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                outStatus.pointee = .haveData
                return src
            }
            if status == .error { throw DecodeError.convert(err?.localizedDescription ?? "?") }
            if status == .endOfStream { convEnded = true }
        } else {
            if file.framePosition >= file.length { return nil }
            do { try file.read(into: mid, frameCount: want) } catch {
                if mid.frameLength == 0 { throw DecodeError.convert(error.localizedDescription) }
            }
        }
        if mid.frameLength == 0 { return nil }
        if remaining != .max { remaining -= AVAudioFramePosition(mid.frameLength) }
        return Self.toStereo(mid)
    }

    static func toStereo(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        if b.format.channelCount == 2 { return b }
        let out = AVAudioPCMBuffer(pcmFormat: ArenaAudio.format, frameCapacity: b.frameLength)!
        out.frameLength = b.frameLength
        let n = Int(b.frameLength)
        let src = b.floatChannelData![0]
        out.floatChannelData![0].update(from: src, count: n)
        out.floatChannelData![1].update(from: src, count: n)
        return out
    }
}

/// Dźwięk przygotowany do natychmiastowego odtworzenia.
/// `head` to zdekodowany bufor w RAM: cały fragment (krótkie utwory) albo bufor startowy (długie).
public final class PreparedAudio: @unchecked Sendable {
    public let key: String
    public let url: URL
    public let head: AVAudioPCMBuffer
    public let isStreamed: Bool
    public let regionStart: Double
    public let regionDuration: Double
    public let fileDuration: Double
    public let peaks: [Float]
    /// Liczba ramek ciszy na początku bufora (do korekty pomiaru opóźnienia).
    public let leadingSilenceFrames: Int
    public var bytes: Int { Int(head.frameCapacity) * Int(head.format.channelCount) * 4 }

    public init(key: String, url: URL, head: AVAudioPCMBuffer, isStreamed: Bool, regionStart: Double,
                regionDuration: Double, fileDuration: Double, peaks: [Float]) {
        self.key = key
        self.url = url
        self.head = head
        self.isStreamed = isStreamed
        self.regionStart = regionStart
        self.regionDuration = regionDuration
        self.fileDuration = fileDuration
        self.peaks = peaks
        self.leadingSilenceFrames = Preparer.leadingSilence(head)
    }

    /// Bufor wygenerowany w pamięci (testy, sygnał testowy).
    public static func fromBuffer(_ b: AVAudioPCMBuffer, key: String = "mem") -> PreparedAudio {
        let d = Double(b.frameLength) / ArenaAudio.sampleRate
        return PreparedAudio(key: key, url: URL(fileURLWithPath: "/dev/null"), head: b, isStreamed: false,
                             regionStart: 0, regionDuration: d, fileDuration: d,
                             peaks: Preparer.peaks(of: b, bins: 400))
    }
}

public enum Preparer {
    /// Fragmenty krótsze lub równe temu progowi są dekodowane w całości do RAM.
    public static var fullRAMThreshold: Double = 90
    /// Długość bufora startowego dla dłuższych utworów.
    public static var prerollSeconds: Double = 20
    public static let peakBins = 800

    public static func prepare(url: URL, regionStart: Double, regionEnd: Double?, key: String) throws -> PreparedAudio {
        // 1) Przebieg po całym pliku: wykres fali + rzeczywista długość.
        let (peaks, measuredDuration) = try scanPeaks(url: url)
        let fileDur = measuredDuration
        let start = min(max(0, regionStart), max(0, fileDur - 0.05))
        var end = min(regionEnd ?? fileDur, fileDur)
        if end <= start + 0.05 { end = min(fileDur, start + 0.05) }
        let regionDur = end - start
        let streamed = regionDur > fullRAMThreshold
        let headSeconds = streamed ? prerollSeconds : regionDur

        // 2) Dekodowanie bufora do RAM.
        let dec = try ChunkDecoder(url: url, startSeconds: start, durationSeconds: headSeconds)
        let capacity = AVAudioFrameCount((headSeconds * ArenaAudio.sampleRate).rounded(.up)) + 8192
        guard let head = AVAudioPCMBuffer(pcmFormat: ArenaAudio.format, frameCapacity: capacity) else {
            throw DecodeError.convert("alokacja \(capacity)")
        }
        head.frameLength = 0
        while let chunk = try dec.read(maxFrames: 65_536) {
            append(chunk, to: head)
            if head.frameLength >= head.frameCapacity { break }
        }
        guard head.frameLength > 0 else { throw DecodeError.empty }

        // Łagodne krawędzie fragmentu (bez trzasków).
        if start > 0.001 { fade(head, fromFrame: 0, frames: 144, fadeIn: true) }
        let actualRegion = streamed ? regionDur : Double(head.frameLength) / ArenaAudio.sampleRate
        if !streamed && end < fileDur - 0.01 {
            let n = min(Int(head.frameLength), 240)
            fade(head, fromFrame: Int(head.frameLength) - n, frames: n, fadeIn: false)
        }
        return PreparedAudio(key: key, url: url, head: head, isStreamed: streamed, regionStart: start,
                             regionDuration: actualRegion, fileDuration: fileDur, peaks: peaks)
    }

    static func scanPeaks(url: URL) throws -> ([Float], Double) {
        let dec = try ChunkDecoder(url: url)
        let estFrames = max(1, Int(dec.fileDuration * ArenaAudio.sampleRate))
        let binSize = max(1, estFrames / peakBins)
        var bins = [Float](repeating: 0, count: peakBins)
        var pos = 0
        while let chunk = try dec.read(maxFrames: 65_536) {
            let n = Int(chunk.frameLength)
            let l = chunk.floatChannelData![0]
            let r = chunk.floatChannelData![1]
            bins.withUnsafeMutableBufferPointer { bp in
                for i in 0..<n {
                    let k = min(peakBins - 1, (pos + i) / binSize)
                    let v = max(abs(l[i]), abs(r[i]))
                    if v > bp[k] { bp[k] = v }
                }
            }
            pos += n
        }
        guard pos > 0 else { throw DecodeError.empty }
        let dur = Double(pos) / ArenaAudio.sampleRate
        // Jeżeli plik był krótszy niż szacowano, rozciągnij wykres na całą szerokość.
        let usedBins = min(peakBins, max(1, (pos + binSize - 1) / binSize))
        if usedBins < peakBins {
            var out = [Float](repeating: 0, count: peakBins)
            for k in 0..<peakBins { out[k] = bins[min(usedBins - 1, k * usedBins / peakBins)] }
            bins = out
        }
        return (bins, dur)
    }

    static func append(_ src: AVAudioPCMBuffer, to dst: AVAudioPCMBuffer) {
        let room = Int(dst.frameCapacity - dst.frameLength)
        let n = min(room, Int(src.frameLength))
        guard n > 0 else { return }
        let off = Int(dst.frameLength)
        for c in 0..<2 {
            (dst.floatChannelData![c] + off).update(from: src.floatChannelData![c], count: n)
        }
        dst.frameLength += AVAudioFrameCount(n)
    }

    static func fade(_ b: AVAudioPCMBuffer, fromFrame: Int, frames: Int, fadeIn: Bool) {
        guard frames > 1, fromFrame >= 0, fromFrame + frames <= Int(b.frameLength) else { return }
        for c in 0..<Int(b.format.channelCount) {
            let p = b.floatChannelData![c] + fromFrame
            for i in 0..<frames {
                let g = Float(i) / Float(frames - 1)
                p[i] *= fadeIn ? g : (1 - g)
            }
        }
    }

    public static func leadingSilence(_ b: AVAudioPCMBuffer, threshold: Float = 1e-6) -> Int {
        let n = Int(b.frameLength)
        let chs = Int(b.format.channelCount)
        for i in 0..<n {
            for c in 0..<chs where abs(b.floatChannelData![c][i]) > threshold { return i }
        }
        return n
    }

    public static func peaks(of b: AVAudioPCMBuffer, bins: Int) -> [Float] {
        let n = Int(b.frameLength)
        guard n > 0 else { return [Float](repeating: 0, count: bins) }
        var out = [Float](repeating: 0, count: bins)
        let size = max(1, n / bins)
        for i in 0..<n {
            let k = min(bins - 1, i / size)
            let v = max(abs(b.floatChannelData![0][i]), abs(b.floatChannelData![1][i]))
            if v > out[k] { out[k] = v }
        }
        return out
    }

    /// Sygnał testowy wyjścia: 0,5 s lewy, 0,5 s prawy, 0,5 s oba kanały (1 kHz, -12 dBFS).
    public static func testTone() -> AVAudioPCMBuffer {
        let sr = ArenaAudio.sampleRate
        let seg = Int(sr * 0.5)
        let n = seg * 3
        let b = AVAudioPCMBuffer(pcmFormat: ArenaAudio.format, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        let amp: Float = 0.25
        let ramp = Int(sr * 0.01)
        for i in 0..<n {
            let s = amp * sin(Float(2 * Double.pi * 1000 * Double(i) / sr))
            let k = i % seg
            let env = Float(min(1, Double(min(k, seg - 1 - k)) / Double(ramp)))
            let part = i / seg
            b.floatChannelData![0][i] = (part == 0 || part == 2) ? s * env : 0
            b.floatChannelData![1][i] = (part == 1 || part == 2) ? s * env : 0
        }
        return b
    }

    /// Krótki klik do pomiaru opóźnienia.
    public static func click(seconds: Double = 0.05, amplitude: Float = 0.5) -> AVAudioPCMBuffer {
        let n = Int(ArenaAudio.sampleRate * seconds)
        let b = AVAudioPCMBuffer(pcmFormat: ArenaAudio.format, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        for i in 0..<n {
            let s = amplitude * (0.6 + 0.4 * sin(Float(2 * Double.pi * 2000 * Double(i) / ArenaAudio.sampleRate)))
            b.floatChannelData![0][i] = s
            b.floatChannelData![1][i] = s
        }
        return b
    }
}
