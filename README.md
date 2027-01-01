# Mobile Apps

[Tandoor-Vorrat für iPhone](TandoorVorrat/README.md) erfasst EANs, Etiketten und MHD. Die App verwaltet Packungen an den Vorratsorten des Haushalts.

[WanderNavi für iPhone](WanderNavi/README.md) verbindet Karten, Tourenplanung, Fotos und GPX-Aufzeichnung. Das Servermodul `wanderlive` ist in WanderNavi enthalten. Es zeigt angemeldeten Mitgliedern die aktuellen Standortfreigaben ihrer Gruppen.

[WanderNavi für Android](docs/android.md) bietet die entsprechenden Funktionen ab Android 14. Die [gemeinsame Funktionsübersicht](docs/paritaet.md) beschreibt die Umsetzung, Tests und Abnahme beider Apps.

Auf beiden Plattformen fasst die Karte nahe Fotos zu Gruppen zusammen. Im Dunkelmodus hebt OpenFreeMap Gebäude, Wanderwege, Wald und Gewässer farblich hervor. Ab Zoomstufe 17 erscheinen verfügbare Hausnummern.

Karte und Tourenansicht zeigen Wegpunkte mit Nummern, Symbolen und Beschriftungen. Wie in der Webapp zählt die Karte unsichtbare Formpunkte mit. Die Liste nummeriert nur sichtbare Wegpunkte.

Unter **Menü → Gruppen** kannst du offene und moderierte Gruppen erstellen und ihnen beitreten. Wer eine Gruppe erstellt, wird Admin und kann Mitglieder einladen, Beitrittsanfragen bearbeiten und weitere Admins ernennen. Eingeladene Personen bestätigen die Einladung in der App.

## Gemeinsame SideStore-Quelle

Öffne in der [neuesten Veröffentlichung](../../releases/latest) die Liste **Assets**. Kopiere die Linkadresse von `apps.json` und füge sie in SideStore unter **Sources → +** ein. Die Quelle enthält Tandoor-Vorrat, WanderNavi und Hallo Welt.

## Hallo Welt für SideStore

Eine kleine SwiftUI-App für iPhone und iPad ab iOS 16. Sie benötigt keine besonderen Berechtigungen.

Alternativ die [IPA herunterladen](../../releases/download/v1.0.4/HalloWelt.ipa) und über **My Apps → +** öffnen. SideStore signiert die App auf dem Gerät.

Zum Testen auf **Zurückwinken** tippen. Nach „Hallo zurück!“ führt **Nochmal** zur Weltkugel zurück.

GitHub Actions baut Änderungen an Hallo Welt, der Quelle oder dem Workflow auf main automatisch. Ein manueller Start ist über **Actions → Hallo Welt für SideStore → Run workflow** möglich. Jeder Lauf aktualisiert den Eintrag für Hallo Welt in der gemeinsamen Quelle. Apple-Zugangsdaten werden für den Build nicht benötigt.
