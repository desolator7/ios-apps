# WanderNavi für Android

WanderNavi läuft ab Android 14. Es nutzt die Touren, Orte und Begehungen deiner WanderNavi-Installation. Die Karten basieren auf MapLibre. Du brauchst keinen Google-Schlüssel.

## Installation

1. Lade die signierte `APK` einer freigegebenen Version über **Hilfe → Android-App** deiner Web-App oder in den [GitHub-Releases](../../../releases) herunter. Ist keine APK veröffentlicht, gibt es noch keinen öffentlichen Installationslink.
2. Öffne `WanderNavi.apk` und erlaube bei Bedarf einmalig die Installation aus dieser Quelle. Für Updates installierst du die neue APK über die bisherige Version.
3. Öffne **Menü → Server und Anmeldung**. Trage die HTTPS-Hauptadresse deiner Web-App ein und tippe auf **Speichern und verbinden**. Melde dich im Browser über Authentik oder in der App mit einem lokalen Konto an.
4. Unter **Menü → Hilfe** findest du die Bedienhinweise auch ohne Netz.

## Aufzeichnen

Eine freie Aufzeichnung kannst du ohne Konto starten. Zum Navigieren öffnest du eine Tour und tippst auf **Live navigieren**. Erlaube den genauen Standort und Benachrichtigungen. Bei gesperrtem Bildschirm zeichnet der Standortdienst weiter auf. Die Benachrichtigung enthält eine Pausentaste.

Beendet Android den Prozess während der Aufnahme, öffne WanderNavi und tippe auf **Weiter**. Für dasselbe Konto stellt die App die gesicherte Navigation mit dem letzten Fortschritt wieder her. Auch wenn du unterwegs die Route wechselst, bleibt die GPX-Aufzeichnung der ursprünglich gewählten Tour zugeordnet. Die App verbindet den letzten gesicherten Punkt mit der ersten neuen GPS-Position. Über dein angemeldetes Konto berechnet Valhalla die Verbindung. Bei fehlender Verbindung, fehlender Anmeldung oder einem Routingfehler verwendet WanderNavi die Luftlinie. Die Schätzung steht in einem eigenen GPX-Abschnitt ohne erfundene Messzeiten. Eine manuelle Pause erzeugt keine Verbindung.

Sichere wichtige GPX-Dateien vor der Deinstallation über **Menü → GPX-Aufzeichnungen**. Das Archiv ist lokal für alle Nutzer der App sichtbar. Die Übertragung an den Server erfordert deine Bestätigung. Bei vorübergehenden Verbindungs- und Serverfehlern versucht die aktive App die Übertragung nach 90 Sekunden erneut. Bei einem Konflikt prüfst du die Zuordnung im Archiv.

## Entwicklung

Das Projekt liegt in `WanderNaviAndroid`. Für lokale Builds brauchst du JDK 21, das Android SDK mit Plattform 37 und den eingecheckten Gradle-Wrapper. Die Android-App hat die Kennung `org.wandernavi.android`. Debug-Builds verwenden die Endung `.debug`.

```sh
cd WanderNaviAndroid
./gradlew testDebugUnitTest assembleDebug assembleRelease assembleDebugAndroidTest
./gradlew connectedDebugAndroidTest
```

GitHub Actions prüft die APK-Metadaten und startet Gerätetests auf Android 14 und 17. `WanderNavi-Android` enthält die unsignierte Release-APK. Die Signierung und die Veröffentlichung sind eigene Schritte. Die gemeinsame [Funktionsübersicht](paritaet.md) beschreibt die Abnahme beider Apps.
