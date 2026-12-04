# omarchy-kalender

Die heutigen Termine aus khal in der Top-Leiste des Framework-Notebooks
(Omarchy/Quickshell) — und im Kalender-Popup der Uhr.

```
󰃭 14:00 Android-Test · 16:00 Mac-Test     Freitag 14:29
```

Beides liest ausschließlich die lokale khal-Datenbank. Nichts wird
synchronisiert, geschrieben oder an einen Server geschickt: `vdirsyncer` hält
`~/.calendars/` gegen Radicale aktuell, khal liest daraus, diese Plugins
zeigen, was khal für den Tag meldet.

## Zwei Plugins

| Plugin | Was es tut |
|---|---|
| `sreazy.kalender` | Bar-Widget: die **noch bevorstehenden** Termine als eine Zeile neben der Uhr. Ein laufender Termin bleibt, bis seine Endzeit vorbei ist. Linksklick öffnet `khal interactive`, Rechtsklick liest khal neu. |
| `sreazy.clock` | Klon der eingebauten Uhr (`omarchy.clock`), deren Kalender-Popup die Termine zeigt: ein Punkt an jedem Tag mit Terminen, die Tagesliste unter dem Monatsraster — und ein Rechtsklick, der einen neuen Termin anlegt (Titel, von, bis) und ihn in den Kalender schreibt. |

Der Uhr-Klon ist der von Omarchy vorgesehene Weg, ein eingebautes Widget zu
erweitern (`omarchy plugin clone`). Er übernimmt die Stelle der eingebauten Uhr
in `shell.json` und trägt deren Format-Einstellungen mit; `omarchy plugin
disable sreazy.clock` gibt die Uhr wieder an `omarchy.clock` zurück.

## Termin anlegen

Im Kalender-Popup legt ein **Rechtsklick** auf einen Tag (oder `n`) das Formular
für einen neuen Termin an: Titel, von, bis. Der Tag ist der angeklickte — der,
dessen Termine gerade darunter stehen — und bleibt fest, auch wenn man
zwischendurch einen anderen Tag anklickt.

* `Enter` speichert, `Escape` bricht ab, `Tab` wechselt zwischen den Feldern.
* Gespeichert wird mit `khal new` im Standardkalender (`default_calendar` aus
  `~/.config/khal/config`, hier `privat`). Ein Rechtsklick auf einen
  bestehenden Termin füllt Titel und Zeiten vor, damit derselbe Termin schnell
  noch einmal angelegt ist.
* Danach läuft `vdirsyncer sync` (Einstellung `syncCommand`), damit der Termin
  sofort auf dem Radicale-Server liegt statt beim nächsten Timer-Lauf.
* Ein abgelehnter Speicherversuch lässt das Formular stehen und schreibt den
  Grund daneben (`das Ende muss nach dem Beginn liegen`, `no such calendar`, …);
  nichts Getipptes geht verloren.

Der Weg über den Helfer ist derselbe wie beim Lesen: `khal new` datiert seine
Argumente im konfigurierten Format, also probiert `kalender-events add` die
üblichen numerischen Formate und nimmt das erste, das khal akzeptiert.

## Datenquelle

Beide Widgets rufen nicht khal direkt auf, sondern den Helfer
`lib/kalender-events`, den `install.sh` als `bin/kalender-events` in jedes
Plugin kopiert. Er übersetzt khal in ein stabiles Dokument:

```bash
kalender-events day            # {"date":"2026-12-04","events":[…]}
kalender-events month 2026-12  # {"month":"2026-12","days":[[…], …]}  ein Eimer pro Tag
kalender-events add 2026-12-05 14:00 15:30 "Zahnarzt"   # {"ok":true,…}
```

Warum der Umweg? khal hat zwei Eigenheiten, die ein Widget nicht jede Woche
neu umschiffen soll:

1. `khal list START END` datiert seine Argumente im **konfigurierten**
   Datumsformat (`04.12.2026`, nicht ISO) und schreibt den Fehler nur nach
   stderr, während es mit Status 1 endet. Der Helfer probiert die üblichen
   numerischen Formate und akzeptiert das erste, dessen Antwort genau einen
   Eimer pro Tag des Monats hat.
2. Ein Bereichsaufruf gibt **ein JSON-Array pro Tag** aus, nicht eines für den
   Bereich. Der Helfer schneidet die Arrays an der Klammertiefe aus und
   normalisiert jedes Ereignis auf `{start, end, title, allDay}`.

Bei einem Tag ohne Termine gibt khal gar nichts aus (Status 1). Das ist ein
freier Tag, kein Fehler — ein kaputter Kalender sieht im Widget anders aus
(`khal?` in der Leiste, `khal: …` im Popup).

Voraussetzung auf dem Rechner: khal ist eingerichtet (`~/.config/khal/config`)
und `khal list today today` zeigt die Termine. Das Widget bringt keinen eigenen
Kalender mit.

## Aufbau

| Datei | Inhalt |
|---|---|
| `lib/kalender-events` | khal aufrufen, Antwort normalisieren (Python 3) |
| `plugins/sreazy.kalender/manifest.json` | Plugin-Manifest (`bar-widget`, Einstellungen) |
| `plugins/sreazy.kalender/BarWidget.qml` | Bar-Widget: Helfer aufrufen, Refresh-Timer, Klick, IPC |
| `plugins/sreazy.kalender/Model.js` | reine Funktionen: Antwort parsen, Label/Tooltip bauen |
| `plugins/sreazy.clock/` | Klon von `omarchy.clock`; Ergänzungen: `Termine.qml` (Terminabschnitt im Popup), `Events.js` (Tage, Punkte, Zeilen), Haken in `Panel.qml` |
| `install.sh` | beide Plugins installieren, in die Leiste setzen |
| `docs/installation.md` | Ablauf auf dem Notebook, Prüfung, Rückbau |
| `patches/` | Diff des Uhr-Klons gegen das eingebaute Original (für Omarchy-Updates) |
| `tests/` | Unit-Tests für `Model.js`, `Events.js` und den Helfer (node/python, ohne Quickshell) |

## Installation

Auf dem Notebook (Framework, User `sreazy`):

```bash
./install.sh
```

Das kopiert beide Plugins nach `~/.config/omarchy/plugins/`, prüft die
Manifeste mit `omarchy plugin validate`, stößt einen Plugin-Rescan an, setzt
das Widget in `shell.json` unter `bar.layout.centerBegin` (links neben die Uhr,
wo Platz ist) und lässt den Uhr-Klon die eingebaute Uhr ersetzen. Ein zweiter
Lauf aktualisiert nur die Dateien und lässt eine vom Nutzer verschobene
Position unangetastet.

Rückbau: `./install.sh --uninstall` (Widget aus der Leiste, Uhr zurück auf
`omarchy.clock`, beide Ordner entfernt).

Details, Prüfbefehle und Fehlersuche: [docs/installation.md](docs/installation.md).

## Einstellungen

Alles über den jeweiligen Eintrag in `~/.config/omarchy/shell.json` bzw. die
Omarchy-Einstellungen. Jede Einstellung hat einen funktionierenden Default.

`sreazy.kalender`:

| Schlüssel | Default | Bedeutung |
|---|---|---|
| `refreshSeconds` | `60` | wie oft khal gelesen wird |
| `maxEvents` | `3` | höchstens sichtbare Termine, Rest als `+N` |
| `maxTitleChars` | `22` | Titel ab dieser Länge kürzen (`…`) |
| `separator` | `" · "` | Trenner zwischen zwei Terminen |
| `emptyText` | `"keine Termine"` | Leerzustand an einem freien Tag |
| `doneText` | `"keine weiteren Termine"` | Anzeige, wenn alle Termine des Tages vorbei sind |
| `allDayText` | `"ganztägig"` | ganztägiger Termin ohne Uhrzeit |
| `errorText` | `"khal?"` | Anzeige, wenn khal nicht antwortet |
| `khalCommand` | `"khal"` | Pfad/Name des khal-Binaries |
| `dayViewCommand` | `"omarchy-launch-or-focus-tui khal interactive"` | Linksklick |

`sreazy.clock` (nur die Ergänzungen; die Uhr-Einstellungen wie `format` bleiben
die des Originals):

| Schlüssel | Default | Bedeutung |
|---|---|---|
| `khalCommand` | `"khal"` | Pfad/Name des khal-Binaries |
| `emptyText` | `"keine Termine"` | Text an einem Tag ohne Termine |
| `allDayText` | `"ganztägig"` | Text für ganztägige Termine |

## Tests

```bash
tests/run.sh
```

oder einzeln:

```bash
node tests/model.test.js            # Bar-Widget: Label, Tooltip, Fehlerzustände
node tests/events.test.js           # Popup: Tageseimer, Punkte, Zeilen, Speicherantwort
bash tests/kalender-events.test.sh  # Helfer gegen Stub-khal: Formate, Eimerzahl, Müll, Anlegen
```

Abgedeckt ist unter anderem der echte khal-Output des Notebooks (14:00
Android-Test, 16:00 Mac-Test), ein freier Tag, ganztägige Termine, `+N`-Überlauf,
gekürzte Titel, 12-Stunden-Zeiten, ein khal, das nur ein anderes Datumsformat
versteht, halbes JSON, ein fehlendes khal — und beim Anlegen: das richtige
Datumsformat, Titel mit Leerzeichen, ein abgelehnter Termin (Ende vor Beginn,
leerer Titel, unbekannter Kalender).

## Datenschutz

Termine bleiben lokal: die Plugins lesen und schreiben `~/.calendars` über khal
und legen nichts in Git, Cloud oder Logs ab. Dieses Repository enthält weder
Kalenderdaten noch Zugangsdaten — nur Anzeigelogik: keine Server-Adresse, kein
Radicale-Zugang, keine Kalender-IDs. Der Sync bleibt vdirsyncer.