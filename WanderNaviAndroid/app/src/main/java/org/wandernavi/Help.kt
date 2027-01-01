package org.wandernavi

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp

@Composable private fun Topic(title: String,icon: ImageVector,answer: String) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().clickable {expanded=!expanded}
            .semantics {stateDescription=if(expanded) "Geöffnet" else "Geschlossen"}
            .padding(vertical=14.dp),verticalAlignment=Alignment.CenterVertically) {
            Icon(icon,null,tint=MaterialTheme.colorScheme.primary)
            Text(title,Modifier.weight(1f).padding(horizontal=12.dp),style=MaterialTheme.typography.titleSmall)
            Icon(if(expanded) vector(R.drawable.ic_expand_less) else vector(R.drawable.ic_expand_more),null)
        }
        if(expanded) Text(answer,Modifier.padding(bottom=18.dp),style=MaterialTheme.typography.bodyMedium)
        HorizontalDivider()
    }
}

@Composable fun Help() {
    Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal=18.dp,vertical=10.dp)) {
        Text("Hilfe",style=MaterialTheme.typography.headlineSmall)
        @Composable fun section(title: String) {
            Text(title,Modifier.padding(top=22.dp,bottom=6.dp).semantics {heading()},
                style=MaterialTheme.typography.titleMedium,color=MaterialTheme.colorScheme.primary)
        }
        section("Vor dem Start")
        Topic("Mit WanderNavi verbinden",vector(R.drawable.ic_login),
            "Öffne „Server und Anmeldung“ im Menü. Gib die HTTPS-Adresse deiner WanderNavi-Web-App ein und tippe auf „Speichern und verbinden“. Bei Authentik öffnet sich die Anmeldung im Browser. Für ein lokales Konto gibst du deine Zugangsdaten direkt in der App ein.")
        Topic("Touren und Orte finden",vector(R.drawable.ic_tune),
            "Öffne „Touren“ und tippe neben der Suche auf den Filter. Anfangs siehst du dieses und letztes Jahr. Wähle „Alle Jahre“ für ältere Touren. Du kannst mehrere Sortierkriterien kombinieren. Die Reihenfolge bleibt beim Zurücksetzen der Filter erhalten.\n\nUnter „Orte“ kannst du nach Kategorie und Stempelstatus filtern. Ziehe die Leiste über der Liste nach oben, um mehr zu sehen.")
        Topic("Karte offline mitnehmen",vector(R.drawable.ic_download),
            "Öffne die Tour und tippe auf „Offline sichern“. Lass die App beim Laden geöffnet. Unter „Offline-Karten“ kannst du einen unterbrochenen Download fortsetzen. Prüfe vor dem Start im Flugmodus, ob die Strecke und die Topokarte sichtbar sind. Die Karte deckt nur den Bereich entlang der Tour ab.")
        section("Gruppen")
        Topic("Einer Gruppe beitreten oder eine erstellen",vector(R.drawable.ic_groups),
            "Melde dich an und öffne „Menü“ → „Gruppen“. Unter „Gruppen entdecken“ kannst du offenen Gruppen direkt beitreten. Bei moderierten Gruppen tippe auf „Beitritt anfragen“. Die Admins entscheiden über deine Anfrage.\n\nMit „Gruppe erstellen“ legst du den Namen fest und wählst „Offen“ oder „Moderiert“. Du bist dann Admin der Gruppe.")
        Topic("Einladungen senden und annehmen",vector(R.drawable.ic_person_add),
            "Öffne als Admin die Gruppe. Gib den vollständigen Benutzernamen mit exakter Groß- und Kleinschreibung ein und tippe auf „Einladung senden“. Die App zeigt keine Vorschläge und sucht weder nach E-Mail-Adressen noch nach Anzeigenamen.\n\nHast du eine Einladung erhalten? Öffne in der App unter „Gruppen“ → „Einladungen“ die Gruppe und tippe auf „Einladung annehmen“.")
        Topic("Datenschutz und Freigaben",vector(R.drawable.ic_lock),
            "Alle angemeldeten Personen sehen den Gruppennamen, die Mitgliederzahl und die Beitrittsregeln. Nur Mitglieder sehen die Mitgliederliste mit Namen und Rollen. Admins sehen auch, wer den Beitritt beantragt hat oder eingeladen ist.\n\nBei der Anmeldung über Authentik speichert WanderNavi deinen aktuellen Benutzernamen für Einladungen.\n\nAuch neue Mitglieder sehen alle für die Gruppe freigegebenen Touren und Orte samt Fotos. Deine Freigaben bleiben nach deinem Austritt bestehen. Erst nach deiner Bestätigung erhält die gewählte Gruppe auch deinen Standort.")
        section("Unterwegs")
        Topic("Navigieren oder frei aufzeichnen",vector(R.drawable.ic_navigation),
            "Wähle bei einer Tour „Live navigieren“. Für eine freie GPX-Aufzeichnung tippe ohne aktive Tour auf den Aufnahmeknopf rechts unten. Erlaube den genauen Standort und Benachrichtigungen. Die Aufzeichnung läuft bei gesperrtem Bildschirm weiter. Mit „Pause“ und „Weiter“ trennst du zwei Abschnitte.")
        Topic("Nach einem Abbruch weitergehen",vector(R.drawable.ic_restore),
            "Öffne die App und tippe auf „Weiter“. Sobald wieder ein GPS-Punkt vorliegt, schickt WanderNavi die beiden Endpunkte der Lücke an deinen angemeldeten Server. Valhalla schätzt den Weg dazwischen. Ohne Netz, Anmeldung oder passende Route ergänzt die App eine Luftlinie. Die orange Linie ist eine Schätzung und steht als eigener Abschnitt in der GPX-Datei. Eine bewusste Pause bleibt offen.")
        Topic("Abstand und Richtung prüfen",vector(R.drawable.ic_explore),
            "Der Pfeil zeigt deine Blickrichtung. Wenn du von der Route abweichst, führt die gestrichelte Linie zum nächsten Punkt auf der geplanten Strecke. Tippe auf die Entfernungsangabe, um beide Punkte auf der Karte zu sehen.")
        Topic("Unterwegs umplanen",vector(R.drawable.ic_edit),
            "Öffne im Menü „Live-Route bearbeiten“. Dafür brauchst du eine Verbindung zum Server. Speichere die Änderungen im Planer und bestätige den Wechsel der aktiven Route. Die bisherige Aufzeichnung bleibt erhalten.")
        Topic("Standort mit der Gruppe teilen",vector(R.drawable.ic_groups),
            "Tippe während der Aufzeichnung auf „Live teilen“ und wähle eine Gruppe. Nur diese Gruppe sieht deinen Standort. Bei einer Pause oder beim Beenden stoppt die Freigabe. Bei Netzverlust kann der letzte Standort noch bis zu zwei Minuten sichtbar bleiben. Die Freigabe endet spätestens nach acht Stunden.")
        section("Nach der Tour")
        Topic("GPX sichern und zuordnen",vector(R.drawable.ic_terrain),
            "Beende die Aufnahme mit dem Stoppknopf. Du kannst die Spur einer neuen oder einer freien Begehung zuordnen oder lokal behalten. Bestätigte Uploads holt die App mit demselben Konto nach.\n\nUnter „GPX-Aufzeichnungen“ kannst du die Datei teilen oder sichern. Lokale Aufzeichnungen sind für alle Benutzer dieses Geräts sichtbar. Exportiere wichtige Spuren vor der Deinstallation.")
        Topic("Fotos und Titelbild auswählen",vector(R.drawable.ic_photo),
            "Öffne „Fotos“ in den Details einer Tour oder eines Ortes. Wähle das Ziel für deine Bilder. Bei einer Tour kannst du auch einen Wegpunkt oder eine eigene Begehung wählen. Ein Foto der Tour oder einer Begehung kannst du bei eigenen Touren als Vorschaubild festlegen.")
        Topic("Fotos in der Nähe finden",vector(R.drawable.ic_my_location),
            "Wähle die Bibliothek des Servers oder deines Geräts und den Suchradius. Für die Suche entlang einer Route braucht die App Zugriff auf die Position der Fotos. Wenn du nur einzelne Bilder freigibst, durchsucht die App nur diese Auswahl. Beim Hochladen kannst du die GPS-Daten der Kopie weglassen.")
        Text("Ver. ${BuildConfig.VERSION_NAME}",Modifier.padding(vertical=18.dp),
            color=MaterialTheme.colorScheme.onSurfaceVariant,style=MaterialTheme.typography.labelSmall)
    }
}
