# iOS-Apps

[WanderNavi für iPhone](WanderNavi/README.md) verbindet Karten, Tourenplanung, Fotos und GPX-Aufzeichnung. Die Live-Freigabe in Gruppen erfordert eine separat installierte Servererweiterung.

## Gemeinsame SideStore-Quelle

Füge in SideStore unter **Sources → +** diese Adresse hinzu, um WanderNavi und Hallo Welt zu installieren und zu aktualisieren.

```text
https://github.com/desolator7/ios-apps/releases/latest/download/apps.json
```

## Hallo Welt für SideStore

Eine kleine SwiftUI-App für iPhone und iPad ab iOS 16. Sie benötigt keine besonderen Berechtigungen.

Alternativ die [IPA herunterladen](https://github.com/desolator7/ios-apps/releases/latest/download/HalloWelt.ipa) und über **My Apps → +** öffnen. SideStore signiert die App auf dem Gerät.

Zum Testen auf **Zurückwinken** tippen. Nach „Hallo zurück!“ führt **Nochmal** zur Weltkugel zurück.

GitHub Actions baut Änderungen an Hallo Welt, der Quelle oder dem Workflow auf main automatisch. Ein manueller Start ist über **Actions → Hallo Welt für SideStore → Run workflow** möglich. Jeder Lauf aktualisiert den Eintrag für Hallo Welt in der gemeinsamen Quelle. Apple-Zugangsdaten werden für den Build nicht benötigt.
