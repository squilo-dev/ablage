# Ablage

Ein Zwischenablage-Verlauf für macOS 26 und neuer. Ablage merkt sich alles, was du kopierst, und zeigt es in einer
Leiste am unteren Bildschirmrand. Die Bedienung ist an Paste angelehnt; Verlauf und Pinboards lassen sich aus Paste
übernehmen.

![Verlauf im Panel](docs/panel.png)

[English](README.md)

## Funktionen

- **Verlauf** mit Text, formatiertem Text, Links, Bildern, Dateien und Farben, neueste zuerst. Doppelte Kopien
  rücken nach vorn statt doppelt im Verlauf zu stehen.
- **Pinboards** für Einträge, die bleiben sollen: Name, Farbe, Reihenfolge per Ziehen.
- **Suche** über Titel, Text, Links, Dateinamen, App-Namen und erkannten Text in Bildern, mit Filtern nach Typ,
  App, Pinboard und Datum. Filterwörter werden beim Tippen mit dem Leerzeichen zum Filter: „mail link meeting“
  findet Links aus Mail mit „meeting“. ⌫ direkt danach macht das Wort wieder zu Text.
- **Vorschau** (Leertaste), **Bearbeiten** (⌘E: Text mit Formatierung, Links, Farben, Bilder drehen, Hintergrund
  entfernen, Text erkennen), **Umbenennen** (⌘R), neuer Texteintrag (⌘N).
- **Einfügen** direkt in die aktive App oder nur in die Zwischenablage, auf Wunsch immer als reiner Text.
- **Import aus Paste**: Verlauf, Pinboards, Titel, Apps und Zeitpunkte.
- Läuft in der Menüleiste, ohne Dock-Symbol. Alles bleibt auf dem Mac, keine Synchronisierung, keine Statistik.

![Suche mit Filter](docs/search.png)

Die Oberfläche ist deutsch.

## Voraussetzungen

- macOS 26 oder neuer, Mac mit Apple-Chip. Getestet mit macOS 27.2.

## Installieren

### Herunterladen

1. `Ablage-x.y.z.zip` unter [Releases](https://github.com/squilo-dev/ablage/releases/latest) laden und entpacken.
2. `Ablage.app` in den Ordner Programme legen.
3. Öffnen. Beim ersten Mal blockiert macOS die App, weil sie nicht notarisiert ist (dafür braucht es ein bezahltes
   Apple-Entwicklerkonto). Unter Systemeinstellungen → Datenschutz & Sicherheit nach unten scrollen und bei Ablage
   auf **Dennoch öffnen** klicken.
   Meldet macOS, die App sei beschädigt: `xattr -dr com.apple.quarantine /Applications/Ablage.app` im Terminal
   ausführen und erneut öffnen.
4. Die Zugriffsfrage für die Zwischenablage mit „Erlauben“ beantworten (siehe [Berechtigungen](#berechtigungen)).

### Selbst bauen

```sh
xcode-select --install        # einmalig, falls die Command Line Tools fehlen (Swift 6.2, Xcode ist nicht nötig)
git clone https://github.com/squilo-dev/ablage.git
cd ablage
./build.sh install            # baut und kopiert nach ~/Applications/Ablage.app
open ~/Applications/Ablage.app
./build.sh test               # optional: alle Tests
```

Weitere Befehle: `./build.sh` baut nur `build/Ablage.app`, `./build.sh icon` zeichnet das Symbol neu,
`./build.sh zip` packt ein Release-ZIP. Externe Pakete gibt es keine.

## Aufrufen

- Tastenkürzel ⇧⌘V (änderbar unter Einstellungen > Tastenkürzel). ⇧⌘V oder Esc schließt das Panel wieder.
- Klick auf das Symbol in der Menüleiste, Rechtsklick für das Menü (Pausieren, Einstellungen, Beenden).
- Ablage.app erneut öffnen zeigt die Einstellungen (der Weg zurück, wenn Symbol und Tastenkürzel aus sind).
- URL-Schema: `ablage://show`, `ablage://show?list=<history|Pinboard-Name>`, `ablage://search?q=<Text>`,
  `ablage://hide`, `ablage://settings?tab=<allgemein|tastenkürzel|datenschutz|daten>`.
  `q` gilt wie eingefügter Text: Filterwörter darin werden nicht zu Filtern.

## Tasten im Panel

| Taste | Aktion |
|---|---|
| ← / → | voriger / nächster Eintrag |
| ↩ oder Doppelklick | einfügen |
| ⇧↩ | als reinen Text einfügen |
| ⌘C | nur in die Zwischenablage |
| Leertaste | Vorschau |
| ⌘O | öffnen (Link im Browser, Datei in ihrer App) |
| ⌘E / ⌘R / ⌘N | bearbeiten / umbenennen / neuer Texteintrag |
| ⌫ / ⌘Z | löschen / Löschen rückgängig |
| Tippen oder ⌘F | suchen, ⌘F ein zweites Mal öffnet die Filter |
| ⌘← / ⌘→ | vorige / nächste Liste (Verlauf, Pinboards) |
| ⇧⌘N | neues Pinboard |
| ⌘T | Aufnahme pausieren / fortsetzen |
| ⌘, | Einstellungen |

Alle Tasten stehen in [`docs/SPEC.md`](docs/SPEC.md) §5, die Einstellungen in §8.

## Berechtigungen

- **Zugriff auf die Zwischenablage:** macOS 26 fragt, ob Ablage lesen darf, was andere Apps kopieren. Ohne
  „Erlauben“ speichert Ablage nichts. Änderbar unter Systemeinstellungen → Datenschutz & Sicherheit. Das Panel und
  die Einstellungen (Datenschutz) zeigen an, wenn der Zugriff fehlt.
- **Bedienungshilfen:** nur für „Einfügen: In aktive App“, denn Ablage drückt dafür ⌘V in der aktiven App. Ohne
  Freigabe fragt das Panel beim ersten Einfügen nach („Bedienungshilfen erlauben“ oder „Nicht jetzt, in die
  Zwischenablage kopieren“). Ablage ist mit gehärteter Laufzeit signiert, andere Programme können also keinen Code
  einschleusen, um die Freigabe mitzunutzen.

Das Release und selbst gebaute Apps sind ad-hoc signiert. macOS bindet die Freigabe für Bedienungshilfen an die
Signatur, nach einem Update oder Neubau muss sie deshalb neu erteilt werden (Eintrag entfernen und Ablage neu
hinzufügen). Wer oft neu baut, legt im Schlüsselbund ein eigenes Codesignatur-Zertifikat „Ablage Lokal Signatur“
an; `build.sh` signiert dann damit, und die Freigaben bleiben.

## Daten und Datenschutz

- Die Daten liegen in `~/Library/Application Support/Ablage/` (SQLite-Datenbank und Dateien für Bilder und
  Inhalte), die Einstellungen in der Domain `local.ablage`. Nichts davon verlässt den Mac.
- **Ablage speichert alles, was kopiert wird**, auch Passwörter und andere Inhalte, die Passwortmanager als
  vertraulich oder flüchtig markieren. Ausschlussregeln gibt es nicht. Zum Schutz hilft Pausieren (⌘T im Panel
  oder im Menü der Menüleiste).
- Netzwerk nutzt Ablage nur für Links: Für einen kopierten Link lädt es die Seite einmal (Titel, Bild), und die
  Vorschau (Leertaste) eines Links zeigt die Seite selbst. Einmal-Links wie Anmeldelinks können dadurch verbraucht
  werden. „Linkvorschauen laden“ lässt sich unter Einstellungen > Datenschutz abschalten.
- Texterkennung in Bildern läuft auf dem Mac (Vision).

## Import aus Paste

Über Einstellungen > Daten > „Aus Paste importieren …“ oder auf der Kommandozeile:

```sh
Ablage --import-paste <Ordner>/db.sqlite --dry-run   # Probelauf, speichert nichts
Ablage --import-paste <Ordner>/db.sqlite             # Import
```

Am besten eine Kopie der Paste-Datenbank importieren, nicht die laufende. Der Import liest die Datei nur, übernimmt
Zeitpunkte, Titel, Apps (mit Symbol und Kopfzeilenfarbe) und Pinboards und ist wiederholbar: Ein zweiter Lauf
importiert nichts doppelt. Die Ausgabe nennt nur Anzahlen, keine Inhalte. Auf der Kommandozeile vorher Ablage
beenden: Solange Ablage denselben Datenordner nutzt, bricht der Import ab (der Probelauf geht trotzdem).
Exit-Codes: 0 fertig, 1 Datei fehlt, 2 Import fehlgeschlagen, 3 fertig mit Fehlern bei einzelnen Einträgen,
4 Ablage läuft.

Importierte Einträge behalten ihr Datum aus Paste. „Verlauf behalten“ gilt auch für sie: Was im Verlauf älter ist
als der eingestellte Zeitraum (Standard 1 Monat), löscht Ablage beim nächsten Aufräumen (beim Start und danach
stündlich), ohne zu fragen. Angeheftete Einträge bleiben. Wer den ganzen Verlauf behalten will, stellt „Verlauf
behalten“ vor dem Import auf „Unbegrenzt“. Wie Paste seine Daten ablegt, steht in [`docs/IMPORT.md`](docs/IMPORT.md).

## Entwickeln

```sh
swift build
ABLAGE_TEST_TMPDIR=/pfad/zu/scratch swift test
.build/debug/Ablage --snapshot /pfad/zu/scratch [--scene <name>] [--appearance light|dark|both]
.build/debug/Ablage --list-scenes
```

Die Snapshots zeichnen alle Ansichten mit Beispieldaten als PNG, ohne Fenster auf dem Bildschirm. Daher stammen
auch die Bilder oben.

Umgebungsvariablen für Tests und Probeläufe, damit nichts an echten Daten oder der echten Zwischenablage passiert:

| Variable | Wirkung |
|---|---|
| `ABLAGE_DATA_DIR=<Ordner>` | Daten und Einstellungen (`<Ordner>/preferences.plist`) in diesem Ordner statt im Standardort |
| `ABLAGE_PASTEBOARD=<Name>` | beobachtet und beschreibt eine benannte Zwischenablage statt der allgemeinen |
| `ABLAGE_DISABLE_HOTKEY=1` | registriert keine globalen Tastenkürzel |
| `ABLAGE_DOCK_ICON=1` | läuft mit Dock-Symbol, etwa für Werkzeuge, die nur Apps im Dock bedienen |
| `ABLAGE_TEST_TMPDIR=<Ordner>` | nur Tests: Ort für temporäre Testdaten |
| `ABLAGE_PASTE_STORE_COPY=<Kopie>/db.sqlite` | nur Tests: Importtest gegen eine Kopie einer echten Paste-Datenbank |
| `ABLAGE_LIVE_WINDOW_TESTS=1` | nur Tests: Fenstertests mit echten Fenstern (Editor, Suchfeld) |

Eine Probe-Instanz startet so (die Variablen wirken nur beim Start, nicht für eine schon laufende Instanz):

```sh
open -a build/Ablage.app --env ABLAGE_DATA_DIR=/pfad/zu/scratch --env ABLAGE_PASTEBOARD=ablage.probe \
  --env ABLAGE_DISABLE_HOTKEY=1 "ablage://show"
```

| Pfad | Inhalt |
|---|---|
| `Sources/AblageCore` | Datenmodell, SQLite-Speicher, Aufnahme, Suche, Import, Einstellungen |
| `Sources/AblageUI` | Panel, Karten, Suche, Pinboards, Vorschau, Bearbeiten, Einstellungen, Snapshots |
| `Sources/Ablage` | Startpunkt der App und Kommandozeile |
| `Tests/` | Tests für beide Module (swift-testing) |
| `docs/SPEC.md` | Verhalten, Tasten, Einstellungen |
| `docs/ARCHITECTURE.md` | Aufbau des Codes |
| `docs/IMPORT.md` | Datenformat von Paste und Import |
| `icon/make_icon.swift` | zeichnet das App-Symbol |

Kommentare und Doku im Code sind englisch.

## Deinstallieren

1. Unter Einstellungen > Allgemein „Beim Anmelden öffnen“ ausschalten, dann Ablage beenden.
2. `Ablage.app` löschen.
3. Daten und Einstellungen löschen: `rm -rf ~/Library/Application\ Support/Ablage` und `defaults delete local.ablage`.
4. Freigaben entfernen: `tccutil reset All local.ablage`.

## Bekannte Grenzen

- Kein Quick Paste (⌘1–9), kein Paste Stack, keine Ausschlussregeln, keine Synchronisierung zwischen Geräten,
  keine App für iPhone oder iPad.
- Die Zwischenablage wird alle 0,25 s abgefragt. Wird zweimal innerhalb dieser Zeit kopiert, fehlt die erste
  Kopie im Verlauf. Liefert eine App ihren Inhalt nur zögernd, wartet Ablage bis zu 60 s darauf, solange nichts
  Neues kopiert wird. Zusätzliche Formate einer langsamen App (etwa Dateisymbole) bekommen 1 s je Format und 3 s
  insgesamt; was dann fehlt, wird nicht gespeichert.
- Erneut kopierter Inhalt rückt nach vorn und übernimmt Formatierung und App der neuen Kopie. Angeheftete
  Einträge behalten ihren Inhalt.
- Inhalte von iPhone oder iPad (Universelle Zwischenablage) stehen ohne App im Verlauf. Läuft so ein Inhalt ab,
  legt macOS die vorige Kopie zurück; das zählt nicht als neue Kopie.
- Ob eine andere App dasselbe globale Kürzel nutzt, kann Ablage nicht erkennen. Läuft Paste noch, warnt
  Einstellungen > Tastenkürzel, denn Paste öffnet sich ebenfalls mit ⇧⌘V.
- Inhalte unbekannter Typen werden gespeichert und lassen sich einfügen, zeigen aber keine Vorschau.
- ⌘Z stellt Gelöschtes bis zu einer Stunde lang wieder her (die letzten 20 Löschvorgänge, nur solange Ablage
  läuft). „Verlauf löschen …“ lässt sich nicht rückgängig machen.
- Nicht eigens geprüft: Start beim Anmelden nach einem Neustart, die eingebettete Webseite in der Linkvorschau,
  Ziehen von Karten in andere Apps, externe Bildschirme.
- Nicht notarisiert (siehe [Installieren](#installieren)).

## Lizenz

[MIT](LICENSE). Ablage hat nichts mit Paste oder dessen Herstellern zu tun und ist nicht mit Apple verbunden.
