# WanderNavi für iPhone

Die App ab iOS 17 ist ein zweiter Client für WanderNavi. Beide Clients lesen dieselben Touren, Gruppen und persönlichen Begehungen. Der ausführliche Planer, Fotos, das Stempelbuch und die Verwaltung bleiben in der PWA. Die App öffnet den Webplaner und Touren über die vorhandenen Permalinks. Änderungen an Svelte-Komponenten erscheinen nur in der Web-App.

## Installieren und verbinden

1. In SideStore die [gemeinsame Quelle](../README.md#gemeinsame-sidestore-quelle) hinzufügen und **WanderNavi** installieren. Alternativ auf GitHub unter **Releases** die unsignierte `WanderNavi.ipa` herunterladen und in SideStore unter **My Apps → +** auswählen.
2. Unter **Server** die Hauptadresse deiner WanderNavi-Web-App eingeben und **Speichern und verbinden** wählen. Die App erkennt die Anmeldemethode automatisch.
3. Bei **Mit Authentik anmelden** kann iOS deine bestehende Authentik-Sitzung in Safari nutzen. Bestätige bei Bedarf den zweiten Faktor. Wenn du dich in WanderNavi abmeldest, bleibt die Authentik-Sitzung in Safari bestehen. Für lokale Konten Benutzername und Passwort direkt in der App eingeben.

## App bauen

Für einen eigenen Build mit Xcode 16 oder neuer `WanderNavi.xcodeproj` öffnen, unter „Signing & Capabilities“ das eigene Team wählen und ein iPhone als Ziel verwenden. Für die Ortung im Hintergrund muss der Modus „Location updates“ aktiv bleiben.

Die GitHub-Action **WanderNavi für iPhone** baut die unsignierte IPA und stellt sie als ZIP-Artefakt bereit. Ausgewählte Builds erscheinen als eigene WanderNavi-Releases und in der gemeinsamen SideStore-Quelle.

Wer beide Projekte lokal hat, kann die Hauptadresse vor dem Xcode-Build aus der Web-Konfiguration übernehmen. Im Ordner `ios-apps/WanderNavi` ausführen.

```sh
python3 Server/configure.py /pfad/zu/wandernavi/.env
```

Das Skript liest `ORIGIN` und legt einmalig die ignorierte Datei `Private.xcconfig` mit `WANDER_ORIGIN` an. Eine in der App gespeicherte Adresse hat Vorrang. Der Hostname ist in der lokal gebauten IPA sichtbar. Für öffentliche Builds das Feld leer lassen.

## Authentik-Anmeldung

Für die App-Anmeldung muss der Server bei `/api/session` für anonyme Nutzer `appLogin` aktivieren. Die App öffnet `/auth/login/` in der iOS-Systemanmeldung. Django leitet zu Authentik weiter und prüft nach der Rückkehr über `/auth/callback/` den OIDC-Code mit PKCE sowie die Gruppenfreigabe. Bei Authentik bleibt die HTTPS-Rücksprungadresse der Web-App eingetragen.

Der Server übergibt der App über `wandernavi://auth/complete` einen kurzlebigen Einmalcode. Die App prüft die Zuordnung zum laufenden Anmeldeversuch und löst den Code zusammen mit einem nur auf dem Gerät verfügbaren Prüfwert über `/api/auth/exchange` ein. Die App prüft anschließend die eigene Django-Sitzung über `/api/session` und speichert das Sitzungscookie im iOS-Schlüsselbund.

## Unterwegs

- **Karte** startet auch ohne Server eine lokale Aufzeichnung. Genauen Standort beim Verwenden erlauben. Die App zeigt Strecke, Zeit, Anstieg und GPS-Genauigkeit an. Die geplante Route erscheint goldgelb mit dunkler Kontur, der GPX-Track als pink gestrichelte Linie. Die angezeigte Planrestzeit wird nach verbleibender Streckenlänge geschätzt. Die Freigabe ist standardmäßig aus.
- **Touren** zeigt Suche, geplante Touren, Höhenprofil und Wegpunkte. „Offline sichern“ lädt einen Korridor von rund 500 m je Seite. App geöffnet lassen, bis „Offline bereit“ erscheint. Unter „Offline“ lassen sich Downloads fortsetzen und Pakete löschen. Die letzte gespeicherte Tour lässt sich auch im Flugmodus öffnen.
- **Lupe** verwendet über die Web-App den vorhandenen Geo-Stack für Ortssuche, 28 OSM-Kategorien und eine Wanderroutenvorschau mit Valhalla. Dazu dienen `/api/geocode`, `/api/osm` und `/api/route`. Die Docker-Dienste bleiben intern. Markierungen setzen, Start und Ziel wählen, dann „Weg“ antippen. Gestrichelte Abschnitte sind Luftlinien. Die Vorschau speichert keine Tour.
- **GPX** listet beendete Aufzeichnungen. Das Teilen-Menü speichert Dateien oder übergibt sie an andere Apps. Für das Tourenbuch eine Tour und eine bestehende Begehung ohne Track auswählen oder nach Bestätigung eine neue abgeschlossene Begehung anlegen. Dabei entfällt die zugehörige Planung. Eine Freigabe an die Gruppe umfasst keine GPX-Datei.
- **Live-Gruppe** zeigt aktuelle Positionen. Zum Senden während der Aufzeichnung eine WanderNavi-Gruppe wählen und bestätigen. Der Link zur Gruppenansicht enthält keine Koordinaten und erfordert Anmeldung. Dafür muss auf dem Webserver das separat bereitgestellte Modul `wanderlive` installiert sein.

### Speicher und Kartenquellen

Die Online-Grundkarte stammt von Apple Karten. Die Offline-Grundkarte entspricht der PWA. Kartendaten © [OpenStreetMap-Mitwirkende](https://www.openstreetmap.org/copyright), SRTM. Darstellung [OpenTopoMap](https://opentopomap.org/about) unter [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). Beim Laden erhält der jeweilige Anbieter die Kartenausschnitte. Pro Offline-Tour höchstens 1.200 Kacheln und 60 MiB, Zoom 12 bis maximal 15. Höchstens eine neue Anfrage je 500 ms. Vor größeren Rollouts die Nutzungsbedingungen des Anbieters prüfen.

Offline-Pakete enthalten Routendetails und Kartenbilder, getrennt nach Server und Konto. Die App verwendet Kacheln innerhalb desselben Kontos mehrfach. Offline kann sie geänderte Leserechte nicht nachprüfen. Beim Abmelden bleiben die Pakete auf dem iPhone. Lokale GPS-Aufzeichnungen sind geräteweit verfügbar, auch nach Kontowechsel. Track-Journale und Kartenpakete liegen im App-Speicher außerhalb des iCloud-Backups. Wichtige GPX-Dateien vor dem Entfernen der App exportieren. Nach einem erzwungenen App-Ende kann die Aufzeichnung nur manuell ab dem letzten gespeicherten Punkt fortgesetzt werden.

## Prüfen

`swift test` im Verzeichnis `WanderNavi` testet die plattformunabhängige Logik. Die Apple-Frameworks benötigen einen separaten Xcode-Build.

Vor der ersten Wanderung auf einem iPhone testen.

1. Die Anmeldung einmal abbrechen, anschließend erneut starten und mit dem vorgesehenen zweiten Faktor abschließen. Eine Tour aus der PWA öffnen und offline laden. App im Flugmodus neu öffnen und Karte, Wegpunkte und Höhen prüfen.
2. Aufzeichnen, Gerät mehrere Minuten sperren, weiterlaufen. Pausieren, Standort wechseln, fortsetzen und beenden. Im GPX-Export sollen zwei Abschnitte ohne Verbindung über die Pause stehen.
3. GPX ins private Tourenbuch übertragen, in der Web-App prüfen. Abmelden und anderes Konto testen.
4. Eine Gruppe freigeben. Mit einem Mitglied, einem fremden Konto und ohne Anmeldung vergleichen. Pause, Widerruf, Entzug der Gruppe und Netzverlust prüfen. Standortfreigabe erfordert Netz und ist kein Notrufsystem.
