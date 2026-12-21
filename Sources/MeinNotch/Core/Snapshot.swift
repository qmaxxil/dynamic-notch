import AppKit
import SwiftUI

/// Rendert die Notch ohne Bildschirmaufnahme-Recht in PNGs. Der Glaseffekt selbst ist darin nicht zu sehen,
/// den zeichnet erst der Fensterserver; hier steht dafür ein heller Hintergrund.
@MainActor
enum Snapshot {
    static func writeAll(to folder: URL) throws {
        let temporary = FileManager.default.temporaryDirectory.appending(path: "meinnotch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let model = NotchModel(modules: try SampleData.modules(folder: temporary))
        let view = NSHostingView(rootView: NotchView(model: model).background(Color(white: 0.45)))
        view.frame = NSRect(origin: .zero, size: NotchModel.openSize)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = view

        try write(view, to: folder.appending(path: "geschlossen.png"))
        if let music = model.modules.lazy.compactMap({ $0 as? MusicModule }).first, let playing = music.track {
            var paused = playing
            paused.isPlaying = false
            music.set(paused)
            try write(view, to: folder.appending(path: "geschlossen-pausiert.png"))
            music.set(playing)
        }
        func first<T>(_ type: T.Type) -> T? { model.modules.lazy.compactMap { $0 as? T }.first }
        if let timer = first(TimerModule.self) {
            timer.preview(.focus(round: 2), remaining: 754)
            try write(view, to: folder.appending(path: "geschlossen-lerntimer.png"))
            timer.stop()
        }
        if let volume = first(VolumeModule.self) {
            volume.show(level: 0.6, muted: false)
            try write(view, to: folder.appending(path: "geschlossen-lautstaerke.png"))
            volume.clearPreview()
        }
        if let airpods = first(AirPodsModule.self) {
            airpods.preview(.init(left: 64, right: 17, case_: 80))
            try write(view, to: folder.appending(path: "geschlossen-airpods.png"))
            airpods.clearPreview()
        }
        if let downloads = first(DownloadsModule.self) {
            downloads.preview(0.42)
            try write(view, to: folder.appending(path: "geschlossen-download.png"))
            downloads.clearPreview()
        }
        model.isOpen = true
        if let timer = first(TimerModule.self) {
            model.selectedID = timer.id
            timer.preview(.focus(round: 2), remaining: 754)
            try write(view, to: folder.appending(path: "timer-lernen.png"))
            timer.stop()
        }
        for module in model.modules where module.showsTab {
            model.selectedID = module.id
            try write(view, to: folder.appending(path: "\(module.id).png"))
        }
        if let calendar = model.modules.lazy.compactMap({ $0 as? CalendarModule }).first {
            model.selectedID = calendar.id
            for scope in CalendarScope.allCases {
                calendar.scope = scope
                try write(view, to: folder.appending(path: "kalender-\(scope.rawValue.lowercased()).png"))
            }
            calendar.scope = .week
        }
        if let music = model.modules.lazy.compactMap({ $0 as? MusicModule }).first {
            model.selectedID = music.id
            music.set(Track(
                player: .safari, title: "Beispiel-Video", artist: "Beispiel-Kanal", isPlaying: true, duration: 754, position: 220,
                tab: .init(window: 1, url: "https://example.com")
            ))
            music.setArtwork(SampleData.image(width: 320, height: 180))
            try write(view, to: folder.appending(path: "safari.png"))
            music.previewSafariSetup()
            try write(view, to: folder.appending(path: "safari-einrichten.png"))
        }
        model.isDropping = true
        try write(view, to: folder.appending(path: "ziehen.png"))
    }

    private static func write(_ view: NSView, to url: URL) throws {
        // Vorschaubilder und Animationen abwarten.
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: url)
        print(url.lastPathComponent)
    }
}
