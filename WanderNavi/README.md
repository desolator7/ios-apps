# WanderNavi für iPhone

Die App ab iOS 17 ist ein zweiter Client für WanderNavi. Beide Clients lesen dieselben Touren, Gruppen und persönlichen Begehungen. Der ausführliche Planer, Fotos, das Stempelbuch und die Verwaltung bleiben in der PWA. Die App öffnet den Webplaner und Touren über die vorhandenen Permalinks. Änderungen an Svelte-Komponenten erscheinen nur in der Web-App.

## Installieren und verbinden

1. In SideStore die [gemeinsame Quelle](../README.md#gemeinsame-sidestore-quelle) hinzufügen und **WanderNavi** installieren. Alternativ auf GitHub unter **Releases** die unsignierte `WanderNavi.ipa` herunterladen und in SideStore unter **My Apps → +** auswählen.
2. Unter **Server** die HTTPS-Domain der WanderNavi-Instanz und bei OIDC den Host von Authentik eintragen. „Speichern und verbinden“ lädt `/api/session`. Die App bietet anschließend die vom Server gemeldete Anmeldemethode an. Aktualisiere die Tourenliste durch Herunterziehen.

## App bauen

Für einen eigenen Build mit Xcode 16 oder neuer `WanderNavi.xcodeproj` öffnen, unter „Signing & Capabilities“ das eigene Team wählen und ein iPhone als Ziel verwenden. Für die Ortung im Hintergrund muss der Modus „Location updates“ aktiv bleiben.

Die GitHub-Action **WanderNavi für iPhone** baut die unsignierte IPA und stellt sie als ZIP-Artefakt bereit. Ausgewählte Builds erscheinen als eigene WanderNavi-Releases und in der gemeinsamen SideStore-Quelle.

Wer beide Projekte lokal hat, kann die Standardwerte vor dem Xcode-Build aus der Web-Konfiguration übernehmen. Im Ordner `ios-apps/WanderNavi` ausführen.

```sh
python3 Server/configure.py /pfad/zu/wandernavi/.env
```

Das Skript liest einfache Zuweisungen für `ORIGIN`, `AUTH_MODE` und `OIDC_ISSUER`. Es legt einmalig die ignorierte `Private.xcconfig` mit `WANDER_ORIGIN` und `WANDER_AUTHENTIK` als Hostnamen an. Bereits in der App gespeicherte Einstellungen haben Vorrang. Die Hostnamen stehen anschließend sichtbar in der lokal gebauten IPA. Bei einem öffentlichen Build die Felder leer lassen. Keine Secrets aus der Web-App auf das iPhone kopieren.

Django bleibt der OIDC-Client. Die App öffnet `/auth/login/` in einer temporären WebKit-Sitzung, erlaubt Navigation zum konfigurierten Authentik-Host und zurück zu `/auth/callback/` auf der WanderNavi-Domain. Für Authentik gilt weiterhin die exakte HTTPS-Rücksprungadresse der PWA. Django prüft den Code mit PKCE und die App-Gruppe. Die App übernimmt ausschließlich das sichere HttpOnly-Sitzungscookie der WanderNavi-Domain, prüft die Sitzung erneut und holt ein frisches CSRF-Token. Die Sitzung liegt im iOS-Schlüsselbund. Weiterleitungen zu zusätzlichen Identitätsanbietern sind gesperrt. Browser-SSO, Passkeys und MFA im jeweiligen Authentik-Flow auf einem Gerät prüfen.

## Unterwegs

- **Karte** startet auch ohne Server eine lokale Aufzeichnung. Genauen Standort beim Verwenden erlauben. Die App zeigt Strecke, Zeit, Anstieg und GPS-Genauigkeit an. Die violette Linie zeigt die geplante Route, Orange den Track. Die angezeigte Planrestzeit wird nach verbleibender Streckenlänge geschätzt. Die Freigabe ist standardmäßig aus.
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

1. Anmelden, Tour aus der PWA öffnen, offline laden. App im Flugmodus neu öffnen und Karte, Wegpunkte und Höhen prüfen.
2. Aufzeichnen, Gerät mehrere Minuten sperren, weiterlaufen. Pausieren, Standort wechseln, fortsetzen und beenden. Im GPX-Export sollen zwei Abschnitte ohne Verbindung über die Pause stehen.
3. GPX ins private Tourenbuch übertragen, in der Web-App prüfen. Abmelden und anderes Konto testen.
4. Eine Gruppe freigeben. Mit einem Mitglied, einem fremden Konto und ohne Anmeldung vergleichen. Pause, Widerruf, Entzug der Gruppe und Netzverlust prüfen. Standortfreigabe erfordert Netz und ist kein Notrufsystem.
