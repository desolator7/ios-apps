import SwiftUI

struct HelpView: View {
    var body: some View {
        List {
            Section {
                topic("Touren finden und sortieren", symbol: "line.3.horizontal.decrease.circle", """
                    Fehlt eine ältere Tour? Wähle unter „Touren“ im Jahresfilter „Alle Jahre“. Standardmäßig siehst du das aktuelle und das vorige Jahr. Das Filtersymbol blendet Sportart und Jahr ein. Mit Konto kannst du auch nach Status und Sichtbarkeit filtern.

                    „Nur im Kartenausschnitt“ begrenzt die Liste auf den sichtbaren Bereich. Unter „Sortierung“ kannst du mit „+ Kriterium“ erst nach Region und dann nach Strecke sortieren. „Alle Filter zurücksetzen“ behält die Sortierung bei.
                    """)
                topic("Karte offline mitnehmen", symbol: "arrow.down.circle", """
                    Die App speichert geladene Vorschaubilder automatisch. Für die Topokarte öffne die Tour, tippe auf „Offline sichern“ und bestätige mit „Laden“. Lass die App geöffnet, bis „Offline bereit“ erscheint.

                    Unter „Menü“ → „Offline-Karten“ kannst du einen Download fortsetzen. Öffne die gesicherte Tour vor dem Aufbruch im Flugmodus. Die Karte reicht rund 500 Meter zu beiden Seiten der Route.
                    """)
            } header: {
                Text("Vor dem Start")
            }
            Section {
                topic("Einer Gruppe beitreten oder eine erstellen", symbol: "person.3", """
                    Melde dich an und öffne „Menü“ → „Gruppen“. Unter „Gruppen entdecken“ kannst du offenen Gruppen direkt beitreten. Bei moderierten Gruppen tippe auf „Beitritt anfragen“. Die Admins entscheiden über deine Anfrage.

                    Mit „Gruppe erstellen“ legst du den Namen fest und wählst „Offen“ oder „Moderiert“. Du bist dann Admin der Gruppe.
                    """)
                topic("Einladungen senden und annehmen", symbol: "person.badge.plus", """
                    Öffne als Admin die Gruppe. Gib den vollständigen Benutzernamen mit exakter Groß- und Kleinschreibung ein und tippe auf „Einladung senden“. Die App zeigt keine Vorschläge und sucht weder nach E-Mail-Adressen noch nach Anzeigenamen.

                    Hast du eine Einladung erhalten? Öffne in der App unter „Gruppen“ → „Einladungen“ die Gruppe und tippe auf „Einladung annehmen“.
                    """)
                topic("Datenschutz und Freigaben", symbol: "lock", """
                    Alle angemeldeten Personen sehen den Gruppennamen, die Mitgliederzahl und die Beitrittsregeln. Nur Mitglieder sehen die Mitgliederliste mit Namen und Rollen. Admins sehen auch, wer den Beitritt beantragt hat oder eingeladen ist.

                    Bei der Anmeldung über Authentik speichert WanderNavi deinen aktuellen Benutzernamen für Einladungen.

                    Auch neue Mitglieder sehen alle für die Gruppe freigegebenen Touren und Orte samt Fotos. Deine Freigaben bleiben nach deinem Austritt bestehen. Erst nach deiner Bestätigung erhält die gewählte Gruppe auch deinen Standort.
                    """)
            } header: {
                Text("Gruppen")
            }
            Section {
                topic("Live navigieren oder frei aufzeichnen", symbol: "location.north.fill", """
                    Öffne eine Tour mit Strecke und tippe auf „Live navigieren“. Die Karte folgt deinem Standort. Die geplante Route ist goldgelb, deine aufgezeichnete GPX-Spur pink gestrichelt.

                    Für eine freie Aufnahme tippe ohne aktive Route unten rechts auf den Aufnahmekreis.
                    """)
                topic("Richtung und Abstand zur Route", symbol: "location", """
                    Norden ist oben. Der Pfeil am blauen Punkt zeigt, in welche Richtung du dein iPhone hältst. Fehlt das Kompasssignal, kann er beim Gehen die Bewegungsrichtung anzeigen.

                    Die dunkelrote gestrichelte Linie zeigt den kürzesten Abstand zur Route. Bei ungenauem GPS erscheint sie erst bei größerer Abweichung. Die Luftlinie kann durch unwegsames Gelände führen.

                    Tippe auf „Luftlinie zur Route“, um deinen Standort und den nächsten Punkt der Route zusammen zu sehen. Mit dem Standortpfeil rechts folgt die Karte dir wieder.
                    """)
                topic("Unterwegs umplanen", symbol: "pencil", """
                    „Menü“ → „Live-Route bearbeiten“ öffnet die ganze Route im Planer. Du brauchst eine Internetverbindung und eine Anmeldung. Ohne Bearbeitungsrecht kannst du eine private Kopie anlegen.

                    Die Aufzeichnung läuft weiter. Nach dem Speichern wählst du „Übernehmen“ oder „Bisherige Route behalten“. Für die GPX schlägt die App später die ursprünglich gestartete Tour vor.
                    """)
                topic("Standort mit der Gruppe teilen", symbol: "person.2", """
                    Melde dich an. Tippe während der Aufzeichnung auf „Live teilen“, wähle eine Gruppe und bestätige mit „Jetzt teilen“. Die Gruppe sieht deinen Standort mit GPS-Genauigkeit. Blickrichtung und GPX-Spur bleiben privat.

                    Die Freigabe endet bei einer Pause oder nach spätestens acht Stunden. Starte sie nach „Weiter“ bei Bedarf erneut. Bei Netzverlust kann die letzte Position noch bis zu zwei Minuten sichtbar bleiben.
                    """)
            } header: {
                Text("Unterwegs")
            }
            Section {
                topic("GPX einer Begehung zuordnen", symbol: "book.closed", """
                    Tippe auf das Stoppsymbol und dann auf „Beenden“. Die App schlägt für deine Tour eine neue Begehung zum Aufnahmedatum vor. Du kannst die Tour wechseln oder eine Begehung ohne GPX wählen. Bestätige mit „Tour zuordnen“ und „Zuordnen“.

                    Die GPX bleibt auf dem iPhone. Fehlt die Verbindung, holt die App die Übertragung nach, sobald du mit demselben Konto auf demselben Server wieder online bist.

                    Mit „GPX unzugeordnet speichern“ kannst du die Datei später unter „Menü“ → „GPX-Aufzeichnungen“ zuordnen oder teilen. „Verwerfen“ löscht die Aufnahme nach deiner Bestätigung.
                    """)
                topic("Tourvorschau und Fotoaktionen", symbol: "star", """
                    Öffne unter „Fotos“ ein Bild der Tour oder einer Begehung und tippe auf „Als Vorschaubild verwenden“. Dafür brauchst du Bearbeitungsrechte an der Tour. Ein Stern markiert das gewählte Bild. Tippe bei diesem Foto auf „Nur Karte verwenden“, um die Vorschau zurückzusetzen.

                    Über die drei Punkte siehst du die Zuordnungen. Mit „Auch zuordnen“ fügst du das Bild einem weiteren Album hinzu. Prüfe vor dem Bestätigen, wer Zugriff hat.

                    Änderungen am Aufnahmeort eigener Fotos gelten für alle Galerien. Entfällt die letzte Zuordnung, löscht WanderNavi das Foto nach deiner Bestätigung.
                    """)
                topic("Fotos in der Nähe finden", symbol: "photo.on.rectangle", """
                    Öffne in der Tour oder am Ort „Fotos“ und wähle ein Album, das du bearbeiten darfst. Tippe auf „Fotos hinzufügen“. Wähle „WanderNavi“ für vorhandene Bilder oder „iPhone“ für freigegebene Fotos auf deinem Gerät.

                    Vergrößere den Umkreis, wenn ein Bild fehlt. Bilder ohne Aufnahmeort findest du unter „Alle Fotos“. Prüfe „Aufnahmeort mitsenden“, bevor du den Upload vom iPhone bestätigst.
                    """)
            } header: {
                Text("Nach der Tour")
            } footer: {
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    Text("Ver. \(version)").font(.caption2).foregroundStyle(WanderTheme.mutedText)
                }
            }
        }
        .wanderList()
        .navigationTitle("Hilfe")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func topic(_ title: String, symbol: String, _ answer: String) -> some View {
        DisclosureGroup {
            Text(answer)
                .font(.callout)
                .foregroundStyle(WanderTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
        } label: {
            Label(title, systemImage: symbol)
                .fixedSize(horizontal: false, vertical: true)
        }
        .wanderRow()
    }
}
