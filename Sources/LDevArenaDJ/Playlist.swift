import SwiftUI
import ArenaCore

struct PlaylistPanel: View {
    @EnvironmentObject var c: AppController
    @State private var dropTarget = false
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        let pl = c.activePlaylist
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "music.note.list").foregroundStyle(Theme.accent)
                Menu {
                    ForEach(c.project.playlists) { p in
                        Button(p.name) { c.selectPlaylist(p.id) }
                    }
                    if !c.isLocked {
                        Divider()
                        Button("Nowa playlista") { c.addPlaylist() }
                        Button("Zmień nazwę…") { newName = pl?.name ?? ""; renaming = true }
                        if c.project.playlists.count > 1, let id = pl?.id {
                            Button("Usuń tę playlistę", role: .destructive) { c.removePlaylist(id) }
                        }
                    }
                } label: {
                    Text(pl?.name ?? "Playlista").font(.system(size: 15, weight: .heavy))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer()
                if let pl {
                    Toggle(isOn: Binding(get: { pl.autoAdvance }, set: { c.setAutoAdvance(pl.id, $0) })) {
                        Text("Auto").font(.system(size: 12, weight: .semibold))
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Automatycznie odtwarzaj następny utwór")
                }
            }
            if renaming {
                HStack {
                    TextField("Nazwa playlisty", text: $newName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { commitRename() }
                    Button("OK") { commitRename() }
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        if let pl {
                            ForEach(Array(pl.tracks.enumerated()), id: \.element.id) { i, t in
                                PlaylistRow(playlist: pl, index: i, track: t, transport: c.transport)
                                    .id(t.id)
                            }
                        }
                        if (pl?.tracks.isEmpty ?? true) {
                            Text(c.isLocked ? "Playlista jest pusta" : "Przeciągnij tu pliki muzyczne\n(lub ⇧⌘I)")
                                .multilineTextAlignment(.center)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.faint)
                                .frame(maxWidth: .infinity, minHeight: 120)
                        }
                    }
                }
                .onChange(of: c.playlistIndex) { _, idx in
                    if let idx, let pl, pl.tracks.indices.contains(idx) {
                        withAnimation { proxy.scrollTo(pl.tracks[idx].id, anchor: .center) }
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.2)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(dropTarget ? Theme.accent : .clear, lineWidth: 2))
            .dropDestination(for: URL.self) { urls, _ in
                c.addFilesToPlaylist(urls)
                return true
            } isTargeted: { dropTarget = $0 }

            ConsoleButton(title: c.playlistIndex == nil ? "START PLAYLISTY" : "NASTĘPNY UTWÓR", key: "N",
                          systemImage: "play.fill", color: Theme.accent.opacity(0.75), height: 58) {
                c.playlistNext()
            }
            if let pl, !pl.tracks.isEmpty {
                let total = pl.tracks.compactMap { c.durations[$0.id] }.reduce(0, +)
                Text("\(pl.tracks.count) utworów · \(formatTime(total))")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.dim)
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
    }

    func commitRename() {
        if let id = c.activePlaylist?.id, !newName.trimmingCharacters(in: .whitespaces).isEmpty {
            c.renamePlaylist(id, newName)
        }
        renaming = false
    }
}

struct PlaylistRow: View {
    let playlist: Playlist
    let index: Int
    let track: Track
    @ObservedObject var transport: TransportModel
    @EnvironmentObject var c: AppController

    var isPlaying: Bool { transport.isActive && transport.source == .playlist(playlist.id, index) }
    var isNext: Bool { !isPlaying && c.playlistIndex.map { $0 + 1 == index } ?? (index == 0) }
    var isSelected: Bool { !c.isLocked && c.selection == .playlistItem(playlist.id, track.id) }

    var body: some View {
        HStack(spacing: 8) {
            PressArea(action: { ts in c.playPlaylistItem(index, playlistID: playlist.id, eventTime: ts) }) { pressed in
                Image(systemName: isPlaying ? "speaker.wave.2.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(isPlaying ? Theme.color(track.colorIndex) : Theme.panel2))
                    .scaleEffect(pressed ? 0.9 : 1)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(index + 1). \(track.name)")
                    .font(.system(size: 13, weight: isPlaying ? .heavy : .semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(c.durations[track.id].map { formatTime($0) } ?? "…")
                    if isNext { Text("NASTĘPNY").foregroundStyle(Theme.accent) }
                    stateView
                }
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.dim)
                if isPlaying {
                    GeometryReader { g in
                        Capsule().fill(Theme.color(track.colorIndex))
                            .frame(width: g.size.width * (transport.duration > 0 ? min(1, transport.elapsed / transport.duration) : 0), height: 3)
                    }
                    .frame(height: 3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 8).fill(isPlaying ? Theme.color(track.colorIndex).opacity(0.22) : (isSelected ? Theme.panel2 : .clear)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(isSelected ? Color.white.opacity(0.7) : .clear))
        .contentShape(Rectangle())
        .onTapGesture { if !c.isLocked { c.selection = .playlistItem(playlist.id, track.id) } }
        .contextMenu {
            if !c.isLocked {
                Button("Edytuj") { c.selection = .playlistItem(playlist.id, track.id) }
                Button("Przesuń w górę") { c.movePlaylistItems(playlist.id, from: [index], to: max(0, index - 1)) }
                    .disabled(index == 0)
                Button("Przesuń w dół") { c.movePlaylistItems(playlist.id, from: [index], to: index + 2) }
                    .disabled(index >= playlist.tracks.count - 1)
                Divider()
                Button("Usuń z playlisty", role: .destructive) { c.removePlaylistItems(playlist.id, at: [index]) }
            }
        }
    }

    @ViewBuilder var stateView: some View {
        switch c.loadStates[track.id] {
        case .loading?: Text("ładowanie").foregroundStyle(Theme.warn)
        case .failed(let m)?: Text("BŁĄD").foregroundStyle(Theme.danger).help(m)
        default: EmptyView()
        }
    }
}
