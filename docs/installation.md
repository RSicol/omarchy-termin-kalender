# Installation auf dem Framework-Notebook

Ziel: die heutigen Termine aus khal (Radicale-Sync auf dem Mac) in der
Omarchy-Top-Leiste und im Kalender-Popup der Uhr — auf dem Notebook `framework`,
User `sreazy`.

## Voraussetzungen prüfen

```bash
ssh framework
khal list today today          # muss die Termine des Tages zeigen
omarchy plugin list | head     # Omarchy-Shell mit Plugins läuft
```

Erwartet: khal gibt heute die Termine aus (am 04.12.2026: `14:00-15:00
Android-Test`, `16:00-16:30 Mac-Test`). Kommt hier nichts, ist nicht das Widget
das Problem, sondern der Sync (`vdirsyncer sync`, `~/.calendars/<konto>/<kalender>`).

## Installieren

Der Quellstand liegt in diesem Repository. Auf dem Notebook wird er nach
`/tmp` gestellt und von dort installiert (das Repo selbst bleibt auf dem Mac):

```bash
# auf dem Mac, im Repository
rsync -a --delete --exclude '.git' ./ framework:/tmp/omarchy-kalender-install/

# installieren
ssh framework 'bash -lc /tmp/omarchy-kalender-install/install.sh'
```

`install.sh` macht fünf Dinge:

1. kopiert `plugins/sreazy.kalender` und `plugins/sreazy.clock` nach
   `~/.config/omarchy/plugins/<id>/` und legt `lib/kalender-events` als
   `bin/kalender-events` in beide Ordner (kein Symlink — die Shell verbietet das
   in Plugin-Ordnern);
2. prüft beide Manifeste mit `omarchy plugin validate`;
3. stößt `omarchy-shell shell rescanPlugins` an;
4. setzt `sreazy.kalender` in `shell.json` unter `bar.layout.centerBegin`
   (links neben die Uhr, wo die Leiste Platz hat) — ein bereits platziertes
   Widget bleibt, wo es ist;
5. lässt `sreazy.clock` die eingebaute Uhr ersetzen (der Klon übernimmt deren
   Layout-Eintrag samt Format-Einstellungen).

Die Shell liest QML-Dateien nach dem ersten Laden aus ihrem Cache. Nach dem
ersten Installieren — oder wenn am QML-Code etwas geändert wurde — einmal neu
starten:

```bash
ssh framework 'bash -lc "omarchy restart shell"'
```

Der Befehl baut nur die Leiste neu auf (kein Hyprland-Neustart, keine
Anwendung wird beendet). Ein reiner Datei-Refresh genügt für
`shell.json`-Änderungen, nicht für QML-Änderungen.

## Prüfen

Ohne Screenshot geht es am schnellsten über die IPC-Antwort des Widgets:

```bash
ssh framework 'bash -lc "export XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-1; omarchy-shell sreazy.kalender status"'
```

Erwartet: `14:00 Android-Test · 16:00 Mac-Test` (bzw. die Termine des Tages).
`keine Termine` an einem freien Tag, `khal?` wenn khal nicht antwortet.

Der Helfer selbst, ohne Quickshell:

```bash
ssh framework 'bash -lc "~/.config/omarchy/plugins/sreazy.kalender/bin/kalender-events day"'
ssh framework 'bash -lc "~/.config/omarchy/plugins/sreazy.kalender/bin/kalender-events month 2026-12"'
```

Screen-Beleg (die Session läuft auf Wayland, `grim` braucht deren Umgebung):

```bash
ssh framework 'bash -lc "export XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-1;
  grim /tmp/bar.png;
  omarchy-shell shell summon omarchy.clock; sleep 3;
  grim /tmp/popup.png"'
scp framework:/tmp/bar.png framework:/tmp/popup.png ./
```

Im Popup: Punkt unter jedem Tag mit Terminen, unten `TERMINE` mit der
Tagesliste (`14:00 Android-Test`, `16:00 Mac-Test`), Tag anklicken oder mit
`,`/`.` durchschalten.

Die Leiste filtert: nur noch bevorstehende und laufende Termine (`Ende > jetzt`).
Der Statusaufruf oben zeigt also im Tagesverlauf weniger als das Popup — nach
15:00 nur noch `16:00 Mac-Test`, nach 16:30 `keine weiteren Termine`.

## Bedienung

| Ort | Eingabe | Wirkung |
|---|---|---|
| Leiste | Linksklick | `khal interactive` im Terminal (Tagesansicht) |
| Leiste | Rechtsklick | khal sofort neu lesen |
| Popup | Linksklick auf einen Tag | dessen Termine unter dem Raster |
| Popup | Rechtsklick auf einen Tag | Formular für einen neuen Termin an diesem Tag |
| Popup | `n` | dasselbe Formular, für den ausgewählten Tag |
| Popup | Rechtsklick auf einen Termin | Formular, mit dessen Titel und Zeiten gefüllt |
| Formular | `Enter` / `Escape` / `Tab` | speichern / abbrechen / nächstes Feld |
| Popup | `,` / `.` | einen Tag zurück / vor (innerhalb des Monats) |
| Popup | `[` / `]` | einen Monat zurück / vor |
| Popup | `t` | zurück zu heute |
| Popup | `w` | Wochenstart wechseln (Original-Funktion der Uhr) |

## Einen Termin anlegen und prüfen

Der neue Termin geht über `khal new` in den lokalen Kalender
(`~/.calendars/<konto>/<kalender>`) und wird von `vdirsyncer sync` zu Radicale
geschoben — der Befehl läuft nach dem Speichern automatisch (Einstellung
`syncCommand`).

Von Hand nachvollziehen, ohne Popup:

```bash
ssh framework 'bash -lc "~/.config/omarchy/plugins/sreazy.clock/bin/kalender-events add 2026-12-05 14:00 15:30 \"Probe\""'
ssh framework 'bash -lc "khal list 05.12.2026 05.12.2026"'
ssh framework 'bash -lc "vdirsyncer sync"'
```

Ein Testeintrag lässt sich danach wieder entfernen, indem man seine `.ics`
löscht und erneut synct:

```bash
ssh framework 'bash -lc "grep -l \"SUMMARY:Probe\" ~/.calendars/<konto>/<kalender>/*.ics"'
ssh framework 'bash -lc "rm ~/.calendars/<konto>/<kalender>/<datei>.ics && vdirsyncer sync"'
```

(vdirsyncer überträgt das Löschen auf den Server, solange der Eintrag nicht
inzwischen auf beiden Seiten geändert wurde.)

Zum Ausprobieren ohne Server-Wirkung vorher `syncCommand` leeren:

```bash
ssh framework 'bash -lc "omarchy bar set sreazy.clock syncCommand \"\""'
# ... testen ...
ssh framework 'bash -lc "omarchy bar set sreazy.clock syncCommand \"vdirsyncer sync\""'
```

## Einstellungen

Beide Einträge liegen in `~/.config/omarchy/shell.json`. Beispiel: nur zwei
Termine, kürzere Titel.

```bash
ssh framework 'bash -lc "omarchy bar set sreazy.kalender maxTitleChars 14;
                          omarchy bar set sreazy.kalender maxEvents 2"'
```

Leiste verschieben, falls sie zu eng wird:

```bash
ssh framework 'bash -lc "omarchy bar move sreazy.kalender left"'
```

Alle Schlüssel stehen in der [README](../README.md#einstellungen).

## Rückbau

```bash
ssh framework 'bash -lc /tmp/omarchy-kalender-install/install.sh --uninstall'
```

Das nimmt das Widget aus der Leiste, gibt die Uhr an `omarchy.clock` zurück und
entfernt beide Plugin-Ordner (`omarchy plugin remove` legt vorher eine
`.bak`-Kopie des Ordners an). Kalenderdaten und khal-Konfiguration bleiben
unangetastet.

## Fehlersuche

| Symptom | Ursache / Abhilfe |
|---|---|
| `khal?` in der Leiste | khal antwortet nicht: `khal list today today` auf dem Notebook prüfen. Tooltip zeigt den Fehlertext. |
| Leiste zeigt `keine Termine`, khal aber Termine | Der Helfer liest einen anderen Tag/Monat: `kalender-events day` direkt aufrufen. Zeit/Datum des Notebooks prüfen (`date`). |
| Popup ohne Punkte, aber Tagesliste stimmt | Monatsabfrage gescheitert (Datumsformat): `kalender-events month 2026-12` aufrufen; es nennt das abgelehnte Format im Feld `error`. |
| Nichts erscheint in der Leiste | `omarchy plugin list` zeigt den Zustand; `omarchy-shell shell rescanPlugins`; danach `omarchy restart shell`. |
| Formular meldet `das Ende muss nach dem Beginn liegen` | Zeiten prüfen; gespeichert wird nur ein Zeitraum, der vorwärts läuft. |
| Formular meldet `no such calendar` | `calendar`-Einstellung prüfen; `khal printcalendars` zeigt die gültigen Namen. |
| `omarchy-shell is not responding` über SSH | Die SSH-Sitzung hat kein `WAYLAND_DISPLAY`; `install.sh` sucht es selbst, von Hand: `export XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-1`. |
| QML-Änderung wirkt nicht | Die Shell hält QML im Cache: `omarchy restart shell`. |

Shell-Log mitlesen:

```bash
ssh framework 'bash -lc "journalctl --user -f | grep -i qml"'
```