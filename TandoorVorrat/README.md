# Tandoor-Vorrat für iPhone

Die native App benötigt iOS 17, Kamerazugriff und einen Tandoor-Vorratsdienst mit
mobiler Schnittstelle. Beim ersten Start die öffentliche HTTPS-Adresse des
Vorratsdienstes ohne Pfad eingeben und über den Systembrowser anmelden.

**Scannen** liest EAN-8 und EAN-13. Solange das Schloss sichtbar ist, bleibt
dieselbe EAN gesperrt. Eine andere EAN lässt sich sofort scannen. Für eine
weitere gleiche Packung den Code vollständig aus dem Bild nehmen und nach
dem Verschwinden des Schlosses erneut anvisieren oder auf **+** tippen.
Die Leiste direkt über dem Kamerabild zeigt den letzten Scan mit Menge und
Buchungsstatus. Über **+** erhält eine weitere Packung beim Einlagern das
MHD der letzten Packung dieser Zeile. Ein Kamerascan beginnt mit leerem MHD.
Über **−** lässt sich eine Packung zurücknehmen. Bei verschiedenen Daten öffnet
sich die Packungsauswahl. Der Papierkorb nimmt die ganze Zeile nach Bestätigung
zurück. Korrekturen in der Liste oben ändern den aktiven Scan nicht.

Mit **Licht** lässt sich die Kamera-LED ein- und ausschalten. Der Regler im
Bild ändert die Helligkeit. Beim Verlassen des Scanners geht die LED aus.
Das iPhone merkt sich die gewählte Helligkeit.

Jede Packung bleibt einzeln auswählbar. Eindeutige EANs werden sofort gebucht,
bei unbekanntem Nettoinhalt als ein Stück.

Bei aktiviertem **MHD** auf das Datum im Kamerabild tippen. Das iPhone liest
Tag, Monat und Jahr mit Punkten, Schrägstrichen, Bindestrichen oder Leerzeichen.
Bei mehreren Daten helfen Aufdrucke wie „MHD“, „Best before“, „BBE“ und „EXP“.
Herstellungsdaten mit „PROD“ oder „MFG“ werden ignoriert. Zwei Bilder müssen
dasselbe Datum ergeben. Auch ältere Daten sind möglich.

Ein Tipp auf die Artikelzeile öffnet die einzelnen Packungen. Für die manuelle
MHD-Eingabe hier und unter **Vorräte** genügen Ziffern. Die App fügt die Punkte
selbst ein. Aus 27042027 oder 270427 wird der 27. April 2027. Bei Monat
und vierstelligem Jahr gilt der letzte Tag des Monats. Die Kamera liest etwa
„04/2020“, im Eingabefeld genügt 042020. Beides ergibt den 30. April 2020.

**Vorräte** zeigt die Orte des Haushalts. Nach einem Produkt suchen oder einen
Ort auswählen, dann die einzelne Packung zum Bearbeiten öffnen.

In der Artikelliste nach links wischen und **Alle löschen** wählen, um nur
die angezeigte Artikelzeile an diesem Ort zu entfernen. Das gilt auch bei
Suchtreffern aus mehreren Orten. In der Packungsliste löscht ein Wisch nach
links über **Löschen** nur den gewählten Eintrag mit seiner gesamten Menge.
Beide Aktionen erfordern eine Bestätigung und setzen den jeweiligen Bestand
auf null. Produkt und EAN-Zuordnung bleiben erhalten.

Ein Wisch nach rechts auf einer Packung öffnet die Auswahl **MHD ändern**
und **Umlagern**. Die Änderung wird erst beim Buchen gespeichert.

Die App speichert die Queue und den letzten bestätigten Stand getrennt je
Server und Konto. Die Übertragung setzt beim Öffnen mit derselben Kennung fort.
Bei unbekannten EANs prüft der Dienst zuerst seine lokalen Zuordnungen und
Open Food Facts. In den Einstellungen lässt sich eine optionale Websuche über
die Responses API aktivieren. Für die Fototaste stehen manuelle Eingabe,
lokale Texterkennung mit Chat Completions und Bildauswertung über die Responses
API zur Wahl. Die Basisadresse endet üblicherweise auf /v1. Die Schlüssel
liegen nur im Schlüsselbund dieses Geräts. Vorschläge vor der Buchung prüfen.
Bei nicht bestätigten Schreibvorgängen zuerst den tatsächlichen Bestand prüfen.

## Build

Im App-Ordner mit swift test die Kernlogik prüfen. Das Xcode-Projekt enthält
das iPhone-Ziel TandoorVorrat. GitHub Actions baut und prüft das unsignierte
ARM64-Paket TandoorVorrat.ipa. Der Workflow veröffentlicht keine SideStore-Version.
