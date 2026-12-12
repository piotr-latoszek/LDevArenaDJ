import AVFoundation
import AudioToolbox
import CoreAudio
import ArenaObjC

/// Silnik odtwarzania: stale działający AVAudioEngine, pula głosów AVAudioPlayerNode.
/// Zasada wyłączności: nowy dźwięk startuje natychmiast na wolnym głosie, poprzedni jest wyciszany w 40 ms.
/// W momencie wyzwolenia nie ma odczytu pliku ani dekodowania — tylko scheduleBuffer(RAM) + play().
public final class ArenaEngine: @unchecked Sendable {
    public enum VoiceState { case idle, playing, paused, fading, rearming }

    final class Voice {
        let index: Int
        let player = AVAudioPlayerNode()
        var gen: UInt64 = 0
        var state: VoiceState = .idle
        var token: UInt64 = 0
        var prepared: PreparedAudio?
        var baseVolume: Float = 1
        var startNs: UInt64 = 0
        var accumulated: Double = 0
        init(index: Int) { self.index = index }
    }

    struct Ramp {
        enum Target: Equatable { case voice(Int, UInt64), bus }
        let target: Target
        let from: Float
        let to: Float
        let startNs: UInt64
        let durationNs: UInt64
        enum End { case none, stop, pause }
        let end: End
    }

    struct Stream {
        let gen: UInt64
        let decoder: ChunkDecoder
        let trimEnd: Bool
        var queued: Int
        var ended: Bool
    }

    public struct NowPlaying {
        public let token: UInt64
        public let prepared: PreparedAudio
        public let elapsed: Double
        public let isPaused: Bool
        public let isFading: Bool
    }

    public let engine = AVAudioEngine()
    public let tap = RenderTap()
    private let programMixer = AVAudioMixerNode()
    private let testPlayer = AVAudioPlayerNode()
    private let testTone = Preparer.testTone()
    private let silence: AVAudioPCMBuffer = {
        let b = AVAudioPCMBuffer(pcmFormat: ArenaAudio.format, frameCapacity: 64)!
        b.frameLength = 64
        for c in 0..<2 { b.floatChannelData![c].update(repeating: 0, count: 64) }
        return b
    }()
    private var voices: [Voice] = []
    private let lock = NSLock()
    private var ramps: [Ramp] = []
    private var tokenCounter: UInt64 = 0
    private var fadeTimer: DispatchSourceTimer?
    private let fadeQueue = DispatchQueue(label: "arena.fade", qos: .userInteractive)
    private let callbackQueue = DispatchQueue(label: "arena.callback", qos: .userInteractive)
    private let streamQueue = DispatchQueue(label: "arena.stream", qos: .userInitiated)
    private let rearmQueue = DispatchQueue(label: "arena.rearm", qos: .userInteractive)
    private var streams: [Int: Stream] = [:]   // tylko w streamQueue
    private var notifyAU: AudioUnit?
    private var configObserver: NSObjectProtocol?
    private var watchdog: Timer?
    private var duckGain: Float = 1

    /// Czas wyciszenia poprzedniego dźwięku przy przełączeniu.
    public var switchFadeSeconds: Double = 0.04
    public var streamChunkSeconds: Double = 4
    public var streamQueueDepth = 3
    public var preferredBufferFrames: UInt32 = 256
    /// UID urządzenia wyjściowego; nil = domyślne systemowe.
    public private(set) var outputDeviceUID: String?

    /// Wywoływane w wątku głównym, gdy dźwięk dobiegł końca naturalnie.
    public var onFinished: ((UInt64) -> Void)?
    /// Wywoływane w wątku głównym po restarcie silnika (zmiana urządzenia).
    public var onRestart: ((String) -> Void)?

    public init(voiceCount: Int = 4) {
        let fmt = ArenaAudio.format
        engine.attach(programMixer)
        engine.connect(programMixer, to: engine.mainMixerNode, format: fmt)
        for i in 0..<voiceCount {
            let v = Voice(index: i)
            engine.attach(v.player)
            engine.connect(v.player, to: programMixer, format: fmt)
            voices.append(v)
        }
        engine.attach(testPlayer)
        engine.connect(testPlayer, to: engine.mainMixerNode, format: fmt)
        _ = engine.outputNode
        engine.prepare()
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            DispatchQueue.main.async { self?.handleConfigurationChange() }
        }
    }

    deinit {
        if let o = configObserver { NotificationCenter.default.removeObserver(o) }
    }

    // MARK: - Start / urządzenie

    public func start(deviceUID: String? = nil) throws {
        outputDeviceUID = deviceUID
        applyDeviceAndBuffer()
        try engine.start()
        armPlayers()
        installNotify()
        startFadeTimer()
        startWatchdog()
    }

    public func shutdown() {
        stopAll()
        watchdog?.invalidate()
        fadeTimer?.cancel()
        fadeTimer = nil
        removeNotify()
        engine.stop()
    }

    public var isRunning: Bool { engine.isRunning }

    public var currentDeviceID: AudioDeviceID {
        guard let au = engine.outputNode.audioUnit else { return CoreAudioUtil.defaultOutputDevice() }
        return CoreAudioUtil.currentDevice(of: au)
    }

    public var currentDeviceName: String { CoreAudioUtil.deviceName(currentDeviceID) }

    public var outputSampleRate: Double { engine.outputNode.outputFormat(forBus: 0).sampleRate }

    /// Opis ścieżki wyjściowej: bufor IO, deklarowana latencja urządzenia.
    public var outputInfo: (bufferFrames: UInt32, sampleRate: Double, latencyMs: Double, safetyMs: Double) {
        let dev = currentDeviceID
        let sr = max(1, CoreAudioUtil.nominalSampleRate(dev))
        let (lat, safety) = CoreAudioUtil.outputLatencyFrames(dev)
        return (CoreAudioUtil.bufferFrameSize(dev), sr, Double(lat) / sr * 1000, Double(safety) / sr * 1000)
    }

    public func setBufferFrames(_ n: UInt32) {
        preferredBufferFrames = n
        CoreAudioUtil.setBufferFrameSize(n, device: currentDeviceID)
    }

    public func setOutputDevice(uid: String?) {
        stopAll()
        outputDeviceUID = uid
        engine.stop()
        applyDeviceAndBuffer()
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        try? engine.start()
        armPlayers()
        installNotify()
    }

    /// Odtwarzacze stale „grają” (ciszę). Wyzwolenie = tylko scheduleBuffer(.interrupts),
    /// bez blokującego play() na zatrzymanym węźle.
    private func armPlayers() {
        lock.lock()
        defer { lock.unlock() }
        for v in voices {
            if !v.player.isPlaying { safePlay(v.player) }
            if v.state == .rearming && v.player.isPlaying { v.gen &+= 1; v.state = .idle }
        }
    }

    /// Natychmiastowa cisza na głosie: stop() czyści kolejkę od razu (następny cykl renderu).
    /// Ponowne uzbrojenie (play(), które potrafi czekać na cykl renderu) odbywa się w tle,
    /// poza ścieżką wyzwalania; w tym czasie głos nie jest wybierany.
    private func silenceLocked(_ v: Voice) {
        v.gen &+= 1
        v.state = .rearming
        v.player.volume = 0
        v.player.stop()
        let g = v.gen
        rearmQueue.async { [weak self] in self?.rearm(v, gen: g) }
    }

    private func rearm(_ v: Voice, gen: UInt64) {
        lock.lock()
        guard v.gen == gen, v.state == .rearming else { lock.unlock(); return }
        lock.unlock()
        guard safePlay(v.player) else { return }   // silnik zatrzymany — armPlayers() dokończy po restarcie
        lock.lock()
        if v.gen == gen && v.state == .rearming { v.state = .idle }
        lock.unlock()
    }

    /// play() rzuca wyjątek Obj-C, gdy silnik nie działa — przechwytujemy go zamiast wysypać aplikację.
    @discardableResult
    func safePlay(_ p: AVAudioPlayerNode) -> Bool {
        guard engine.isRunning else { return false }
        var reason: NSString?
        let ok = ArenaTry({ p.play() }, &reason)
        if !ok { NSLog("ArenaEngine: play() odrzucone: \(reason ?? "?")") }
        return ok
    }

    private func applyDeviceAndBuffer() {
        guard let au = engine.outputNode.audioUnit else { return }
        var target = CoreAudioUtil.defaultOutputDevice()
        if let uid = outputDeviceUID, let d = CoreAudioUtil.outputDevices().first(where: { $0.uid == uid }) {
            target = d.id
        }
        if CoreAudioUtil.currentDevice(of: au) != target {
            CoreAudioUtil.setCurrentDevice(target, of: au)
        }
        CoreAudioUtil.setBufferFrameSize(preferredBufferFrames, device: target)
        tap.setOutputRate(max(1, CoreAudioUtil.nominalSampleRate(target)))
    }

    private func installNotify() {
        guard let au = engine.outputNode.audioUnit else { return }
        if notifyAU == au { return }
        removeNotify()
        AudioUnitAddRenderNotify(au, renderNotifyCallback, Unmanaged.passUnretained(tap).toOpaque())
        notifyAU = au
    }

    private func removeNotify() {
        if let au = notifyAU {
            AudioUnitRemoveRenderNotify(au, renderNotifyCallback, Unmanaged.passUnretained(tap).toOpaque())
        }
        notifyAU = nil
    }

    private func handleConfigurationChange() {
        lock.lock()
        for v in voices {
            v.gen &+= 1
            v.state = .idle
            v.player.stop()
        }
        ramps.removeAll { if case .voice = $0.target { return true } else { return false } }
        lock.unlock()
        rearmQueue.sync {}
        applyDeviceAndBuffer()
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        removeNotify()
        do {
            try engine.start()
            armPlayers()
            installNotify()
            onRestart?("Zmiana konfiguracji audio — silnik uruchomiony ponownie (\(currentDeviceName)).")
        } catch {
            onRestart?("Błąd restartu audio: \(error.localizedDescription)")
        }
    }

    private func startWatchdog() {
        watchdog?.invalidate()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self, !self.engine.isRunning else { return }
            self.handleConfigurationChange()
        }
        RunLoop.main.add(t, forMode: .common)
        watchdog = t
    }

    // MARK: - Odtwarzanie

    /// Startuje dźwięk natychmiast. Zwraca token odtwarzania.
    @discardableResult
    public func play(_ p: PreparedAudio, volume: Float) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        // 1) wycisz wszystko, co gra (wyłączność)
        for v in voices {
            switch v.state {
            case .playing:
                v.state = .fading
                addRampLocked(.voice(v.index, v.gen), from: v.player.volume, to: 0,
                              seconds: switchFadeSeconds, stop: true)
            case .fading where isPauseRampLocked(v):
                // utwór wyciszany do pauzy: dokończ w 40 ms i zaparkuj (nowy dźwięk gra sam)
                addRampLocked(.voice(v.index, v.gen), from: v.player.volume, to: 0,
                              seconds: switchFadeSeconds, stop: false, pause: true)
            default: break   // zaparkowany (pauza) zostaje — G go wznowi
            }
        }
        // 2) najdawniej używany wolny głos
        var voice = voices.filter { $0.state == .idle }.min { $0.token < $1.token }
        if voice == nil {
            // skrajnie szybkie wyzwalanie: przejmij najstarszy wygaszany/uzbrajany głos (zaparkowany na końcu)
            let pool = voices.filter { $0.state != .paused }
            let v = (pool.isEmpty ? voices : pool).min { $0.token < $1.token }!
            v.gen &+= 1
            v.player.stop()
            safePlay(v.player)
            voice = v
        }
        let v = voice!
        v.gen &+= 1
        let gen = v.gen
        tokenCounter &+= 1
        v.token = tokenCounter
        v.state = .playing
        v.prepared = p
        v.baseVolume = volume
        v.accumulated = 0
        v.player.volume = volume
        if p.isStreamed {
            v.player.scheduleBuffer(p.head, at: nil, options: .interrupts, completionHandler: nil)
        } else {
            v.player.scheduleBuffer(p.head, at: nil, options: .interrupts, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                self?.callbackQueue.async { self?.voiceEnded(v, gen: gen) }
            }
        }
        if !v.player.isPlaying { safePlay(v.player) }
        v.startNs = HostClock.nowNanos()
        if p.isStreamed {
            streamQueue.async { [weak self] in self?.startStream(v, gen: gen, p: p) }
        }
        return v.token
    }

    /// Awaryjny STOP: natychmiast cisza na wszystkich głosach.
    public func stopAll() {
        lock.lock()
        for v in voices where v.state == .playing || v.state == .paused || v.state == .fading {
            silenceLocked(v)
        }
        ramps.removeAll { if case .voice = $0.target { return true } else { return false } }
        testPlayer.stop()
        lock.unlock()
    }

    /// Płynne wyciszenie bieżącego dźwięku, a na końcu pauza (utwór zostaje „zaparkowany”, G go wznawia).
    public func fadeOut(seconds: Double) {
        lock.lock()
        defer { lock.unlock() }
        for v in voices where v.state == .playing {
            v.state = .fading
            addRampLocked(.voice(v.index, v.gen), from: v.player.volume, to: 0, seconds: seconds, stop: false, pause: true)
        }
    }

    /// Pauza / wznowienie. Jeśli jest zaparkowany utwór — wznawia go (to, co gra, wygasza się w 40 ms).
    /// W trakcie fade-outu do pauzy — anuluje wyciszanie. Zwraca nowy stan pauzy (nil = nic do zrobienia).
    @discardableResult
    public func togglePause() -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        if let v = voices.first(where: { $0.state == .fading && isPauseRampLocked($0) }) {
            for o in voices where o.state == .playing {
                o.state = .fading
                addRampLocked(.voice(o.index, o.gen), from: o.player.volume, to: 0, seconds: switchFadeSeconds, stop: true)
            }
            v.state = .playing
            addRampLocked(.voice(v.index, v.gen), from: v.player.volume, to: v.baseVolume, seconds: 0.15, stop: false)
            return false
        }
        if let parked = voices.first(where: { $0.state == .paused }) {
            for o in voices where o.state == .playing {
                o.state = .fading
                addRampLocked(.voice(o.index, o.gen), from: o.player.volume, to: 0, seconds: switchFadeSeconds, stop: true)
            }
            resumeLocked(parked)
            return false
        }
        guard let v = voices.filter({ $0.state == .playing }).max(by: { $0.token < $1.token }) else { return nil }
        parkLocked(v)
        return true
    }

    /// Czy jest zaparkowany (zapauzowany) utwór — token, do wyświetlenia „WZNÓW”.
    public func parkedToken() -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        return voices.first { $0.state == .paused }?.token
    }

    private func isPauseRampLocked(_ v: Voice) -> Bool {
        ramps.contains { $0.target == .voice(v.index, v.gen) && $0.end == .pause }
    }

    /// Pauza głosu w miejscu. Zaparkowany może być tylko jeden — starszy znika.
    private func parkLocked(_ v: Voice) {
        for o in voices where o !== v && o.state == .paused { silenceLocked(o) }
        ramps.removeAll { $0.target == .voice(v.index, v.gen) }
        v.player.pause()
        v.accumulated += Double(HostClock.nowNanos() &- v.startNs) / 1e9
        v.state = .paused
    }

    private func resumeLocked(_ v: Voice) {
        let from = v.player.volume
        safePlay(v.player)
        v.startNs = HostClock.nowNanos()
        v.state = .playing
        if from < v.baseVolume - 0.001 {
            // po fade-oucie wraca płynnie (bez trzasku), ale szybko
            addRampLocked(.voice(v.index, v.gen), from: from, to: v.baseVolume, seconds: 0.25, stop: false)
        }
    }

    /// Przyciszenie programu (mowa spikera). level 0...1.
    public func setDuck(_ on: Bool, level: Float, seconds: Double) {
        lock.lock()
        defer { lock.unlock() }
        let target: Float = on ? level : 1
        ramps.removeAll { $0.target == .bus }
        addRampLocked(.bus, from: duckGain, to: target, seconds: seconds, stop: false)
    }

    public var masterVolume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = newValue }
    }

    public func playTestTone() {
        testPlayer.stop()
        testPlayer.volume = 1
        testPlayer.scheduleBuffer(testTone, at: nil, options: [], completionHandler: nil)
        safePlay(testPlayer)
    }

    /// Aktualnie słyszany (najnowszy, nie wygaszany) dźwięk.
    public func nowPlaying() -> NowPlaying? {
        lock.lock()
        defer { lock.unlock() }
        let active = voices.filter { ($0.state == .playing || $0.state == .paused || $0.state == .fading) && $0.prepared != nil }
        guard let v = active.max(by: { $0.token < $1.token }), let p = v.prepared else { return nil }
        var el = v.accumulated
        if v.state == .playing || v.state == .fading { el += Double(HostClock.nowNanos() &- v.startNs) / 1e9 }
        return NowPlaying(token: v.token, prepared: p, elapsed: min(el, p.regionDuration),
                          isPaused: v.state == .paused, isFading: v.state == .fading)
    }

    /// Diagnostyka: (grające, wygaszane, pauza) głosy.
    public func voiceCounts() -> (playing: Int, fading: Int, paused: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (voices.filter { $0.state == .playing }.count,
                voices.filter { $0.state == .fading }.count,
                voices.filter { $0.state == .paused }.count)
    }

    public var isDuckedGain: Float { lock.lock(); defer { lock.unlock() }; return duckGain }

    // MARK: - Wewnętrzne

    private func voiceEnded(_ v: Voice, gen: UInt64) {
        lock.lock()
        guard v.gen == gen, v.state == .playing || v.state == .fading else { lock.unlock(); return }
        let natural = v.state == .playing
        let tok = v.token
        v.gen &+= 1
        v.state = .idle
        lock.unlock()
        if natural {
            DispatchQueue.main.async { [weak self] in self?.onFinished?(tok) }
        }
    }

    private func addRampLocked(_ t: Ramp.Target, from: Float, to: Float, seconds: Double, stop: Bool,
                               pause: Bool = false) {
        let end: Ramp.End = pause ? .pause : (stop ? .stop : .none)
        ramps.removeAll { $0.target == t }
        ramps.append(Ramp(target: t, from: from, to: to, startNs: HostClock.nowNanos(),
                          durationNs: UInt64(max(0.001, seconds) * 1e9), end: end))
    }

    private func startFadeTimer() {
        guard fadeTimer == nil else { return }
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: fadeQueue)
        t.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .microseconds(500))
        t.setEventHandler { [weak self] in self?.tickRamps() }
        t.resume()
        fadeTimer = t
    }

    private func tickRamps() {
        lock.lock()
        defer { lock.unlock() }
        guard !ramps.isEmpty else { return }
        let now = HostClock.nowNanos()
        var keep: [Ramp] = []
        for r in ramps {
            let x = min(1, Double(now &- r.startNs) / Double(r.durationNs))
            let value = r.from + (r.to - r.from) * Float(x)
            switch r.target {
            case .bus:
                duckGain = value
                programMixer.outputVolume = value
                if x < 1 { keep.append(r) }
            case .voice(let idx, let gen):
                let v = voices[idx]
                guard v.gen == gen else { continue }
                v.player.volume = value
                if x < 1 {
                    keep.append(r)
                } else if r.end == .stop {
                    silenceLocked(v)
                } else if r.end == .pause, v.state == .fading {
                    parkLocked(v)
                }
            }
        }
        ramps = keep
    }

    // MARK: - Streaming dłuższych utworów (wątek streamQueue)

    private func startStream(_ v: Voice, gen: UInt64, p: PreparedAudio) {
        let headSec = Double(p.head.frameLength) / ArenaAudio.sampleRate
        let rest = p.regionDuration - headSec
        guard rest > 0.005 else {
            scheduleFinal(v, gen: gen)
            return
        }
        do {
            let dec = try ChunkDecoder(url: p.url, startSeconds: p.regionStart + headSec, durationSeconds: rest)
            let trim = p.regionStart + p.regionDuration < p.fileDuration - 0.01
            streams[v.index] = Stream(gen: gen, decoder: dec, trimEnd: trim, queued: 0, ended: false)
            fill(v)
        } catch {
            scheduleFinal(v, gen: gen)
        }
    }

    private func isCurrent(_ v: Voice, _ gen: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return v.gen == gen
    }

    private func fill(_ v: Voice) {
        guard var s = streams[v.index] else { return }
        while s.queued < streamQueueDepth && !s.ended {
            guard isCurrent(v, s.gen) else { streams[v.index] = nil; return }
            let frames = AVAudioFrameCount(streamChunkSeconds * ArenaAudio.sampleRate)
            let chunk = try? s.decoder.read(maxFrames: frames)
            guard let chunk, chunk.frameLength > 0 else {
                s.ended = true
                streams[v.index] = s
                scheduleFinal(v, gen: s.gen)
                return
            }
            if s.trimEnd && s.decoder.remaining <= 0 {
                let n = min(Int(chunk.frameLength), 240)
                Preparer.fade(chunk, fromFrame: Int(chunk.frameLength) - n, frames: n, fadeIn: false)
            }
            let gen = s.gen
            lock.lock()
            guard v.gen == gen else { lock.unlock(); streams[v.index] = nil; return }
            v.player.scheduleBuffer(chunk, at: nil, options: [], completionCallbackType: .dataConsumed) { [weak self] _ in
                self?.streamQueue.async { self?.chunkConsumed(v, gen: gen) }
            }
            lock.unlock()
            s.queued += 1
        }
        streams[v.index] = s
    }

    private func chunkConsumed(_ v: Voice, gen: UInt64) {
        guard var s = streams[v.index], s.gen == gen else { return }
        s.queued -= 1
        streams[v.index] = s
        if !s.ended { fill(v) }
    }

    private func scheduleFinal(_ v: Voice, gen: UInt64) {
        let silent = AVAudioPCMBuffer(pcmFormat: ArenaAudio.format, frameCapacity: 64)!
        silent.frameLength = 64
        for c in 0..<2 { silent.floatChannelData![c].update(repeating: 0, count: 64) }
        lock.lock()
        defer { lock.unlock() }
        guard v.gen == gen else { return }
        v.player.scheduleBuffer(silent, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.callbackQueue.async { self?.voiceEnded(v, gen: gen) }
        }
    }
}
