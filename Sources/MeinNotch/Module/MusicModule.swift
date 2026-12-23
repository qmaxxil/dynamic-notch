import AppKit
import OSLog
import SwiftUI

enum Player: String, CaseIterable {
    case spotify = "com.spotify.client"
    case music = "com.apple.Music"
    case safari = "com.apple.Safari"

    /// Melden Liedwechsel selbst. Safari tut das nicht und wird über `SafariMedia` abgefragt.
    static let musicApps: [Player] = [.spotify, .music]

    var name: String {
        switch self {
        case .spotify: "Spotify"
        case .music: "Musik"
        case .safari: "Safari"
        }
    }
    var notification: Notification.Name {
        Notification.Name(self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo")
    }
    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty }
    var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: rawValue) }
}

/// Aus → ganze Playlist → ein Lied → aus, wie in der Musik-App.
enum RepeatMode: String {
    case off, all, one

    func next(for player: Player) -> RepeatMode {
        switch self {
        case .off: .all
        // Spotify kennt per AppleScript nur an und aus.
        case .all: player == .spotify ? .off : .one
        case .one: .off
        }
    }
}

struct Track: Equatable {
    var player: Player
    var title: String
    var artist: String
    var album = ""
    var isPlaying: Bool
    var duration: Double = 0
    /// Position zum Zeitpunkt `measuredAt`; daraus wird die aktuelle Position berechnet.
    var position: Double = 0
    var measuredAt = Date()
    var artworkURL: String?
    /// Nur bei Safari.
    var tab: SafariMedia.Tab?
    /// Zufall und Wiederholen. nil, wenn der Player das nicht kennt (Safari).
    var shuffle: Bool?
    var repeatMode: RepeatMode?

    /// Klein über dem Titel: woher der Ton kommt, bei Safari mit Seite.
    var source: String {
        if player == .music { return "Apple Music" }
        guard player == .safari, let tab, let host = URL(string: tab.url)?.host() else { return player.name }
        return "Safari · " + host.replacingOccurrences(of: "www.", with: "")
    }

    func position(at date: Date) -> Double {
        let value = isPlaying ? position + date.timeIntervalSince(measuredAt) : position
        return min(max(value, 0), max(duration, 0))
    }
}

/// Steuert Spotify und Apple Music über deren offizielle AppleScript-Schnittstelle.
/// macOS fragt beim ersten Zugriff einmal pro Player nach Erlaubnis.
@MainActor
final class MusicModule: ObservableObject, NotchModule {
    let id = "musik"
    let title = "Musik"
    let icon = "music.note"
    var onLiveChange: (() -> Void)?

    @Published private(set) var track: Track?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var accent: Color = .pink
    @Published private(set) var needsPermission = false
    @Published private(set) var safariIsOn = false
    @Published private(set) var safariNeedsJavaScript = false
    private var safariTimer: Timer?
    private var safariHadAudio = false
    private var safariMisses = 0
    private var refreshing = false
    /// Nach einem Klick auf Zufall/Wiederholen kurz den eigenen Stand behalten, bis die Musik-App ihn übernommen hat.
    private var modesPendingUntil = Date.distantPast
    private var refreshAgain = false
    /// Wann jeder Player zuletzt gespielt hat. Sind alle pausiert, gewinnt der zuletzt gespielte.
    private var lastPlayed: [Player: Date] = [:]
    private var lastSafariCheck = Date.distantPast
    private var artworkKey = ""

    var view: AnyView { AnyView(MusicModuleView(module: self)) }

    var live: LiveActivity? {
        guard let track else { return nil }
        // Pausiertes bleibt stehen, macht aber Timer und Terminen Platz.
        guard track.isPlaying else {
            return LiveActivity(
                priority: 8,
                left: AnyView(ArtworkView(image: artwork, size: 22, radius: 5).opacity(0.6)),
                right: AnyView(Image(systemName: "play.fill").foregroundStyle(.white.opacity(0.7)))
            )
        }
        return LiveActivity(
            priority: 30,
            left: AnyView(ArtworkView(image: artwork, size: 22, radius: 5)),
            right: AnyView(EqualizerView(color: NSColor(accent)).frame(width: 18, height: 14))
        )
    }

    /// false: Beispielmodul für Snapshots. Fragt nie echte Player ab, damit keine echten Titel in Bildern landen.
    private let listens: Bool

    init(listens: Bool = true) {
        self.listens = listens
        guard listens else { return }
        for player in Player.musicApps {
            DistributedNotificationCenter.default().addObserver(
                forName: player.notification, object: nil, queue: .main
            ) { [weak self] note in
                let info = note.userInfo ?? [:]
                MainActor.assumeIsolated { self?.received(info, from: player) }
            }
        }
        // Beendete Player aus der Leiste nehmen. Nur das löscht Musik.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            MainActor.assumeIsolated {
                if let self, let track = self.track, track.player.rawValue == bundleID { self.set(nil) }
            }
        }
        if UserDefaults.standard.bool(forKey: "safariAn") { setSafari(true) }
        // Schon beim Start Pausiertes zeigen, aber nur, wenn der Zugriff bereits erlaubt wurde.
        if UserDefaults.standard.bool(forKey: "musikErlaubt") { Task { await refresh() } }
    }

    // MARK: Safari

    func setSafari(_ on: Bool) {
        safariIsOn = on
        UserDefaults.standard.set(on, forKey: "safariAn")
        safariTimer?.invalidate()
        safariTimer = nil
        safariNeedsJavaScript = false
        guard on else {
            if track?.player == .safari { set(nil) }
            return
        }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.watchSafari() } }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        safariTimer = timer
    }

    /// Fragt Safari nur, solange WebKit Ton ausgibt, und einmal kurz danach für die Pause.
    private func watchSafari() {
        guard Player.safari.isRunning else {
            if track?.player == .safari { set(nil) }
            return
        }
        let hasAudio = SafariMedia.webKitPlaysAudio()
        let changed = hasAudio != safariHadAudio
        safariHadAudio = hasAudio
        // Ton aus Safari zählt als „zuletzt gespielt“, auch wenn die Abfrage gerade danebenliegt.
        if hasAudio { lastPlayed[.safari] = Date() }
        if changed {
            Self.log("Safari-Ton: \(hasAudio ? "an" : "aus")")
            Task {
                await refresh()
                // Der Ton kommt manchmal kurz bevor die Seite „spielt“ meldet. Dann gleich noch einmal fragen.
                guard hasAudio, track?.player != .safari || track?.isPlaying != true else { return }
                try? await Task.sleep(for: .seconds(1))
                await refresh()
            }
            return
        }
        let interval: Double = needsPermission || safariNeedsJavaScript ? 30 : 5
        // Ein pausiertes Video selten nachsehen, damit es verschwindet, wenn der Tab geschlossen wird.
        let showsPaused = track.map { $0.player == .safari && !$0.isPlaying } ?? false
        let age = Date().timeIntervalSince(lastSafariCheck)
        guard changed || (hasAudio && age > interval) || (showsPaused && age > 20) else { return }
        Task { await refresh() }
    }

    /// Nur für Snapshots: Einrichtungshinweis zeigen, ohne Einstellungen zu speichern.
    func previewSafariSetup() {
        track = nil
        safariIsOn = true
        safariNeedsJavaScript = true
    }

    private func fetchSafari() async -> Track? {
        lastSafariCheck = Date()
        let outcome = await SafariMedia.fetch(previous: track?.tab) { Self.log("Safari-Tabs: \($0)") }
        if case .track(let next) = outcome { Self.log("Safari: Video, spielt: \(next.isPlaying)") } else { Self.log("Safari: \(outcome)") }
        if case .nothing = outcome { safariMisses += 1 } else { safariMisses = 0 }
        switch outcome {
        case .track(let next):
            needsPermission = false
            safariNeedsJavaScript = false
            return next
        case .nothing:
            safariNeedsJavaScript = false
        case .javaScriptDisabled:
            safariNeedsJavaScript = true
        case .notAllowed:
            needsPermission = true
        case .failed:
            break
        }
        return nil
    }

    /// Ablauf ohne Titel und Adressen, zum Nachsehen mit: log stream --predicate 'subsystem == "local.meinnotch.app"'
    private static let logger = Logger(subsystem: "local.meinnotch.app", category: "musik")
    private static func log(_ text: String) { logger.notice("\(text, privacy: .public)") }

    /// Meldungen der Player enthalten Zufall und Wiederholen nicht. Dann den bekannten Stand behalten, statt kurz „unbekannt“ zu zeigen.
    /// Direkt nach einem Klick gilt der eigene Stand, auch wenn eine ältere Abfrage noch den alten meldet.
    nonisolated static func keepingModes(_ incoming: Track?, from current: Track?, pendingUntil: Date, now: Date = Date()) -> Track? {
        guard var next = incoming, let current, current.player == next.player, next.tab == nil else { return incoming }
        if next.shuffle == nil || now < pendingUntil { next.shuffle = current.shuffle }
        if next.repeatMode == nil || now < pendingUntil { next.repeatMode = current.repeatMode }
        return next
    }

    /// Was gezeigt wird: Spielt etwas, das. Sonst bleibt die angezeigte Quelle, solange sie noch einen Titel hat,
    /// damit Pause und wieder Play dieselbe Quelle steuern. Erst danach der zuletzt gespielte Player.
    nonisolated static func pick(_ answers: [Player: Track], order: [Player], shown: Player?, lastPlayed: [Player: Date]) -> Track? {
        if let playing = order.lazy.compactMap({ answers[$0] }).first(where: \.isPlaying) { return playing }
        if let shown, let same = answers[shown] { return same }
        var best: Track?
        for player in order {
            guard let next = answers[player] else { continue }
            if best == nil || playedLater(player, than: best!.player, lastPlayed: lastPlayed, current: shown) { best = next }
        }
        return best
    }

    /// Der zuletzt gespielte Player gewinnt. Ohne Angaben bleibt der gerade angezeigte.
    nonisolated static func playedLater(_ player: Player, than other: Player, lastPlayed: [Player: Date], current: Player?) -> Bool {
        let mine = lastPlayed[player], theirs = lastPlayed[other]
        if let mine, let theirs { return mine > theirs }
        if mine != nil || theirs != nil { return mine != nil }
        return player == current
    }

    /// Safari-Videos erst löschen, wenn mehrfach sicher keins da war und auch kein Ton läuft.
    nonisolated static func shouldClearSafari(misses: Int, hasAudio: Bool) -> Bool { misses >= 3 && !hasAudio }

    /// Die Meldung der Player enthält Titel und Status und braucht noch keine Erlaubnis.
    private func received(_ info: [AnyHashable: Any], from player: Player) {
        let state = info["Player State"] as? String
        Self.log("Meldung \(player.name): \(state ?? "ohne Status")")
        if state == "Stopped" {
            // Kommt auch zwischen zwei Liedern. Deshalb nur als pausiert zeigen, nicht löschen.
            if var stopped = track, stopped.player == player {
                stopped.position = stopped.position(at: Date())
                stopped.isPlaying = false
                set(stopped)
            }
            return
        }
        let isPlaying = state == "Playing"
        // Ein pausierter Player verdrängt nie die angezeigte Quelle, auch wenn die selbst pausiert ist.
        if !isPlaying, let track, track.player != player { return }
        guard let title = info["Name"] as? String else { return }
        let milliseconds = (info["Duration"] ?? info["Total Time"]) as? NSNumber
        set(Track(
            player: player, title: title, artist: info["Artist"] as? String ?? "",
            album: info["Album"] as? String ?? "", isPlaying: isPlaying,
            duration: (milliseconds?.doubleValue ?? 0) / 1000,
            position: (info["Playback Position"] as? NSNumber)?.doubleValue
                ?? (track?.title == title ? track!.position(at: Date()) : 0)
        ))
        Task { await refresh() }
    }

    /// Holt Position und Cover. Startet nie einen Player, der nicht schon läuft.
    func refresh() async {
        guard listens else { return }
        // Läuft schon eine Abfrage, danach genau einmal neu fragen statt mehrere zu stapeln.
        if refreshing {
            refreshAgain = true
            return
        }
        refreshing = true
        repeat {
            refreshAgain = false
            await refreshOnce()
        } while refreshAgain
        refreshing = false
    }

    private func refreshOnce() async {
        let players = Player.allCases.filter { $0.isRunning && ($0 != .safari || safariIsOn) }
        // Alle Player gleichzeitig fragen: Safari braucht manchmal Sekunden und soll die Musik-App nicht aufhalten.
        var answers: [Player: Track] = [:]
        await withTaskGroup(of: (Player, Track?).self) { group in
            for player in players {
                group.addTask { @MainActor in (player, player == .safari ? await self.fetchSafari() : await self.fetch(player)) }
            }
            for await (player, next) in group { answers[player] = next }
        }
        let next = Self.pick(answers, order: players, shown: track?.player, lastPlayed: lastPlayed)
        // Ein pausiertes Safari-Video, das kurz nicht gefunden wird, bleibt stehen, bis es sicher weg ist.
        func safariGone() -> Bool { Self.shouldClearSafari(misses: safariMisses, hasAudio: SafariMedia.webKitPlaysAudio()) }
        if let next, next.isPlaying || track?.player != .safari || next.player == .safari || safariGone() {
            set(next)
            await loadArtwork(for: next)
        } else if next == nil, let track, !track.player.isRunning || (track.player == .safari && safariGone()) {
            Self.log("Anzeige gelöscht")
            set(nil)
        }
    }

    private func fetch(_ player: Player) async -> Track? {
        let result = await AppleScript.run(Self.fetchScript(for: player))
        return handle(result, from: player)
    }

    nonisolated static func fetchScript(for player: Player) -> String {
        let durationTerm = player == .spotify ? "(duration of t)" : "(round ((duration of t) * 1000))"
        let coverTerm = player == .spotify ? "(artwork url of t)" : "\"\""
        let shuffleTerm = player == .spotify ? "shuffling" : "shuffle enabled"
        let repeatTerm = player == .spotify ? "(repeating as text)" : "(song repeat as text)"
        return """
        tell application id "\(player.rawValue)"
            if player state is stopped then return ""
            set t to current track
            set out to (player state as text) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (album of t)
            set d to 0
            set p to 0
            set c to ""
            try
                set d to \(durationTerm)
            end try
            try
                set p to round (player position * 1000)
            end try
            try
                set c to \(coverTerm)
            end try
            set s to ""
            set r to ""
            try
                set s to (\(shuffleTerm) as text)
            end try
            try
                set r to \(repeatTerm)
            end try
            return out & linefeed & d & linefeed & p & linefeed & c & linefeed & s & linefeed & r
        end tell
        """
    }

    private func handle(_ result: Result<String, AppleScript.Failure>, from player: Player) -> Track? {
        switch result {
        case .success(let text): Self.log("\(player.name): \(text.isEmpty ? "gestoppt" : String(text.prefix { $0 != "\n" })), erkannt: \(Self.parse(text, player: player) != nil)")
        case .failure(.notAllowed): Self.log("\(player.name): Zugriff nicht erlaubt")
        case .failure(.other(let reason)): Self.log("\(player.name): Fehler \(reason.suffix(8))")
        }
        guard case .success(let text) = result else {
            if case .failure(.notAllowed) = result { needsPermission = true }
            return nil
        }
        needsPermission = false
        UserDefaults.standard.set(true, forKey: "musikErlaubt")
        return Self.parse(text, player: player)
    }

    nonisolated static func parse(_ text: String, player: Player) -> Track? {
        let parts = text.components(separatedBy: "\n")
        // Ohne Länge oder Position (z. B. Radio) trotzdem Titel und Status zeigen.
        guard parts.count >= 3, !parts[1].isEmpty else { return nil }
        func field(_ index: Int) -> String { index < parts.count ? parts[index] : "" }
        return Track(
            player: player, title: parts[1], artist: parts[2], album: field(3), isPlaying: parts[0] == "playing",
            duration: (Double(field(4)) ?? 0) / 1000, position: (Double(field(5)) ?? 0) / 1000,
            artworkURL: field(6).isEmpty ? nil : field(6),
            shuffle: field(7).isEmpty ? nil : field(7) == "true",
            // Spotify meldet true/false, die Musik-App off/all/one.
            repeatMode: field(8) == "true" ? .all : field(8) == "false" ? .off : RepeatMode(rawValue: field(8))
        )
    }

    private func loadArtwork(for track: Track) async {
        let key = [track.player.rawValue, track.title, track.artist, track.album].joined(separator: "|")
        guard key != artworkKey else { return }
        var data: Data?
        if let address = track.artworkURL, let url = URL(string: address), url.scheme == "https" {
            data = try? await URLSession.shared.data(from: url).0
        } else if track.player == .music {
            let file = FileManager.default.temporaryDirectory.appending(path: "meinnotch-cover")
            let result = await AppleScript.run("""
            tell application id "com.apple.Music" to set d to raw data of artwork 1 of current track
            set f to open for access (POSIX file "\(file.path)") with write permission
            set eof f to 0
            write d to f
            close access f
            """)
            if case .success = result { data = try? Data(contentsOf: file) }
        }
        // Inzwischen könnte schon das nächste Lied laufen.
        guard self.track?.title == track.title else { return }
        artworkKey = key
        setArtwork(data.flatMap(NSImage.init(data:)))
    }

    func setArtwork(_ image: NSImage?) {
        artwork = image
        accent = image?.averageColor.map(Color.init(nsColor:)) ?? .pink
        onLiveChange?()
    }

    func set(_ incoming: Track?) {
        let next = Self.keepingModes(incoming, from: track, pendingUntil: modesPendingUntil)
        if let next, next.isPlaying { lastPlayed[next.player] = Date() }
        let liveChanged = next?.isPlaying != track?.isPlaying
        if next?.title != track?.title || next?.artist != track?.artist {
            artworkKey = ""
            artwork = nil
        }
        track = next
        if liveChanged { onLiveChange?() }
    }

    // MARK: Steuerung

    func playPause() {
        guard var next = track else { return }
        next.position = next.position(at: Date())
        next.measuredAt = Date()
        next.isPlaying.toggle()
        set(next)
        send("playpause", safari: .toggle)
    }
    /// In Safari wird stattdessen um 10 Sekunden gesprungen.
    func nextTrack() { send("next track", safari: .skip(10)) }
    func previousTrack() { send("previous track", safari: .skip(-10)) }

    func toggleShuffle() {
        guard var next = track, let shuffle = next.shuffle, next.tab == nil else { return }
        next.shuffle = !shuffle
        track = next
        modesPendingUntil = Date().addingTimeInterval(1.5)
        let property = next.player == .spotify ? "shuffling" : "shuffle enabled"
        send("set \(property) to \(!shuffle)", safari: .toggle)
    }

    func cycleRepeat() {
        guard var next = track, let mode = next.repeatMode, next.tab == nil else { return }
        let target = mode.next(for: next.player)
        next.repeatMode = target
        track = next
        modesPendingUntil = Date().addingTimeInterval(1.5)
        let command = next.player == .spotify ? "set repeating to \(target != .off)" : "set song repeat to \(target.rawValue)"
        send(command, safari: .toggle)
    }

    func seek(to seconds: Double) {
        track?.position = seconds
        track?.measuredAt = Date()
        send("set player position to \(Int(seconds))", safari: .seek(seconds))
    }

    func openPlayer(_ player: Player) {
        if player == .safari, let tab = track?.tab {
            Task { _ = await AppleScript.run(SafariMedia.showSource(tab)) }
            return
        }
        guard let url = player.appURL else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func send(_ command: String, safari: SafariMedia.Command) {
        guard let track, track.player.isRunning else { return }
        Task {
            let result = if let tab = track.tab {
                await SafariMedia.send(safari, to: tab)
            } else {
                await AppleScript.run("tell application id \"\(track.player.rawValue)\" to \(command)")
            }
            if case .failure(.notAllowed) = result {
                needsPermission = true
            }
            await refresh()
        }
    }
}

enum AppleScript {
    enum Failure: Error { case notAllowed, other(String) }

    /// osascript hängt genau einen Umbruch an. Weitere gehören zur Antwort, z. B. ein leeres letztes Feld.
    static func withoutFinalNewline(_ text: String) -> String { text.hasSuffix("\n") ? String(text.dropLast()) : text }

    /// Läuft als eigener Prozess, damit ein träger Player die Notch nicht blockiert.
    static func run(_ source: String) async -> Result<String, Failure> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(filePath: "/usr/bin/osascript")
                process.arguments = ["-e", source]
                let output = Pipe(), errors = Pipe()
                process.standardOutput = output
                process.standardError = errors
                do { try process.run() } catch {
                    continuation.resume(returning: .failure(.other(error.localizedDescription)))
                    return
                }
                let out = output.fileHandleForReading.readDataToEndOfFile()
                let err = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    continuation.resume(returning: .success(withoutFinalNewline(String(decoding: out, as: UTF8.self))))
                } else {
                    continuation.resume(returning: .failure(err.contains("-1743") ? .notAllowed : .other(err)))
                }
            }
        }
    }
}

extension NSImage {
    /// Durchschnittsfarbe, aufgehellt, damit sie auf dunklem Glas lesbar bleibt.
    var averageColor: NSColor? {
        guard let source = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(source, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let color = NSColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        return NSColor(
            hue: color.hueComponent, saturation: color.saturationComponent,
            brightness: max(color.brightnessComponent, 0.75), alpha: 1
        )
    }
}

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat
    var aspect: CGFloat = 1

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Rectangle().fill(.white.opacity(0.12))
                    Image(systemName: "music.note").font(.system(size: size * 0.4)).foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .frame(width: size * aspect, height: size)
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
    }
}

/// Core Animation statt SwiftUI: läuft ohne CPU-Last im Fensterserver.
struct EqualizerView: NSViewRepresentable {
    let color: NSColor

    func makeNSView(context: Context) -> EqualizerNSView { EqualizerNSView() }
    func updateNSView(_ view: EqualizerNSView, context: Context) { view.color = color }

    final class EqualizerNSView: NSView {
        private let bars = (0..<4).map { _ in CALayer() }
        var color: NSColor = .white { didSet { bars.forEach { $0.backgroundColor = color.cgColor } } }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            bars.forEach { layer?.addSublayer($0) }
        }
        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            let slot = bounds.width / CGFloat(bars.count)
            for (index, bar) in bars.enumerated() {
                bar.frame = CGRect(x: CGFloat(index) * slot, y: 0, width: slot * 0.6, height: bounds.height)
                bar.cornerRadius = slot * 0.3
                bar.transform = CATransform3DMakeScale(1, [0.5, 0.9, 0.65, 0.4][index], 1)
                guard bar.animation(forKey: "puls") == nil,
                      !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { continue }
                let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
                animation.values = [[0.3, 0.9, 0.5, 0.3], [0.9, 0.4, 1, 0.9], [0.5, 1, 0.35, 0.5], [0.35, 0.7, 0.9, 0.35]][index]
                animation.duration = [0.9, 1.1, 0.8, 1.0][index]
                animation.repeatCount = .infinity
                animation.isRemovedOnCompletion = false
                bar.add(animation, forKey: "puls")
            }
        }
    }
}

/// Klein und leise: Akku von links, rechts und Case, nur solange AirPods verbunden sind.
struct AirPodsBadge: View {
    @ObservedObject private var status = AirPodsBattery.shared

    var body: some View {
        if let battery = status.battery {
            HStack(spacing: 8) {
                Image(systemName: "airpodspro").font(.system(size: 11))
                part("L", battery.left)
                part("R", battery.right)
                part("Case", battery.case_)
                part("", battery.main)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(0.6))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(.white.opacity(0.08), in: .capsule)
        }
    }

    @ViewBuilder private func part(_ label: String, _ value: Int?) -> some View {
        if let value {
            HStack(spacing: 2) {
                if !label.isEmpty { Text(label).foregroundStyle(.white.opacity(0.45)) }
                Text("\(value)%").monospacedDigit().foregroundStyle(value < AirPodsModule.warnBelow ? .yellow : .white.opacity(0.75))
            }
        }
    }
}

private struct MusicModuleView: View {
    @ObservedObject var module: MusicModule

    var body: some View {
        Group {
            if let track = module.track {
                playing(track)
            } else {
                empty
            }
        }
        .task { await module.refresh() }
    }

    private func playing(_ track: Track) -> some View {
        HStack(spacing: 20) {
            Button { module.openPlayer(track.player) } label: {
                ArtworkView(image: module.artwork, size: 128, radius: 16, aspect: track.player == .safari ? 16 / 9 : 1)
                    .shadow(color: module.accent.opacity(0.5), radius: 18)
            }
            .buttonStyle(.plain)
            .help("\(track.player.name) öffnen")

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.source)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                        Text(track.title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                        Text(track.artist).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    AirPodsBadge()
                }
                ProgressBar(track: track, color: module.accent) { module.seek(to: $0) }
                HStack(spacing: 26) {
                    if let shuffle = track.shuffle {
                        toggle("shuffle", on: shuffle, label: shuffle ? "Zufall aus" : "Zufall an") { module.toggleShuffle() }
                    }
                    control(track.tab == nil ? "backward.fill" : "gobackward.10", 18, "Zurück") { module.previousTrack() }
                    control(track.isPlaying ? "pause.fill" : "play.fill", 28, track.isPlaying ? "Pause" : "Abspielen") { module.playPause() }
                    control(track.tab == nil ? "forward.fill" : "goforward.10", 18, "Weiter") { module.nextTrack() }
                    if let mode = track.repeatMode {
                        toggle(mode == .one ? "repeat.1" : "repeat", on: mode != .off,
                               label: mode == .off ? "Playlist wiederholen" : mode == .all ? "Lied wiederholen" : "Wiederholen aus") { module.cycleRepeat() }
                    }
                }
                .frame(maxWidth: .infinity)
                if module.needsPermission { permissionHint }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if module.safariIsOn && module.safariNeedsJavaScript { safariSetup } else { idle }
    }

    private var safariSetup: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Noch eine Einstellung in Safari").font(.system(size: 15, weight: .semibold))
            Text("1.  Safari → Settings → Advanced: „Show features for web developers“ anhaken")
            Text("2.  Tab „Developer“, Bereich „Automation“: „Allow JavaScript from Apple Events“ anhaken")
            Text("Damit dürfen Apps, denen du Safari freigibst, Inhalte deiner Webseiten lesen und bedienen.")
                .foregroundStyle(.white.opacity(0.6))
            HStack(spacing: 10) {
                Button("Erneut prüfen") { Task { await module.refresh() } }.buttonStyle(PillButtonStyle())
                Button("Safari-Videos aus") { module.setSafari(false) }.buttonStyle(PillButtonStyle())
            }
            .padding(.top, 4)
        }
        .font(.system(size: 12))
    }

    private var idle: some View {
        VStack(spacing: 14) {
            Text(module.safariIsOn ? "Gerade läuft nichts. Starte Musik oder ein Video in Safari." : "Gerade läuft nichts").font(.system(size: 15, weight: .medium)).foregroundStyle(.white.opacity(0.7))
            HStack(spacing: 10) {
                ForEach(Player.musicApps.filter { $0.appURL != nil }, id: \.self) { player in
                    Button("\(player.name) öffnen") { module.openPlayer(player) }.buttonStyle(PillButtonStyle())
                }
                Button(module.safariIsOn ? "Safari-Videos aus" : "Safari-Videos einschalten") {
                    module.setSafari(!module.safariIsOn)
                    if module.safariIsOn { Task { await module.refresh() } }
                }
                .buttonStyle(PillButtonStyle())
            }
            if module.needsPermission { permissionHint }
        }
    }

    private var permissionHint: some View {
        Button("Steuerung erlauben: Systemeinstellungen → Automation") {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.orange)
    }

    /// Klein, wie in der Musik-App: aus = grau, an = in der Farbe des Covers. Kein Hintergrund.
    private func toggle(_ icon: String, on: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? AnyShapeStyle(module.accent) : AnyShapeStyle(.white.opacity(0.45)))
                .frame(width: 28, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func control(_ icon: String, _ size: CGFloat, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size)).frame(width: 40, height: 34).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct ProgressBar: View {
    let track: Track
    let color: Color
    let onSeek: (Double) -> Void
    @State private var dragged: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let position = dragged ?? track.position(at: context.date)
            VStack(spacing: 4) {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(color).frame(width: track.duration > 0 ? geometry.size.width * position / track.duration : 0)
                    }
                    .frame(height: dragged == nil ? 5 : 8)
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { dragged = min(max($0.location.x / geometry.size.width, 0), 1) * track.duration }
                            .onEnded { _ in
                                if let dragged { onSeek(dragged) }
                                dragged = nil
                            }
                    )
                }
                .frame(height: 12)
                HStack {
                    Text(Self.format(position))
                    Spacer()
                    Text(Self.format(track.duration))
                }
                .font(.system(size: 10, weight: .medium)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    private static func format(_ seconds: Double) -> String {
        String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}
