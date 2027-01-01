# WanderNavi auf iPhone und Android

Neue Funktionen werden für beide Apps geprüft. Die Tabelle nennt die zugehörigen Quellbereiche und den erwarteten Ablauf. Gerätespezifische Prüfungen stehen weiter unten.

| Funktion | iOS | Android | Gemeinsames Verhalten |
| --- | --- | --- | --- |
| Konto | WanderServer, ServerSettings | Server, MainActivity | HTTPS, Gastzugriff bei öffentlicher Installation, lokales Konto, Authentik, geschützte Sitzung und Abmeldung |
| Touren und Orte | Library, GeoExplorer | Library, Explorer | Suche, Filter, mehrere Sortierkriterien, Stempel, Wegpunkte, Höhenprofil und Kartenausschnitt |
| Karte | ExplorerMap | Map | Einblendbare Ebenen, Zoomgrenzen, Fotos, 28 OSM-Kategorien und Ortssuche |
| Planer | PlannerView | Planner | Kartenausschnitt, Startpunkt, Bearbeiten, Kopieren, getrennte Entwürfe und Bestätigung vor dem Routenwechsel |
| Offline | OfflineStore | Offline | OpenTopoMap entlang der Route, Vorschaubilder, Teil-Downloads und Trennung nach Konto und Server |
| Navigation | Course, WanderNaviApp | Navigation, Live | Entfernung, Ankunft, nächster Wegpunkt, Richtung und Abweichung zur echten Strecke |
| Aufzeichnung | Recording, Recorder, RecordingStore | Tracks, Tracking, Recovery | Aufnahme im Hintergrund, getrennte Pausen, Wiederaufnahme mit Valhalla oder Luftlinie |
| GPX | ArchiveView, RecordingFinish | Archive | Lokale Karte, Export, Teilen, Löschen, bestätigte private Begehung und Wiederholungen mit derselben Aufzeichnungs-ID |
| Gruppe | LiveSharing | Live, Tracking | Wahl einer Gruppe, aktueller Standort, Ablauf, Widerruf und automatischer Stopp bei Pause |
| Fotos | Photos, PhotoManagement, PhotoDestinationView | Photos, Albums | Gerät und Server, Umkreissuche und Routensuche, Alben, Aufnahmeort, Zuordnungen und Vorschaubild |
| Offline-Hilfe | HelpView | Help | Aufklappbare Bedienhinweise und App-Version |

iOS verwendet Apple Karten und OpenFreeMap. Android verwendet MapLibre mit OpenFreeMap, EOxCloudless 2025 für Satellit und Hybrid sowie die lokal gesicherten Topokarten. Die Satellitendaten stehen unter [CC BY-NC-SA 4.0](https://cloudless.eox.at/documentation/license). Die iPhone-Aufzeichnung nutzt Core Location und ein Journal. Android verwendet einen Standortdienst mit Benachrichtigung und speichert Messpunkte und Status in einer Room-Transaktion.

## Automatische Prüfungen

Beide Testsuiten lesen getrennte Streckenstücke aus `shared/route.json` und eine geroutete Verbindung zwischen zwei Messpunkten aus `shared/recovery.json`. Die Datei `shared/maintenance.json` enthält dieselben Eingaben und Sollwerte für Höhenlücken, GPX-Übertragungen, Fotomarker und offene Sammelziele. In `tests/parity.tsv` steht zu jedem Swift-Test ein Android-Test für den zugehörigen Anwendungsfall. `python3 tests/check_parity.py` erkennt fehlende oder umbenannte Tests. Die Zuordnung prüft die Namen. Die Assertions laufen in den plattformspezifischen Workflows. Für Änderungen an den Testdaten starten beide Builds.

## Abnahme auf Geräten

1. Melde dich über beide Verfahren an. Brich den Browserdialog einmal ab. Prüfe Gastrechte und wechsle das Konto. Kontrolliere, ob Entwürfe, Vorschaubilder und Offline-Pakete getrennt bleiben.
2. Vergleiche dieselbe Tour und denselben Ort auf beiden Geräten. Prüfe Jahr, Stempel, Sichtbarkeit, Sortierung, Kartenausschnitt, Beschriftungen und Höhenprofil.
3. Unterbrich den Download, setze ihn fort und öffne die gesicherte Tour im Flugmodus nach einem Neustart. Prüfe die Karte entlang der Strecke und die Wegpunkte.
4. Starte die Navigation, sperre den Bildschirm und gehe weiter. Prüfe nach dem Entsperren Kompass, Abweichung und aufgezeichnete Strecke. Öffne eine andere Tour und ändere die aktive Route im Planer.
5. Beende die App während der Aufnahme vollständig. Wechsle den Standort und tippe nach dem Neustart auf **Weiter**. Prüfe einmal online und einmal ohne Netz. Vergleiche GPS-Punkte, geschätzte Verbindung und GPX-Export. Wiederhole den Versuch mit einer bewussten Pause. Die Pause muss offen bleiben.
6. Speichere eine GPX offline zu einer Begehung und stelle die Verbindung wieder her. Prüfe, dass nur eine Begehung erscheint. Versuche anschließend eine bereits belegte Begehung auszuwählen.
7. Teile den Standort mit einer Gruppe und kontrolliere ihn mit einem Mitglied und einem fremden Konto. Prüfe Widerruf, Pause und Ablauf bei Netzverlust.
8. Gib nur ausgewählte Gerätefotos frei. Prüfe Suche entlang einer Route mit Lücke, Upload mit und ohne GPS, Wiederverwendung, Sichtbarkeit und Wechsel des Vorschaubilds.
