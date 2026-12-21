# Notch-Erweiterung für MacBook

So heißt die App für den Nutzer. `MeinNotch` ist nur der interne Name (Target, Programmdatei, Datenordner) und bleibt, damit Einstellungen und Freigaben erhalten bleiben.

Eigene Notch-App für macOS 14+, SwiftUI + AppKit, als Swift Package ohne Xcode-Projekt.
Antworte auf Deutsch. UI-Texte sind deutsch.

## Befehle
- `./run.sh` baut und startet die App, `./run.sh stop` beendet sie
- `./run.sh test` prüft die Datei-Aktionen (PDF, ZIP, Verkleinern, Kopieren) mit Testdateien
- `"build/Notch-Erweiterung für MacBook.app/Contents/MacOS/MeinNotch" --zeige dateien` hält die Notch mit einem Tab offen
- `./run.sh snapshot` rendert die geschlossene Notch und jedes Modul nach `build/snapshots/*.png`

Nach Änderungen an Datei-Aktionen: `./run.sh test`. Nach jeder UI-Änderung: `./run.sh snapshot` ausführen und die PNGs ansehen, bevor du „fertig“ sagst.
Glaseffekt, Hover, Klicks und Drag & Drop zeigt der Snapshot nicht: dafür `./run.sh` starten und den Nutzer testen lassen.

## Aufbau
- `Core/NotchWindow.swift`: Fenster und Öffnen/Schließen über die Mausposition. Geschwindigkeit und Toleranzen stehen in `HoverTuning`
- `Core/NotchModel.swift`: Zustand, Größen, Auswahl der Live-Aktivität
- `Core/NotchView.swift`: Form, Tabs, geschlossene und offene Ansicht
- `Core/NotchModule.swift`: Protokoll `NotchModule` und die Liste `AppModules.all`
- `Module/`: ein Modul pro Datei. `TimerModule` ist die Vorlage mit Live-Aktivität (ohne Live-Aktivität: `ClipboardModule`).
- `Module/FileActions.swift`: Datei-Logik ohne UI. Neue Aktion: Fall in `FileAction` ergänzen, Logik hier, Test in `Core/SelfTest.swift`
- `Core/SampleData.swift`: Beispieldaten für Snapshots und Tests, nie in der laufenden App

## Neues Modul
1. `Module/XyzModule.swift` anlegen, `NotchModule` umsetzen
2. In `AppModules.all` eintragen
3. Bei jeder Änderung von `live` `onLiveChange?()` aufrufen

Live-Prioritäten: Termin startet 100, AirPods-Akku unter 20 % 95 (8 s, gelesen nur bei Verbindung und alle 20 Min), Laut-Warnung Kopfhörer über 80 % 85 (3 s), Timer/Lerntimer 50, Musik 30, Download 20, pausierte Musik 8, Ablage 5.
Module ohne Tab (`showsTab = false`): `LoudnessModule`, `AirPodsModule`, `DownloadsModule`. Helligkeit gibt es nicht: dafür gibt es keine öffentliche Schnittstelle.

## Design
Schwarz nur in der Kamerazeile, darunter dichtes, milchiges Liquid Glass ohne Tönung (`glassEffect(.regular)`, vor macOS 26 `ultraThinMaterial`). Im Menü wählbar: ganz klares Glas ohne Unschärfe (`black.opacity(0.22)`, heller Rand, Schatten unter der Schrift). Einstellung `glasGanzKlar`. Kein Glas auf Glas:
Kacheln und Knöpfe sind `.white.opacity(0.1)` mit runden, `.continuous` Ecken. Weiße Schrift muss auch vor weißem Fenster lesbar sein.
Geschlossen bleibt die Notch ganz schwarz. „Transparenz reduzieren“ wird beachtet.

## Regeln
- Originaldateien nie verändern oder überschreiben. Erzeugte Dateien landen in `~/Library/Application Support/MeinNotch/Ablage`.
- Musik läuft über AppleScript (Spotify, Apple Music). Safari-Videos über `SafariMedia`: CoreAudio meldet Ton, dann liest „do JavaScript“ das Video aus. In AppleScript nie `tab` als Trennzeichen in einem `tell`-Block für Safari verwenden. Die Safari-Einstellung schaltet nur der Nutzer selbst ein. Das private MediaRemote-Framework nur auf ausdrücklichen Wunsch des Nutzers einbauen.
- `run.sh` baut ohne Xcode gegen das macOS-26-SDK, weil `@State` im 27er-SDK ein Plugin braucht, das nur Xcode mitbringt.
- Es ist nur das Command-Line-Tools-SDK sicher vorhanden: kein `xcodebuild`, keine Asset-Kataloge, kein `#Preview`.
- `ObservableObject`/`@Published` verwenden, wie im bestehenden Code.
- Das Fenster ist geschlossen klickdurchlässig (`ignoresMouseEvents`). Das muss so bleiben, sonst ist die Menüleiste blockiert.
- Nur arbeiten, solange nötig: Abfragen in `.task` der View statt dauerhafter Timer. Ziel im Leerlauf: 0 % CPU.
- Neue Berechtigungen brauchen einen Text in `Resources/Info.plist` und werden erst angefragt, wenn das Modul benutzt wird.
- Zwischenablage: erst nach Einschalten, dauerhaft in `~/Library/Application Support/MeinNotch/Zwischenablage` (0600), 12 sichtbare Einträge (4er-Raster), 15 im Hintergrund, damit nach dem Zusammenfassen Doppelter 12 bleiben, Passwort-Manager-Typen nie speichern.
- Zugangsdaten nur in den Schlüsselbund, nie in Dateien oder UserDefaults.
- Keinen Code, keine Grafiken und keinen Namen von MacNotch übernehmen. boring.notch ist GPL-3.0: Code daraus würde dieses Projekt ebenfalls unter die GPL stellen.
