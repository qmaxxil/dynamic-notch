import AppKit
import SwiftUI

/// Verlauf erst nach dem Einschalten. Bleibt auch nach einem Neustart, liegt nur auf diesem Mac
/// (Application Support/MeinNotch/Zwischenablage, nur für dich lesbar). Passwort-Manager werden übersprungen.
@MainActor
final class ClipboardModule: ObservableObject, NotchModule {
    /// Die letzten 12 Kopien, drei Reihen à vier.
    static let limit = 12
    /// Im Hintergrund 15 merken. Fasst die Notch Doppelte zusammen, rücken ältere nach und es bleiben 12 sichtbar.
    static let reserve = 15
    static let defaultFolder = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/MeinNotch/Zwischenablage")
    let id = "zwischenablage"
    let title = "Zwischenablage"
    let icon = "doc.on.clipboard"
    var onLiveChange: (() -> Void)?
    var live: LiveActivity? { nil }

    struct Entry: Identifiable {
        enum Content { case text(String), image(NSImage) }
        var id = UUID()
        let content: Content
        var date = Date()
    }

    /// So steht ein Eintrag in verlauf.json. Bilder liegen als PNG daneben.
    private struct Stored: Codable {
        let id: UUID
        let date: Date
        var text: String?
        var image: String?
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var isOn: Bool
    private var lastChange = NSPasteboard.general.changeCount
    private var timer: Timer?
    @Published var search = ""
    private let folder: URL?
    private var screenshotSource: DispatchSourceFileSystemObject?
    private var seenScreenshots: Set<String> = []

    /// folder nil: nur im Arbeitsspeicher (Snapshots und Tests).
    init(folder: URL? = ClipboardModule.defaultFolder) {
        self.folder = folder
        isOn = UserDefaults.standard.bool(forKey: "zwischenablageAn")
        if isOn {
            load()
            startTimer()
            watchScreenshots()
        }
    }

    // MARK: Screenshots

    /// Wo macOS Screenshots speichert (Einstellung in der App Bildschirmfoto), sonst der Schreibtisch.
    nonisolated static var screenshotFolder: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let path = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") else { return home.appending(path: "Desktop") }
        return URL(filePath: (path as NSString).expandingTildeInPath)
    }

    /// Erkennt Screenshots an der Markierung, die macOS selbst setzt, nicht am Dateinamen.
    nonisolated static func isScreenshot(_ file: URL) -> Bool {
        guard ["png", "jpg", "jpeg", "heic"].contains(file.pathExtension.lowercased()) else { return false }
        return getxattr(file.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0
    }

    nonisolated static func screenshots(in folder: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return files.filter(isScreenshot).sorted {
            (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate ?? .distantPast) ?? .distantPast
                < (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate ?? .distantPast) ?? .distantPast
        }
    }

    /// Beobachtet den Screenshot-Ordner über Meldungen des Dateisystems, ohne Abfrage im Leerlauf.
    func watchScreenshots(in folder: URL = ClipboardModule.screenshotFolder) {
        stopScreenshots()
        seenScreenshots = Set(Self.screenshots(in: folder).map(\.path))
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            // macOS schreibt die Datei erst fertig und setzt dann die Markierung. Kurz warten.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated { self?.addNewScreenshots(in: folder) } }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        screenshotSource = source
    }

    func addNewScreenshots(in folder: URL) {
        for file in Self.screenshots(in: folder) where !seenScreenshots.contains(file.path) {
            seenScreenshots.insert(file.path)
            if let image = NSImage(contentsOf: file) { insert(.image(image)) }
        }
    }

    private func stopScreenshots() {
        screenshotSource?.cancel()
        screenshotSource = nil
    }

    var filtered: [Entry] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return Array(entries.prefix(Self.limit)) }
        return entries.filter { if case .text(let text) = $0.content { text.localizedCaseInsensitiveContains(query) } else { false } }
            .prefix(Self.limit).map { $0 }
    }

    private var listFile: URL? { folder?.appending(path: "verlauf.json") }

    private func load() {
        guard let folder, let listFile, let data = try? Data(contentsOf: listFile),
              let stored = try? JSONDecoder().decode([Stored].self, from: data) else { return }
        var loaded: [Entry] = stored.compactMap { item in
            if let text = item.text { return Entry(id: item.id, content: .text(text), date: item.date) }
            if let name = item.image, let image = NSImage(contentsOf: folder.appending(path: name)) {
                return Entry(id: item.id, content: .image(image), date: item.date)
            }
            return nil
        }
        // Doppelte Texte und Bilder von früher aufräumen, das neueste (vorderste) bleibt.
        var prints: Set<Data> = [], texts: Set<String> = []
        loaded = loaded.filter { entry in
            switch entry.content {
            case .text(let text): return texts.insert(text.trimmingCharacters(in: .whitespacesAndNewlines)).inserted
            case .image(let image): return Self.fingerprint(image).map { prints.insert($0).inserted } ?? true
            }
        }
        entries = loaded
        if loaded.count != stored.count { save() }
    }

    private func save() {
        guard let folder, let listFile else { return }
        let manager = FileManager.default
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var keep: Set<String> = ["verlauf.json"]
        let stored = entries.map { entry -> Stored in
            switch entry.content {
            case .text(let text):
                return Stored(id: entry.id, date: entry.date, text: text)
            case .image(let image):
                let name = "\(entry.id.uuidString).png"
                keep.insert(name)
                let file = folder.appending(path: name)
                if !manager.fileExists(atPath: file.path), let tiff = image.tiffRepresentation,
                   let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    manager.createFile(atPath: file.path, contents: png, attributes: [.posixPermissions: 0o600])
                }
                return Stored(id: entry.id, date: entry.date, image: name)
            }
        }
        if let data = try? JSONEncoder().encode(stored) {
            manager.createFile(atPath: listFile.path, contents: data, attributes: [.posixPermissions: 0o600])
        }
        // Bilder, die nicht mehr im Verlauf sind, wegräumen. Nur in diesem eigenen Ordner.
        for file in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? [] where !keep.contains(file) && file.hasSuffix(".png") {
            try? manager.removeItem(at: folder.appending(path: file))
        }
    }

    var view: AnyView { AnyView(ClipboardModuleView(module: self)) }

    func setOn(_ on: Bool) {
        isOn = on
        UserDefaults.standard.set(on, forKey: "zwischenablageAn")
        timer?.invalidate()
        timer = nil
        if on {
            lastChange = -1
            check()
            startTimer()
            watchScreenshots()
        } else {
            stopScreenshots()
            clear()
        }
    }

    func clear() {
        entries = []
        save()
    }

    /// board: nur Tests nehmen eine eigene, damit deine echte Zwischenablage unberührt bleibt.
    func copy(_ entry: Entry, to board: NSPasteboard = .general) {
        board.clearContents()
        switch entry.content {
        case .text(let text): board.setString(text, forType: .string)
        case .image(let image):
            // PNG und TIFF, damit WhatsApp, Mail und KI-Seiten im Browser das Bild direkt einfügen.
            if let tiff = image.tiffRepresentation {
                board.declareTypes([.png, .tiff], owner: nil)
                if let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) { board.setData(png, forType: .png) }
                board.setData(tiff, forType: .tiff)
            }
        }
        if board == .general { lastChange = board.changeCount }
        entries.removeAll { $0.id == entry.id }
        var moved = entry
        moved.date = Date()
        entries.insert(moved, at: 0)
        save()
    }

    private func startTimer() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func check() {
        let board = NSPasteboard.general
        guard board.changeCount != lastChange else { return }
        lastChange = board.changeCount
        let hidden = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"]
        let types = (board.types ?? []).map(\.rawValue)
        guard !types.contains(where: hidden.contains) else { return }
        if let text = board.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            insert(.text(text))
        } else if let image = NSImage(pasteboard: board) {
            insert(.image(image))
        }
    }

    /// Fingerabdruck eines Bildes: 16 × 16 Pixel. Gleiche Bilder aus verschiedenen Quellen (Datei, Zwischenablage) sind gleich.
    nonisolated static func fingerprint(_ image: NSImage) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 64, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .medium
        image.draw(in: NSRect(x: 0, y: 0, width: 16, height: 16))
        NSGraphicsContext.restoreGraphicsState()
        guard let bytes = rep.bitmapData else { return nil }
        // Grob runden, damit winzige Unterschiede der Kodierung nicht zählen.
        return Data((0..<(16 * 16 * 4)).map { bytes[$0] / 8 }) + Data("\(Int(image.size.width))x\(Int(image.size.height))".utf8)
    }

    /// Gleich, wenn sie sich nur durch Leerzeichen und Umbrüche am Anfang oder Ende unterscheiden.
    nonisolated static func sameText(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespacesAndNewlines) == b.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isSame(_ entry: Entry, as content: Entry.Content, print: Data?) -> Bool {
        switch (entry.content, content) {
        case (.text(let a), .text(let b)): Self.sameText(a, b)
        case (.image(let a), .image): print != nil && Self.fingerprint(a) == print
        default: false
        }
    }

    func insert(_ content: Entry.Content) {
        // Gibt es den Eintrag schon, rutscht er nur nach vorne, statt doppelt dazustehen.
        let print: Data? = if case .image(let image) = content { Self.fingerprint(image) } else { nil }
        entries.removeAll { isSame($0, as: content, print: print) }
        entries.insert(Entry(content: content), at: 0)
        if entries.count > Self.reserve { entries.removeLast(entries.count - Self.reserve) }
        save()
    }
}

private struct ClipboardModuleView: View {
    @ObservedObject var module: ClipboardModule
    @State private var copied: UUID?

    var body: some View {
        if module.entries.isEmpty {
            VStack(spacing: 12) {
                Text(module.isOn ? "Kopier etwas, dann erscheint es hier" : "Merkt sich deine letzten \(ClipboardModule.limit) Kopien und Screenshots, auch nach einem Neustart")
                    .font(.system(size: 14, weight: .medium))
                if !module.isOn {
                    Button("Verlauf einschalten") { module.setOn(true) }.buttonStyle(PillButtonStyle())
                    Text("Bleibt nur auf diesem Mac. Passwörter aus Passwort-Managern werden nie gespeichert.")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                }
            }
        } else {
            VStack(spacing: 8) {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(module.filtered) { entry in
                            Button {
                                copied = entry.id
                                module.copy(entry)
                            } label: { card(entry) }
                            .buttonStyle(.plain)
                        }
                    }
                }
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Image(systemName: "magnifyingglass").font(.system(size: 10))
                        TextField("Suchen", text: $module.search).textFieldStyle(.plain)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .frame(width: 170)
                    .background(.white.opacity(0.1), in: .capsule)
                    Text("Letzte \(min(module.entries.count, ClipboardModule.limit)) von \(ClipboardModule.limit) · Antippen kopiert").foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    Button("Leeren") { module.clear() }.buttonStyle(.plain)
                    Button("Ausschalten") { module.setOn(false) }.buttonStyle(.plain).padding(.leading, 12)
                }
                .font(.system(size: 11, weight: .medium))
            }
        }
    }

    private func card(_ entry: ClipboardModule.Entry) -> some View {
        Group {
            switch entry.content {
            case .text(let text):
                Text(text.prefix(200)).font(.system(size: 11)).multilineTextAlignment(.leading).lineLimit(3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .image(let image):
                Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .frame(height: 58)
        .background(.white.opacity(copied == entry.id ? 0.28 : 0.1), in: .rect(cornerRadius: 11, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if copied == entry.id {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).padding(6)
            }
        }
        .contentShape(.rect)
    }
}
