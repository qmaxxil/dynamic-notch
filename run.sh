#!/bin/bash
# ./run.sh            bauen und starten
# ./run.sh build      nur bauen
# ./run.sh stop       App beenden
# ./run.sh test       Datei-Aktionen mit Testdateien prüfen
# ./run.sh snapshot   Bilder aller Module nach build/snapshots schreiben
set -euo pipefail
cd "$(dirname "$0")"
APP="$PWD/build/Notch-Erweiterung für MacBook.app"
BIN="$APP/Contents/MacOS/MeinNotch"

# Ohne Xcode fehlt dem SDK ab macOS 27 das Makro-Plugin für @State. Das 26er-SDK braucht es nicht.
SDK_ARGS=()
SDK26=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
if ! xcodebuild -version >/dev/null 2>&1 && [ -d "$SDK26" ]; then SDK_ARGS=(--sdk "$SDK26"); fi

# Über den Programmnamen, weil „ü“ im Pfad anders kodiert sein kann als im Skript.
stop() { pkill -x MeinNotch 2>/dev/null || true; }

build() {
    swift build -c release ${SDK_ARGS[@]+"${SDK_ARGS[@]}"}
    rm -rf "$APP"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
    cp "$(swift build -c release ${SDK_ARGS[@]+"${SDK_ARGS[@]}"} --show-bin-path)/MeinNotch" "$BIN"
    cp Resources/Info.plist "$APP/Contents/Info.plist"
    if [ -n "${SIGN_ID:-}" ]; then
        codesign --force --sign "$SIGN_ID" "$APP"
    else
        # Ohne Zertifikat merkt sich macOS Freigaben (Kalender, Safari, Musik) sonst nur für genau diesen Build.
        # Mit dieser Regel erkennt es die App über ihre Kennung wieder, auch nach jedem Neubau.
        codesign --force --sign - --requirements '=designated => identifier "local.meinnotch.app"' "$APP"
    fi
}

case "${1:-start}" in
    start)    stop; build; open "$APP"; echo "Läuft. Fahr mit der Maus an die Notch." ;;
    build)    build ;;
    stop)     stop ;;
    test)     build; "$BIN" --selbsttest ;;
    snapshot) build; mkdir -p build/snapshots; "$BIN" --snapshot "$PWD/build/snapshots" ;;
    *)        sed -n '2,6p' "$0"; exit 1 ;;
esac
