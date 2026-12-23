<div align="center">

# Notch-Erweiterung für MacBook

**Die schwarze Notch am MacBook wird endlich nützlich.**<br>
Musik, Dateien, Kalender, Zwischenablage und Lerntimer, genau dort, wo sonst nur die Kamera sitzt.

[![Herunterladen](https://img.shields.io/github/v/release/qmaxxil/dynamic-notch?label=Herunterladen&style=for-the-badge&color=0A84FF&labelColor=1c1c1e&logo=apple&logoColor=white)](https://github.com/qmaxxil/dynamic-notch/releases/latest)

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-3a3a3c?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-M1%E2%80%93M5-3a3a3c?style=flat-square)
![Kostenlos](https://img.shields.io/badge/kostenlos-ohne%20Abo-30D158?style=flat-square)
[![Lizenz: MIT](https://img.shields.io/badge/Lizenz-MIT-3a3a3c?style=flat-square)](LICENSE)

<img src="docs/musik.png" alt="Die offene Notch mit dem Musik-Tab" width="700">

</div>

Ich bin Student und sitze fast täglich am MacBook. Die Notch oben in der Mitte war für mich lange einfach ein schwarzer Fleck, der Platz in der Menüleiste frisst. Es gibt Apps, die etwas daraus machen, aber die meisten kosten Geld, wollen ein Abo oder machen viel mehr, als ich brauche. Also habe ich mir meine eigene gebaut, zusammen mit [Claude Code](https://claude.com/claude-code): nur die Sachen, die ich wirklich jeden Tag benutze, schlicht und im Apple-Glas-Look. Ich hoffe, sie hilft euch genauso wie mir.

## In 3 Schritten loslegen

1. **[Neueste Version herunterladen](https://github.com/qmaxxil/dynamic-notch/releases/latest)**, ZIP öffnen und die App in **Programme** ziehen.
2. App öffnen. Warnt macOS beim ersten Mal, hilft ein Befehl im Terminal (siehe [Erstes Öffnen](#erstes-öffnen)).
3. Mit der Maus an die Notch fahren. Sie klappt auf und schließt sich eine Sekunde nach dem Wegfahren wieder. Geschlossen bleibt sie ganz schwarz und blockiert die Menüleiste nicht.

<div align="center"><img src="docs/geschlossen.png" alt="Die geschlossene Notch mit laufender Musik" width="400"></div>

## Funktionen

### 🎵 Musik
Apple Music, Spotify und YouTube in Safari mit Cover, Fortschritt, Pause, Vor/Zurück, Zufall und Wiederholen. Klein über dem Titel steht, woher der Ton kommt, zum Beispiel „Apple Music“ oder „Safari · youtube.com“. Pausierte Musik bleibt stehen, und Play spielt genau dort weiter. Sind AirPods verbunden, steht ihr Akku klein daneben.

### 📥 Ablage
Zieh Dateien auf die Notch und lass sie auf einem Feld los: AirDrop, Als PDF, Als ZIP, Verkleinern, oder ab in Dokumente, Downloads oder Schreibtisch. Deine Originale werden nie verändert.

<div align="center"><img src="docs/ziehen.png" alt="Dateien auf die Notch ziehen" width="700"></div>

### 📅 Kalender
Deine Termine als Tag, Woche oder Monat. Bei Zoom, Meet oder Teams gibt es einen „Beitreten“-Knopf, und 5 Minuten vorher läuft ein Countdown neben der Kamera.

<div align="center"><img src="docs/kalender-woche.png" alt="Kalender als Woche" width="700"></div>

### 📋 Zwischenablage
Deine letzten 12 kopierten Texte, Bilder und Screenshots. Ein Klick kopiert sie wieder, dann einfach in WhatsApp, Mail oder eine KI einfügen. Bleibt auch nach einem Neustart.

<div align="center"><img src="docs/zwischenablage.png" alt="Zwischenablage mit 12 Einträgen" width="700"></div>

### ⏱️ Timer und Lerntimer
Kurze Timer oder ein Lerntimer mit 25 Min lernen und 5 Min Pause, nach 4 Runden 15 Min. Solange er läuft, siehst du ihn immer oben neben der Kamera.

<div align="center"><img src="docs/timer-lernen.png" alt="Lerntimer" width="700"></div>

### 🔔 Kurz neben der Kamera
- Kleine Warnung, wenn du mit Kopfhörern lauter als 80 % hörst
- AirPods-Akku, wenn links, rechts oder das Case unter 20 % fällt
- Safari-Downloads mit Prozent

### ⚙️ Sonst noch
- Die Notch merkt sich den zuletzt geöffneten Tab.
- Über das Zahnrad oben rechts in der Notch lässt sich der Start beim Anmelden einschalten, das Glas zwischen milchig und ganz klar umstellen, und die App beenden.
- Im Leerlauf braucht die App praktisch keine Rechenleistung (0 % CPU, etwa 50 MB Speicher).
- „Transparenz reduzieren“ in den Bedienungshilfen wird beachtet.

Die Bilder zeigen Beispieldaten. Den Glaseffekt sieht man nur auf dem echten Bildschirm.

## Herunterladen

Die fertige App gibt es unter **[Releases](../../releases)**:

| System | Datei |
| --- | --- |
| macOS 14 oder neuer, Apple Silicon (M1 bis M5) | `Notch-Erweiterung-MacBook-…-mac-arm64.zip` |

Auf Intel-Macs bitte [selbst bauen](#selbst-bauen). Die App ist für MacBooks mit Notch gedacht. Auf Bildschirmen ohne Notch erscheint sie als kleine schwarze Leiste oben in der Mitte.

### Erstes Öffnen

Die App ist nicht kostenpflichtig bei Apple signiert. Deshalb warnt macOS einmalig:

1. ZIP öffnen und die App in **Programme** ziehen.
2. Meldet macOS, die App sei „beschädigt“ oder „nicht verifiziert“, einmal im Terminal ausführen:
   ```bash
   xattr -cr "/Applications/Notch-Erweiterung für MacBook.app"
   ```
   Danach normal öffnen.
3. macOS fragt nach und nach um Erlaubnis, immer erst dann, wenn du eine Funktion zum ersten Mal benutzt: Musik-App steuern, Kalender, Ordner. Einfach erlauben.

### YouTube und andere Videos aus Safari anzeigen

Das ist freiwillig und muss in Safari selbst eingeschaltet werden:

1. In der Notch: Musik → „Safari-Videos einschalten“
2. Safari → Einstellungen → Erweitert: „Funktionen für Webentwickler anzeigen“ anhaken
3. Safari → Einstellungen → Entwickler: „JavaScript von Apple Events erlauben“ anhaken

Gut zu wissen: Mit diesem Haken können Apps, denen du die Steuerung von Safari erlaubst, deine offenen Webseiten lesen. Die Notch liest nur Titel, Kanal, Vorschaubild und Position des Videos.

## Häufige Fragen

**Ich finde das Symbol in der Menüleiste nicht.**<br>
Bei vielen Symbolen versteckt macOS neue hinter der Notch. Alle Einstellungen gibt es deshalb auch über das Zahnrad oben rechts in der offenen Notch.

**Startet die App beim Hochfahren?**<br>
Ja, wenn du es einschaltest: Zahnrad → „Beim Anmelden starten“. Prüfen kannst du es unter Systemeinstellungen → Allgemein → Anmeldeobjekte.

**Rechts in der Menüleiste ist noch eine zweite Musik-Anzeige.**<br>
Das ist Apples eigene Anzeige „Läuft gerade“. Ausschalten unter Systemeinstellungen → Menüleiste → „Läuft gerade“.

**Läuft das auf Intel-Macs oder Macs ohne Notch?**<br>
Die fertige App ist nur für Apple Silicon. Auf Intel-Macs kannst du sie [selbst bauen](#selbst-bauen). Ohne Notch erscheint sie als kleine schwarze Leiste oben in der Mitte.

**Kostet das etwas?**<br>
Nein. Kein Abo, keine Werbung, kein Konto.

## Datenschutz

- Alles bleibt auf deinem Mac. Die App schickt nichts ins Internet. Sie lädt nur Cover-Bilder, und zwar von Spotify oder von der Videoseite, die gerade läuft.
- Die Zwischenablage ist erst nach dem Einschalten aktiv. Passwörter aus Passwort-Managern werden nie gespeichert, und „Leeren“ löscht alles.
- Erzeugte Dateien (PDF, ZIP, verkleinerte Bilder) landen in `~/Library/Application Support/MeinNotch/Ablage`.

## Selbst bauen

Voraussetzung: macOS 14 oder neuer und die Xcode Command Line Tools (`xcode-select --install`). Xcode selbst wird nicht gebraucht.

```bash
./run.sh            # bauen und starten
./run.sh stop       # beenden
./run.sh test       # Selbsttest der Funktionen
./run.sh snapshot   # Bilder aller Tabs nach build/snapshots
```

Die App landet in `build/Notch-Erweiterung für MacBook.app`. `run.sh` nimmt das macOS-26-SDK der Command Line Tools, falls es da ist.

Aufbau und Regeln für Änderungen stehen in [`CLAUDE.md`](CLAUDE.md), Ideen für später in [`BAUPLAN.md`](BAUPLAN.md). Ein neuer Tab ist eine Datei in `Sources/MeinNotch/Module/`. `TimerModule.swift` ist eine gute Vorlage.

## Lizenz

Der Programmcode steht unter der [MIT-Lizenz](LICENSE). Code, Grafiken oder Namen anderer Notch-Apps wurden nicht übernommen.
