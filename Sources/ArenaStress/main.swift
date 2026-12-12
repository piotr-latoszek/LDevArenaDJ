import AVFoundation
import AppKit
import ArenaCore

// Automatyczny test obciążeniowy LDev Arena DJ.
// Działa na prawdziwym silniku audio i bieżącym wyjściu, z głośnością główną -80 dB (praktycznie niesłyszalne).

setvbuf(stdout, nil, _IOLBF, 0)
var report: [String] = []
var failures: [String] = []
func log(_ s: String) { print(s); report.append(s) }
func warn(_ cond: Bool, _ what: String, _ why: String) {
    if cond { log("  ✅ \(what)") } else { log("  ⚠️ \(what) — \(why)") }
}
func check(_ cond: Bool, _ what: String) {
    if cond { log("  ✅ \(what)") } else { log("  ❌ \(what)"); failures.append(what) }
}
func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
@discardableResult
func waitFor(_ timeout: Double, step: Double = 0.001, _ cond: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if cond() { return true }
        RunLoop.main.run(until: Date().addingTimeInterval(step))
    }
    return cond()
}
func fmt(_ v: Double) -> String { String(format: "%.2f", v) }

let args = CommandLine.arguments
if let target = args.first(where: { $0.hasPrefix("--setup-project=") })?.dropFirst(16) {
    // Import muzyki do projektu bez UI: --pad=ścieżka::Nazwa (kolejno pady 1–12), --playlist=ścieżka::Nazwa
    let dir = URL(fileURLWithPath: String(target), isDirectory: true)
    let pc = AppController(projectURL: dir, startEngine: false)
    pc.isLocked = false
    func parse(_ a: String, _ prefix: String) -> (URL, String) {
        let parts = String(a.dropFirst(prefix.count)).components(separatedBy: "::")
        let u = URL(fileURLWithPath: parts[0])
        return (u, parts.count > 1 ? parts[1] : u.deletingPathExtension().lastPathComponent)
    }
    for (i, a) in args.filter({ $0.hasPrefix("--pad=") }).enumerated() where i < Project.padCount {
        let (u, name) = parse(a, "--pad=")
        pc.assignFiles([u], toPad: i)
        pc.project.pads[i]?.name = name
    }
    if let n = args.first(where: { $0.hasPrefix("--playlist-name=") })?.dropFirst(16) {
        pc.project.playlists[0].name = String(n)
    }
    let pid = pc.project.playlists[0].id
    for a in args.filter({ $0.hasPrefix("--playlist=") }) {
        let (u, name) = parse(a, "--playlist=")
        pc.addFilesToPlaylist([u], playlistID: pid)
        let last = pc.project.playlists[0].tracks.count - 1
        if last >= 0 { pc.project.playlists[0].tracks[last].name = name }
    }
    pc.syncPreparation()
    let ok = pc.waitUntilReady(timeout: 600)
    pc.isLocked = true
    pc.saveNow()
    print("projekt: \(dir.path)")
    print("pady: \(pc.project.pads.compactMap { $0?.name })")
    print("playlista: \(pc.project.playlists[0].tracks.count) utworów, gotowe bufory \(pc.readyCount)/\(pc.totalCount), błędy \(pc.failedCount), RAM buforów \(pc.bufferBytes / 1_048_576) MB, ok=\(ok)")
    for t in pc.project.allTracks { if case .failed(let m) = pc.loadStates[t.id] { print("BŁĄD: \(t.name): \(m)") } }
    exit(pc.failedCount == 0 && ok ? 0 : 1)
}
if let demo = args.first(where: { $0.hasPrefix("--make-demo=") })?.dropFirst(12) {
    // Projekt demonstracyjny do sprawdzenia UI (tony syntetyczne).
    let dir = URL(fileURLWithPath: String(demo))
    try? FileManager.default.removeItem(at: dir)
    let srcDir = dir.deletingLastPathComponent().appendingPathComponent("demo-src")
    try? FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
    let names = ["Gwizdek", "Punkt dla nas", "As serwisowy", "Blok!", "Czas dla trenera", "Challenge",
                 "Koniec seta", "Wejście drużyny", "Kibice — doping", "Hymn klubu", "Przerwa techniczna", "Fanfary"]
    var urls: [URL] = []
    for (i, n) in names.enumerated() {
        let secs = [1.5, 3, 4, 2.5, 8, 5, 6, 20, 12, 95, 30, 7][i]
        let u = srcDir.appendingPathComponent("\(n).wav")
        let f = try! AVAudioFile(forWriting: u, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100,
                                 AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16], commonFormat: .pcmFormatFloat32, interleaved: false)
        let total = Int(secs * 44_100)
        let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(total))!
        b.frameLength = AVAudioFrameCount(total)
        for k in 0..<total {
            let t = Double(k) / 44_100
            let env = min(1, t * 20) * (0.55 + 0.45 * sin(2 * .pi * 0.7 * t + Double(i))) * min(1, (secs - t) * 4)
            let v = Float(0.35 * env * sin(2 * .pi * (220 + Double(i) * 40) * t))
            b.floatChannelData![0][k] = v
            b.floatChannelData![1][k] = v
        }
        try! f.write(from: b)
        urls.append(u)
    }
    let dc = AppController(projectURL: dir, startEngine: false)
    dc.isLocked = false
    dc.assignFiles(urls, toPad: 0)
    for i in 0..<12 { dc.project.pads[i]?.colorIndex = i }
    dc.project.pads[3]?.volume = 0.8
    dc.addFilesToPlaylist([urls[7], urls[8], urls[9], urls[10]])
    dc.project.playlists[0].name = "Przerwa między setami"
    dc.saveNow()
    print("demo: \(dir.path)")
    exit(0)
}
let triggerCount = Int(args.first { $0.hasPrefix("--n=") }?.dropFirst(4) ?? "") ?? 1000
let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("arena-stress-\(getpid())")
try? FileManager.default.removeItem(at: root)
try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
let src = root.appendingPathComponent("src")
try! FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)

// MARK: - Pliki testowe (różne formaty, częstotliwości, liczby kanałów)

func writeTest(_ name: String, seconds: Double, rate: Double, channels: AVAudioChannelCount,
               settings extra: [String: Any], freq: Double) -> URL {
    let url = src.appendingPathComponent(name)
    var settings: [String: Any] = [AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]
    settings.merge(extra) { $1 }
    let file = try! AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    let fmt = file.processingFormat
    let total = Int(seconds * rate)
    var written = 0
    while written < total {
        let n = min(32_768, total - written)
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        for c in 0..<Int(channels) {
            for i in 0..<n {
                let t = Double(written + i) / rate
                b.floatChannelData![c][i] = Float(0.3 + 0.05 * sin(2 * .pi * freq * t))
            }
        }
        try! file.write(from: b)
        written += n
    }
    return url
}

let wav: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                          AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
let aiff: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 24,
                           AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: true]
let aac: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVEncoderBitRateKey: 128_000]

log("# LDev Arena DJ — raport testu automatycznego")
log("Data: \(Date())")
log("")
log("## Przygotowanie plików testowych")
var files: [URL] = []
files.append(writeTest("01 gwizdek.wav", seconds: 0.6, rate: 48_000, channels: 2, settings: wav, freq: 440))
files.append(writeTest("02 punkt.wav", seconds: 2.5, rate: 44_100, channels: 1, settings: wav, freq: 523))
files.append(writeTest("03 as.aiff", seconds: 4, rate: 44_100, channels: 2, settings: aiff, freq: 587))
files.append(writeTest("04 blok.m4a", seconds: 5, rate: 44_100, channels: 2, settings: aac, freq: 659))
files.append(writeTest("05 czas.wav", seconds: 8, rate: 96_000, channels: 2, settings: wav, freq: 698))
files.append(writeTest("06 challenge.wav", seconds: 1.2, rate: 22_050, channels: 1, settings: wav, freq: 784))
files.append(writeTest("07 set.m4a", seconds: 12, rate: 48_000, channels: 2, settings: aac, freq: 880))
files.append(writeTest("08 mecz.wav", seconds: 30, rate: 48_000, channels: 2, settings: wav, freq: 988))
files.append(writeTest("09 kibice.aiff", seconds: 3, rate: 48_000, channels: 1, settings: aiff, freq: 330))
files.append(writeTest("10 dlugi.wav", seconds: 150, rate: 44_100, channels: 2, settings: wav, freq: 220))
files.append(writeTest("11 dlugi2.m4a", seconds: 120, rate: 44_100, channels: 2, settings: aac, freq: 247))
// prawdziwy plik MP3 z dysku użytkownika (tylko odczyt, kopiowany do katalogu testu), jeżeli jest dostępny lokalnie
let dl = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Downloads")
let mp3Candidates = ((try? FileManager.default.contentsOfDirectory(at: dl, includingPropertiesForKeys: nil)) ?? [])
    .filter { $0.pathExtension.lowercased() == "mp3" }
if let mp3 = mp3Candidates.first(where: { (try? AVAudioFile(forReading: $0)) != nil }) {
    files.append(mp3)
    log("  prawdziwy MP3 z dysku (nazwa pominięta w raporcie)")
} else {
    files.append(writeTest("12 zapas.wav", seconds: 2, rate: 48_000, channels: 2, settings: wav, freq: 1047))
    log("  (brak lokalnego MP3 — użyto WAV)")
}
log("  \(files.count) plików (WAV 16 bit, AIFF 24 bit, AAC/M4A, MP3; 22,05–96 kHz; mono/stereo; 0,6 s – 150 s)")

// MARK: - Projekt

let projURL = root.appendingPathComponent("Test.ldarena")
// --device=fragment nazwy: test na innym wyjściu (np. wirtualnym), żeby nie przeszkadzać grającej aplikacji
UserDefaults.standard.removeObject(forKey: "outputDeviceUID")
if let d = args.first(where: { $0.hasPrefix("--device=") })?.dropFirst(9) {
    if let dev = CoreAudioUtil.outputDevices().first(where: { $0.name.localizedCaseInsensitiveContains(String(d)) }) {
        UserDefaults.standard.set(dev.uid, forKey: "outputDeviceUID")
        log("Wyjście testu: \(dev.name)")
    } else {
        log("Brak wyjścia „\(d)” — test przerwany, żeby nie grać na domyślnym")
        exit(2)
    }
}
defer { UserDefaults.standard.removeObject(forKey: "outputDeviceUID") }
let c = AppController(projectURL: projURL, startEngine: true)
c.isLocked = false
if let b = args.first(where: { $0.hasPrefix("--buffer=") }), let n = UInt32(b.dropFirst(9)) { c.setIOBuffer(n) }
c.assignFiles(files, toPad: 0)
if c.project.pads[11]?.name != "12 zapas" { c.project.pads[11]?.name = "12 prawdziwy MP3" }
c.addFilesToPlaylist([files[0], files[1], files[5]])
c.addFilesToPlaylist([files[9]])
var s = c.project.settings
s.masterVolume = 0.0001  // -80 dB
s.fadeOutSeconds = 0.5
c.project.settings = s
c.syncPreparation()
let tPrep = Date()
let ready = c.waitUntilReady(timeout: 120)
log("")
log("## Bufory")
check(ready && c.allReady, "Wszystkie \(c.totalCount) utworów zdekodowane do RAM (\(c.readyCount)/\(c.totalCount)) w \(fmt(Date().timeIntervalSince(tPrep))) s")
c.updateMemory()
log("  Bufory: \(c.bufferBytes / 1_048_576) MB, proces: \(c.processBytes / 1_048_576) MB")
for (i, t) in c.project.pads.enumerated() {
    guard let t, let p = c.preparedAudio(for: t.id) else { continue }
    log("  pad \(i + 1): \(t.name) — \(fmt(p.regionDuration)) s, \(p.isStreamed ? "bufor startowy \(fmt(Double(p.head.frameLength) / 48000)) s + streaming" : "całość w RAM"), \(p.bytes / 1024) KB")
}
check(c.preparedAudio(for: c.project.pads[9]!.id)?.isStreamed == true, "Długi utwór (150 s) ma bufor startowy + streaming")
check(c.preparedAudio(for: c.project.pads[0]!.id)?.isStreamed == false, "Krótki dżingiel w całości w RAM")

let info = c.engine.outputInfo
log("")
log("## Wyjście audio")
log("  Urządzenie: \(c.engine.currentDeviceName), \(Int(info.sampleRate)) Hz, bufor IO \(info.bufferFrames) ramek (\(fmt(Double(info.bufferFrames) / info.sampleRate * 1000)) ms)")
log("  Deklarowana latencja urządzenia: \(fmt(info.latencyMs)) ms, safety offset: \(fmt(info.safetyMs)) ms")
check(c.engine.isRunning, "Silnik audio działa")
pump(0.3)
check(c.engine.tap.renders > 10, "Render notify aktywny (\(c.engine.tap.renders) cykli)")

// MARK: - A: 1000 kolejnych wywołań z pomiarem opóźnienia

log("")
log("## A. \(triggerCount) kolejnych wywołań odtwarzania — pomiar opóźnienia")
var lat: [Double] = []
var cbLat: [Double] = []
var perPad: [Int: [Double]] = [:]
var callUs: [Double] = []
var missed = 0
let tap = c.engine.tap
for i in 0..<triggerCount {
    c.stopAll()
    waitFor(0.5) { HostClock.nowNanos() > tap.lastSoundNanos &+ 15_000_000 }
    let pad = i % 12
    guard let p = c.preparedAudio(for: c.project.pads[pad]!.id) else { missed += 1; continue }
    tap.arm()
    let t0 = HostClock.nowNanos()
    c.triggerPad(pad)
    let t1 = HostClock.nowNanos()
    callUs.append(Double(t1 - t0) / 1000)
    let gain = Float(c.project.settings.masterVolume) * Float(c.project.pads[pad]!.volume)
    let leadFrames = Preparer.leadingSilence(p.head, threshold: 1e-7 / gain)
    let lead = UInt64(Double(leadFrames) / 48_000 * 1e9)
    if waitFor(0.5 + Double(lead) / 1e9, { tap.detectedNanos != 0 }) {
        let d = tap.detectedNanos
        lat.append((Double(d) - Double(t0) - Double(lead)) / 1e6)
        cbLat.append((Double(tap.detectedCallbackNanos) - Double(t0) - Double(lead)) / 1e6)
        perPad[pad, default: []].append(lat.last!)
    } else {
        missed += 1
    }
}
c.stopAll()
if let st = LatencyStats(lat) {
    log("  Wywołanie → pierwsza próbka w buforze wyjściowym urządzenia (n=\(st.count)):")
    log("    min \(fmt(st.min)) ms · mediana \(fmt(st.median)) ms · p95 \(fmt(st.p95)) ms · maks. \(fmt(st.max)) ms")
    let hw = info.latencyMs
    log("    + deklarowana latencja sprzętowa \(fmt(hw)) ms ⇒ szac. do głośnika: mediana \(fmt(st.median + hw)) ms, maks. \(fmt(st.max + hw)) ms")
    check(st.max < 20, "Maksymalne opóźnienie programowe < 20 ms")
    warn(st.max + hw < 20, "Maksymalne opóźnienie z deklarowaną latencją sprzętu < 20 ms",
         "urządzenie „\(c.engine.currentDeviceName)” samo deklaruje \(fmt(hw)) ms latencji")
}
for k in perPad.keys.sorted() {
    if let st = LatencyStats(perPad[k]!) {
        log("    pad \(k + 1) (\(c.project.pads[k]!.name)): mediana \(fmt(st.median)) ms, maks. \(fmt(st.max)) ms")
    }
}
if let cb = LatencyStats(cbLat) {
    log("  Diagnostyka — wywołanie → callback renderu z dźwiękiem: mediana \(fmt(cb.median)) ms, maks. \(fmt(cb.max)) ms")
}
if let cs = LatencyStats(callUs) {
    log("  Czas samego wywołania triggerPad (wątek główny): mediana \(fmt(cs.median)) µs, maks. \(fmt(cs.max)) µs")
}
check(missed == 0, "Brak pominiętych wyzwoleń (pominięte: \(missed))")
check(lat.count == triggerCount, "Zmierzono \(lat.count)/\(triggerCount) wyzwoleń")

// MARK: - B: szybkie przełączanie

log("")
log("## B. Szybkie przełączanie — 2000 wyzwoleń co 2–25 ms + losowe pauza/fade/przyciszenie")
let memBefore = AppController.footprint()
var maxPlaying = 0, maxFading = 0, maxPaused = 0, violations = 0
for i in 0..<2000 {
    let r = Int.random(in: 0..<100)
    switch r {
    case 0..<80: c.triggerPad(Int.random(in: 0..<12))
    case 80..<88: c.playlistNext()
    case 88..<92: c.togglePause()
    case 92..<95: c.fadeOut()
    case 95..<98: c.toggleDuck()
    default: c.stopAll()
    }
    let vc = c.engine.voiceCounts()
    maxPlaying = max(maxPlaying, vc.playing)
    maxFading = max(maxFading, vc.fading)
    maxPaused = max(maxPaused, vc.paused)
    if vc.playing > 1 || vc.paused > 1 { violations += 1 }  // słyszalny najwyżej 1; zaparkowany w pauzie najwyżej 1
    pump(Double.random(in: 0.002...0.025))
    if i == 999 { log("  … 1000 wyzwoleń") }
}
c.setDuck(false)
c.stopAll()
let stopAt = HostClock.nowNanos()
pump(0.1)
let lastSound = tap.lastSoundNanos
check(violations == 0, "Nigdy więcej niż 1 słyszalny dźwięk i 1 zaparkowany w pauzie (naruszenia: \(violations))")
log("  Maks. jednocześnie: grające \(maxPlaying), wygaszane (40 ms) \(maxFading), pauza \(maxPaused)")
check(maxFading <= 4 && maxPlaying <= 1, "Wygaszane ogony (40 ms) ograniczone pulą 4 głosów (maks. \(maxFading))")
check(lastSound < stopAt &+ 20_000_000, "Po STOP cisza w ciągu \(fmt(max(0, (Double(lastSound) - Double(stopAt)) / 1e6))) ms")
let vcEnd = c.engine.voiceCounts()
check(vcEnd.playing == 0 && vcEnd.fading == 0 && vcEnd.paused == 0, "Po STOP wszystkie głosy wolne")
pump(0.5)
let memAfter = AppController.footprint()
let growth = (Double(memAfter) - Double(memBefore)) / 1_048_576
log("  Pamięć procesu przed: \(memBefore / 1_048_576) MB, po: \(memAfter / 1_048_576) MB (zmiana \(fmt(growth)) MB)")
check(growth < 30, "Brak niekontrolowanego wzrostu pamięci (< 30 MB po 2000 wyzwoleniach ze streamingiem)")

let mem2Before = AppController.footprint()
for _ in 0..<1000 { c.triggerPad(Int.random(in: 0..<12)); pump(0.003) }
c.stopAll(); pump(0.5)
let mem2After = AppController.footprint()
let growth2 = (Double(mem2After) - Double(mem2Before)) / 1_048_576
log("  Kolejne 1000 wyzwoleń: zmiana pamięci \(fmt(growth2)) MB")
check(growth2 < 10, "Pamięć stabilna przy kolejnych seriach")

// MARK: - C: ciągłość streamingu

log("")
log("## C. Streaming długiego utworu — ciągłość i koniec")
Preparer.fullRAMThreshold = 5
Preparer.prerollSeconds = 2
c.engine.streamChunkSeconds = 1
let streamed = try! Preparer.prepare(url: files[7], regionStart: 3, regionEnd: 15, key: "stream-test")
Preparer.fullRAMThreshold = 90
Preparer.prerollSeconds = 20
check(streamed.isStreamed, "Fragment 12 s z bufora 2 s + streaming po 1 s")
var finished = false
var finishedTok: UInt64 = 0
let savedFinish = c.engine.onFinished
c.engine.onFinished = { t in finished = true; finishedTok = t }
c.stopAll()
waitFor(0.5) { HostClock.nowNanos() > tap.lastSoundNanos &+ 15_000_000 }
tap.resetSoundFrames()
let sStart = Date()
let stok = c.engine.play(streamed, volume: 1)
waitFor(20, step: 0.01) { finished }
let sDur = Date().timeIntervalSince(sStart)
let rate = c.engine.outputSampleRate
let frames = Double(tap.framesWithSound)
let expected = 12 * rate
check(finished && finishedTok == stok, "Zdarzenie końca utworu dotarło")
check(abs(sDur - 12) < 0.25, "Czas odtwarzania \(fmt(sDur)) s (oczekiwane 12 s)")
check(abs(frames - expected) < rate * 0.02, "Ciągłość: \(Int(frames)) ramek z dźwiękiem z \(Int(expected)) (bez dziur)")
c.engine.streamChunkSeconds = 4
c.engine.onFinished = savedFinish

// MARK: - D: skróty klawiaturowe

log("")
log("## D. Skróty klawiaturowe i awaryjny STOP")
func key(_ code: UInt16, repeat r: Bool = false, mods: NSEvent.ModifierFlags = [], t: TimeInterval? = nil) -> Bool {
    c.handleKeyDown(keyCode: code, isRepeat: r, modifiers: mods, timestamp: t ?? ProcessInfo.processInfo.systemUptime)
}
func playingKey() -> String? { c.engine.nowPlaying()?.prepared.key }
var padOK = 0
for (i, code) in KeyMap.padKeyCodes.enumerated() {
    _ = key(code)
    if playingKey() == c.preparedAudio(for: c.project.pads[i]!.id)?.key { padOK += 1 }
    pump(0.01)
}
check(padOK == 12, "Klawisze Q W E R / A S D F / Z X C V uruchamiają pady 1–12 (\(padOK)/12)")
padOK = 0
for (i, code) in KeyMap.numberKeyCodes.enumerated() {
    _ = key(code)
    if playingKey() == c.preparedAudio(for: c.project.pads[i]!.id)?.key { padOK += 1 }
    pump(0.01)
}
check(padOK == 12, "Klawisze 1…0 - = uruchamiają pady 1–12 (\(padOK)/12)")
_ = key(KeyMap.padKeyCodes[7])
let tokBefore = c.engine.nowPlaying()?.token
_ = key(KeyMap.padKeyCodes[7], repeat: true)
check(c.engine.nowPlaying()?.token == tokBefore, "Autopowtarzanie klawisza ignorowane")
check(!key(KeyMap.padKeyCodes[0], mods: .command), "⌘+klawisz nie wyzwala padu (przekazany do menu)")
for (name, code) in [("Spacja", KeyMap.space), ("Esc", KeyMap.escape)] {
    _ = key(KeyMap.padKeyCodes[7])
    pump(0.05)
    let t0 = HostClock.nowNanos()
    _ = key(code)
    let vc = c.engine.voiceCounts()
    pump(0.05)
    check(vc.playing == 0 && vc.fading == 0 && vc.paused == 0 && c.engine.nowPlaying() == nil,
          "\(name) = STOP: wszystkie głosy zatrzymane natychmiast")
    check(tap.lastSoundNanos < t0 &+ 15_000_000, "\(name): cisza na wyjściu po \(fmt(max(0, (Double(tap.lastSoundNanos) - Double(t0)) / 1e6))) ms")
}
_ = key(KeyMap.padKeyCodes[7]); pump(0.05); _ = key(KeyMap.keyG); _ = key(KeyMap.space)
check(c.engine.voiceCounts().paused == 0 && c.engine.nowPlaying() == nil, "STOP działa także w pauzie")
_ = key(KeyMap.padKeyCodes[7]); pump(0.05); _ = key(KeyMap.keyT); _ = key(KeyMap.escape)
check(c.engine.voiceCounts().fading == 0, "STOP przerywa trwający fade-out")
_ = key(KeyMap.padKeyCodes[9]); pump(0.1); _ = key(KeyMap.keyT); pump(0.1)
_ = key(KeyMap.padKeyCodes[7]); pump(0.1)
let vcx = c.engine.voiceCounts()
check(vcx.playing == 1 && vcx.paused == 1 && vcx.fading == 0, "Pad w trakcie fade-outu: wyciszany utwór od razu czeka w pauzie, gra tylko pad")
_ = key(KeyMap.keyT); pump(0.05); _ = key(KeyMap.padKeyCodes[3]); _ = key(KeyMap.keyT); pump(0.02); _ = key(KeyMap.keyG); pump(0.1)
check(c.engine.voiceCounts().playing <= 1, "G w trakcie fade-outu przy grającym padzie: słychać jeden utwór")
c.stopAll()
_ = key(KeyMap.padKeyCodes[9]); pump(0.1)
_ = key(KeyMap.keyG)
let e1 = c.engine.nowPlaying()?.elapsed ?? -1
pump(0.3)
let e2 = c.engine.nowPlaying()?.elapsed ?? -2
check(c.engine.nowPlaying()?.isPaused == true && abs(e2 - e1) < 0.001, "G = pauza (czas stoi)")
_ = key(KeyMap.keyG)
pump(0.2)
check(c.engine.nowPlaying()?.isPaused == false && (c.engine.nowPlaying()?.elapsed ?? 0) > e2 + 0.1, "G ponownie = wznowienie")
_ = key(KeyMap.keyT)
check(c.engine.voiceCounts().fading == 1, "T = fade-out rozpoczęty")
waitFor(1.5, step: 0.01) { c.engine.nowPlaying()?.isPaused == true }
let parkedAt = c.engine.nowPlaying()?.elapsed ?? -1
let parkedTok = c.engine.nowPlaying()?.token
check(c.engine.nowPlaying()?.isPaused == true && c.engine.voiceCounts().fading == 0,
      "Fade-out (0,5 s) kończy się pauzą, utwór nie znika")
pump(0.2)
check(abs((c.engine.nowPlaying()?.elapsed ?? 0) - parkedAt) < 0.001, "Po fade-oucie czas utworu stoi")
let silentAfterFade = tap.lastSoundNanos < HostClock.nowNanos() &- 100_000_000
check(silentAfterFade, "Po fade-oucie cisza na wyjściu")
_ = key(KeyMap.padKeyCodes[0])   // krótki dżingiel na zaparkowanym utworze
pump(0.05)
check(c.engine.parkedToken() == parkedTok && c.engine.voiceCounts().playing == 1, "Pad gra, a wyciszony utwór czeka w pauzie")
for i in 1...8 { _ = key(KeyMap.padKeyCodes[i % 8]); pump(0.01) }
check(c.engine.parkedToken() == parkedTok, "Seria padów nie kasuje utworu czekającego w pauzie")
_ = key(KeyMap.keyG)
pump(0.3)
let resumed = c.engine.nowPlaying()
check(resumed?.token == parkedTok && resumed?.isPaused == false && c.engine.parkedToken() == nil,
      "G wznawia wyciszony utwór (pady w tym czasie wygaszone)")
check((resumed?.elapsed ?? 0) > parkedAt + 0.1 && (resumed?.elapsed ?? 0) < parkedAt + 0.6,
      "Wznowienie od miejsca wyciszenia (\(fmt(parkedAt)) s → \(fmt(resumed?.elapsed ?? 0)) s)")
pump(0.3)
check(c.engine.voiceCounts().playing == 1 && tap.lastSoundNanos > HostClock.nowNanos() &- 50_000_000, "Po wznowieniu słychać utwór (głośność przywrócona)")
_ = key(KeyMap.keyT)
pump(0.1)
_ = key(KeyMap.keyG)
pump(0.3)
check(c.engine.nowPlaying()?.isPaused == false && c.engine.voiceCounts().fading == 0, "G w trakcie fade-outu anuluje wyciszanie")
_ = key(KeyMap.keyT)
waitFor(1.5, step: 0.01) { c.engine.parkedToken() != nil }
_ = key(KeyMap.space)
check(c.engine.parkedToken() == nil && c.engine.nowPlaying() == nil, "STOP kasuje także utwór czekający w pauzie")
let tb = ProcessInfo.processInfo.systemUptime
_ = key(KeyMap.keyB, t: tb)
_ = c.handleKeyUp(keyCode: KeyMap.keyB, timestamp: tb + 0.1)
pump(0.4)
check(c.isDucked && abs(c.engine.isDuckedGain - Float(c.project.settings.duckLevel)) < 0.01, "B krótko = przyciszenie włączone (\(fmt(Double(c.engine.isDuckedGain))))")
_ = key(KeyMap.keyB, t: tb + 1)
_ = c.handleKeyUp(keyCode: KeyMap.keyB, timestamp: tb + 1.1)
pump(0.7)
check(!c.isDucked && abs(c.engine.isDuckedGain - 1) < 0.01, "B ponownie = przyciszenie wyłączone")
_ = key(KeyMap.keyB, t: tb + 2)
pump(0.3)
let duckHeld = c.isDucked
_ = c.handleKeyUp(keyCode: KeyMap.keyB, timestamp: tb + 3.5)
pump(0.7)
check(duckHeld && !c.isDucked && abs(c.engine.isDuckedGain - 1) < 0.01, "B przytrzymane = przyciszenie tylko na czas trzymania")
c.stopAll()
c.selectPlaylist(c.activePlaylist!.id)
_ = key(KeyMap.keyN)
let pl = c.activePlaylist!
check(playingKey() == c.preparedAudio(for: pl.tracks[0].id)?.key, "N = start playlisty (utwór 1)")
_ = key(KeyMap.keyN)
check(playingKey() == c.preparedAudio(for: pl.tracks[1].id)?.key, "N ponownie = następny utwór (2)")
c.stopAll()

// MARK: - E: playlista z automatycznym odtwarzaniem

log("")
log("## E. Playlista — automatyczne przejście do następnego")
var order: [Int] = []
let obs = c.$playlistIndex.sink { if let i = $0 { order.append(i) } }
c.playPlaylistItem(0)
waitFor(8, step: 0.01) { order.last == 3 }
obs.cancel()
check(Array(order.suffix(4)) == [0, 1, 2, 3], "Kolejność 1 → 2 → 3 → 4 bez interwencji (\(order))")
c.stopAll()
// fade-out utworu playlisty → dżingiel z padu → G: utwór wraca i playlista dalej sama przechodzi dalej
var order2: [Int] = []
let obs2 = c.$playlistIndex.sink { if let i = $0 { order2.append(i) } }
c.playPlaylistItem(1)
pump(0.3)
c.fadeOut()
waitFor(1.5, step: 0.01) { c.engine.parkedToken() != nil }
c.triggerPad(0)
pump(0.9)
c.togglePause()
waitFor(5, step: 0.01) { order2.last == 2 }
obs2.cancel()
check(order2.last == 2, "Playlista: T → pad → G wznawia utwór, a po jego końcu gra następny (\(order2))")
c.stopAll()

// MARK: - F: zapis i ponowne otwarcie

log("")
log("## F. Zapis i ponowne otwarcie projektu")
c.project.pads[2]?.name = "Zmieniona nazwa"
c.project.pads[2]?.colorIndex = 7
c.project.pads[2]?.volume = 0.66
c.project.pads[2]?.regionStart = 0.5
c.project.pads[2]?.regionEnd = 3.0
check(c.saveNow(), "Zapis project.json")
let c2 = AppController(projectURL: projURL, startEngine: false)
check(c2.project == c.project, "Wczytany projekt identyczny (pady, playlisty, ustawienia, fragmenty)")
check(c2.waitUntilReady(timeout: 120) && c2.allReady, "Po ponownym otwarciu wszystkie bufory gotowe (\(c2.readyCount)/\(c2.totalCount))")
let r3 = c2.preparedAudio(for: c2.project.pads[2]!.id)
check(abs((r3?.regionDuration ?? 0) - 2.5) < 0.01, "Fragment zachowany (\(fmt(r3?.regionDuration ?? 0)) s z 2,5 s)")
let copyURL = root.appendingPathComponent("Kopia meczu.ldarena")
try! c.saveProjectAs(copyURL)
let audioCount = (try? FileManager.default.contentsOfDirectory(atPath: ProjectStore.audioURL(project: copyURL).path).count) ?? 0
check(audioCount == Set(c.project.allTracks.map(\.fileName)).count, "„Zapisz jako” kopiuje muzykę (\(audioCount) plików)")
check(c.waitUntilReady(timeout: 120) && c.allReady, "Po „Zapisz jako” bufory gotowe z nowej lokalizacji")
let victim = ProjectStore.audioURL(project: copyURL).appendingPathComponent(c.project.pads[4]!.fileName)
c.autosave = false
c2.autosave = false
try? FileManager.default.removeItem(at: victim)
let c3 = AppController(projectURL: copyURL, startEngine: false)
c3.autosave = false
_ = c3.waitUntilReady(timeout: 120)
check(c3.failedCount == 1 && c3.readyCount == c3.totalCount - 1, "Brakujący plik oznaczony jako błąd, pozostałe gotowe (\(c3.readyCount)/\(c3.totalCount))")

// MARK: - H: zestawy padów i pady stałe

log("")
log("## H. Zestawy padów i pady stałe")
do {
    let legacy = #"{"version":1,"pads":[{"id":"7A1C6F4E-1111-4222-8333-944455556666","fileName":"a.wav","name":"Stary","colorIndex":2,"volume":1,"regionStart":0}],"playlists":[],"settings":{"duckLevel":0.25,"fadeOutSeconds":2.5,"masterVolume":1}}"#
    let lp = try? JSONDecoder().decode(Project.self, from: Data(legacy.utf8))
    check(lp?.banks.count == 1 && lp?.pads[0]?.name == "Stary" && lp?.pads.count == 12,
          "Projekt w starym formacie wczytuje się jako „Zestaw 1”")
}
c.isLocked = false
let bank1 = c.project.pads
for i in 0..<3 { c.setPinned(i, true) }
check(c.project.pinnedSlots == [0, 1, 2] && c.project.pads.map { $0?.id } == bank1.map { $0?.id },
      "Przypięcie Q W E nie zmienia widocznych padów")
c.addBank()
check(c.project.banks.count == 2 && c.project.currentBank == 1, "Nowy zestaw dodany i wybrany")
check((0..<3).allSatisfy { c.project.pads[$0]?.id == bank1[$0]?.id } && (3..<12).allSatisfy { c.project.pads[$0] == nil },
      "W nowym zestawie pady stałe są te same, pozostałe 9 puste")
c.assignFiles([files[2]], toPad: 3)
let newID = c.project.pads[3]?.id
check(c.waitUntilReady(timeout: 60) && c.allReady, "Utwór w zestawie 2 zdekodowany do RAM (\(c.readyCount)/\(c.totalCount))")
_ = key(KeyMap.padKeyCodes[3])
check(c.engine.nowPlaying()?.prepared.key == c.preparedAudio(for: newID!)?.key, "Klawisz R gra pad z zestawu 2")
let tokPlaying = c.engine.nowPlaying()?.token
_ = key(KeyMap.arrowLeft)
check(c.project.currentBank == 0, "← przełącza na zestaw 1")
check(c.engine.nowPlaying()?.token == tokPlaying, "Przełączenie zestawu nie przerywa grającego utworu")
_ = key(KeyMap.padKeyCodes[3])
check(c.engine.nowPlaying()?.prepared.key == c.preparedAudio(for: bank1[3]!.id)?.key, "Klawisz R gra pad z zestawu 1")
_ = key(KeyMap.padKeyCodes[0])
let pinKey1 = c.engine.nowPlaying()?.prepared.key
_ = key(KeyMap.arrowRight)
_ = key(KeyMap.padKeyCodes[0])
check(c.project.currentBank == 1 && c.engine.nowPlaying()?.prepared.key == pinKey1, "Pad stały Q gra to samo w obu zestawach")
_ = key(KeyMap.arrowRight)
check(c.project.currentBank == 0, "→ za ostatnim zestawem wraca do pierwszego")
var switches = 0
for k in 0..<200 {
    _ = key(k % 2 == 0 ? KeyMap.arrowRight : KeyMap.arrowLeft)
    _ = key(KeyMap.padKeyCodes[k % 12])
    switches += 1
}
check(c.engine.voiceCounts().playing <= 1, "200× przełączenie zestawu + pad: najwyżej jeden grający głos")
c.stopAll()
check(c.saveNow(), "Zapis projektu z zestawami")
let c4 = AppController(projectURL: c.projectURL, startEngine: false)  // po „Zapisz jako” c pracuje na kopii
c4.autosave = false
check(c4.project.banks == c.project.banks && c4.project.pinnedSlots == [0, 1, 2] && c4.project.pinnedPads == c.project.pinnedPads,
      "Zestawy i pady stałe zachowane po ponownym otwarciu")
c.isLocked = true
let banksBefore = c.project.banks.count
c.addBank(); c.setPinned(5, true)
c.stepBank(1)
check(c.project.banks.count == banksBefore && !c.project.isPinned(5) && c.project.currentBank == 1,
      "Tryb meczu: przełączanie zestawów działa, dodawanie i przypinanie zablokowane")
c.stepBank(1)
c.isLocked = false
c.removeBank(1)
check(c.project.banks.count == 1 && c.project.currentBank == 0 && c.project.pads[3]?.id == bank1[3]?.id, "Usunięcie zestawu 2")
for i in 0..<3 { c.setPinned(i, false) }
check(c.project.pinnedSlots.isEmpty && c.project.pads.map { $0?.id } == bank1.map { $0?.id }, "Odpięcie przywraca pady do zestawu")

// MARK: - G: blokada edycji

log("")
log("## G. Blokada edycji podczas meczu")
c.isLocked = true
let before = c.project
c.assignFiles([files[0]], toPad: 11)
c.clearPad(0)
c.addFilesToPlaylist([files[0]])
var t0 = c.project.pads[1]!; t0.name = "X"; c.updateTrack(t0)
check(c.project == before, "Import, usuwanie i edycja zablokowane")
check(c.triggerPad(0), "Pady działają w trybie meczu")
c.stopAll()

// MARK: - Podsumowanie

c.engine.shutdown()
log("")
log("## Wynik")
if failures.isEmpty {
    log("WSZYSTKIE TESTY ZALICZONE")
} else {
    log("NIEZALICZONE (\(failures.count)):")
    failures.forEach { log("  - \($0)") }
}
if let out = args.first(where: { $0.hasPrefix("--report=") })?.dropFirst(9) {
    try? report.joined(separator: "\n").write(toFile: String(out), atomically: true, encoding: .utf8)
}
try? FileManager.default.removeItem(at: root)
exit(failures.isEmpty ? 0 : 1)
