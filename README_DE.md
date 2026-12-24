# SimpleSnapshotTesting

[English](README.md) · Deutsch

Lokales Swift Package für XCTest und Swift Testing im iOS-Simulator
(iOS 17+, Swift 6.2+, Xcode 26+). In Xcode **File → Add Package Dependencies
→ Add Local** wählen, den Ordner `SimpleSnapshotTesting` öffnen und das
Produkt nur mit dem Test-Target verknüpfen.

## Verwendung

Der Test erstellt das `UIImage` selbst. Bei XCTest die Testmethode mit
`@MainActor` markieren, bei Swift Testing mit `@Test @MainActor`.

```swift
import SimpleSnapshotTesting

// Innerhalb der Testmethode:
assertSnapshot(image, named: "LoginView") // Standard: .spatial
assertSnapshot(icon, named: "LoginIcon", comparison: .exact)
```

Bei einem Aufruf von `assertSnapshot` aus `Login/LoginTests.swift` lautet der Pfad
`Login/__ReferenceSnapshots__/LoginView.png`. Der Name enthält keine
Dateiendung und muss pro Verzeichnis eindeutig sein, unabhängig von der
Großschreibung. Keine automatisch angehängten Nummern oder Testnamen.
Eigene Hilfsfunktionen für `assertSnapshot` müssen die Standardparameter
`#fileID`, `#filePath`, `#function`, `#line` und `#column` des Aufrufers weiterreichen.

## Bildvergleich

**Auch bestehende Aufrufe ohne `comparison` verwenden jetzt `.spatial`.**
Im normalen Betrieb ersetzt das Package eine tolerierte Referenz automatisch
durch das aktuelle Bild. Für einen ersten Lauf ohne Schreibzugriff
`SNAPSHOT_READ_ONLY=true` setzen. Für den bisherigen strengen Vergleich
`comparison: .exact` verwenden.

Beide Verfahren vergleichen sRGB-Pixel mit 8 Bit pro RGBA-Kanal und
vormultipliziertem Alpha. PNG-Kompression, Metadaten und UIKit-Skalierung
allein spielen keine Rolle. Andere Pixelmaße gelten immer als relevante
Änderung. Bei `.exact` genügt ein einziger abweichender Pixel.

Bei `.spatial` zählt pro Pixel die größte absolute Differenz der vier
Kanäle (0 bis 255). Die Änderung ist relevant, sobald eine Bedingung zutrifft:

- Ein Pixel weicht um mehr als 80 Stufen ab.
- Mindestens 32 aufeinanderfolgende Pixel in einer Zeile oder Spalte weichen
  jeweils um mehr als 20 Stufen ab.
- In einem beliebigen 8 × 8 Pixel großen Bereich weichen mindestens 40 Pixel
  jeweils um mehr als 20 Stufen ab.

Das Verfahren bewertet keine Inhalte. Auch beabsichtigte schwache Farbänderungen
können toleriert werden, und kleine Änderungen können sich über mehrere
Aktualisierungen summieren. Für farbkritische Tests empfiehlt sich `.exact`.

Bei vorhandenen Display-P3-Referenzen kann `UIImage.pngData()`
anders runden als die direkte Umwandlung nach sRGB. Weicht ein aufrecht
orientiertes Bild mit Fließkomma-Farbkanälen ab, vergleicht das Package
es zusätzlich über diesen UIKit-PNG-Weg, bevor es die gewählte Vergleichsregel
anwendet. Neue Referenzen bleiben im 8-Bit-sRGB-Format.

## Betriebsarten

| Betriebsart | Referenz fehlt | Tolerierte Abweichung | Relevante Änderung |
|---|---|---|---|
| Normal | PNG anlegen, bestanden | PNG ersetzen, bestanden | Fehler, Original behalten |
| `record: true` oder `SNAPSHOT_RECORD=true` | PNG anlegen, bestanden | PNG ersetzen, bestanden | PNG ersetzen, bestanden |
| CI erkannt oder `SNAPSHOT_READ_ONLY=true` | Fehler | Bestanden, Original behalten | Fehler, Original behalten |

Gleiche Bilder werden nicht neu geschrieben. Beschädigte Referenzen und
Git-LFS-Zeiger werden auch im Record-Modus nicht ersetzt. Git LFS ist im
verwendenden Projekt einzurichten.

```swift
// Einmalig zum Übernehmen einer beabsichtigten Änderung, danach entfernen:
assertSnapshot(image, named: "LoginView", record: true)
```

## CI und Umgebungsvariablen

Das Package schaltet automatisch in den Nur-Lesen-Modus, wenn im
**Testprozess** mindestens eine dieser Bedingungen erfüllt ist:

- `CI`, `GITLAB_CI` oder `GITHUB_ACTIONS` hat den Wert `true` (unabhängig
  von der Großschreibung) oder `1`.
- `JENKINS_URL` enthält einen nicht leeren Wert.

Der Nur-Lesen-Modus hat Vorrang vor `record: true` und `SNAPSHOT_RECORD=true`.
Variablen des CI-Runners erreichen den Simulator nicht immer. Falls der
Testprozess sie nicht erhält, im Xcode-Scheme oder Testplan für die CI
explizit `SNAPSHOT_READ_ONLY=true` setzen.

Bei getrennten parallelen Testprozessen kann eine gemeinsame,
pro Testlauf eindeutige `SNAPSHOT_RUN_ID` die Registrierung der Teststellen
verbinden. Sonst wird `XCTestSessionIdentifier` verwendet, ohne diesen eine
prozesslokale Kennung. Die Registrierung nutzt temporäre Dateien außerhalb
des Referenzordners.

## Fehlerdiagnose

Neue Referenzen enthalten im PNG-Feld `Description` einen versionierten
JSON-Datensatz. Er umfasst, soweit verfügbar, iOS und Xcode mit Buildnummern,
Simulatormodell, Bildschirmauflösung und -skalierung, Bildskalierung, Sprache,
Region, Darstellungsmodus und Dynamic Type. Das Package speichert weder den
Quellpfad noch die vollständigen Prozessvariablen im PNG.

Wenn der Test etwa für eine einzelne View Dark Mode erzwingt, die beim
Rendern verwendeten Traits übergeben. Ohne Angabe gilt die aktuelle
Trait Collection am Aufrufort. Das Bild selbst liefert diese Information nicht.

```swift
assertSnapshot(image, named: "LoginDark", traits: view.traitCollection)
```

Bei einem Fehler zeigt Xcode die Änderungen der Umgebung an der Teststelle.
Sie sind Hinweise, keine Diagnose der Ursache und kein Grund zum Bestehen.
Bestehende PNGs ohne Metadaten funktionieren weiter. Der Testbericht enthält
`failed.png`, bei lesbarer Referenz `reference.png`, bei gleichen Maßen
`difference.png` mit pink markierten Änderungen sowie `comparison.json`.
Der JSON-Bericht enthält den Vergleichsmodus und bei räumlicher Auswertung
die maximale Kanalabweichung, die längste Folge und die höchste Belegung
eines 8 × 8-Feldes. Bei tolerierten Unterschieden erscheinen die Messwerte
und der Schreibstatus im Testprotokoll.

## Package-Tests

Im Package-Ordner mit einer installierten Simulator-Destination ausführen:

```sh
xcodebuild test -scheme SimpleSnapshotTesting \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5'
```
