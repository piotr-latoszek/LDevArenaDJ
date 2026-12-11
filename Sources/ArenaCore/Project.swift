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

public struct Project: Codable, Equatable {
    public static let padCount = 12
    public var version: Int = 1
    public var pads: [Track?]
    public var playlists: [Playlist]
    public var settings: ProjectSettings

    public init() {
        pads = Array(repeating: nil, count: Project.padCount)
        playlists = [Playlist(name: "Przerwa")]
        settings = ProjectSettings()
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        var p = try c.decodeIfPresent([Track?].self, forKey: .pads) ?? []
        if p.count < Project.padCount { p += Array(repeating: nil, count: Project.padCount - p.count) }
        pads = Array(p.prefix(Project.padCount))
        playlists = try c.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
        if playlists.isEmpty { playlists = [Playlist(name: "Przerwa")] }
        settings = try c.decodeIfPresent(ProjectSettings.self, forKey: .settings) ?? ProjectSettings()
    }

    public var allTracks: [Track] { pads.compactMap { $0 } + playlists.flatMap(\.tracks) }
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
        let used = Set(project.allTracks.map(\.fileName))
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
