# Changelog

## 1.5.0 (Beta)

- Webseiten-Code liest frisch ein (Live-Fund Forever, 15.11.2026): Nach dem Öffnen der Gildenbank 1 Gold und 20 Seidenstoff eingezahlt, sofort exportiert – beides fehlte im Code. Grindkeep las Log, Inhalt und Kontostand nur einmal beim Öffnen, der Export nahm diesen alten Stand. Jetzt fordert der Webseiten-Export bei offener Gildenbank vorher alles neu an (Inhalt und Item-Log jedes einsehbaren Fachs, Geld-Log, Kontostand), zeigt „Lese Gildenbank neu ein (2 Fächer, höchstens 14 Sekunden) …“ und baut den Code erst, wenn die Antworten da sind. Das gilt für `/gkeep webseite`, den Knopf im Export-Fenster und das Zahnrad-Menü. Wer während des Wartens noch einmal drückt, startet keinen zweiten Lauf.
- Zeitlimit je Fach: Jede Abfrage wartet höchstens 2 Sekunden auf ihre Antwort, das Gesamtlimit wächst mit der Zahl der Fächer (2,5 s + 2,3 s je Abfrage; 1 Fach: 9,4 s, 8 Fächer: 41,6 s). Im Normalfall ist der Code viel früher da (8 volle Fächer bei 0,5 s Antwortzeit: etwa 14 s). Dauert es länger, nennt Grindkeep den Fortschritt („Inhalt Fach 3 von 8“). Kommt etwas nicht an, entsteht der Code trotzdem, und Grindkeep sagt, welche Teile nicht frisch gelesen werden konnten. „Frisch aus der geöffneten Gildenbank gelesen“ steht nur da, wenn jedes einsehbare Fach und die Logs nach dem Start dieses Exports beantwortet wurden und der Inhalt jedes Fachs danach gespeichert wurde (aus diesem Stand entstehen Bestand und Plätze im Code). Endet der Export vorher – Zeitlimit, Gildenbank während des Wartens geschlossen, Fehler –, liest Grindkeep bei offener Bank schon beantwortete Fächer noch aus dem Speicher des Spiels und speichert sie; was dann noch nicht frisch ist, nennt der Hinweis („Inhalt von Fach 2“), und dieses Fach steht ohne Plätze im Code (einsehbar = 0) statt mit alten Plätzen. Ein Log gilt erst als frisch, wenn seine Antwort fertig verarbeitet ist (in der ersten Fassung von 1.5.0 galten nach einem dieser Abbrüche alte Plätze als frisch).
- Wechsel des Zeitraums im Export-Fenster („Seit letztem Export“/„Alles“) innerhalb von 10 Sekunden nach einem frischen Einlesen liest nicht erneut ein, solange sich in der Bank nichts geändert hat.
- Bei geschlossener Gildenbank nimmt der Export wie bisher den gespeicherten Stand und nennt dessen Alter („Stand von vor 12 Minuten – für aktuelle Daten die Gildenbank öffnen“).
- Nachlesen nach Ein- und Auszahlungen ohne Rückkopplung: Bei offener Gildenbank liest Grindkeep nach jeder Gold- oder Item-Ein-/Auszahlung (1,5 Sekunden nach dem letzten Ereignis) den Inhalt der Fächer aus dem Speicher des Spiels – ohne neue Abfrage – und fragt nur die Logs der Fächer neu an, deren Inhalt sich geändert hat (beim Kontostand das Geld-Log). Eine Log-Abfrage ändert weder Inhalt noch Kontostand, deshalb kann ein Nachlesen nie ein weiteres auslösen, auch nicht bei langsamem Server oder doppelten Ereignissen. Den Kontostand liest Grindkeep bei offener Bank jede Sekunde aus dem Spiel, Goldbewegungen fallen also auch ohne das Ereignis GUILDBANK_UPDATE_MONEY auf. Eine Ein- oder Auszahlung während eines laufenden Einlesens wird vorgemerkt und danach genau einmal nachgeholt (in der ersten Fassung von 1.5.0 ging sie in diesem Fenster verloren).
- Antworten zuordnen: Die Ereignisse des Spiels nennen kein Fach. Grindkeep fragt deshalb streng nacheinander, wartet nach jeder Antwort 0,3 Sekunden Ruhe ab und zählt eine verspätete Antwort nach einem Zeitlimit nicht als Antwort der nächsten Abfrage. Am Ende jedes Einlesens liest es alle Fächer und Logs noch einmal aus dem Speicher des Spiels.
- Neu: `/gkeep bankprobe` (Fehlersuche, bei offener Gildenbank): fragt einmal alles an und zeigt in wenigen Zeilen, was nur im Spiel zu sehen ist – gekaufte Fächer und die Höchstzahl des Spiels, je Fach einsehbar ja/nein, je Abfrage wie viele Ereignisse nach wie vielen Zehntelsekunden kamen, ob GUILDBANK_UPDATE_MONEY gesehen wurde, Kontostand, die ersten fünf belegten Plätze von Fach 1 und ob das Spiel den Inhalt von Fach 1 behält, während andere Fächer abgefragt werden. Kommt eine Antwort erst nach dem Fenster von 3 Sekunden, steht sie als „spät nach … s“ bei ihrer eigenen Abfrage statt bei der nächsten; steht am Ende noch eine Antwort aus, wartet die Probe 3 Sekunden länger.
- Fächer und Plätze im Webseiten-Code: neue Zeilenarten `F` (je gekauftem Fach: Nummer, Name, einsehbar, belegte Plätze) und `P` (je belegtem Platz: Fach, Platz 1–98, ItemID, Menge) für die Fächer-Ansicht der Webseite, für bis zu 8 Fächer (8 volle Fächer: 784 P-Zeilen, Code etwa 24 000 Zeichen). Ein Fach ist über seine Nummer bestimmt; ein im Spiel umbenanntes Fach bleibt dasselbe Fach mit neuem Namen. Den Fachnamen liest der Export bei offener Bank immer aktuell aus dem Spiel (ohne Abfrage beim Server), auch wenn der Inhalt von einem frischen Einlesen wenige Sekunden vorher stammt. Ein Fach, das nicht einsehbar ist oder in diesem Bankbesuch nicht vollständig gelesen wurde, steht mit „einsehbar = 0“ und ohne Plätze im Code – Grindkeep rät keine Plätze. Jeder Gegenstand aus einer P-Zeile steht auch im Bestand (S). Steuerzeichen in Texten werden zu Leerzeichen. Gespeicherte Daten aus 1.4.2 haben noch keine Plätze; bis zum nächsten Öffnen der Gildenbank enthält der Code dann gar keine F/P-Zeilen.
- Das Format bleibt Version 1: Alle bisherigen Zeilen sind unverändert (auch `E`), ältere Webseiten ignorieren die neuen Zeilen. Beschreibung in `docs/GKW1.md`, Beispiel in `docs/GKW1-beispiel-1.5.0.txt`.
- Tests mit nachgebauter WoW-API, steuerbarer Uhr und selbsttätigem „Server“ (verzögerte, doppelte und fehlende Antworten, Zwischenspeicher des Spiels): Einzahlung zu jedem Zeitpunkt (auch während des Einlesens beim Öffnen und während eines Exports, mit Zwischenspeicher), Abbruch des Exports durch Zeitlimit, geschlossene Bank und Fehler, verspätete Antworten, keine Abfragen ohne Einzahlung, 8 volle Fächer, Umbenennen, Diagnosebefehl; Beispiel-Exporte mit `tests/example.lua`.

## 1.4.2 (Beta)

- Der Webseiten-Code schickt in der Zeile `I` jetzt zusätzlich Gegenstandsklasse und -unterklasse aus dem Spiel mit (`C_Item.GetItemInfoInstant`, ohne Serverabfrage). Damit kann die Webseite den Bestand in Kategorien sortieren (z. B. Handwerkswaren › Metall & Stein). Kennt das Spiel einen Gegenstand nicht, fehlen die beiden Felder. Codes aus 1.4.0 und 1.4.1 bleiben gültig.
- Namen: Grindkeep unterscheidet Charaktere wieder über den vollen Namen. „Anna Meier-Schulz“ und „Anna Krause“ haben getrennte Bilanzen, Twinks und Beute (1.3.1 bis 1.4.1 haben nur den Vornamen verglichen). Ein Anhang „-Xyz“ gilt nur als Realm, wenn es der eigene oder ein verbundener Realm ist; Bindestriche im Nachnamen bleiben erhalten.
- Gilden-Abgleich: Nennt ein Absender nur den Vornamen, zählt bei mehreren passenden Mitgliedern der niedrigste Rang. Vorher bekam „Anna“ den Rang der ersten Anna im Roster.
- Beim ersten Start werden auf den Vornamen gekürzte Twink-Zuordnungen wieder zu vollen Namen, wenn das eindeutig ist. Nicht eindeutige Namen meldet Grindkeep im Chat.
- Texte: kein „|“ mehr in Chat- und Hilfetexten (WoW-Steuerzeichen; bei „an|aus“ oder „deposits|activity“ wurde Text verschluckt).
- Geld-Log ohne Doppelte (Live-Fund Forever, 10.11.2026): Liefert das Spiel bei einem Eintrag den Namen noch nicht, wurde derselbe Vorgang erst als „?“ und später mit Namen ein zweites Mal gespeichert. Jetzt wird der Eintrag einmal gespeichert und der Name nachgetragen; fehlen beim Öffnen der Bank noch Namen, liest Grindkeep das Log nach 5 Sekunden noch einmal (höchstens dreimal). Ebenso kam derselbe Geld-Eintrag einmal als „repair“ und später als „withdraw“ – beides gilt beim Abgleich jetzt als derselbe Vorgang. Schon gespeicherte Doppelte dieser beiden Arten entfernt Grindkeep beim nächsten Öffnen der Gildenbank, solange der Vorgang noch im Log steht; echte gleiche Vorgänge mit Namen bleiben einzeln.
- Tests mit nachgebauter WoW-API (`sh tests/run.sh`); `.pkgmeta` schließt `tests/` vom Paket aus.

## 1.4.1 (Beta)

- Neu: Den Code für die Gilden-Webseite gibt es jetzt per Knopf. Im Export-Fenster als viertes Format „Webseite“ (mit „Seit letztem Export“ oder „Alles“), außerdem im Zahnrad-Menü „Für die Webseite exportieren …“. `/gkeep webseite` funktioniert weiterhin.
- Der Webseiten-Code enthält jetzt die Seltenheit der Gegenstände (neue Zeilenart `I`), damit die Webseite Namen in der passenden Farbe zeigen kann. Ältere Webseiten ignorieren die neue Zeile.

## 1.4.0 (Beta)

- Neu: `/gkeep webseite` erzeugt einen Code für die Gilden-Webseite mit Gildenbank-Vorgängen, Bestand, Mindestbeständen, Sammelliste und Bankguthaben. Standard: alles seit dem letzten Export (mit einer Woche Überlappung), `/gkeep webseite alles` oder `/gkeep webseite 30` für alles bzw. die letzten 30 Tage. Die Webseite erkennt bereits bekannte Vorgänge selbst.
- Grindkeep merkt sich beim Öffnen der Gildenbank den Kontostand.
- WoW Forever: Charaktere haben Vor- und Nachnamen. Grindkeep erkennt Spieler jetzt überall über Vorname und Realm – der Nachname stört Gilden-Abgleich (Rang-Prüfung der Offiziere), Twink-Zuordnung, Mitglieder-Bilanz, Suche, Klassenfarben und Beute-Erfassung nicht mehr.
- Bestehende Twink-Zuordnungen und Summen werden beim ersten Start einmalig auf die neue Schreibweise umgestellt; gespeicherte Vorgänge bleiben unverändert.
- Behoben: „Unbekannt 0x … vor 20725 Tagen“ – leere Log-Fächer liefern Platzhalter mit ungültigem Item und einer Zeit um 1970. Die werden jetzt beim Einlesen verworfen, bereits gespeicherte Geister-Einträge beim ersten Start einmalig entfernt.
- Neu: `/gkeep namen` zeigt, wie Grindkeep deinen Namen, die Gildenliste, das Bank-Log und den letzten Addon-Absender sieht (Hilfe bei der Fehlersuche).

## 1.3.0 (Beta)

- Neues Hauptfenster mit Reitern: Übersicht, Mitglieder, Suche, Bestand, Sammelliste, Beute.
- Zahnrad-Menü mit Designs (Klassisch, Modern, Minimal, Glas) und Akzentfarben.
- Übersicht zeigt Zahlen statt Balken, dazu letzte Vorgänge und Top-Mitglieder.
- Grindkeep-Reiter an der Gildenbank (unten in der Leiste), Diagnose mit `/gkeep banktab`.
- Neu: Lager-Twinks – Taschen und Bank eigener Charaktere werden automatisch erfasst (`/gkeep lager`).
- Neu: Sammelliste mit Fortschritt (`/gkeep sammel`).
- Neu: Export als Discord-Text, CSV oder Text (`/gkeep bericht`).
- Bestand zählt Gildenbank und Lager-Twinks zusammen, mit Quellenfilter.
- Viele kleine Korrekturen (Zeitangaben, Qualitätssymbole in Namen, Scrollposition, UTF-8).

## 1.0 – 1.2

- Gildenbank-Protokoll, Suche, Mindestbestände, Twink-Zuordnung, Loot-Erfassung, Import/Export zwischen Offizieren.
