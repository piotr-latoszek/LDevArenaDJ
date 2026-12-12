import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Combine
import ArenaCore

let appController = AppController()

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var monitor: Any?
    private var lockObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let c = appController
        // W trybie meczu okna nie da się zamknąć przyciskiem (ochrona przed przypadkowym kliknięciem).
        lockObserver = c.$isLocked.receive(on: DispatchQueue.main).sink { locked in
            DispatchQueue.main.async {
                for w in NSApp.windows where w.isVisible {
                    w.standardWindowButton(.closeButton)?.isEnabled = !locked
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            for w in NSApp.windows where w.isVisible {
                w.standardWindowButton(.closeButton)?.isEnabled = !c.isLocked
            }
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { ev in
            let editingText = (ev.window?.firstResponder as? NSTextView)?.isEditable == true
            if ev.type == .keyDown {
                if editingText {
                    // W polu tekstowym klawisze piszą tekst; Esc zawsze działa jako STOP.
                    if ev.keyCode == KeyMap.escape {
                        c.stopAll()
                        ev.window?.makeFirstResponder(nil)
                        return nil
                    }
                    return ev
                }
                if c.handleKeyDown(keyCode: ev.keyCode, isRepeat: ev.isARepeat,
                                   modifiers: ev.modifierFlags, timestamp: ev.timestamp) {
                    return nil
                }
            } else if !editingText, c.handleKeyUp(keyCode: ev.keyCode, timestamp: ev.timestamp) {
                return nil
            }
            return ev
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if appController.isLocked {
            let a = NSAlert()
            a.messageText = "Zakończyć LDev Arena DJ?"
            a.informativeText = "Trwa tryb meczu (edycja zablokowana). Zamknięcie zatrzyma muzykę."
            a.addButton(withTitle: "Nie zamykaj")
            a.addButton(withTitle: "Zakończ")
            a.alertStyle = .warning
            if a.runModal() == .alertFirstButtonReturn { return .terminateCancel }
        }
        appController.saveNow()
        appController.engine.shutdown()
        return .terminateNow
    }
}

@main
struct LDevArenaDJApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Window("LDev Arena DJ", id: "main") {
            ContentView()
                .environmentObject(appController)
                .frame(minWidth: 1180, minHeight: 760)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Nowy projekt…") { ProjectPanels.newProject() }
                    .keyboardShortcut("n", modifiers: .command)
                Button("Otwórz projekt…") { ProjectPanels.open() }
                    .keyboardShortcut("o", modifiers: .command)
                Divider()
                Button("Importuj pliki do padów…") { ProjectPanels.importToPads() }
                    .keyboardShortcut("i", modifiers: .command)
                Button("Importuj pliki do playlisty…") { ProjectPanels.importToPlaylist() }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .saveItem) {
                Button("Zapisz") {
                    if appController.saveNow() { appController.banner = "Zapisano projekt „\(appController.projectName)”" }
                }
                .keyboardShortcut("s", modifiers: .command)
                Button("Zapisz jako… (kopia z muzyką)") { ProjectPanels.saveAs() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Pokaż projekt w Finderze") {
                    NSWorkspace.shared.activateFileViewerSelecting([appController.projectURL])
                }
            }
            CommandMenu("Odtwarzanie") {
                Button("Blokada edycji (tryb meczu)") { appController.setLocked(!appController.isLocked) }
                    .keyboardShortcut("l", modifiers: .command)
                Button("Test wyjścia audio") { appController.testOutput() }
                    .keyboardShortcut("t", modifiers: .command)
                Button("Pomiar opóźnienia (30 kliknięć)") { appController.runLatencyMeasurement() }
                Divider()
                Button("STOP (Spacja / Esc)") { appController.stopAll() }
                Button("Fade-out do pauzy (T)") { appController.fadeOut() }
                Button("Pauza / wznów (G)") { appController.togglePause() }
                Button("Przyciszenie (B)") { appController.toggleDuck() }
                Button("Playlista: następny (N)") { appController.playlistNext() }
                Divider()
                Button("Poprzedni zestaw padów (←)") { appController.stepBank(-1) }
                Button("Następny zestaw padów (→)") { appController.stepBank(1) }
                Button("Nowy zestaw padów") { appController.addBank() }
            }
        }
    }
}

enum ProjectPanels {
    static func savePanel(title: String, name: String) -> URL? {
        let p = NSSavePanel()
        p.title = title
        p.nameFieldStringValue = name
        p.canCreateDirectories = true
        p.isExtensionHidden = false
        p.directoryURL = appController.projectURL.deletingLastPathComponent()
        guard p.runModal() == .OK, var u = p.url else { return nil }
        if u.pathExtension != ProjectStore.fileExtension { u.appendPathExtension(ProjectStore.fileExtension) }
        return u
    }

    static func newProject() {
        guard let u = savePanel(title: "Nowy projekt", name: "Mecz.\(ProjectStore.fileExtension)") else { return }
        do { try appController.newProject(at: u) } catch { alert("Nie udało się utworzyć projektu", error) }
    }

    static func saveAs() {
        guard let u = savePanel(title: "Zapisz projekt jako (z muzyką)", name: "\(appController.projectName) kopia.\(ProjectStore.fileExtension)") else { return }
        do {
            try appController.saveProjectAs(u)
            appController.banner = "Zapisano kopię projektu z muzyką: \(u.lastPathComponent)"
        } catch { alert("Nie udało się zapisać projektu", error) }
    }

    static func open() {
        let p = NSOpenPanel()
        p.title = "Otwórz projekt (.\(ProjectStore.fileExtension))"
        p.canChooseDirectories = true
        p.canChooseFiles = true
        p.allowsMultipleSelection = false
        p.treatsFilePackagesAsDirectories = false
        p.directoryURL = appController.projectURL.deletingLastPathComponent()
        guard p.runModal() == .OK, var u = p.url else { return }
        if u.lastPathComponent == ProjectStore.jsonName { u = u.deletingLastPathComponent() }
        do { try appController.openProject(u) } catch { alert("To nie jest projekt LDev Arena DJ", error) }
    }

    static func pickAudio() -> [URL] {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.allowedContentTypes = [.audio, .folder]
        guard p.runModal() == .OK else { return [] }
        return p.urls
    }

    static func importToPads() {
        var target: Int? = nil
        if case .pad(let i) = appController.selection { target = i }
        let urls = pickAudio()
        if !urls.isEmpty { appController.assignFiles(urls, toPad: target) }
    }

    static func importToPlaylist() {
        let urls = pickAudio()
        if !urls.isEmpty { appController.addFilesToPlaylist(urls) }
    }

    static func alert(_ title: String, _ error: Error) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = error.localizedDescription
        a.runModal()
    }
}
