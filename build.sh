#!/bin/zsh
# Baut build/Ablage.app (Release). Liegt im Schlüsselbund ein eigenes Zertifikat „Ablage Lokal Signatur“,
# signiert es damit, sonst ad-hoc. Mit festem Zertifikat behält macOS die Freigaben (Bedienungshilfen,
# Einfügen aus anderen Apps) über Neubauten hinweg, ad-hoc gehen sie bei jedem Neubau verloren.
#   ./build.sh           nur bauen
#   ./build.sh icon      Icon neu zeichnen (icon/make_icon.swift → icon/Ablage.icns), dann bauen
#   ./build.sh install   bauen und nach ~/Applications kopieren, bei Launch Services anmelden
#   ./build.sh zip       bauen, ad-hoc signieren und build/Ablage-<Version>.zip für ein Release packen
#   ./build.sh test      alle Tests (swift test; weitere Argumente gehen an swift test, etwa --filter)
set -euo pipefail
cd "${0:A:h}"
APP=build/Ablage.app

if ! command -v swift >/dev/null; then
  echo "swift fehlt. Zuerst die Command Line Tools installieren: xcode-select --install" >&2
  exit 1
fi

if [[ "${1:-}" == "test" ]]; then
  exec swift test "${@:2}"
fi

if [[ "${1:-}" == "icon" || ! -f icon/Ablage.icns ]]; then
  rm -rf build/Ablage.iconset && mkdir -p build
  swift icon/make_icon.swift build/Ablage.iconset
  iconutil -c icns build/Ablage.iconset -o icon/Ablage.icns
fi

swift build -c release --product Ablage
BIN="$(swift build -c release --show-bin-path)/Ablage"

rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp bundle/Info.plist "$APP/Contents/Info.plist"
cp icon/Ablage.icns "$APP/Contents/Resources/Ablage.icns"
cp "$BIN" "$APP/Contents/MacOS/Ablage"
plutil -lint -s "$APP/Contents/Info.plist"
IDENTITY="Ablage Lokal Signatur"
if [[ "${1:-}" != "zip" ]] && security find-identity -v -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
  # Gehärtete Laufzeit: blockiert eingeschleusten Code (DYLD_INSERT_LIBRARIES), der sonst Ablages
  # Bedienungshilfen-Recht und den Verlauf mitbenutzen könnte. Ablage braucht dafür keine Ausnahmen.
  codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$APP"
else
  [[ "${1:-}" == "zip" ]] || echo "Hinweis: kein Zertifikat „$IDENTITY“, signiere ad-hoc. Freigaben gehen bei jedem Neubau verloren." >&2
  codesign --force --options runtime --sign - "$APP"
fi
codesign --verify --strict "$APP"
echo "gebaut: $APP"

if [[ "${1:-}" == "install" ]]; then
  pkill -x Ablage 2>/dev/null || true
  rm -rf ~/Applications/Ablage.app
  cp -R "$APP" ~/Applications/Ablage.app
  touch ~/Applications/Ablage.app
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f ~/Applications/Ablage.app
  echo "installiert: ~/Applications/Ablage.app"
fi

if [[ "${1:-}" == "zip" ]]; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" bundle/Info.plist)
  rm -f "build/Ablage-$VERSION.zip"
  # Ohne erweiterte Attribute und Ressourcen, Zeiten in UTC: keine Herkunftsdaten des bauenden Macs im ZIP.
  TZ=UTC ditto -c -k --norsrc --noextattr --noacl --keepParent "$APP" "build/Ablage-$VERSION.zip"
  shasum -a 256 "build/Ablage-$VERSION.zip"
fi
