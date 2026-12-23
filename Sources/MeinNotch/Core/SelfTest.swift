import AppKit
import PDFKit
import WebKit

/// `./run.sh test`: prüft die Datei-Aktionen in einem Temp-Ordner, ohne Berechtigungen und ohne XCTest.
@MainActor
enum SelfTest {
    static func run() -> Bool {
        let root = FileManager.default.temporaryDirectory.appending(path: "meinnotch-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var failures = 0
        func check(_ name: String, _ passed: @autoclosure () throws -> Bool) {
            var result = false, reason = ""
            do { result = try passed() } catch { reason = " (\(error.localizedDescription))" }
            print("\(result ? "OK    " : "FEHLER") \(name)\(reason)")
            if !result { failures += 1 }
        }
        do {
            let out = root.appending(path: "Ergebnis")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            let files = try SampleData.files(in: root.appending(path: "Quelle"))
            let originals = try files.map { try Data(contentsOf: $0) }
            let photo = files[0], note = files[1], letter = files[2]

            let notePDF = try FileActions.makePDF(from: [note], in: out)
            check("Text → PDF, mehrseitig, mit Umlauten", {
                let pdf = PDFDocument(url: notePDF)
                return (pdf?.pageCount ?? 0) >= 2 && pdf?.string?.contains("Grüße aus der Notch: äöü ß €") == true
            }())
            check("Word → PDF", try PDFDocument(url: FileActions.makePDF(from: [letter], in: out))?.string?.contains("mein Brief") == true)
            let photoPDF = try FileActions.makePDF(from: [photo], in: out)
            check("Querformat-Bild → A4 quer", PDFDocument(url: photoPDF)?.page(at: 0)?.bounds(for: .mediaBox).size == CGSize(width: 842, height: 595))
            let merged = try FileActions.makePDF(from: [photo, notePDF, letter], in: out)
            check("Gemischt → ein PDF, Reihenfolge stimmt", {
                let pdf = PDFDocument(url: merged), count = pdf?.pageCount ?? 0
                return count == 2 + (PDFDocument(url: notePDF)?.pageCount ?? -9)
                    && pdf?.page(at: 0)?.string?.isEmpty != false
                    && pdf?.page(at: count - 1)?.string?.contains("mein Brief") == true
            }())
            check("Einzelnes PDF wird abgelehnt", (try? FileActions.makePDF(from: [notePDF], in: out)) == nil)
            check("Unbekannter Typ wird abgelehnt", {
                let odd = root.appending(path: "x.bin")
                try? Data([1, 2]).write(to: odd)
                return (try? FileActions.makePDF(from: [odd], in: out)) == nil
            }())

            let small = try FileActions.shrinkImage(photo, in: out)
            check("Bild verkleinert auf 2000 px", {
                let rep = NSBitmapImageRep(data: (try? Data(contentsOf: small)) ?? Data())
                return rep?.pixelsWide == 2000 && rep?.pixelsHigh == 1200
            }())

            let archive = try FileActions.zip(files, in: out)
            let unzipped = root.appending(path: "Entpackt")
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/ditto")
            process.arguments = ["-x", "-k", archive.path, unzipped.path]
            try process.run()
            process.waitUntilExit()
            check("ZIP enthält alle Dateien unverändert", {
                files.indices.allSatisfy { (try? Data(contentsOf: unzipped.appending(path: files[$0].lastPathComponent))) == originals[$0] }
            }())

            let first = try FileActions.copy(note, to: out), second = try FileActions.copy(note, to: out)
            check("Kopieren überschreibt nichts", first.lastPathComponent == "Notiz.txt" && second.lastPathComponent == "Notiz 2.txt")
            check("Originale unverändert", try files.map { try Data(contentsOf: $0) } == originals)
            let moved = try FileActions.move(second, to: root)
            check("Verschieben", FileManager.default.fileExists(atPath: moved.path) && !FileManager.default.fileExists(atPath: second.path))

            // Der Weg einer losgelassenen Datei: Datei aus dem Finder und Bild aus dem Browser.
            let module = FilesModule(workFolder: root.appending(path: "Ablage"))
            let browserImage = NSItemProvider()
            let imageData = try Data(contentsOf: photo)
            browserImage.registerDataRepresentation(forTypeIdentifier: "public.png", visibility: .all) { done in
                done(imageData, nil)
                return nil
            }
            var finished = false
            Task {
                let dropped = await module.load([NSItemProvider(object: note as NSURL), browserImage])
                await module.perform(.pdf, on: dropped)
                finished = true
            }
            let deadline = Date().addingTimeInterval(10)
            while !finished, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            check("Loslassen auf „Als PDF“ legt das PDF in die Ablage", {
                module.items.count == 1 && module.selection == Set(module.items) && module.status?.isError == false
                    && (PDFDocument(url: module.items[0])?.pageCount ?? 0) >= 3
            }())
            check("AirDrop ist verfügbar", NSSharingService(named: .sendViaAirDrop)?.canPerform(withItems: [note]) == true)
            check("Zoom-Link erkannt", Meeting.joinURL(in: [nil, "Raum 3", "Los: https://us02web.zoom.us/j/123?pwd=x"])?.host() == "us02web.zoom.us")
            check("Falscher Zoom-Link ignoriert", Meeting.joinURL(in: ["https://zoom.us.example.com/j/1"]) == nil)
            let music = MusicModule(listens: false)
            music.set(Track(player: .music, title: "A", artist: "B", isPlaying: true))
            let whilePlaying = music.live?.priority
            music.set(Track(player: .music, title: "A", artist: "B", isPlaying: false))
            check("Pausierte Musik bleibt in der Leiste", whilePlaying == 30 && music.live?.priority == 8)
            music.set(nil)
            let answer = AppleScript.withoutFinalNewline("paused\nLied\nBand\nAlbum\n214000\n71000\n\n")
            let parsed = MusicModule.parse(answer, player: .music)
            check("Antwort der Musik-App ohne Cover-Adresse", parsed?.title == "Lied" && parsed?.isPlaying == false && parsed?.duration == 214 && parsed?.position == 71)
            let full = MusicModule.parse("playing\nLied\nBand\nAlbum\n214000\n71000\n\ntrue\none", player: .music)
            let spotify = MusicModule.parse("paused\nLied\nBand\nAlbum\n214000\n71000\nhttps://x/y.jpg\nfalse\ntrue", player: .spotify)
            check("Zufall und Wiederholen gelesen", full?.shuffle == true && full?.repeatMode == .one && spotify?.shuffle == false && spotify?.repeatMode == .all
                && parsed?.shuffle == nil)
            check("Wiederholen: aus → Playlist → Lied → aus, Spotify ohne Lied", RepeatMode.off.next(for: .music) == .all && RepeatMode.all.next(for: .music) == .one
                && RepeatMode.one.next(for: .music) == .off && RepeatMode.all.next(for: .spotify) == .off)
            let known = Track(player: .music, title: "Lied", artist: "Band", isPlaying: true, shuffle: true, repeatMode: .one)
            let notice = Track(player: .music, title: "Lied", artist: "Band", isPlaying: false)
            let stale = Track(player: .music, title: "Lied", artist: "Band", isPlaying: true, shuffle: false, repeatMode: .off)
            let kept = MusicModule.keepingModes(notice, from: known, pendingUntil: .distantPast)
            let afterClick = MusicModule.keepingModes(stale, from: known, pendingUntil: Date() + 1)
            let later = MusicModule.keepingModes(stale, from: known, pendingUntil: Date() - 1)
            check("Zufall/Wiederholen flackern nicht nach dem Klick", kept?.shuffle == true && kept?.repeatMode == RepeatMode.one
                && afterClick?.shuffle == true && later?.shuffle == false && later?.repeatMode == .off)
            check("Musik-Abfrage ist gültiges AppleScript", Player.musicApps.filter { $0.appURL != nil }.allSatisfy {
                NSAppleScript(source: MusicModule.fetchScript(for: $0))?.compileAndReturnError(nil) == true })
            check("Antwort ohne Länge (Radio)", MusicModule.parse("playing\nSender\n", player: .music)?.isPlaying == true)
            let now = Date()
            check("Zuletzt gespielter Player bleibt bei Pause", MusicModule.playedLater(.safari, than: .music, lastPlayed: [.music: now - 60, .safari: now], current: .music)
                && !MusicModule.playedLater(.safari, than: .music, lastPlayed: [.music: now, .safari: now - 60], current: .safari)
                && MusicModule.playedLater(.safari, than: .music, lastPlayed: [.safari: now], current: .music)
                && MusicModule.playedLater(.music, than: .safari, lastPlayed: [:], current: .music))
            let line = "T\t1\thttps://x.de/\t{\"title\":\"Lied\",\"artist\":\"x.de\",\"artwork\":\"\",\"playing\":false,\"unknown\":true,\"duration\":0,\"position\":0}\nK\n"
            let quiet = SafariMedia.parse(line, previous: nil, audio: false), loud = SafariMedia.parse(line, previous: nil, audio: true)
            if case .track(let a) = quiet, case .track(let b) = loud { check("Safari-Seite ohne Status: Ton entscheidet", !a.isPlaying && b.isPlaying) } else { check("Safari-Seite ohne Status: Ton entscheidet", false) }
            check("Safari-Video überlebt einzelne leere Antworten", !MusicModule.shouldClearSafari(misses: 2, hasAudio: false)
                && !MusicModule.shouldClearSafari(misses: 9, hasAudio: true) && MusicModule.shouldClearSafari(misses: 3, hasAudio: false))
            check("Ohne Musik ist die Leiste leer", music.live == nil)
            let clipFolder = root.appending(path: "zwischenablage")
            let wasOn = UserDefaults.standard.object(forKey: "zwischenablageAn")
            UserDefaults.standard.set(true, forKey: "zwischenablageAn")
            let clipA = ClipboardModule(folder: clipFolder)
            clipA.insert(.text("Hallo Welt"))
            clipA.insert(.image(NSImage(size: NSSize(width: 8, height: 8), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }))
            let clipB = ClipboardModule(folder: clipFolder)
            clipB.search = "welt"
            let mode = (try? FileManager.default.attributesOfItem(atPath: clipFolder.appending(path: "verlauf.json").path))?[.posixPermissions] as? Int
            check("Zwischenablage bleibt nach Neustart (Text und Bild, nur für dich lesbar)", clipB.entries.count == 2
                && clipB.filtered.count == 1 && mode == 0o600)
            for index in 1...30 { clipB.insert(.text("Kopie \(index)")) }
            let reloaded = ClipboardModule(folder: clipFolder)
            check("Zwischenablage zeigt 12 und merkt sich 15", reloaded.entries.count == 15 && reloaded.filtered.count == 12
                && clipB.entries.first.map { if case .text("Kopie 30") = $0.content { true } else { false } } == true)
            clipB.search = ""
            for index in 27...30 { clipB.insert(.text("Kopie \(index)")) }
            check("Zwischenablage: nach Doppelten bleiben trotzdem 12 sichtbar", clipB.filtered.count == 12)
            clipB.clear()
            check("Zwischenablage leeren löscht auch die Bilder", ClipboardModule(folder: clipFolder).entries.isEmpty
                && ((try? FileManager.default.contentsOfDirectory(atPath: clipFolder.path)) ?? []).filter { $0.hasSuffix(".png") }.isEmpty)
            let shots = root.appending(path: "screenshots")
            try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
            func png(_ name: String, screenshot: Bool) throws {
                let file = shots.appending(path: name)
                let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { NSColor.blue.setFill(); $0.fill(); return true }
                try NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: file)
                if screenshot {
                    let marker = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
                    _ = marker.withUnsafeBytes { setxattr(file.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, marker.count, 0, 0) }
                }
            }
            try png("alt.png", screenshot: true)
            let shotModule = ClipboardModule(folder: clipFolder)
            shotModule.clear()
            shotModule.watchScreenshots(in: shots)
            try png("Screenshot neu.png", screenshot: true)
            try png("Foto.png", screenshot: false)
            shotModule.addNewScreenshots(in: shots)
            let isImage = shotModule.entries.first.map { if case .image = $0.content { true } else { false } } ?? false
            check("Screenshots: nur neue Screenshots landen als Bild in der Liste", shotModule.entries.count == 1 && isImage)
            // Eigene Zwischenablage für den Test, deine echte bleibt unberührt.
            let board = NSPasteboard(name: NSPasteboard.Name("local.meinnotch.selbsttest"))
            shotModule.copy(shotModule.entries[0], to: board)
            let copiedPNG = board.data(forType: .png) != nil
            board.releaseGlobally()
            check("Screenshots: Klick kopiert das Bild als PNG", copiedPNG)
            let red = NSImage(size: NSSize(width: 20, height: 10), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
            let redAgain = NSImage(data: NSBitmapImageRep(data: red.tiffRepresentation!)!.representation(using: .png, properties: [:])!)!
            shotModule.insert(.image(red))
            shotModule.insert(.text("Zwischendurch"))
            shotModule.insert(.image(redAgain))
            check("Zwischenablage: gleiches Bild nur einmal", shotModule.entries.count == 3
                && shotModule.entries.first.map { if case .image = $0.content { true } else { false } } == true)
            shotModule.insert(.text("Hallo"))
            shotModule.insert(.text("Hallo \n"))
            let hallo = shotModule.entries.filter { if case .text(let text) = $0.content { ClipboardModule.sameText(text, "Hallo") } else { false } }.count
            check("Zwischenablage: gleicher Text nur einmal, auch mit Leerzeichen am Ende", hallo == 1)
            shotModule.clear()
            UserDefaults.standard.set(wasOn, forKey: "zwischenablageAn")
            let profiler = #"{"SPBluetoothDataType":[{"device_connected":[{"AirPods Pro":{"device_minorType":"Headphones","device_batteryLevelLeft":"64%","device_batteryLevelRight":"17%","device_batteryLevelCase":"80%"}}],"device_not_connected":[{"Maus":{"device_minorType":"Mouse"}}]}]}"#
            let battery = AirPodsModule.parse(Data(profiler.utf8))
            check("AirPods: Akku links, rechts und Case gelesen", battery == .init(left: 64, right: 17, case_: 80) && battery?.lowest == 17)
            check("AirPods: ohne verbundene Kopfhörer nichts", AirPodsModule.parse(Data(#"{"SPBluetoothDataType":[{"device_not_connected":[]}]}"#.utf8)) == nil)
            let pods = AirPodsModule(watch: false)
            pods.evaluate(.init(left: 80, right: 75, case_: 50))
            let quietWhenFull = pods.live == nil
            pods.evaluate(.init(left: 80, right: 19, case_: 50))
            let warnsLow = pods.live?.priority == 95
            pods.clearPreview()
            pods.evaluate(.init(left: 80, right: 18, case_: 50))
            check("AirPods: meldet erst unter 20 % und nur einmal", quietWhenFull && warnsLow && pods.live == nil)
            check("AirPods: nur alle 20 Minuten auslesen", AirPodsModule.interval == 1200)
            let pausedMusic = Track(player: .music, title: "A", artist: "", isPlaying: false)
            let pausedSafari = Track(player: .safari, title: "B", artist: "", isPlaying: false)
            let both: [Player: Track] = [.music: pausedMusic, .safari: pausedSafari]
            let newerMusic: [Player: Date] = [.music: Date(), .safari: Date().addingTimeInterval(-60)]
            check("Musik: bei Pause bleibt die angezeigte Quelle",
                  MusicModule.pick(both, order: [.music, .safari], shown: .safari, lastPlayed: newerMusic)?.player == .safari)
            var playingMusic = pausedMusic
            playingMusic.isPlaying = true
            check("Musik: was spielt, gewinnt",
                  MusicModule.pick([.music: playingMusic, .safari: pausedSafari], order: [.music, .safari], shown: .safari, lastPlayed: [:])?.player == .music)
            check("Musik: Quelle mit Seite", Track(player: .safari, title: "", artist: "", isPlaying: false,
                  tab: SafariMedia.Tab(window: 1, url: "https://www.youtube.com/watch?v=1")).source == "Safari · youtube.com")
            let loudness = LoudnessModule(watch: false)
            loudness.evaluate(volume: 0.9, headphones: false)
            let speakersQuiet = loudness.live == nil
            loudness.evaluate(volume: 0.75, headphones: true)
            let underLimitQuiet = loudness.live == nil
            loudness.evaluate(volume: 0.85, headphones: true)
            let warns = loudness.live?.priority == 85
            loudness.clearPreview()
            loudness.evaluate(volume: 0.9, headphones: true)
            check("Laut-Warnung: nur mit Kopfhörern über 80 %, nur einmal", speakersQuiet && underLimitQuiet && warns && loudness.live == nil)
            let downloads = root.appending(path: "downloads")
            try FileManager.default.createDirectory(at: downloads.appending(path: "film.mp4.download"), withIntermediateDirectories: true)
            let noDownload = DownloadsModule.progress(in: root.appending(path: "leer")) == nil
            (["DownloadEntryProgressBytesSoFar": 25, "DownloadEntryProgressTotalToLoad": 100] as NSDictionary)
                .write(to: downloads.appending(path: "film.mp4.download/Info.plist"), atomically: true)
            check("Downloads: Fortschritt aus Safari gelesen", noDownload && DownloadsModule.progress(in: downloads) == .some(0.25))
            check("Lerntimer: 25 lernen, 5 Pause, nach 4 Runden 15", TimerModule.next(after: .focus(round: 1))! == (.pause(round: 1), 5)
                && TimerModule.next(after: .focus(round: 4))! == (.pause(round: 4), 15) && TimerModule.next(after: .pause(round: 4))! == (.focus(round: 5), 25)
                && TimerModule.next(after: .simple) == nil)
            let savedTab = UserDefaults.standard.string(forKey: "letzterTab")
            UserDefaults.standard.set("kalender", forKey: "letzterTab")
            let reopened = NotchModel(modules: AppModules.all()).selectedID
            UserDefaults.standard.set("gibtsnicht", forKey: "letzterTab")
            let fallback = NotchModel(modules: AppModules.all()).selectedID
            UserDefaults.standard.set(savedTab, forKey: "letzterTab")
            check("Notch öffnet mit dem zuletzt benutzten Tab", reopened == "kalender" && fallback == AppModules.all().first?.id)
            let math = CalendarMath.calendar
            let wednesday = math.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 15))!
            let week = CalendarMath.range(.week, around: wednesday), month = CalendarMath.range(.month, around: wednesday)
            check("Kalender: Woche geht von Montag bis Sonntag", math.component(.weekday, from: week.start) == 2
                && CalendarMath.days(in: week).count == 7 && math.component(.day, from: week.start) == 21)
            check("Kalender: Monat zeigt ganze Wochen", CalendarMath.days(in: month).count % 7 == 0
                && math.component(.day, from: month.start) == 30 && math.component(.weekday, from: month.start) == 2)
            let night = Meeting(id: "n", title: "Nacht", start: wednesday + 8 * 3600, end: wednesday + 12 * 3600)
            check("Kalender: Termin über Mitternacht an beiden Tagen", night.overlaps(wednesday, calendar: math)
                && night.overlaps(wednesday + 86400, calendar: math) && !night.overlaps(wednesday + 2 * 86400, calendar: math))
            let begin = Date(), delay = HoverTuning.closeDelay
            check("Notch bleibt nach dem Rausfahren offen, Rückkehr setzt die Zeit zurück", {
                var countdown = CloseCountdown()
                return !countdown.shouldClose(isInside: false, now: begin)
                    && !countdown.shouldClose(isInside: false, now: begin + delay - 0.1)
                    && !countdown.shouldClose(isInside: true, now: begin + delay)
                    && !countdown.shouldClose(isInside: false, now: begin + delay + 0.1)
                    && !countdown.shouldClose(isInside: false, now: begin + 2 * delay)
                    && countdown.shouldClose(isInside: false, now: begin + 2 * delay + 0.2)
            }())
            try testSafari(in: root, check: { check($0, $1) })
        } catch {
            check("Ablauf (\(error.localizedDescription))", false)
        }
        print(failures == 0 ? "Alles bestanden" : "\(failures) Fehler")
        return failures == 0
    }

    /// Führt genau die Skripte aus, die auch Safari bekommt, in einer WebKit-Seite mit stiller Tondatei.
    private static func testSafari(in root: URL, check: (String, Bool) -> Void) throws {
        func little(_ value: UInt32, _ bytes: Int) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0.prefix(bytes)) } }
        let samples = 8000 * 100
        var wav = Data("RIFF".utf8) + little(UInt32(36 + samples), 4) + Data("WAVEfmt ".utf8) + little(16, 4)
        wav += little(1, 2) + little(1, 2) + little(8000, 4) + little(8000, 4) + little(1, 2) + little(8, 2)
        wav += Data("data".utf8) + little(UInt32(samples), 4) + Data(repeating: 128, count: samples)
        try wav.write(to: root.appending(path: "still.wav"))
        let page = root.appending(path: "seite.html")
        try """
        <title>(3) Titel aus der Seite - YouTube</title><meta property="og:image" content="/bild.jpg">
        <video id="clip" src="still.wav" muted loop autoplay style="width:900px;height:600px"></video>
        <video id="film" src="still.wav" autoplay style="width:300px;height:200px"></video>
        """.write(to: page, atomically: true, encoding: .utf8)

        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 900), configuration: configuration)
        // Ohne Fenster lädt WebKit keine Medien.
        let window = NSWindow(contentRect: web.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderBack(nil)
        defer { window.close() }
        web.loadFileURL(page, allowingReadAccessTo: root)
        func run(_ script: String) -> String {
            var answer: String?
            web.evaluateJavaScript(script) { value, error in answer = value as? String ?? "Fehler: \(String(describing: error))" }
            let deadline = Date().addingTimeInterval(3)
            while answer == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            return answer ?? "Zeitüberschreitung"
        }
        func read() -> Track? {
            let line = "T\t7\thttps://www.youtube.com/watch?v=1\t\(run(SafariMedia.readScript))\nK\n"
            guard case .track(let track) = SafariMedia.parse(line, previous: nil) else { return nil }
            return track
        }
        func wait(_ condition: (Track) -> Bool) -> Track? {
            let deadline = Date().addingTimeInterval(8)
            while Date() < deadline {
                if let track = read(), condition(track) { return track }
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            }
            return nil
        }
        let ready = Date().addingTimeInterval(8)
        while run("String([].every.call(document.querySelectorAll('video'),e=>e.readyState>2)&&document.querySelectorAll('video').length==2)") != "true", Date() < ready {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        _ = run("document.querySelectorAll('video').forEach(e=>{e.play()});''")
        let playing = wait { $0.isPlaying && $0.position > 0.2 }
        check("Safari: laufendes Video erkannt, Länge stimmt", playing.map { abs($0.duration - 100) < 1 } ?? false)
        check("Safari: Titel aufgeräumt", playing?.title == "Titel aus der Seite")
        _ = run("navigator.mediaSession.metadata=new MediaMetadata({title:'Film \"A\"',artist:'Kanal',artwork:[{src:'https://example.com/a.jpg'}]});''")
        let named = read()
        check("Safari: Titel, Kanal und Bild vom Player", named?.title == "Film \"A\"" && named?.artist == "Kanal" && named?.artworkURL == "https://example.com/a.jpg")
        _ = run(SafariMedia.Command.seek(50).script)
        check("Safari: Springen", wait { $0.position >= 50 && $0.position < 58 } != nil)
        _ = run(SafariMedia.Command.skip(-10).script)
        check("Safari: 10 Sekunden zurück", wait { $0.position >= 40 && $0.position < 49 } != nil)
        _ = run(SafariMedia.Command.toggle.script)
        check("Safari: Pause", wait { !$0.isPlaying } != nil)
        _ = run(SafariMedia.Command.toggle.script)
        check("Safari: Weiter", wait(\.isPlaying) != nil)
        _ = run("document.getElementById('film').remove();''")
        check("Safari: Musikseite ohne sichtbaren Player", read()?.title == "Film \"A\"")
        _ = run("navigator.mediaSession.metadata=null;''")
        check("Safari: stummer Vorschauclip zählt nicht", run(SafariMedia.readScript).hasPrefix("#"))
        if case .javaScriptDisabled = SafariMedia.parse("E\nE\n", previous: nil) { check("Safari: fehlende Einstellung erkannt", true) }
        else { check("Safari: fehlende Einstellung erkannt", false) }
        // Nur übersetzen, nicht ausführen: Safari wird dabei nicht angesprochen.
        let tab = SafariMedia.Tab(window: 1, url: "https://example.com/?a=\"b\"")
        let sources = [SafariMedia.searchSource(), SafariMedia.searchSource(previous: tab), SafariMedia.showSource(tab),
                       SafariMedia.inTabSource(tab, "do JavaScript \(SafariMedia.quoted(SafariMedia.Command.toggle.script)) in t")]
        check("Safari: AppleScripts sind gültig", sources.allSatisfy { NSAppleScript(source: $0)?.compileAndReturnError(nil) == true })
    }
}
