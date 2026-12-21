import AppKit
import SwiftUI

/// Erfundene Inhalte für Snapshots und Selbsttest, nie in der laufenden App.
@MainActor
enum SampleData {
    static func image(width: Int, height: Int) -> NSImage {
        NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            NSGradient(colors: [.systemPink, .systemIndigo, .systemTeal])!.draw(in: rect, angle: 60)
            return true
        }
    }

    static func write(_ image: NSImage, as type: NSBitmapImageRep.FileType, to url: URL) throws {
        let bitmap = NSBitmapImageRep(cgImage: image.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
        try bitmap.representation(using: type, properties: [:])!.write(to: url)
    }

    static func files(in folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let photo = folder.appending(path: "Strandfoto.png"), note = folder.appending(path: "Notiz.txt")
        let letter = folder.appending(path: "Brief.docx")
        try write(image(width: 3000, height: 1800), as: .png, to: photo)
        try String(repeating: "Grüße aus der Notch: äöü ß €.\n", count: 120).write(to: note, atomically: true, encoding: .utf8)
        let text = NSAttributedString(string: "Sehr geehrte Damen und Herren,\nhier ist mein Brief.", attributes: [.font: NSFont.systemFont(ofSize: 14)])
        try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]).write(to: letter)
        return [photo, note, letter]
    }

    /// Erfundene Termine über die aktuelle Woche verteilt.
    static func sampleWeek() -> [Meeting] {
        let monday = CalendarMath.range(.week, around: Date()).start
        func at(_ day: Int, _ hour: Double) -> Date { monday.addingTimeInterval(Double(day) * 86400 + hour * 3600) }
        let entries: [(Int, Double, Double, String, Color, Bool)] = [
            (0, 9, 0.5, "Team-Besprechung", .green, true), (0, 14, 1, "Vorlesung", .blue, false),
            (1, 10, 1, "Zahnarzt", .orange, false), (2, 8.5, 2, "Lernen", .purple, false), (2, 18, 1.5, "Sport", .red, false),
            (3, 11, 0.5, "Call mit Lisa", .green, true), (4, 16, 2, "Projekt", .blue, false), (5, 20, 3, "Geburtstag Tom", .pink, false),
        ]
        var meetings = entries.enumerated().map { index, entry in
            Meeting(id: "\(index)", title: entry.3, start: at(entry.0, entry.1), end: at(entry.0, entry.1 + entry.2), color: entry.4,
                    joinURL: entry.5 ? URL(string: "https://meet.google.com/abc") : nil)
        }
        meetings.append(Meeting(id: "u", title: "Urlaub", start: at(6, 0), end: at(7, 0), isAllDay: true, color: .teal))
        return meetings
    }

    static func modules(folder: URL) throws -> [NotchModule] {
        let music = MusicModule(listens: false), files = FilesModule(workFolder: folder), calendar = CalendarModule()
        let clipboard = ClipboardModule(folder: nil), timer = TimerModule()
        music.set(Track(player: .music, title: "Beispiel-Lied", artist: "Beispiel-Band", isPlaying: true, duration: 214, position: 71, shuffle: true, repeatMode: .one))
        music.setArtwork(image(width: 300, height: 300))
        files.add(try Self.files(in: folder.appending(path: "Quelle")))
        calendar.preview(sampleWeek(), focus: Date())
        for text in ["Termin Freitag 14 Uhr", "IBAN bitte per Mail", "Danke dir!", "Hauptstraße 12, Berlin", "Kapitel 3 lesen", "git status", "Passt, bis gleich", "Milch, Eier, Brot", "https://www.apple.com/de/", "Bis morgen um 9 Uhr!"] { clipboard.insert(.text(text)) }
        clipboard.insert(.image(image(width: 300, height: 200)))
        AirPodsBattery.shared.battery = .init(left: 64, right: 17, case_: 80)
        return [music, files, calendar, clipboard, timer, LoudnessModule(watch: false), AirPodsModule(watch: false),
                DownloadsModule(folder: folder, watch: false)]
    }
}
