import AVFoundation
import AppKit
import Combine

public enum LoadState: Equatable {
    case loading
    case ready
    case failed(String)
}

public enum Selection: Equatable {
    case pad(Int)
    case playlistItem(UUID, UUID)
}

public enum PlaySource: Equatable {
    case pad(Int)
    case playlist(UUID, Int)
    case preview(UUID)
    case measurement
}

public enum KeyAction: Equatable {
    case pad(Int)
    case stop
    case fadeOut
    case pause
    case duck
    case next
    case bankPrev
    case bankNext
}

/// Mapa klawiszy według kodów fizycznych (niezależna od układu klawiatury).
public enum KeyMap {
    /// Pady: Q W E R / A S D F / Z X C V — lewa ręka, układ jak siatka padów 4×3.
    public static let padKeyCodes: [UInt16] = [12, 13, 14, 15, 0, 1, 2, 3, 6, 7, 8, 9]
    public static let padKeyLabels = ["Q", "W", "E", "R", "A", "S", "D", "F", "Z", "X", "C", "V"]
    /// Alternatywnie rząd cyfr: 1…9, 0, -, =
    public static let numberKeyCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24]
    public static let space: UInt16 = 49
    public static let escape: UInt16 = 53
    public static let keyT: UInt16 = 17
    public static let keyG: UInt16 = 5
    public static let keyB: UInt16 = 11
    public static let keyN: UInt16 = 45
    public static let arrowLeft: UInt16 = 123
    public static let arrowRight: UInt16 = 124

    public static func action(for keyCode: UInt16) -> KeyAction? {
        if let i = padKeyCodes.firstIndex(of: keyCode) { return .pad(i) }
        if let i = numberKeyCodes.firstIndex(of: keyCode) { return .pad(i) }
        switch keyCode {
        case space, escape: return .stop
        case keyT: return .fadeOut
        case keyG: return .pause
        case keyB: return .duck
        case keyN: return .next
        case arrowLeft: return .bankPrev
        case arrowRight: return .bankNext
        default: return nil
        }
    }

    public static let legend: [(String, String)] = [
        ("Q W E R / A S D F / Z X C V", "Pady 1–12"),
        ("1 … 0  -  =", "Pady 1–12 (rząd cyfr)"),
        ("Spacja / Esc", "STOP (natychmiast)"),
        ("T", "Fade-out do pauzy (utwór czeka; G wznawia od tego miejsca)"),
        ("G", "Pauza / wznów (wznawia też utwór wyciszony przez T, nawet po padach)"),
        ("B", "Przyciszenie: naciśnij = włącz/wyłącz, przytrzymaj = na czas mówienia"),
        ("N", "Playlista: start / następny"),
        ("← / →", "Poprzedni / następny zestaw padów (pady stałe zostają)"),
        ("⌘L", "Blokada edycji (tryb meczu)"),
        ("⌘T", "Test wyjścia audio"),
        ("⌘S / ⇧⌘S / ⌘O / ⌘N", "Zapisz / Zapisz jako / Otwórz / Nowy projekt"),
    ]
}

/// Szybko zmieniające się dane (30 Hz) — osobny obiekt, by nie przerysowywać całego UI.
public final class TransportModel: ObservableObject {
    @Published public var token: UInt64 = 0
    @Published public var title: String = ""
    @Published public var subtitle: String = ""
    @Published public var colorIndex: Int = 0
    @Published public var elapsed: Double = 0
    @Published public var duration: Double = 0
    @Published public var isActive = false
    @Published public var isPaused = false
    @Published public var isFading = false
    @Published public var peaks: [Float] = []
    @Published public var regionFraction: (Double, Double) = (0, 1)
    @Published public var levelL: Float = -80
    @Published public var levelR: Float = -80
    @Published public var source: PlaySource?
    @Published public var trackID: UUID?
    /// Utwór zaparkowany w pauzie (np. po fade-oucie), który G wznowi — nil gdy brak.
    @Published public var parkedTitle: String?
    public init() {}
    public var remaining: Double { max(0, duration - elapsed) }
}

public struct LatencyStats: Equatable {
    public var count: Int
    public var min: Double
    public var median: Double
    public var p95: Double
    public var max: Double

    public init?(_ v: [Double]) {
        guard !v.isEmpty else { return nil }
        let s = v.sorted()
        count = s.count
        min = s.first!
        max = s.last!
        median = s[s.count / 2]
        p95 = s[Swift.min(s.count - 1, Int(Double(s.count) * 0.95))]
    }
}

public final class AppController: ObservableObject {
    @Published public var project: Project { didSet { if project != oldValue { projectChanged() } } }
    @Published public private(set) var projectURL: URL
    @Published public var isLocked = false
    @Published public var selection: Selection?
    @Published public private(set) var loadStates: [UUID: LoadState] = [:]
    @Published public private(set) var durations: [UUID: Double] = [:]
    @Published public private(set) var peaksByTrack: [UUID: [Float]] = [:]
    @Published public var activePlaylistID: UUID?
    @Published public private(set) var playlistIndex: Int?
    @Published public private(set) var isDucked = false
    @Published public private(set) var lastLatencyMs: Double?
    @Published public private(set) var measurement: LatencyStats?
    @Published public private(set) var isMeasuring = false
    @Published public private(set) var bufferBytes = 0
    @Published public private(set) var processBytes: UInt64 = 0
    @Published public var banner: String?
    @Published public private(set) var outputDevices: [OutputDevice] = []
    @Published public private(set) var outputDeviceUID: String?
    @Published public private(set) var lastSaveError: String?
    @Published public private(set) var ioBufferFrames: UInt32 = 256

    public let engine: ArenaEngine
    public let transport = TransportModel()

    private var prepared: [UUID: PreparedAudio] = [:]
    private var inFlight: [UUID: String] = [:]
    private let loadQueue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 3
        q.qualityOfService = .userInitiated
        return q
    }()
    private var tokenSources: [UInt64: (Track, PlaySource)] = [:]
    private var playlistToken: UInt64?
    private var uiTimer: Timer?
    private var saveWork: DispatchWorkItem?
    private var prepareWork: DispatchWorkItem?
    private var pendingLatency: (triggerNs: UInt64, leadNs: UInt64, armedAt: UInt64)?
    private var duckKeyDownAt: TimeInterval?
    private var duckWasOnBeforeKey = false
    private var levelL: Float = -80
    private var levelR: Float = -80
    private var meterTick = 0
    private var activity: NSObjectProtocol?
    public var autosave = true

    public init(projectURL: URL? = nil, startEngine: Bool = true) {
        engine = ArenaEngine()
        let url = projectURL ?? AppController.lastProjectURL() ?? ProjectStore.defaultProjectURL()
        self.projectURL = url
        if let p = try? ProjectStore.load(url) {
            project = p
        } else {
            project = (try? ProjectStore.create(at: url)) ?? Project()
        }
        activePlaylistID = project.playlists.first?.id
        isLocked = project.pads.contains { $0 != nil }
        outputDeviceUID = UserDefaults.standard.string(forKey: "outputDeviceUID")
        engine.onFinished = { [weak self] tok in self?.handleFinished(tok) }
        engine.onRestart = { [weak self] msg in
            self?.banner = msg
            self?.refreshDevices()
        }
        let savedBuf = UserDefaults.standard.integer(forKey: "ioBufferFrames")
        if [64, 128, 256, 512, 1024].contains(savedBuf) { ioBufferFrames = UInt32(savedBuf) }
        engine.preferredBufferFrames = ioBufferFrames
        if startEngine {
            do { try engine.start(deviceUID: outputDeviceUID) } catch {
                banner = "Nie udało się uruchomić audio: \(error.localizedDescription)"
            }
            engine.masterVolume = Float(project.settings.masterVolume)
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .latencyCritical, .idleSystemSleepDisabled, .idleDisplaySleepDisabled],
                reason: "Obsługa muzyczna meczu")
        }
        refreshDevices()
        rememberProject()
        syncPreparation()
        startUITimer()
    }

    // MARK: - Projekt

    static func lastProjectURL() -> URL? {
        guard let p = UserDefaults.standard.string(forKey: "lastProject") else { return nil }
        let u = URL(fileURLWithPath: p, isDirectory: true)
        return FileManager.default.fileExists(atPath: u.appendingPathComponent(ProjectStore.jsonName).path) ? u : nil
    }

    private func rememberProject() {
        UserDefaults.standard.set(projectURL.path, forKey: "lastProject")
    }

    public var projectName: String { projectURL.deletingPathExtension().lastPathComponent }

    private func projectChanged() {
        scheduleSave()
        schedulePreparation()
        engine.masterVolume = Float(project.settings.masterVolume)
    }

    private func scheduleSave() {
        guard autosave else { return }
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    @discardableResult
    public func saveNow() -> Bool {
        saveWork?.cancel()
        do {
            try ProjectStore.save(project, to: projectURL)
            lastSaveError = nil
            return true
        } catch {
            lastSaveError = error.localizedDescription
            banner = "Błąd zapisu projektu: \(error.localizedDescription)"
            return false
        }
    }

    public func openProject(_ url: URL) throws {
        let p = try ProjectStore.load(url)
        saveNow()
        stopAll()
        prepared.removeAll()
        inFlight.removeAll()
        loadStates.removeAll()
        durations.removeAll()
        peaksByTrack.removeAll()
        projectURL = url
        selection = nil
        playlistIndex = nil
        project = p
        activePlaylistID = p.playlists.first?.id
        rememberProject()
        syncPreparation()
        updateMemory()
    }

    public func newProject(at url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        _ = try ProjectStore.create(at: url)
        try openProject(url)
        isLocked = false
    }

    public func saveProjectAs(_ url: URL) throws {
        saveNow()
        try ProjectStore.copyProject(from: projectURL, to: url, project: project)
        projectURL = url
        rememberProject()
        // pliki się przeniosły — przeładuj bufory z nowej lokalizacji w tle (stare działają do czasu zastąpienia)
        prepared.keys.forEach { inFlightReset($0) }
        syncPreparation(force: true)
    }

    private func inFlightReset(_ id: UUID) { inFlight[id] = nil }

    public func fileURL(for t: Track) -> URL {
        ProjectStore.audioURL(project: projectURL).appendingPathComponent(t.fileName)
    }

    // MARK: - Bufory

    private func schedulePreparation() {
        prepareWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.syncPreparation() }
        prepareWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
    }

    /// Dekoduje do RAM wszystko, co jest w projekcie i nie jest jeszcze gotowe.
    public func syncPreparation(force: Bool = false) {
        let tracks = project.allTracks
        let ids = Set(tracks.map(\.id))
        for id in prepared.keys where !ids.contains(id) { prepared[id] = nil }
        for id in loadStates.keys where !ids.contains(id) { loadStates[id] = nil }
        for t in tracks {
            let key = t.prepareKey
            if !force, prepared[t.id]?.key == key { continue }
            if inFlight[t.id] == key { continue }
            inFlight[t.id] = key
            loadStates[t.id] = .loading
            let url = fileURL(for: t)
            let id = t.id
            loadQueue.addOperation { [weak self] in
                let result: Result<PreparedAudio, Error>
                do {
                    result = .success(try Preparer.prepare(url: url, regionStart: t.regionStart,
                                                           regionEnd: t.regionEnd, key: key))
                } catch {
                    result = .failure(error)
                }
                DispatchQueue.main.async { self?.finishPrepare(id: id, key: key, result: result) }
            }
        }
        updateMemory()
    }

    private func finishPrepare(id: UUID, key: String, result: Result<PreparedAudio, Error>) {
        guard inFlight[id] == key else { return }
        inFlight[id] = nil
        guard let t = track(id: id), t.prepareKey == key else { return }
        switch result {
        case .success(let p):
            prepared[id] = p
            loadStates[id] = .ready
            durations[id] = p.regionDuration
            peaksByTrack[id] = p.peaks
            if fileDurations[id] != p.fileDuration { fileDurations[id] = p.fileDuration }
        case .failure(let e):
            loadStates[id] = .failed(e.localizedDescription)
        }
        updateMemory()
    }

    @Published public private(set) var fileDurations: [UUID: Double] = [:]

    public func track(id: UUID) -> Track? { project.allTracks.first { $0.id == id } }

    public func preparedAudio(for id: UUID) -> PreparedAudio? { prepared[id] }

    public var readyCount: Int { project.allTracks.filter { loadStates[$0.id] == .ready }.count }
    public var totalCount: Int { project.allTracks.count }
    public var failedCount: Int {
        project.allTracks.filter { if case .failed = loadStates[$0.id] { return true } else { return false } }.count
    }
    public var allReady: Bool { readyCount == totalCount }

    /// Czeka (pompując pętlę zdarzeń), aż wszystkie bufory będą gotowe. Do testów.
    public func waitUntilReady(timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            let done = inFlight.isEmpty && project.allTracks.allSatisfy { t in
                if prepared[t.id]?.key == t.prepareKey { return true }
                if case .failed = loadStates[t.id] { return true }
                return false
            }
            if done { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return false
    }

    public func updateMemory() {
        bufferBytes = prepared.values.reduce(0) { $0 + $1.bytes }
        processBytes = AppController.footprint()
    }

    public static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? info.phys_footprint : 0
    }

    // MARK: - Odtwarzanie

    /// Wyzwolenie padu. eventTime = NSEvent.timestamp (do pomiaru opóźnienia od klawisza/kliknięcia).
    @discardableResult
    public func triggerPad(_ i: Int, eventTime: TimeInterval? = nil) -> Bool {
        guard project.pads.indices.contains(i), let t = project.pads[i] else { return false }
        guard let p = prepared[t.id] else {
            banner = "Pad \(i + 1) „\(t.name)” — bufor jeszcze nie gotowy"
            return false
        }
        // playlistToken zostaje: zaparkowany utwór playlisty po wznowieniu (G) dalej przechodzi do następnego
        start(p, track: t, source: .pad(i), eventTime: eventTime)
        return true
    }

    @discardableResult
    public func playPlaylistItem(_ index: Int, playlistID: UUID? = nil, eventTime: TimeInterval? = nil) -> Bool {
        guard let pid = playlistID ?? activePlaylistID,
              let pl = project.playlists.first(where: { $0.id == pid }),
              pl.tracks.indices.contains(index) else { return false }
        let t = pl.tracks[index]
        guard let p = prepared[t.id] else {
            banner = "„\(t.name)” — bufor jeszcze nie gotowy"
            return false
        }
        activePlaylistID = pid
        let tok = start(p, track: t, source: .playlist(pid, index), eventTime: eventTime)
        playlistToken = tok
        playlistIndex = index
        return true
    }

    /// N: start playlisty albo następny utwór.
    @discardableResult
    public func playlistNext(eventTime: TimeInterval? = nil) -> Bool {
        guard let pl = activePlaylist, !pl.tracks.isEmpty else { return false }
        var next = 0
        if let i = playlistIndex { next = i + 1 }
        if next >= pl.tracks.count { next = 0 }
        return playPlaylistItem(next, eventTime: eventTime)
    }

    public var activePlaylist: Playlist? {
        project.playlists.first { $0.id == activePlaylistID } ?? project.playlists.first
    }

    public func preview(_ t: Track) {
        guard let p = prepared[t.id] else { return }
        start(p, track: t, source: .preview(t.id), eventTime: nil)
        playlistToken = nil
    }

    @discardableResult
    private func start(_ p: PreparedAudio, track t: Track, source: PlaySource, eventTime: TimeInterval?) -> UInt64 {
        let nowNs = HostClock.nowNanos()
        let silent = nowNs > engine.tap.lastSoundNanos &+ 30_000_000
        if silent { engine.tap.arm() }
        let tok = engine.play(p, volume: Float(t.volume))
        var trig = eventTime.map { HostClock.nanos(fromUptime: $0) } ?? nowNs
        // zdarzenie z nieprawdopodobnym znacznikiem czasu (np. syntetyczne) — licz od wywołania
        if trig > nowNs || nowNs - trig > 500_000_000 { trig = nowNs }
        pendingLatency = silent ? (trig, UInt64(Double(p.leadingSilenceFrames) / ArenaAudio.sampleRate * 1e9), nowNs) : nil
        tokenSources[tok] = (t, source)
        if tokenSources.count > 32 {
            let keep: Set<UInt64> = Set([engine.parkedToken(), playlistToken].compactMap { $0 })
            for k in tokenSources.keys.sorted().prefix(tokenSources.count - 16) where !keep.contains(k) { tokenSources[k] = nil }
        }
        return tok
    }

    public func stopAll() {
        engine.stopAll()
        playlistToken = nil
        pendingLatency = nil
        engine.tap.disarm()
    }

    public func fadeOut() {
        engine.fadeOut(seconds: project.settings.fadeOutSeconds)
    }

    public func togglePause() { engine.togglePause() }

    public func setDuck(_ on: Bool) {
        isDucked = on
        engine.setDuck(on, level: Float(project.settings.duckLevel), seconds: on ? 0.2 : 0.5)
    }

    public func toggleDuck() { setDuck(!isDucked) }

    public func testOutput() { engine.playTestTone() }

    private func handleFinished(_ tok: UInt64) {
        guard tok == playlistToken, let src = tokenSources[tok]?.1, case .playlist(let pid, let idx) = src else { return }
        playlistToken = nil
        guard let pl = project.playlists.first(where: { $0.id == pid }), pl.autoAdvance else { return }
        if idx + 1 < pl.tracks.count {
            playPlaylistItem(idx + 1, playlistID: pid)
        } else {
            playlistIndex = nil
        }
    }

    public func refreshDevices() {
        outputDevices = CoreAudioUtil.outputDevices()
    }

    public func setIOBuffer(_ frames: UInt32) {
        ioBufferFrames = frames
        UserDefaults.standard.set(Int(frames), forKey: "ioBufferFrames")
        engine.setBufferFrames(frames)
    }

    public func selectOutputDevice(uid: String?) {
        outputDeviceUID = uid
        UserDefaults.standard.set(uid, forKey: "outputDeviceUID")
        engine.setOutputDevice(uid: uid)
        refreshDevices()
        banner = "Wyjście audio: \(engine.currentDeviceName)"
    }

    // MARK: - Klawiatura

    /// Zwraca true, jeśli zdarzenie zostało obsłużone.
    public func handleKeyDown(keyCode: UInt16, isRepeat: Bool, modifiers: NSEvent.ModifierFlags,
                              timestamp: TimeInterval?) -> Bool {
        if !modifiers.intersection([.command, .control, .option]).isEmpty { return false }
        guard let action = KeyMap.action(for: keyCode) else { return false }
        if isRepeat { return true }
        switch action {
        case .pad(let i): triggerPad(i, eventTime: timestamp)
        case .stop: stopAll()
        case .fadeOut: fadeOut()
        case .pause: togglePause()
        case .next: playlistNext(eventTime: timestamp)
        case .bankPrev: stepBank(-1)
        case .bankNext: stepBank(1)
        case .duck:
            duckWasOnBeforeKey = isDucked
            duckKeyDownAt = timestamp ?? ProcessInfo.processInfo.systemUptime
            setDuck(!isDucked)
        }
        return true
    }

    public func handleKeyUp(keyCode: UInt16, timestamp: TimeInterval?) -> Bool {
        guard keyCode == KeyMap.keyB, let down = duckKeyDownAt else { return false }
        duckKeyDownAt = nil
        let held = (timestamp ?? ProcessInfo.processInfo.systemUptime) - down
        // przytrzymanie > 0,4 s = tryb „na czas mówienia”: puszczenie przywraca poprzedni stan
        if held > 0.4 { setDuck(duckWasOnBeforeKey) }
        return true
    }

    // MARK: - Edycja (zablokowana w trybie meczu)

    public func assignFiles(_ urls: [URL], toPad pad: Int?) {
        guard !isLocked else { banner = "Tryb meczu — edycja zablokowana (⌘L)"; return }
        let files = ProjectStore.expandAudioURLs(urls)
        guard !files.isEmpty else { banner = "Nieobsługiwany format pliku"; return }
        var p = project
        var slot = pad ?? p.pads.firstIndex(where: { $0 == nil }) ?? 0
        var errors: [String] = []
        for f in files {
            guard slot < Project.padCount else { break }
            do {
                let name = try ProjectStore.importFile(f, into: projectURL)
                let old = p.pads[slot]
                p.pads[slot] = Track(fileName: name, name: f.deletingPathExtension().lastPathComponent,
                                     colorIndex: old?.colorIndex ?? slot % 12, volume: old?.volume ?? 1)
            } catch {
                errors.append(f.lastPathComponent)
            }
            slot += 1
            if pad != nil {
                while slot < Project.padCount, p.pads[slot] != nil { slot += 1 }
            }
        }
        project = p
        selection = .pad(pad ?? 0)
        if !errors.isEmpty { banner = "Nie zaimportowano: \(errors.joined(separator: ", "))" }
    }

    public func addFilesToPlaylist(_ urls: [URL], playlistID: UUID? = nil, at insertIndex: Int? = nil) {
        guard !isLocked else { banner = "Tryb meczu — edycja zablokowana (⌘L)"; return }
        let files = ProjectStore.expandAudioURLs(urls)
        guard !files.isEmpty else { banner = "Nieobsługiwany format pliku"; return }
        guard let pid = playlistID ?? activePlaylist?.id,
              let pi = project.playlists.firstIndex(where: { $0.id == pid }) else { return }
        var p = project
        var at = min(insertIndex ?? p.playlists[pi].tracks.count, p.playlists[pi].tracks.count)
        for f in files {
            guard let name = try? ProjectStore.importFile(f, into: projectURL) else { continue }
            let t = Track(fileName: name, name: f.deletingPathExtension().lastPathComponent,
                          colorIndex: (p.playlists[pi].tracks.count + 3) % 12)
            p.playlists[pi].tracks.insert(t, at: at)
            at += 1
        }
        project = p
    }

    public func updateTrack(_ t: Track) {
        guard !isLocked else { return }
        var p = project
        for i in p.pads.indices where p.pads[i]?.id == t.id { p.pads[i] = t }
        for pi in p.playlists.indices {
            for ti in p.playlists[pi].tracks.indices where p.playlists[pi].tracks[ti].id == t.id {
                p.playlists[pi].tracks[ti] = t
            }
        }
        project = p
    }

    public func clearPad(_ i: Int) {
        guard !isLocked, project.pads.indices.contains(i) else { return }
        project.pads[i] = nil
        if selection == .pad(i) { selection = nil }
    }

    public func movePad(from: Int, to: Int) {
        guard !isLocked, from != to, project.pads.indices.contains(from), project.pads.indices.contains(to) else { return }
        project.pads.swapAt(from, to)
    }

    // MARK: - Zestawy padów

    public var currentBankName: String { project.banks[project.currentBank].name }

    /// Przełączenie zestawu — działa także w trybie meczu; nie przerywa tego, co gra.
    public func selectBank(_ i: Int) {
        guard project.banks.indices.contains(i), i != project.currentBank else { return }
        project.currentBank = i
    }

    /// Następny / poprzedni zestaw (zawija się w kółko).
    public func stepBank(_ d: Int) {
        let n = project.banks.count
        guard n > 1 else {
            if d != 0 { banner = isLocked ? "Jest tylko jeden zestaw padów" : "Jest tylko jeden zestaw — dodaj kolejny przyciskiem +" }
            return
        }
        selectBank(((project.currentBank + d) % n + n) % n)
    }

    public func addBank() {
        guard !isLocked else { banner = "Tryb meczu — edycja zablokowana (⌘L)"; return }
        guard project.banks.count < Project.maxBanks else { banner = "Maksymalnie \(Project.maxBanks) zestawów"; return }
        var p = project
        p.banks.append(PadBank(name: "Zestaw \(p.banks.count + 1)"))
        p.currentBank = p.banks.count - 1
        project = p
        selection = nil
    }

    public func removeBank(_ i: Int) {
        guard !isLocked, project.banks.count > 1, project.banks.indices.contains(i) else { return }
        var p = project
        p.banks.remove(at: i)
        p.currentBank = min(p.currentBank > i ? p.currentBank - 1 : p.currentBank, p.banks.count - 1)
        project = p
        selection = nil
    }

    public func renameBank(_ i: Int, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !isLocked, !n.isEmpty, project.banks.indices.contains(i) else { return }
        project.banks[i].name = n
    }

    public func setPinned(_ slot: Int, _ on: Bool) {
        guard !isLocked else { banner = "Tryb meczu — edycja zablokowana (⌘L)"; return }
        project.setPinned(slot, on)
    }

    public func removePlaylistItems(_ playlistID: UUID, at offsets: IndexSet) {
        guard !isLocked, let pi = project.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var tr = project.playlists[pi].tracks
        for i in offsets.sorted(by: >) where tr.indices.contains(i) { tr.remove(at: i) }
        project.playlists[pi].tracks = tr
        playlistIndex = nil
    }

    public func movePlaylistItems(_ playlistID: UUID, from: IndexSet, to: Int) {
        guard !isLocked, let pi = project.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var tr = project.playlists[pi].tracks
        let moving = from.sorted().filter { tr.indices.contains($0) }.map { tr[$0] }
        let before = from.filter { $0 < to }.count
        for i in from.sorted(by: >) where tr.indices.contains(i) { tr.remove(at: i) }
        tr.insert(contentsOf: moving, at: max(0, min(tr.count, to - before)))
        project.playlists[pi].tracks = tr
        playlistIndex = nil
    }

    public func addPlaylist() {
        guard !isLocked else { return }
        let pl = Playlist(name: "Playlista \(project.playlists.count + 1)")
        project.playlists.append(pl)
        activePlaylistID = pl.id
        playlistIndex = nil
    }

    public func removePlaylist(_ id: UUID) {
        guard !isLocked, project.playlists.count > 1 else { return }
        project.playlists.removeAll { $0.id == id }
        activePlaylistID = project.playlists.first?.id
        playlistIndex = nil
    }

    public func renamePlaylist(_ id: UUID, _ name: String) {
        guard !isLocked, let pi = project.playlists.firstIndex(where: { $0.id == id }) else { return }
        project.playlists[pi].name = name
    }

    public func setAutoAdvance(_ id: UUID, _ on: Bool) {
        guard let pi = project.playlists.firstIndex(where: { $0.id == id }) else { return }
        project.playlists[pi].autoAdvance = on
    }

    public func selectPlaylist(_ id: UUID) {
        activePlaylistID = id
        playlistIndex = nil
    }

    public func setLocked(_ on: Bool) {
        isLocked = on
        if on { selection = nil }
        saveNow()
    }

    // MARK: - Pomiar opóźnienia (dźwiękowy, na bieżącym wyjściu)

    public func runLatencyMeasurement(count: Int = 30) {
        guard !isMeasuring else { return }
        isMeasuring = true
        measurement = nil
        let click = PreparedAudio.fromBuffer(Preparer.click(seconds: 0.03, amplitude: 0.3), key: "click")
        var results: [Double] = []
        var i = 0
        func step() {
            guard i < count else {
                isMeasuring = false
                measurement = LatencyStats(results)
                if let m = measurement {
                    banner = String(format: "Pomiar %d×: mediana %.1f ms, maks. %.1f ms (do wyjścia urządzenia)",
                                    m.count, m.median, m.max)
                }
                return
            }
            i += 1
            engine.stopAll()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [self] in
                engine.tap.arm()
                let t0 = HostClock.nowNanos()
                engine.play(click, volume: 1)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [self] in
                    let d = engine.tap.detectedNanos
                    if d > t0 { results.append(Double(d - t0) / 1e6) }
                    step()
                }
            }
        }
        step()
    }

    // MARK: - Timer UI (30 Hz)

    private func startUITimer() {
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        uiTimer = t
    }

    private func tick() {
        // poziom
        let (pl, pr) = engine.tap.takePeaks()
        let dl = pl > 0 ? 20 * log10(pl) : -80
        let dr = pr > 0 ? 20 * log10(pr) : -80
        levelL = max(dl, levelL - 1.5)
        levelR = max(dr, levelR - 1.5)
        if transport.levelL != levelL { transport.levelL = levelL }
        if transport.levelR != levelR { transport.levelR = levelR }

        // pomiar opóźnienia ostatniego wyzwolenia
        if let pend = pendingLatency {
            let d = engine.tap.detectedNanos
            if d > 0 {
                let ms = (Double(d) - Double(pend.triggerNs) - Double(pend.leadNs)) / 1e6
                if ms > 0 && ms < 500 { lastLatencyMs = ms }
                pendingLatency = nil
            } else if HostClock.nowNanos() &- pend.armedAt > 1_000_000_000 &+ pend.leadNs {
                pendingLatency = nil
                engine.tap.disarm()
            }
        }

        // aktualnie grane
        if let np = engine.nowPlaying() {
            let info = tokenSources[np.token]
            if transport.token != np.token {
                transport.token = np.token
                transport.title = info?.0.name ?? "—"
                transport.colorIndex = info?.0.colorIndex ?? 0
                transport.source = info?.1
                transport.trackID = info?.0.id
                transport.subtitle = subtitle(for: info?.1)
                transport.peaks = np.prepared.peaks
                let fd = max(0.001, np.prepared.fileDuration)
                transport.regionFraction = (np.prepared.regionStart / fd,
                                            min(1, (np.prepared.regionStart + np.prepared.regionDuration) / fd))
                transport.duration = np.prepared.regionDuration
            }
            transport.elapsed = np.elapsed
            if !transport.isActive { transport.isActive = true }
            if transport.isPaused != np.isPaused { transport.isPaused = np.isPaused }
            if transport.isFading != np.isFading { transport.isFading = np.isFading }
        } else if transport.isActive {
            transport.isActive = false
            transport.isPaused = false
            transport.isFading = false
            transport.elapsed = 0
            transport.source = nil
        }

        let parked = engine.parkedToken().map { tokenSources[$0]?.0.name ?? "—" }
        if transport.parkedTitle != parked { transport.parkedTitle = parked }

        meterTick += 1
        if meterTick % 30 == 0 { updateMemory() }
    }

    private func subtitle(for s: PlaySource?) -> String {
        switch s {
        case .pad(let i):
            let where_ = project.isPinned(i) ? "pad stały" : (project.banks.indices.contains(project.currentBank) ? project.banks[project.currentBank].name : "")
            return "PAD \(i + 1) · klawisz \(KeyMap.padKeyLabels[i]) · \(where_)"
        case .playlist(let pid, let idx):
            let pl = project.playlists.first { $0.id == pid }
            return "PLAYLISTA „\(pl?.name ?? "")” · \(idx + 1)/\(pl?.tracks.count ?? 0)"
        case .preview: return "ODSŁUCH (edycja)"
        case .measurement: return "POMIAR"
        case nil: return ""
        }
    }
}
