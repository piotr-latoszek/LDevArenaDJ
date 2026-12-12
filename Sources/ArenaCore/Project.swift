import Foundation

public struct Track: Codable, Identifiable, Equatable, Hashable {
    public var id: UUID
    /// Nazwa pliku w katalogu audio/ projektu.
    public var fileName: String
    public var name: String
    public var colorIndex: Int
    /// Głośność liniowa 0...1.
    public var volume: Double
    public var regionStart: Double
    public var regionEnd: Double?

    public init(id: UUID = UUID(), fileName: String, name: String, colorIndex: Int = 0, volume: Double = 1,
                regionStart: Double = 0, regionEnd: Double? = nil) {
        self.id = id
        self.fileName = fileName
        self.name = name
        self.colorIndex = colorIndex
        self.volume = volume
        self.regionStart = regionStart
        self.regionEnd = regionEnd
    }

    /// Klucz bufora: zmienia się tylko, gdy trzeba ponownie zdekodować dźwięk.
    public var prepareKey: String {
        "\(fileName)|\(String(format: "%.4f", regionStart))|\(regionEnd.map { String(format: "%.4f", $0) } ?? "end")"
    }
}

public struct Playlist: Codable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var tracks: [Track]
    public var autoAdvance: Bool

    public init(id: UUID = UUID(), name: String, tracks: [Track] = [], autoAdvance: Bool = true) {
        self.id = id
        self.name = name
        self.tracks = tracks
        self.autoAdvance = autoAdvance
    }
}

public struct ProjectSettings: Codable, Equatable {
    public var duckLevel: Double = 0.25
    public var fadeOutSeconds: Double = 2.5
    public var masterVolume: Double = 1.0
    public init() {}
}

/// Zestaw padów (bank). Pady przypięte są wspólne dla wszystkich zestawów.
public struct PadBank: Codable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var pads: [Track?]

    public init(id: UUID = UUID(), name: String, pads: [Track?] = []) {
        self.id = id
        self.name = name
        self.pads = Project.normalized(pads)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Zestaw"
        pads = Project.normalized(try c.decodeIfPresent([Track?].self, forKey: .pads) ?? [])
    }
}

public struct Project: Codable, Equatable {
    public static let padCount = 12
    public static let maxBanks = 12
    public var version: Int = 2
    /// Zestawy padów; widoczny jest `banks[currentBank]`.
    public var banks: [PadBank]
    public var currentBank: Int
    /// Numery padów (0…11) stałych we wszystkich zestawach.
    public var pinnedSlots: [Int]
    /// Zawartość padów stałych (indeks = numer padu).
    public var pinnedPads: [Track?]
    public var playlists: [Playlist]
    public var settings: ProjectSettings

    static func normalized(_ p: [Track?]) -> [Track?] {
        var p = p
        if p.count < padCount { p += Array(repeating: nil, count: padCount - p.count) }
        return Array(p.prefix(padCount))
    }

    public init() {
        banks = [PadBank(name: "Zestaw 1")]
        currentBank = 0
        pinnedSlots = []
        pinnedPads = Array(repeating: nil, count: Project.padCount)
        playlists = [Playlist(name: "Przerwa")]
        settings = ProjectSettings()
    }

    enum CodingKeys: String, CodingKey {
        case version, banks, currentBank, pinnedSlots, pinnedPads, playlists, settings
        case pads // format v1 (jeden zestaw)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = 2
        if let b = try c.decodeIfPresent([PadBank].self, forKey: .banks), !b.isEmpty {
            banks = Array(b.prefix(Project.maxBanks))
        } else {
            let p = try c.decodeIfPresent([Track?].self, forKey: .pads) ?? []
            banks = [PadBank(name: "Zestaw 1", pads: p)]
        }
        currentBank = min(max(0, try c.decodeIfPresent(Int.self, forKey: .currentBank) ?? 0), banks.count - 1)
        pinnedSlots = Array(Set((try c.decodeIfPresent([Int].self, forKey: .pinnedSlots) ?? [])
            .filter { (0..<Project.padCount).contains($0) })).sorted()
        pinnedPads = Project.normalized(try c.decodeIfPresent([Track?].self, forKey: .pinnedPads) ?? [])
        playlists = try c.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
        if playlists.isEmpty { playlists = [Playlist(name: "Przerwa")] }
        settings = try c.decodeIfPresent(ProjectSettings.self, forKey: .settings) ?? ProjectSettings()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(banks, forKey: .banks)
        try c.encode(currentBank, forKey: .currentBank)
        try c.encode(pinnedSlots, forKey: .pinnedSlots)
        try c.encode(pinnedPads, forKey: .pinnedPads)
        try c.encode(playlists, forKey: .playlists)
        try c.encode(settings, forKey: .settings)
    }

    public func isPinned(_ slot: Int) -> Bool { pinnedSlots.contains(slot) }

    /// Pady widoczne w danym zestawie (z uwzględnieniem stałych).
    public func effectivePads(bank b: Int) -> [Track?] {
        let own = banks.indices.contains(b) ? banks[b].pads : Array(repeating: nil, count: Project.padCount)
        return (0..<Project.padCount).map { isPinned($0) ? pinnedPads[$0] : own[$0] }
    }

    /// Pady bieżącego zestawu. Zapis do padu stałego trafia do wszystkich zestawów.
    public var pads: [Track?] {
        get { effectivePads(bank: currentBank) }
        set {
            let n = Project.normalized(newValue)
            for i in 0..<Project.padCount {
                if isPinned(i) { pinnedPads[i] = n[i] } else { banks[currentBank].pads[i] = n[i] }
            }
        }
    }

    /// Przypina/odpina pad. Przypięcie zabiera utwór z bieżącego zestawu, odpięcie oddaje go do bieżącego zestawu.
    public mutating func setPinned(_ slot: Int, _ on: Bool) {
        guard (0..<Project.padCount).contains(slot), on != isPinned(slot) else { return }
        if on {
            pinnedPads[slot] = banks[currentBank].pads[slot]
            banks[currentBank].pads[slot] = nil
            pinnedSlots = (pinnedSlots + [slot]).sorted()
        } else {
            banks[currentBank].pads[slot] = pinnedPads[slot]
            pinnedPads[slot] = nil
            pinnedSlots.removeAll { $0 == slot }
        }
    }

    /// Utwory potrzebne do grania (bufory w RAM): pady stałe, pady wszystkich zestawów, playlisty.
    public var allTracks: [Track] {
        var out: [Track] = pinnedSlots.compactMap { pinnedPads[$0] }
        for b in banks { for i in 0..<Project.padCount where !isPinned(i) { if let t = b.pads[i] { out.append(t) } } }
        return out + playlists.flatMap(\.tracks)
    }

    /// Wszystkie zapisane utwory, także ukryte pod padami stałymi (do kopiowania projektu).
    public var storedTracks: [Track] {
        pinnedPads.compactMap { $0 } + banks.flatMap { $0.pads.compactMap { $0 } } + playlists.flatMap(\.tracks)
    }
}

public enum ProjectStore {
    public static let fileExtension = "ldarena"
    public static let jsonName = "project.json"
    public static let audioDir = "audio"
    public static let supportedExtensions: Set<String> = ["mp3", "wav", "wave", "aif", "aiff", "aifc", "m4a", "aac",
                                                          "caf", "flac", "mp4", "alac", "ogg"]

    public static func audioURL(project: URL) -> URL { project.appendingPathComponent(audioDir, isDirectory: true) }

    public static func load(_ url: URL) throws -> Project {
        let data = try Data(contentsOf: url.appendingPathComponent(jsonName))
        return try JSONDecoder().decode(Project.self, from: data)
    }

    public static func save(_ project: Project, to url: URL) throws {
        try FileManager.default.createDirectory(at: audioURL(project: url), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(project).write(to: url.appendingPathComponent(jsonName), options: .atomic)
    }

    public static func create(at url: URL) throws -> Project {
        let p = Project()
        try save(p, to: url)
        return p
    }

    /// Kopiuje plik audio do projektu, zwraca nazwę pliku w audio/.
    public static func importFile(_ src: URL, into project: URL) throws -> String {
        let dir = audioURL(project: project)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = src.lastPathComponent
        var name = base
        var dest = dir.appendingPathComponent(name)
        if src.standardizedFileURL.deletingLastPathComponent() == dir.standardizedFileURL {
            return base
        }
        if FileManager.default.fileExists(atPath: dest.path) {
            // ten sam plik (rozmiar) — użyj ponownie
            let a = (try? FileManager.default.attributesOfItem(atPath: src.path)[.size] as? Int) ?? -1
            let b = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int) ?? -2
            if a == b { return name }
            name = "\(UUID().uuidString.prefix(6))-\(base)"
            dest = dir.appendingPathComponent(name)
        }
        try FileManager.default.copyItem(at: src, to: dest)
        return name
    }

    /// Kopiuje cały projekt (z muzyką) pod nowy adres.
    public static func copyProject(from: URL, to: URL, project: Project) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
        try fm.createDirectory(at: audioURL(project: to), withIntermediateDirectories: true)
        let used = Set(project.storedTracks.map(\.fileName))
        for f in used {
            let s = audioURL(project: from).appendingPathComponent(f)
            if fm.fileExists(atPath: s.path) {
                try fm.copyItem(at: s, to: audioURL(project: to).appendingPathComponent(f))
            }
        }
        try save(project, to: to)
    }

    public static func defaultProjectURL() -> URL {
        // ~/Music nie wymaga zgody systemu (w przeciwieństwie do Dokumentów/Biurka/Pobranych)
        let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
        return music.appendingPathComponent("LDev Arena DJ", isDirectory: true)
            .appendingPathComponent("Mój projekt.\(fileExtension)", isDirectory: true)
    }

    /// Rozwija katalogi i filtruje pliki audio.
    public static func expandAudioURLs(_ urls: [URL]) -> [URL] {
        var out: [URL] = []
        for u in urls {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue {
                let items = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? []
                out += items.filter { supportedExtensions.contains($0.pathExtension.lowercased()) }
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            } else if supportedExtensions.contains(u.pathExtension.lowercased()) {
                out.append(u)
            }
        }
        return out
    }
}
