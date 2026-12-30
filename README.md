# iOS-Apps

[WanderNavi für iPhone](WanderNavi/README.md) nutzt das WanderNavi-Backend für Touren, Geo-Suche und GPX. Die Live-Freigabe in Gruppen erfordert eine separat installierte Servererweiterung.

## Hallo Welt für SideStore

Eine kleine SwiftUI-App für iPhone und iPad ab iOS 16. Sie benötigt keine besonderen Berechtigungen.

Nach dem ersten erfolgreichen Build in SideStore unter **Sources → +** diese URL hinzufügen:

```text
https://github.com/desolator7/ios-apps/releases/latest/download/apps.json
```

Alternativ die [IPA herunterladen](https://github.com/desolator7/ios-apps/releases/latest/download/HalloWelt.ipa) und über **My Apps → +** öffnen. SideStore signiert die App auf dem Gerät.

Zum Testen auf **Zurückwinken** tippen. Nach „Hallo zurück!“ führt **Nochmal** zur Weltkugel zurück.

GitHub Actions baut Änderungen an der App, der Quelle oder dem Workflow auf main automatisch. Ein manueller Start ist über **Actions → Hallo Welt für SideStore → Run workflow** möglich. Jeder Lauf erzeugt eine eigene Version. Die Quelle verweist auf das aktuelle Release. Apple-Zugangsdaten werden für den Build nicht benötigt.
