# WanderNavi für iPhone

Mit WanderNavi ab iOS 17 kannst du auf dem iPhone Touren planen, Karten offline mitnehmen, Stempel sammeln und Fotos zuordnen. Die App und die Web-App greifen auf dieselben Touren, Orte und persönlichen Begehungen zu. Eine GPX-Aufzeichnung kannst du auch ohne Konto starten.

## Installieren und verbinden

1. In SideStore die [gemeinsame Quelle](../README.md#gemeinsame-sidestore-quelle) hinzufügen und **WanderNavi** installieren. Alternativ auf GitHub unter **Releases** die unsignierte `WanderNavi.ipa` herunterladen und in SideStore unter **My Apps → +** auswählen.
2. Im Menü **Server und Anmeldung** öffnen. Die HTTPS-Hauptadresse deiner WanderNavi-Web-App eingeben und **Speichern und verbinden** wählen. Die App erkennt die Anmeldemethode automatisch.
3. Bei **Mit Authentik anmelden** kann iOS deine bestehende Authentik-Sitzung in Safari nutzen. Bestätige bei Bedarf den zweiten Faktor. Wenn du dich in WanderNavi abmeldest, bleibt die Authentik-Sitzung in Safari bestehen. Für lokale Konten Benutzername und Passwort direkt in der App eingeben.

Unter **Menü → Hilfe** findest du die Bedienhinweise auch ohne Netz und ohne Anmeldung. Tippe auf ein Thema, um den Text zu öffnen.

## Karte und Ortssuche

Tippe auf der Karte oder in der Liste auf eine Tour oder einen Ort. Die Details öffnen sich am unteren Bildschirmrand. Ziehe die Leiste nach oben, um mehr zu sehen, oder nach unten, um Platz für die Karte zu schaffen.

- Unter **Touren** findest du die Suche und die Auswahlfelder für Status, Sichtbarkeit, Sportart und Jahr. Für ältere Touren wähle **Alle Jahre**. Die Voreinstellung umfasst dieses und letztes Jahr. Du kannst mehrere Sortierkriterien kombinieren, etwa Region und dann Strecke. **Alle Filter zurücksetzen** behält die Sortierung bei.
- Unter **Orte** zeigt **Offene Ziele** nur Sammelziele, für die du noch an keinem Standort einen Stempel hast. **Offene Standorte** zeigt alle Orte mit ausstehendem Stempel, auch wenn du das Ziel schon anderswo erreicht hast. Du kannst einen Stempel in den Ortsdetails sammeln oder entfernen. **Nur im Kartenausschnitt** begrenzt die Liste auf den sichtbaren Bereich.
- **Ort suchen** findet über den WanderNavi-Server Adressen und Ortsnamen ab drei Zeichen. Tippe auf einen Treffer, um ihn auf der Karte zu sehen, und wähle bei Bedarf **Im Planer öffnen**.
- Unter **Karten und Ebenen** wählst du Apple Karten, Satellit, Hybrid, OpenFreeMap oder die Offline-Topokarte. Touren, Orte, Fotos, aktive Route, GPX-Spur und Live-Gruppe kannst du einzeln einblenden. Lege fest, ab welcher Zoomstufe Touren, Orte und Namen erscheinen. Die 28 OpenStreetMap-Kategorien umfassen unter anderem Trinkwasser, Hütten und Bahnhöfe.

## Planen

Tippe unten auf **Planer**, um mit dem aktuellen Kartenausschnitt zu starten. Der Planer nutzt deine WanderNavi-Anmeldung. Du brauchst eine Internetverbindung und eine Serverversion mit integriertem Planer. Du kannst einen Ort oder Suchtreffer übernehmen. Bei einer vorhandenen Tour wähle **Bearbeiten** oder bei fehlenden Schreibrechten **Kopie planen**. Nach dem Speichern zeigt die App die Tour auf der Karte.

Entwürfe bleiben auf dem iPhone, getrennt nach Server und Konto. Die App und der Planer in Safari haben eigene Entwürfe. Eine laufende Aufzeichnung behält ihre aktive Route, bis du den Wechsel bestätigst.

## Offline unterwegs

Die App speichert geladene Vorschaubilder der Tourenliste getrennt nach Server und Konto. Sie verwendet dafür bis zu 8 MiB. Gesicherte Touren behalten ihre Vorschau zusätzlich. Fehlt das Bild, zeigt die App den Streckenverlauf oder ein Bergsymbol. Nach einem Neustart ohne Netz stehen die offline gesicherten Touren bereit.

Öffne die Tour und wähle **Offline sichern**. Lass die App geöffnet, bis **Offline bereit** erscheint. Das Paket enthält die Tour mit Höhenprofil und Wegpunkten sowie die Topokarte für rund 500 m auf jeder Seite der Route. Fotos, Ortssuche und Planer brauchen eine Verbindung. Du kannst den Download pausieren, fortsetzen oder das Paket entfernen.

Im Menü unter **Offline-Karten** findest du die gespeicherten Touren. Ohne Netz zeigt die App bei einer aktiven, gesicherten Tour automatisch die Topokarte. Prüfe vor dem Aufbruch im Flugmodus, ob die Strecke und der gewünschte Kartenausschnitt verfügbar sind.

## Live navigieren und GPX zuordnen

1. Öffne eine Tour mit Route und tippe auf **Live navigieren**. Erlaube den genauen Standort beim Verwenden der App. Die Karte folgt deinem Standort. Der Pfeil am Standort zeigt die Blickrichtung des iPhones. Fehlt ein Kompasswert, kann die App beim Gehen die Bewegungsrichtung anzeigen. Die Navigation zeichnet deine Spur als GPX auf. Ohne aktive Route startest du unten rechts eine freie Aufzeichnung.
2. Die Route ist goldgelb, die aufgezeichnete Spur pink gestrichelt. Bei einer Abweichung verbindet eine dunkelrote gestrichelte Linie deinen Standort mit dem nächsten Punkt der Route. Tippe auf die Entfernung, um beide Punkte zu sehen. Die Linie zeigt die Luftlinie und sagt nichts über die Begehbarkeit des Geländes aus. Im Hochformat siehst du die verbleibende Strecke, das nächste benannte Zwischenziel und bei vorhandenen Zeitangaben die geschätzte Ankunft. Über **Live-Route bearbeiten** kannst du unterwegs umplanen. Deine bisherige Spur bleibt erhalten.
3. Beim Beenden schlägt die App die Tour vom Start der Aufzeichnung vor. Du kannst eine andere Tour wählen, eine Begehung ohne Track ergänzen oder eine neue Begehung anlegen. Eine neue Begehung entfernt die Tour aus **Geplant**. Prüfe Tour und Konto und bestätige die Zuordnung.
4. Bei einem Verbindungs- oder vorübergehenden Serverfehler bleibt die Übertragung für dasselbe Konto vorgemerkt. Die laufende App versucht es nach 90 Sekunden erneut oder sobald wieder Netz da ist. Ist die Sitzung abgelaufen, melde dich erneut an. Unter **GPX-Aufzeichnungen** kannst du den Status prüfen, die Übertragung erneut versuchen oder abbrechen. Bei geänderter Route oder bereits belegter Begehung wähle **Zuordnung prüfen**.

**Nach einem App-Abbruch** öffnest du WanderNavi und tippst auf **Weiter**. Sobald die App den ersten neuen GPS-Punkt hat, sendet sie die beiden Endpunkte der Lücke über das ursprüngliche Konto an den WanderNavi-Server. Valhalla schätzt den Weg. Ohne passende Anmeldung, ohne Netz oder bei einem Routingfehler verbindet die App die Punkte per Luftlinie. Die Karte kennzeichnet die Schätzung orange. Die GPX-Datei enthält dafür einen eigenen Abschnitt mit Quellenangabe und ohne nachträglich erzeugte Messzeiten. Bewusste Pausen bleiben getrennt.

Mit **GPX unzugeordnet speichern** bleibt der Track auf dem iPhone. Unter **GPX-Aufzeichnungen** kannst du ihn später einer Tour zuordnen oder mit **GPX teilen oder sichern** exportieren.

**Live-Gruppe** zeigt aktuelle Positionen. Zum Senden während der Aufzeichnung wählst du eine Gruppe und bestätigst die Freigabe. Die Gruppe erhält deinen Standort mit der GPS-Genauigkeit. Blickrichtung und GPX-Datei bleiben privat. Der Link zur Gruppenansicht enthält keine Koordinaten und erfordert eine Anmeldung. Das integrierte Modul `wanderlive` speichert nur den letzten Standort. Die Freigabe endet spätestens nach acht Stunden oder nach zwei Minuten ohne Aktualisierung.

## Fotos

Öffne in den Tour- oder Ortsdetails **Fotos**. Bei einer Tour kannst du zwischen der Tour, ihren Wegpunkten und deinen Begehungen wechseln. Für ein bearbeitbares Album wähle **Fotos hinzufügen**.

- **WanderNavi** durchsucht Fotos aus bearbeitbaren Touren und Orten. Bereits zugeordnete Fotos sind markiert. Du kannst vorhandene Fotos weiteren Alben zuordnen.
- **iPhone** durchsucht die Fotos, die du der App freigibst. Du kannst einzelne Bilder auswählen und die Freigabe später ändern. Die Suche läuft auf dem Gerät. Erst nach deiner Bestätigung lädt die App JPEG-Kopien mit Aufnahmedatum hoch. Auch HEIC-Fotos lassen sich verwenden. Mit **Aufnahmeort mitsenden** entscheidest du, ob die Kopien GPS-Daten enthalten.

Suche im Umkreis eines Orts oder Wegpunkts oder entlang der Tour. Du kannst 50 m, 250 m, 1 km oder 5 km wählen. Bilder ohne Aufnahmeort findest du unter **Alle Fotos**. Die Kartenebene **Fotos** zeigt Bilder mit bekannter Position.

Für die Tourvorschau öffne ein Bild der Tour oder einer Begehung und wähle **Als Vorschaubild verwenden**. Dafür brauchst du Bearbeitungsrechte an der Tour. Der Stern in der Galerie markiert das Bild. Mit **Nur Karte verwenden** setzt du die Vorschau zurück. Die App aktualisiert auch die Vorschau einer offline gesicherten Tour mit demselben Routenstand.

Über die drei Punkte am Foto kannst du Zuordnungen ansehen und das Bild einer weiteren Tour, einem Wegpunkt, einer eigenen Begehung oder einem Ort zuordnen. Den Aufnahmeort eigener Fotos kannst du auf der Karte ändern oder entfernen. Die Änderung gilt für alle Galerien. Fotos aus Begehungen entfernst du in der jeweiligen Begehung. Beim Entfernen der letzten Zuordnung löscht WanderNavi das Foto nach deiner Bestätigung. Ändert sich zwischenzeitlich, ob es die letzte Zuordnung ist, bittet die App erneut um Bestätigung.

Prüfe vor der Bestätigung die angezeigte Sichtbarkeit. Wer das Album sehen kann, sieht auch die enthaltenen Fotos und ihre Aufnahmeorte. Fotos einer Begehung erscheinen ebenfalls in der Tourgalerie. Datum, Notizen und GPX der Begehung bleiben persönlich.

## App bauen

Für einen eigenen Build mit Xcode 16 oder neuer `WanderNavi.xcodeproj` öffnen, unter „Signing & Capabilities“ das eigene Team wählen und ein iPhone als Ziel verwenden. Für die Ortung im Hintergrund muss der Modus „Location updates“ aktiv bleiben.

Für lokale Builds ist die App-Kennung `org.wandernavi.ios` voreingestellt. Für ein Update einer vorhandenen Installation trägst du die bisherige Kennung als `PRODUCT_BUNDLE_IDENTIFIER` in die ignorierte Datei `Bundle.xcconfig` neben `Server.xcconfig` ein.

Die GitHub-Action **WanderNavi für iPhone** verwendet die zum Repository-Inhaber gehörende App-Kennung und baut die unsignierte IPA und stellt sie als ZIP-Artefakt bereit. Ausgewählte Builds erscheinen als eigene WanderNavi-Releases und in der gemeinsamen SideStore-Quelle.

Wer beide Projekte lokal hat, kann die Hauptadresse vor dem Xcode-Build aus der Web-Konfiguration übernehmen. Im Ordner `mobile-apps/WanderNavi` ausführen.

```sh
python3 Server/configure.py /pfad/zu/wandernavi/.env
```

Das Skript liest `ORIGIN` und legt einmalig die ignorierte Datei `Private.xcconfig` mit `WANDER_ORIGIN` an. Eine in der App gespeicherte Adresse hat Vorrang. Der Hostname ist in der lokal gebauten IPA sichtbar. Für öffentliche Builds das Feld leer lassen.

## Authentik-Anmeldung

Für die App-Anmeldung muss der Server bei `/api/session` für anonyme Nutzer `appLogin` aktivieren. Die App öffnet `/auth/login/` in der iOS-Systemanmeldung. Django leitet zu Authentik weiter und prüft nach der Rückkehr über `/auth/callback/` den OIDC-Code mit PKCE sowie die Gruppenfreigabe. Bei Authentik bleibt die HTTPS-Rücksprungadresse der Web-App eingetragen.

Der Server übergibt der App über `wandernavi://auth/complete` einen kurzlebigen Einmalcode. Die App prüft die Zuordnung zum laufenden Anmeldeversuch und löst den Code zusammen mit einem nur auf dem Gerät verfügbaren Prüfwert über `/api/auth/exchange` ein. Die App prüft anschließend die eigene Django-Sitzung über `/api/session` und speichert das Sitzungscookie im iOS-Schlüsselbund.

## Speicher und Kartenquellen

Online stehen Apple Karten und [OpenFreeMap](https://openfreemap.org/) mit [MapLibre](https://maplibre.org/) zur Wahl. Die Offline-Karte stammt von [OpenTopoMap](https://opentopomap.org/about) unter [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). Kartendaten © [OpenStreetMap-Mitwirkende](https://www.openstreetmap.org/copyright), [OpenMapTiles](https://openmaptiles.org/) und SRTM. Beim Laden erhält der jeweilige Anbieter die Kartenausschnitte. Pro Offline-Tour höchstens 1.200 Kacheln und 60 MiB, Zoom 12 bis maximal 15. Höchstens eine neue Anfrage je 500 ms. Vor größeren Rollouts die Nutzungsbedingungen des Anbieters prüfen.

Offline-Pakete enthalten Routendetails und Kartenbilder, getrennt nach Server und Konto. Die App verwendet Kacheln innerhalb desselben Kontos mehrfach. Offline kann sie geänderte Leserechte nicht nachprüfen. Beim Abmelden bleiben die Pakete auf dem iPhone. Lokale GPS-Aufzeichnungen sind geräteweit verfügbar, auch nach Kontowechsel. Track-Journale und Kartenpakete liegen im App-Speicher außerhalb des iCloud-Backups. Wichtige GPX-Dateien vor dem Entfernen der App exportieren.

## Prüfen

`swift test` im Verzeichnis `WanderNavi` testet die plattformunabhängige Logik. Die Apple-Frameworks benötigen einen separaten Xcode-Build.

Vor der ersten Wanderung auf einem iPhone testen.

1. Die Anmeldung einmal abbrechen, anschließend erneut starten und mit dem vorgesehenen zweiten Faktor abschließen. Eine Tour aus der PWA öffnen und offline laden. App im Flugmodus neu öffnen und Vorschaubild, Karte, Wegpunkte und Höhen prüfen.
2. **Live navigieren** starten. Im Stand das iPhone drehen und den Richtungspfeil prüfen. Neben der Route die gestrichelte Linie und die Entfernung prüfen, dann auf die Entfernung tippen. Gerät mehrere Minuten sperren, weiterlaufen. Pausieren, Standort wechseln, fortsetzen und beenden. Im GPX-Export sollen zwei Abschnitte ohne Verbindung über die Pause stehen.
3. Die GPX im Flugmodus zuordnen. Die Verbindung wiederherstellen und die Begehung in der Web-App prüfen. Abmelden und ein anderes Konto testen.
4. Eine Gruppe freigeben. Mit einem Mitglied, einem fremden Konto und ohne Anmeldung vergleichen. Pause, Widerruf, Entzug der Gruppe und Netzverlust prüfen. Standortfreigabe erfordert Netz und ist kein Notrufsystem.
5. Einen Ort suchen, im Planer öffnen und eine Tour speichern. Während einer Aufzeichnung eine andere Tour ansehen und prüfen, ob die aktive Route bis zur Bestätigung erhalten bleibt.
6. Nur einzelne iPhone-Fotos freigeben. Ein HEIC-Foto entlang der Tour suchen und die Auswahl abbrechen. Danach den Upload mit und ohne GPS-Daten in einem privaten Album prüfen.
