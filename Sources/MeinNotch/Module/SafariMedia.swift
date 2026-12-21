import AppKit
import CoreAudio

/// Liest und steuert Videos in Safari über „do JavaScript“, Safaris offizielle AppleScript-Schnittstelle.
/// Voraussetzung: Safari → Settings → Developer → „Allow JavaScript from Apple Events“.
enum SafariMedia {
    enum Outcome {
        case track(Track), nothing, javaScriptDisabled, notAllowed
        /// Safari hat nicht oder nur mit einem Fehler geantwortet. Sagt nichts darüber, ob ein Video läuft.
        case failed
    }

    /// Hintergrund-Tabs werden nur auf diesen Seiten angesehen, sonst nur der vordere Tab jedes Fensters.
    static let hosts = [
        "youtube.com", "youtu.be", "vimeo.com", "twitch.tv", "netflix.com", "primevideo.com", "disneyplus.com",
        "dailymotion.com", "ardmediathek.de", "zdf.de", "arte.tv", "joyn.de", "rtl.de", "soundcloud.com", "spotify.com",
        "music.apple.com", "tv.apple.com", "tiktok.com", "instagram.com", "x.com", "facebook.com",
    ]

    /// Sucht das wichtigste Video: spielend vor pausiert, groß vor klein. Stumme Vorschauclips zählen nicht.
    private static let pick = """
    var all=[];(function walk(d){d.querySelectorAll('video,audio').forEach(function(e){all.push(e)});\
    d.querySelectorAll('iframe').forEach(function(f){try{if(f.contentDocument)walk(f.contentDocument)}catch(x){}})})(document);\
    var found=all;all=all.filter(function(e){var short=e.loop||e.duration<60;return e.readyState>0&&!(e.muted&&short)&&(!e.paused||e.currentTime>0)});\
    all.sort(function(a,b){return (a.paused-b.paused)||(b.clientWidth*b.clientHeight-a.clientWidth*a.clientHeight)});var e=all[0];
    """

    static let readScript = """
    (function(){\(pick)var s=navigator.mediaSession,m=(s&&s.metadata)||{};\
    if(!e&&m.title)e={paused:s.playbackState!=='playing',unknown:s.playbackState==='none',duration:0,currentTime:0};\
    if(!e)return '#'+found.map(function(v){return 'r'+v.readyState+(v.paused?'p':'l')+(v.muted?'m':'')+(v.loop?'o':'')+Math.round(v.duration||0)}).join(',')+' iframes'+document.querySelectorAll('iframe').length;\
    var o=document.querySelector('meta[property="og:image"]');var w=m.artwork&&m.artwork.length?m.artwork[m.artwork.length-1].src:(e.poster||(o&&o.content)||'');\
    try{w=w?new URL(w,location.href).href:''}catch(x){w=''}\
    return JSON.stringify({title:m.title||document.title.replace(/^\\(\\d+\\) /,'').replace(/ - YouTube$/,''),\
    artist:m.artist||location.hostname.replace(/^www\\./,''),playing:!e.paused&&!e.ended,unknown:!!e.unknown,\
    duration:isFinite(e.duration)?e.duration:0,position:e.currentTime,artwork:w})})()
    """

    enum Command {
        case toggle, seek(Double), skip(Double)
        var script: String {
            let action = switch self {
            case .toggle: "e.paused?e.play():e.pause()"
            case .seek(let seconds): "e.currentTime=\(seconds)"
            case .skip(let seconds): "e.currentTime=Math.max(0,e.currentTime+(\(seconds)))"
            }
            return "(function(){\(SafariMedia.pick)if(e){\(action)}return ''})()"
        }
    }

    struct Tab: Equatable { var window: Int; var url: String }

    // MARK: AppleScript

    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func searchSource(previous: Tab? = nil) -> String {
        """
        set hostList to {\((hosts + [previous?.url].compactMap { $0 }).map(quoted).joined(separator: ", "))}
        set js to \(quoted(readScript))
        -- Außerhalb von „tell“, weil „tab“ in Safari einen Browser-Tab meint.
        set separator to character id 9
        set out to ""
        tell application id "com.apple.Safari"
            set out to out & "W" & (count of windows) & linefeed
            repeat with w in windows
                try
                    set frontIndex to index of current tab of w
                    repeat with t in tabs of w
                        set u to URL of t
                        if u is not missing value and u starts with "http" then
                            set wanted to ((index of t) is frontIndex)
                            if not wanted then
                                repeat with h in hostList
                                    if u contains (h as text) then
                                        set wanted to true
                                        exit repeat
                                    end if
                                end repeat
                            end if
                            if not wanted then set out to out & "U" & linefeed
                            if wanted then
                                try
                                    set r to do JavaScript js in t
                                    if r starts with "#" then
                                        set out to out & "D" & r & linefeed
                                    else if r is not "" then
                                        set out to out & "T" & separator & (id of w) & separator & u & separator & r & linefeed
                                    end if
                                    set out to out & "K" & linefeed
                                on error
                                    set out to out & "E" & linefeed
                                end try
                            end if
                        end if
                    end repeat
                on error number problem
                    set out to out & "X" & problem & linefeed
                end try
            end repeat
        end tell
        return out
        """
    }

    static func parse(_ output: String, previous: Tab?, audio: Bool = false, details: ((String) -> Void)? = nil) -> Outcome {
        // Nur Zählwerte für das Protokoll: W = Fenster, X = Fensterfehler, U = nicht durchsucht, D = durchsucht ohne Video, E = Fehler.
        details?(output.components(separatedBy: "\n").filter { !$0.isEmpty && !$0.hasPrefix("T") }.joined(separator: " "))
        struct Media: Decodable {
            let title, artist, artwork: String
            let playing: Bool
            /// Seite meldet keinen Status (playbackState „none“). Dann entscheidet, ob WebKit gerade Ton ausgibt.
            var unknown: Bool? = nil
            let duration, position: Double
        }
        var tracks: [Track] = [], answered = false, failed = false
        for line in output.components(separatedBy: "\n") {
            if line == "K" { answered = true }
            if line == "E" { failed = true }
            let parts = line.split(separator: "\t", maxSplits: 3).map(String.init)
            guard parts.count == 4, parts[0] == "T", let window = Int(parts[1]),
                  let media = try? JSONDecoder().decode(Media.self, from: Data(parts[3].utf8)) else { continue }
            tracks.append(Track(
                player: .safari, title: media.title, artist: media.artist, isPlaying: media.playing || (media.unknown == true && audio),
                duration: media.duration, position: media.position,
                artworkURL: media.artwork.isEmpty ? nil : media.artwork, tab: Tab(window: window, url: parts[2])
            ))
        }
        details?("spielt: " + tracks.map { $0.isPlaying ? "ja" : "nein" }.joined(separator: ","))
        let best = tracks.first { $0.isPlaying && $0.tab == previous } ?? tracks.first(where: \.isPlaying)
            ?? tracks.first { $0.tab == previous } ?? tracks.first
        if let best { return .track(best) }
        // Lehnt Safari überall ab, fehlt die Einstellung; einzelne Fehler sind normal (z. B. PDF-Tabs).
        return failed && !answered ? .javaScriptDisabled : .nothing
    }

    static func fetch(previous: Tab?, details: ((String) -> Void)? = nil) async -> Outcome {
        switch await AppleScript.run(searchSource(previous: previous)) {
        case .success(let output): parse(output, previous: previous, audio: webKitPlaysAudio(), details: details)
        case .failure(.notAllowed): .notAllowed
        case .failure(.other): .failed
        }
    }

    /// Findet den Tab über seine Adresse, weil sich die Position durch Verschieben ändern kann.
    static func inTabSource(_ tab: Tab, _ body: String) -> String {
        """
        tell application id "com.apple.Safari"
            repeat with t in tabs of window id \(tab.window)
                if URL of t is \(quoted(tab.url)) then
                    \(body)
                    return ""
                end if
            end repeat
        end tell
        """
    }

    static func send(_ command: Command, to tab: Tab) async -> Result<String, AppleScript.Failure> {
        await AppleScript.run(inTabSource(tab, "do JavaScript \(quoted(command.script)) in t"))
    }

    static func showSource(_ tab: Tab) -> String {
        inTabSource(tab, "set current tab of window id \(tab.window) to t\nset index of window id \(tab.window) to 1\nactivate")
    }

    // MARK: Ton

    /// Ob irgendein WebKit-Prozess gerade Ton ausgibt. Öffentliche CoreAudio-API, keine Berechtigung nötig.
    /// Nur ein Hinweis: Auch andere Apps nutzen WebKit. Ob es Safari ist, zeigt erst die Abfrage.
    static func webKitPlaysAudio() -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return false }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return false }
        return processes.contains { process in
            var running: UInt32 = 0, length = UInt32(MemoryLayout<UInt32>.size)
            address.mSelector = kAudioProcessPropertyIsRunningOutput
            guard AudioObjectGetPropertyData(process, &address, 0, nil, &length, &running) == noErr, running != 0 else { return false }
            var bundleID: Unmanaged<CFString>?
            length = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            address.mSelector = kAudioProcessPropertyBundleID
            guard AudioObjectGetPropertyData(process, &address, 0, nil, &length, &bundleID) == noErr else { return false }
            return (bundleID?.takeRetainedValue() as String?)?.hasPrefix("com.apple.WebKit") ?? false
        }
    }
}
