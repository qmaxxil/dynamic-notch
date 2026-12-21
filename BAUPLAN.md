# Bauplan: Notch-Erweiterung für MacBook

## Loslegen
1. `./run.sh` ausführen und mit der Maus an die Notch fahren.
2. Claude Code in diesem Ordner öffnen. `CLAUDE.md` wird automatisch gelesen.
3. Die Prompts unten einzeln und der Reihe nach einfügen. Nach jedem Schritt testen und committen.

## Die Vorbilder
Es gibt zwei verschiedene Apps namens MacNotch (Stand 21.12.2026):

| | macnotch.app | macnotch.io |
|---|---|---|
| Preis | kostenlos (Early Access) | 3,99 $/Monat oder 22,99 $ einmalig |
| Idee | wenige Live-Infos, Widgets per Texteingabe | sehr viele Module zum Ein- und Ausschalten |
| Schwerpunkte | Sport, Aktien, Meetings, Musik, Links speichern | Musik, Kalender, Dateien, Bluetooth, Fenster anordnen, Claude-Code-Status |

### Der Markt (Stand 21.12.2026)

| App | Preis | Stärke |
|---|---|---|
| [NotchNook Pro](https://lo.cafe/notchnook) | 19 €, zurzeit 15 € | größter Funktionsumfang: Musik, Kalender, Ablage mit AirDrop, Datei-Konverter |
| [Droppy](https://getdroppy.app) | ab 9,99 $ | Dateien: Ablage, ZIP, Fotos und PDFs verkleinern, überwachte Ordner |
| [Alcove](https://tryalcove.com) | 12,99 $ | Aussehen und Animationen |
| [Boring Notch](https://github.com/TheBoredTeam/boring.notch) | kostenlos | Musik, Ablage mit AirDrop, Kalender |

Vergleiche: [macnotch.io](https://macnotch.io/compare/best-mac-notch-apps) und [NotchOwl](https://www.notchowl.com/blog/best-notch-apps-for-mac) (beide verkaufen selbst eine Notch-App), [Raphael's Journey](https://raphaeljourney.com/blogs/best-notch-apps-macbook).

## Schon fertig (Stand 21.12.2026)
- **Dateien:** auf die Notch ziehen und loslassen auf Ablage, AirDrop, Als PDF, Als ZIP, Dokumente, Downloads, Schreibtisch oder Verkleinern. Mehrere Dateien werden zu einem PDF.
- **Musik:** Apple Music, Spotify und Safari-Videos mit Cover, Fortschritt, Steuerung, Zufall und Wiederholen. Pausiertes bleibt stehen, das zuletzt Gespielte gewinnt. Kleiner AirPods-Akku oben rechts.
- **Kalender:** Tag, Woche und Monat, Beitreten-Knopf, Countdown ab 5 Minuten vorher
- **Zwischenablage:** letzte 12 Texte, Bilder und Screenshots im 4er-Raster, bleibt nach Neustart, erst nach dem Einschalten
- **Timer:** kurze Timer und Lerntimer (25/5, nach 4 Runden 15), läuft immer neben der Kamera mit
- **Ohne Tab, nur neben der Kamera:** Warnung bei Kopfhörern über 80 %, AirPods-Akku unter 20 % (alle 20 Min gelesen, nur wenn verbunden), Safari-Downloads
- Dichtes Liquid Glass oder ganz klares Glas (Menüleisten-Symbol), letzter Tab wird gemerkt, Start beim Anmelden, Kopieren oder Verschieben umschaltbar

Bewusst weggelassen: KI-Verbrauch und Speicheranzeige (Code liegt nicht mehr im Projekt), Wetter, Spiegel, Notizen, Helligkeit (keine öffentliche Schnittstelle).

PDF geht mit Bildern, PDFs, Text, RTF und Word. Bei Word bleiben Text und einfache Formatierung erhalten, Bilder und aufwendiges Layout nicht. PowerPoint, Excel und Pages gehen nicht.

## Safari-Videos einschalten
1. In der Notch: Musik → „Safari-Videos einschalten“
2. Safari → Settings → Advanced: „Show features for web developers“ anhaken
3. Safari → Settings → Developer → Automation: „Allow JavaScript from Apple Events“ anhaken ([Apple-Dokumentation](https://developer.apple.com/documentation/safari-developer-tools/developer-settings))
4. Video starten und die Frage von macOS mit „Allow“ beantworten

**Was das bedeutet:** Jede App, der du die Steuerung von Safari erlaubst, kann dann Inhalte deiner offenen Webseiten lesen und bedienen, auch auf Seiten, bei denen du angemeldet bist. Die Notch App liest nur Titel, Kanal, Vorschaubild und Position des Videos. Wer Zugriff hat, steht in System Settings → Privacy & Security → Automation.

**Grenzen:** Eingebettete Player fremder Seiten (iframes) und Seiten, die ihr Video abschotten, werden nicht erkannt. Hintergrund-Tabs werden nur auf bekannten Videoseiten durchsucht (Liste `hosts` in `SafariMedia.swift`).

## Rechte nach Neubau
`run.sh` signiert die App so, dass macOS sie an der Kennung `local.meinnotch.app` wiedererkennt. Freigaben für Kalender, Musik, Safari und Ordner bleiben dadurch nach jedem Neubau erhalten. Ein eigenes Zertifikat ist nur noch nötig, wenn du willst: `SIGN_ID="Name" ./run.sh`.

## Nächste Schritte

### 1. Eigene Lieblingsordner

> Ergänze die Ziehflächen um bis zu 4 eigene Ordner, die ich selbst festlege. Speichere sie dauerhaft.

### 2. PDF-Werkzeuge

> Ergänze in der Ablage PDF-Werkzeuge: PDF verkleinern, einzelne Seiten herausnehmen, drehen und Reihenfolge ändern. Originale nie verändern.

### 3. Text aus Bildern

> Ergänze die Aktion „Text kopieren“: Text aus Bildern und Scans mit Apples Vision-Framework erkennen, nur auf dem Mac.

### 4. Tippen statt klicken

> Baue ein globales Tastenkürzel ⌃⌥Leertaste, das die Notch mit einem Eingabefeld öffnet. „25 min fokus“ startet den Timer, „mama anrufen um 19 uhr“ legt eine Erinnerung an. Zeige vor dem Anlegen eine Vorschau.

### 5. Claude-Code-Status

> Baue ein Modul, das meine laufenden Claude-Code-Sitzungen zeigt: arbeitet, wartet auf mich, fertig. Nutze Claude-Code-Hooks, die an einen lokalen Unix-Socket der App melden. Zeige mir die Änderung an meinen Hook-Einstellungen, bevor du sie schreibst.

### 6. Einstellungen

> Baue ein Einstellungsfenster über das Menüleisten-Symbol: Module ein- und ausschalten, Reihenfolge, Transparenz, Verzögerung beim Öffnen und Bildschirm wählen.

### Weitere Browser

> Erweitere SafariMedia um Brave und Chrome. Dort heißt der Befehl „execute javascript“, die Einstellung liegt unter View → Developer.

## Wenn etwas klemmt
- **Baufehler:** Fehlermeldung komplett an Claude geben.
- **Sieht falsch aus:** „Führe ./run.sh snapshot aus, sieh dir die Bilder an und behebe …“
- **Notch reagiert nicht:** `./run.sh stop`, dann `./run.sh`. Andere Notch-Apps vorher beenden.

## Weitergeben
Für dich allein genügt alles so. Für andere brauchst du das Apple Developer Program (99 $/Jahr) zum Signieren und Notarisieren und einen eigenen Namen, nicht „MacNotch“.

## Quellen
[macnotch.app](https://macnotch.app/) · [macnotch.io](https://macnotch.io/) · [Setapp](https://setapp.com/apps/macnotch) · [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) · [boring.notch, GPL-3.0](https://github.com/TheBoredTeam/boring.notch) · [DynamicNotchKit, MIT](https://github.com/MrKai77/DynamicNotchKit)
