# Changelog

## 1.15.3 (Beta)

- Der Tag wechselt jetzt mit dem täglichen Reset statt um Mitternacht (in Europa um 5 Uhr im Winter, um 6 Uhr im Sommer). Wer nachts um 2 Uhr einen Dungeon läuft, sieht ihn beim Abend davor. Das gilt für Gold, Währungen, Wochenbilanz, Kisten, Erlös, Farmrunden, PvP und das Tagebuch der Berufe.
- Neu: `Tag.lua` ist die eine Stelle, die den Tag bestimmt. Den Reset nennt das Spiel, sonst gilt 04:00 UTC. Bei der Zeitumstellung fehlt kein Tag und keiner kommt doppelt vor.
- „Heute“, „Gestern“, die Wochentage unter den Balken und der Zeitraum passen dazu. Einzelne Einträge zeigen weiter ihre echte Uhrzeit. Lagen sie zwischen Mitternacht und Reset, steht das Datum statt „Heute“ oder „Gestern“ dabei.
- Der Tooltip am Balken „Heute“ und die Hilfe nennen den Zeitpunkt.
- PvP: Die alte Sonderregel „bis 5 Uhr zählt der Abend davor“ ist durch den gemeinsamen Tag ersetzt, sie greift nicht doppelt.
- Einmalig beim ersten Anmelden: Die Lorenhallreals der letzten 7 Tage wandern anhand der gespeicherten Läufe zum richtigen Tag, aber nur, wo es sicher ist. Eine Kopie der alten Tageswerte liegt in `GrindkeepKasseDB.dayFix`. Gold und alle anderen Werte alter Tage bleiben, wie sie waren.
- Unverändert: Gildenbank, Statistik, `bankMoneyHist` und der Code für die Webseite.
- Tests: neu `tests/tag.lua`.

## 1.15.2 (Beta)

- Behoben: Im deutschen Spiel kam „Berufe.lua:863: invalid capture index“. Blizzard nummeriert dort die Platzhalter („Benötigt %1$s (%2$d)“), daraus wurde ein ungültiges Suchmuster. Rezepte in Taschen und Bank werden jetzt wieder geprüft.
- Behoben, dieselbe Schwachstelle: Nummeriert Blizzard auch die anderen Texte, wäre die Obergrenze der Marken unter „PvP“ mit derselben Meldung abgebrochen, und Beute-Liste und Goldmeldungen aus Gruppen wären nicht gelesen worden. Kisten und Farmen kannten die Nummern schon, aber keine andere Reihenfolge.
- Neu: `Texte.lua` ist die eine Stelle, an der Grindkeep Blizzards Texte liest. Sie kennt beide Schreibweisen, jede Reihenfolge, Tausenderpunkte, Einzahl und Mehrzahl und Farben im Tooltip.
- Berufe: Ein fehlerhaftes Rezept oder ein fehlerhafter Tooltip hält den Rest nicht mehr auf. Der Fehler wird einmal an die Fehleranzeige des Spiels gemeldet, alles andere wird normal gelesen.
- Behoben: Die Suche in Vorgängen, Mitgliedern und Beute findet Umlaute jetzt groß wie klein („öl“ findet „Öl“). Das gilt auch für die Namen bei `/gkeep lager entfernen` und `/gkeep berufe entfernen`.
- Behoben: „1.000“ zählt als tausend. Vorher hat `/gkeep min` damit den Mindestbestand gelöscht, beim Wochenziel und beim Ändern in der Sammelliste wurde daraus 1.
- Aussehen und Aufbau der gespeicherten Daten sind unverändert.
- Tests: neu `tests/texte.lua`, jeder benutzte Blizzard-Text in drei Schreibweisen an der echten Stelle im Addon. `tests/static.lua` verhindert, dass wieder eine Datei selbst umwandelt.

## 1.15.0 (Beta)

- Neu: Verbindung mit dem Addon Auctionator, nur lesend. Preise, Alter der Preise und Entzauber-Wert kommen aus der offiziellen Schnittstelle, Preisverlauf und eigene Einstellpreise aus geprüften internen Daten. Ohne Auctionator rechnet Grindkeep mit Händlerpreisen weiter und sagt das dazu.
- Neu in Kisten, Farmen und Wochenbilanz: Marktpreis, erwarteter Erlös mit deinem üblichen Abschlag und wirklich erhaltenes Geld nebeneinander, dazu wie viel davon noch nicht verkauft ist. Kisten merken sich den Marktpreis vom Tag des Öffnens. Schon geöffnete bekommen den Preis vom Zeitpunkt des Updates und gelten als „nachträglich“.
- Neu: Der übliche Abschlag wird aus deinen Einstellpreisen der letzten 21 Tage gelernt, ab fünf Einstellungen. Der Tooltip nennt die Grundlage.
- Verkäufe aus der Post werden auf Kisten und Farmrunden gemeinsam verteilt, das Älteste zuerst, jedes Stück nur einmal. Die zurückgezahlte Einstellgebühr zählt nicht mehr als Erlös.
- Behoben: Die verkaufte Menge wurde an der falschen Stelle der Postrechnung gelesen und deshalb aus dem Geld geschätzt. Schon gezählte Verkäufe bleiben, wie sie sind.
- Berufe: „Lohnt sich das“ rechnet mit deinem Abschlag. Neu bei Verzauberkunst: „Entzaubern oder verkaufen?“. Fehlt ein Preis, steht dort ein Fragezeichen.
- Entwürfe, am Anfang aus (Optionen, „Entwürfe zeigen“): Preisverlauf, Verkaufsliste und Einkaufsliste für Auctionator. Grindkeep ersetzt dort nur eine Liste, die es selbst angelegt hat.
- Behoben: In Wochenbilanz und Fundstatistik stießen Werte ab 100 Gold an die Spalte daneben.
- Tests: neu `tests/auktion.lua`, `tests/verkauf.lua` und `tests/auctionator.lua` (nachgebautes Auctionator), `tests/ansicht.lua` prüft jetzt auch Kisten, Farmen, Wochenbilanz und die Entwürfe.

## 1.14.0 (Beta)

- Neu: Bereich „PvP“. Ehre, Marken und PvP-Rang mit Obergrenze und Warnung, Schlachtfelder mit Ergebnis, Dauer, Ehre, Marken, Kills und Toden, Siegquoten nach Schlachtfeld, Wochentag und Uhrzeit, allein gegen Gruppe, Serien, Ehre pro Stunde, Vergleich mit der Vorwoche und ein Sparziel mit geschätzten Tagen. Weltkampf wird getrennt gezählt.
- Neu: Bereich „Berufe“. Rezepte werden gemerkt, sobald das Berufsfenster offen war. Dazu „Lohnt sich das“ (Material gegen Verkaufspreis minus 5 % Gebühr), „Was fehlt mir“ mit Einkaufsliste, lange Abklingzeiten aller eigenen Charaktere mit Meldung, ein Herstellungs-Tagebuch und die Frage, welcher Charakter ein ungelerntes Rezept brauchen kann.
- Nachgebessert nach der Gegenprüfung: Der bekannte Bankbestand eines Lager-Twinks bleibt nach dem ersten Anmelden erhalten. Ein zweites Spiel direkt im selben Schlachtfeld wird eigens gezählt. Charaktere auf fremden Realms zählen nicht zum Bestand, gelöschte nimmt `/gkeep berufe entfernen <Name>` heraus. Tode durch Begleiter von Spielern zählen als Tod durch Spieler. Gewählte Ansichten, Zeiträume und Filter bleiben nach dem Anmelden erhalten, auch in Kasse, Farmen, Wochenbilanz, Kisten und Statistik. Fehlt bei wichtigem Material der Auktionspreis, steht kein Gewinn da. Auch der sechste und siebte Beruf wird gelesen. Späte Ergebnisse stehen nicht mehr doppelt im Tagebuch. Eine einzelne Marke von draußen legt ein unbekanntes Schlachtfeld nicht mehr fest. Ein Kampf schließt offene Eingabefenster, Getipptes bleibt erhalten.
- PvP und Berufe sind privat: nichts davon geht an die Gilde oder in den Export. Beide haben eigene gespeicherte Daten (`GrindkeepPvPDB`, `GrindkeepBerufeDB`), vorhandene Daten bleiben unberührt.
- Die Designs Klassisch, Modern, Minimal und Glas sind entfallen, es bleibt „Glut“. Wer ein anderes Design hatte, bekommt automatisch Glut, alle anderen Einstellungen und Daten bleiben. Die Akzentfarbe ist weiter wählbar, im Zahnrad-Menü und in den Optionen.
- Das Fenster ist jetzt mindestens 960 breit, schmaler gespeicherte Fenster werden beim Öffnen verbreitert. Es bleibt immer im Bild und wird auf sehr kleinen Bildschirmen im Ganzen verkleinert.
- Tests: neu `tests/pvp.lua`, `tests/berufe.lua`, `tests/gemerkt.lua` und `tests/ansicht.lua`.

## 1.13.0 (Beta)

- Behoben: In Gruppen fehlte ein großer Teil des Beutegoldes. Der eigene Anteil kommt an, bevor das Spiel meldet, woher das Geld ist, und stand deshalb unter „Sonstiges“. Jetzt wird er als Beute gebucht und zählt zum Dungeonlauf. Frühere Läufe werden einmalig aus DungeonJournal nachgetragen, höchstens mit dem Betrag, der an diesen Tagen unter „Sonstiges“ steht.
- Behoben: Grindkeep merkte sich nur 50 Farmrunden, dadurch fehlten der Wochenbilanz bei „letzte Woche“ und „4 Wochen“ Dungeonläufe. Jetzt sind es 500, unter „Frühere Runden“ blättert das Mausrad.
- Behoben: Farmen und Wochenbilanz zählten nur „Ihr erhaltet Beute“. Was direkt in die Tasche geht („Ihr erhaltet einen Gegenstand“), zählt jetzt auch, außer bei Händler, Post, Auktionshaus, Handel, Gildenbank und Questabgabe.
- Neu in „Kisten“: Reiter „Andere Kisten“ für alles, was man aus der Tasche öffnet, zum Beispiel Abgefangene Kisten, Schließkassetten und Beutel. Je Sorte steht dort, ob Öffnen oder Verkaufen im Schnitt mehr bringt.
- Neu in „Kisten“: Reiter „Truhen in Instanzen“, sortiert nach Dungeon. Gezählt werden Truhen, aus denen man selbst etwas bekommt. Ausgewürfelte Beute fehlt dort.
- Der Inhalt einer Kiste aus der Tasche zählt nicht mehr zur laufenden Farmrunde, sonst wäre das Gold pro Stunde zu hoch.

## 1.12.1 (Beta)

- Behoben: Geöffnete Kisten aus Undermine wurden nicht gezählt. Es gibt zwei Gegenstände mit demselben Namen, Pix Xizzix verkauft die neuere Nummer (293714), Grindkeep kannte nur die ältere (272151). Jetzt zählen beide, und eine künftige dritte wird am Namen erkannt.
- Kisten werden auch gezählt, wenn weder der Klick noch das Beutefenster zu erkennen war, solange eine Kiste weniger in der Tasche liegt und gerade Beute kam.

## 1.12.0 (Beta)

- Neu: Design „Glut“, dunkel mit Orange. Statt zwei Reihen Reitern gibt es links eine Leiste mit allen Seiten und den Ansichten von „Meine Kasse“, unten steht der eigene Charakter. Umschalten wie bisher über das Zahnrad; die anderen Designs bleiben.
- Wochenbilanz (in allen Designs):
  - Ring um die Reals zeigt, wie viel vom Wochenziel geschafft ist.
  - Kleine Verlaufslinien für Reals, Gold und den Wert des Gesammelten.
  - „Fund der Woche“: der Gegenstand mit dem höchsten Stückwert (ab 1 Gold).
  - Linie für das Tages- oder Wochenziel im Diagramm, das jetzt den freien Platz ausfüllt.
- Listen mit Gegenständen: Symbolrahmen in der Farbe der Seltenheit und ein Balken, der den Anteil am Wert zeigt.
- Kisten und Statistik: größere Kacheln mit Zusatzzeile, wenn das Fenster hoch genug ist.
- Tests: neu `tests/design.lua`.

## 1.11.0 (Beta)

- Neu: „Kisten“ in „Meine Kasse“, als vierte Ansicht. Grindkeep zählt mit, was in den Beschädigten Vorratskisten aus Undermine steckt (Pix Xizzix in Booty Bay).
  - Kacheln: geöffnete Kisten, Gold pro Kiste, Gold pro Real, Gesamtwert. Preise wie überall aus Auctionator minus 5 % Gebühr, sonst Händlerpreis.
  - Fundstatistik: in wie vielen Kisten ein Gegenstand steckte, Chance, Menge und Wert.
  - Kiste oder sparen: was ein Schmuckstück, Gürtel, Ring oder Umhang in Kisten gerechnet wert ist, wie viele Reals noch fehlen und wie viele Tage das etwa dauert.
  - Letzte Kisten mit Inhalt, die beste ist hervorgehoben.
  - Zeitraum 7 Tage, 30 Tage oder alles, für diesen Charakter oder alle Charaktere.
- Neu: Meldung im Chat, wenn höchstens 15 Reals bis zur Obergrenze fehlen, und noch einmal, wenn sie voll sind (in den Optionen abschaltbar).
- Neu: Befehl `/gkeep kisten`.
- Leiste in „Meine Kasse“: In schmalen Fenstern weichen Beschriftungen, statt sich zu überlappen.
- Tests: neu `tests/crates.lua`.

## 1.10.0 (Beta)

- Neu: Reiter „Statistik“ für die Gildenbank, Zeitraum 4 Wochen, 12 Wochen oder alles.
  - Kacheln: Bankgold mit Veränderung der letzten 7 Tage, Gold eingezahlt und entnommen, Gegenstände rein und raus, Zahl der knappen oder leeren Gegenstände.
  - Reichweite: wie lange der Bestand (Bank und Lager-Twinks) beim Verbrauch des Zeitraums noch reicht. Zählt Gegenstände, die mindestens zweimal genommen wurden.
  - Bankgold-Verlauf pro Kalenderwoche. Grindkeep merkt sich das Bankgold ab jetzt bei jedem Bankbesuch. Ältere Wochen werden rückwärts aus den Gold-Vorgängen berechnet und blass gezeigt.
  - Bestenliste: Gold eingezahlt, Gegenstände eingezahlt, Geben minus Nehmen. Twinks zählen beim Main.
  - Aktivität: Vorgänge nach Wochentag, im Tooltip die stärksten Uhrzeiten.
- Neu: Wochenziel der Lorenhallreals auch in den Optionen (Grindkeep → Meine Kasse).

## 1.9.1 (Beta)

- Wochenbilanz: „Heute gelaufen“ richtet sich jetzt nach dem täglichen Reset des Spiels und nicht mehr nach Mitternacht. Grindkeep fragt die Zeit beim Spiel ab, sonst gilt 5:00 Uhr MEZ (4:00 UTC). Ein Lauf um 1 Uhr nachts zählt also noch zum Vortag. Der Tooltip einer Dungeon-Zeile zeigt, wann der letzte Reset war und woher die Zeit stammt.

## 1.9.0 (Beta)

- Neu: „Wochenbilanz“ in „Meine Kasse“, als dritte Ansicht neben „Gold & Währungen“ und „Farmen“.
  - Zeitraum „Diese Woche“ (heute und die 6 Tage davor), „Letzte Woche“ oder „4 Wochen“, für diesen Charakter oder alle Charaktere.
  - Kacheln: Lorenhallreals gegen ein Wochenziel mit Balken (ab Werk 110, Klick auf die Kachel ändert es), Reals pro Tag im Schnitt, Gold-Gewinn, geschätzter Wert alles Gesammelten.
  - Reals je Dungeon: die 5 zuletzt gelaufenen Dungeons mit Läufen, Reals, Schnitt pro Lauf und ob er heute schon gelaufen wurde, weitere zusammengefasst. Mit DungeonJournal getrennt nach Flügel (z. B. Stratholme Untot und Lebend, obere und untere Blackrockspitze).
  - Reals pro Tag (bzw. pro Woche bei 4 Wochen) als Säulen.
  - Gesammelt: alle eigene Beute mit Menge, Unterschied zum Zeitraum davor und Wert, Filter Kürschnerei, Kräuterkunde, Stoff und Sonstiges.
- Neu: Jede Farmrunde merkt sich ihre Währungsgewinne (z. B. Reals je Dungeonlauf), bei DungeonJournal auch Flügel und Zahl der Bosse. Eine Runde nur mit Reals wird jetzt auch gespeichert.
- Neu: Eigene Beute zählt pro Tag, auch außerhalb von Farmrunden. Für die Zeit davor ergänzt die Wochenbilanz die Beute aus früheren Farmrunden.
- Tests: neu `tests/week.lua`.

## 1.8.1 (Beta)

- Behoben: Goldbeträge standen in WoW Forever als roher Kupferwert da, z. B. „+180000c“ in „Letzte Vorgänge“ (Gold-Log) statt „+18“ mit Goldmünze. Grund: Blizzards `GetCoinTextureString` gibt es im Forever-Client nicht mehr als globale Funktion.
  - Neu ist ein gemeinsames Geldformat für das ganze Addon (Gold, Silber, Kupfer mit Münzsymbolen, leere Stellen fallen weg). Betroffen waren die Liste „Letzte Vorgänge“ mit Tooltip, Beträge unter 1 Gold in den Kacheln, die Suche und die Chatmeldung am Ende einer Farmrunde.
- Tests: neu `tests/geld.lua` (Geldformat, ohne `GetCoinTextureString` wie in Forever, kein Rest von „…c“ mehr).

## 1.8.0 (Beta)

- Neu: Dungeonläufe als Farmrunde. Ist das Addon DungeonJournal installiert, startet Grindkeep beim Betreten eines Dungeons selbst eine Farmrunde und beendet sie, wenn DungeonJournal den Lauf beendet. Kein Knopf nötig.
  - Die Runde heißt wie der Dungeon und merkt sich Datum mit Uhrzeit (von, bis) und wer in der Gruppe war, in Klassenfarben. Wer unterwegs dazukommt, wird ergänzt.
  - Gezählt wird wie bei jeder Farmrunde: Beute, Beutegold, Wert mit Auctionator-Preisen, Gold pro Stunde, spätere Verkäufe.
  - Im Dungeon läuft die Uhr auch ohne Beute weiter (lange Kämpfe). Außerhalb, zum Beispiel nach einem Tod, steht sie und es zählt nichts.
  - Nach einem /reload oder Ladebildschirm geht dieselbe Runde weiter. Beendest du einen Dungeonlauf selbst, startet er für diesen Lauf nicht neu. Eine selbst gestartete Farmrunde hat Vorrang.
  - Gelesen wird nur die offene Schnittstelle von DungeonJournal, an DungeonJournal selbst ändert Grindkeep nichts. Ohne DungeonJournal bleibt alles wie bisher.
  - Abschaltbar in den Optionen („Dungeonläufe als Farmrunde zählen“).
- Tests: `tests/farm.lua` um Dungeonläufe erweitert (Start und Ende, Name, Gruppe mit Realm und Klasse, kein Leerlauf im Dungeon, draußen, kurze Lücke, /reload, selbst beendet, neuer Lauf, eigene Runde hat Vorrang, abgeschaltet).

## 1.7.0 (Beta)

- Neu: Farmrunden in „Meine Kasse“. Oben links wechselst du zwischen „Gold & Währungen“ und „Farmen“.
  - „Farmrunde starten“, „Pause“ und „Runde beenden“ per Knopf, oder mit `/gkeep farm start`, `/gkeep farm pause` und `/gkeep farm ende`.
  - Gezählt wird alles, was dein Charakter lootet (Kürschnern, Kräuter, Bergbau, Angeln, Beute von Gegnern), aus der Meldung „Ihr erhaltet Beute“, dazu das Gold aus Beute. Beute anderer Spieler zählt nicht. In der Pause zählt nichts.
  - Aktive Zeit: Sammelst du 5 Minuten lang nichts, steht die Uhr, bis wieder etwas kommt.
  - Wert: Auktionshauspreis aus Auctionator minus 5 % Gebühr, ohne Auctionator-Preis der Händlerpreis. Daraus Gold pro Stunde (Schätzung).
  - Echter Erlös: Beim Abholen des Geldes für eine Auktion liest Grindkeep die Rechnung und ordnet Menge und Betrag den Runden zu, älteste zuerst. Ist alles verkauft, zeigt der Tooltip das echte Gold pro Stunde.
  - Frühere Runden (bis zu 50) mit Ort, Dauer und Gold pro Stunde; anklicken zeigt ihren Inhalt mit den Preisen vom Beenden der Runde. Eine Runde ohne Beute und Gold wird nicht gespeichert.
  - Kleine, verschiebbare Leiste während der Runde (Zeit, Gold pro Stunde, Anzahl, Pause, Ende; Rechtsklick öffnet die Einzelheiten). Abschaltbar in den Optionen.
  - Alles bleibt in `GrindkeepKasseDB` auf dem eigenen Rechner.
- Tests: `tests/farm.lua` (Beute aus dem Chat, fremde Beute, Beutegold, Leerlauf, Pause, Preise mit und ohne Auctionator, festgehaltene Preise, Verkäufe über zwei Runden, doppelte Rechnung, Kaufrechnung, unbekannte Menge, Ansicht, Leiste, Befehle, Grenze 50 Runden, nicht im Webseiten-Export).

## 1.6.0 (Beta)

- Neu: Reiter „Meine Kasse“. Zeigt, was dieser Charakter (oder alle deine Charaktere) heute, gestern, in 7 oder 30 Tagen an Gold eingenommen und ausgegeben hat, den Gewinn und den Kontostand.
  - Gold nach Herkunft: Einnahmen aus Auktionshaus, Beute, Händler, Quests, Post, Handel und Gildenbank, Ausgaben für Reparaturen, Auktionshaus, Händler, Flugmeister, Lehrer, Post, Handel und Gildenbank. Was keinem Bereich zuzuordnen ist, steht unter „Sonstiges“.
  - Währungen pro Tag (erhalten, ausgegeben, Stand), zum Beispiel Ehre, Händlergunst und Angelaufener Lorenhallreal. Neue Währungen erscheinen von selbst.
  - Gewinn pro Tag als Säulen für 7 oder 30 Tage, mit genauem Betrag beim Darüberfahren.
  - Öffnen über den Reiter, `/gkeep kasse` oder `/gkeep gold`.
  - Die Daten liegen in eigenen SavedVariables (`GrindkeepKasseDB`), nur auf dem eigenen Rechner. Nichts davon geht an die Gilde oder in den Webseiten-Code. Tage älter als 400 Tage werden beim Anmelden entfernt.
  - Abschaltbar in den Optionen (Optionen, AddOns, Grindkeep, „Meine Kasse“). Ausgeschaltet wird nichts mitgeschrieben und der Reiter verschwindet.
  - Grenzen: Gold, das sich während der Abmeldung ändert, wird nicht gezählt. Die Herkunft ergibt sich aus dem gerade offenen Fenster (Händler, Post, Auktionshaus usw.). Geld vom Auktionshaus erkennt Grindkeep an der Rechnung in der Post. Eine Rückzahlung nach Überbieten zählt als Post.
- Fenster zu flach (Live-Fund, 08.12.2026): Nach einem Verschieben im eingeklappten Zustand brachte das Spiel beim nächsten Laden die eingeklappte Höhe zurück, Reiter und Seiten lagen dann übereinander außerhalb des Fensters, und diese Höhe wurde sogar gespeichert. Jetzt stellt Grindkeep beim Öffnen die gespeicherte Größe wieder her, wenn das Fenster kleiner als die Mindestgröße ist, und speichert nie eine Höhe unter der Mindestgröße.
- Webseiten-Code: Format unverändert, nur die Versionsnummer in der Kopfzeile ist jetzt 1.6.0.
- Tests: `tests/kasse.lua` (Herkunft je Bereich, Reparatur, Flug nach dem Schließen der Karte, Auktionshaus-Post, Interaktions-Manager, Handel vor Beute, Abschalten, Währungen mit eingeklapptem Abschnitt und neuer Währung, Schleifenschutz beim Aufklappen, gestern und 7 Tage, alle Charaktere, Aufräumen alter Tage, kein Doppelzählen nach /reload, Münzanzeige, Reiter, Befehl, nicht im Webseiten-Export).

## 1.5.1 (Beta)

Für alle, die von 1.4.1 kommen (oder kamen). Wer schon mit 1.4.2 oder 1.5.0 gestartet ist und nie zu 1.4.x zurückgegangen ist, merkt keinen Unterschied. Am Einlesen der Gildenbank und am Webseiten-Code ändert sich im Normalfall nichts außer der Versionsnummer.

- Twink-Zuordnungen aus 1.4.1 werden nachgeholt (Fund der Prüfung von 1.5.0): 1.4.1 hat Twinks nur mit seinem Kurznamen gespeichert („Kleinkrunz“ statt „Kleinkrunz Wackelzahn“, bei einem Bindestrich-Nachnamen „Anna-Schulz“ für „Anna Meier-Schulz“). Die Umstellung in 1.5.0 löste diese Kurznamen schon beim Laden auf. Dabei war die Gildenliste meist noch leer, ein Twink ohne eigene Bankvorgänge blieb ohne Hinweis als Kurzname stehen, und bei gleichem Vornamen konnte eine Zuordnung auf den falschen Spieler fallen (Fund der Prüfung von 1.5.1: „Anna“ landete bei „Anna Meier-Schulz“, wenn nur sie Bankvorgänge hatte, gemeint war „Anna Krause“). Neue Regeln:
  - Beim Laden wird kein Kurzname mehr aufgelöst. Grindkeep wartet, bis die Gildenliste vollständig wirkt (Mitgliederzahl größer 0 und bei zwei Prüfungen im Abstand von 2 Sekunden gleich, jeder Eintrag mit Namen; fehlt dauerhaft ein Name, höchstens 5 Prüfungen, dann erst wieder beim nächsten Eintreffen der Gildenliste), und löst dann nur die Kurznamen der Gilde auf, in der der Charakter gerade ist, mit deren Gildenliste. Die Daten anderer Gilden bleiben unberührt, bis du dort einloggst. Nach einem Gildenwechsel in derselben Sitzung löst Grindkeep erst nach dem nächsten Einloggen wieder auf. Das gilt auch für Daten, die 1.5.0 schon umgestellt hat.
  - Ein Kurzname passt nur zu einem vollen Namen, für den 1.4.1 genau diesen Kurznamen gebildet hätte: „Anna“ passt zu „Anna Krause“, nicht zu „Anna Meier-Schulz“. Grindkeep ordnet nur zu, wenn in der vollständigen Gildenliste, in Bankvorgängen, Loot und vorhandenen Zuordnungen genau ein Charakter passt. Ist der gemeinte Twink nicht mehr in der Gilde und gibt es einen Namensvetter, kann die Zuordnung trotzdem falsch sein (ebenso, falls das Spiel die Gildenliste in Teilen mit Pausen liefert). Deshalb meldet Grindkeep jede Zuordnung, die es selbst vornimmt, im Chat: „Twink-Zuordnungen aus 1.4.1 nachgeholt, bitte kurz prüfen: Kleinkrunz Wackelzahn → Krunolf Wackelzahn; …“ (jede einmal, bei vielen auf mehrere Zeilen verteilt, auch in späteren Durchgängen derselben Sitzung; scheitert die Chat-Zeile, kommt sie später noch einmal).
  - Steht unter dem vollen Namen schon eine Zuordnung (oder zielen zwei Kurznamen auf denselben Namen), wird nur zusammengelegt, wenn alle denselben Main nennen. Sonst bleibt der Kurzname stehen und wird als nicht eindeutig gemeldet; es wird nichts still gelöscht. Ebenso, wenn eine Auflösung einen Kreis bilden würde (etwa wenn Twink und Main in 1.5.0 vertauscht wurden): Ein Durchgang entfernt nie eine Zuordnung, außer sie wird mit einer gleichen zusammengelegt.
  - Einmal „nicht eindeutig“ bleibt Handarbeit: Grindkeep merkt sich solche Kurznamen dauerhaft bei den Daten der Gilde (ältere Versionen übersehen das Feld) und löst sie auch später nicht mehr selbst auf, auch nicht, wenn ein Namensvetter die Gilde verlässt. Der Merker verschwindet, sobald du den Kurznamen mit `/gkeep alt`, `/gkeep unalt` oder dem Menü bereinigt hast.
  - Was danach offen bleibt, meldet Grindkeep einmal je Sitzung (und Gilde) im Chat: „Twink-Zuordnungen nutzen jetzt volle Namen (Vor- und Nachname). Nicht eindeutig, bitte prüfen und ggf. neu zuordnen: …“ (wie bisher) und neu „Twink-Zuordnung ohne Treffer in Gildenliste und Bank, bitte prüfen: …“. Genannt wird nur der Endstand. Diese Twinks bitte neu zuordnen (`/gkeep alt Vorname Nachname = Main`, danach `/gkeep unalt Kurzname`; steht der Kurzname als Main rechts, `/gkeep alt <Twink> = <voller Name des Mains>`, oder `/gkeep unalt <Twink>`, wenn der Main nicht mehr in der Gilde ist). Stehen keine Kurznamen mehr in den Zuordnungen, kostet das nichts mehr.
  - Nicht reparierbar: Hat 1.5.0 eine Zuordnung schon auf den falschen vollen Namen gelegt, kann Grindkeep das nicht erkennen. Deshalb nach dem Update die Twink-Liste einmal ansehen.
- Spielerübersicht: Stehen dort Vornamen neben vollen Namen („Brakk“ und „Brakk Felsbrecher“, nach einem Besuch mit 1.4.1), baut Grindkeep sie beim Laden aus den Vorgängen neu auf.
- Fächer und Plätze nach einem Rückweg: Hat zwischendurch eine andere Version (1.4.x oder 1.5.0) die Gildenbank gelesen, können die gespeicherten Plätze nicht mehr zum Bestand passen (die Fächer-Ansicht der Webseite zeigte alte Mengen). 1.5.1 setzt beim Speichern des Bestands ein Kennzeichen. Passt es nicht mehr, oder fehlt es (Daten aus 1.5.0), prüft Grindkeep, ob Plätze und Mengen jedes gelesenen Fachs zusammenpassen: Passen sie, bleiben die Plätze im Code; sonst fehlen die F/P-Zeilen, bis 1.5.1 die Bank wieder liest. Eine Lücke bleibt: Hat die andere Version nur Gegenstände innerhalb eines Fachs verschoben, ohne Mengen zu ändern, merkt Grindkeep das nicht – deshalb nach einem Rückweg vor dem Export einmal die Gildenbank öffnen.
- Tests: Kurzname-Schlüssel wie in 1.4.1 (eigener und fremder Realm, ohne Nachnamen, Umlaute, Apostroph), Laden ohne Auflösung, Gildenliste leer, in Teilen und vollständig, gleicher Vorname mit und ohne Bankvorgänge, zwei Gilden, widersprechende und gleiche Zuordnungen, von 1.5.0 falsch umgestellte Daten, Gildenliste mit Lücken (auch dauerhaft), Gildenwechsel (auch Realm erst später, alte Liste umsortiert), Kreis durch vertauschten Main, gescheiterte Chat-Zeile, Meldung jeder Auflösung, dauerhaftes „nicht eindeutig“, Main als Kurzname berichtigen, keine Arbeit ohne offene Namen, Plätze nach Scan mit anderer Version mit gleichem und geändertem Inhalt.

## 1.5.0 (Beta)

- Webseiten-Code liest frisch ein (Live-Fund Forever, 15.11.2026): Nach dem Öffnen der Gildenbank 1 Gold und 20 Seidenstoff eingezahlt, sofort exportiert – beides fehlte im Code. Grindkeep las Log, Inhalt und Kontostand nur einmal beim Öffnen, der Export nahm diesen alten Stand. Jetzt fordert der Webseiten-Export bei offener Gildenbank vorher alles neu an (Inhalt und Item-Log jedes einsehbaren Fachs, Geld-Log, Kontostand), zeigt „Lese Gildenbank neu ein (2 Fächer) … Das dauert meist 8 bis 20 Sekunden, bei langsamem Server zwei Minuten und mehr. Die Bank bitte offen lassen, bis der Code da ist.“ und baut den Code erst, wenn die Antworten da sind. Das gilt für `/gkeep webseite`, den Knopf im Export-Fenster und das Zahnrad-Menü. Wer während des Wartens noch einmal drückt, startet keinen zweiten Lauf.
- Zeitlimit je Abfrage: Grindkeep fragt streng nacheinander und schickt die nächste Abfrage, sobald die vorige beantwortet ist (plus 0,3 Sekunden Ruhe). Nur wenn keine Antwort kommt, wartet es höchstens 6 Sekunden und ein Nachfenster von 1 Sekunde – auch bei einem langsamen Server (Antwortzeiten im Nachbau bis knapp 7 Sekunden) überlappen sich Abfragen also nicht, und Bestand, Plätze und Log werden aktuell (bis zur Prüfung von 1.5.0 galt hier ein Limit von 2 Sekunden: bei langsamerem Server blieb der Bestand eines ganzen Besuchs auf dem alten Stand, das gab es schon in 1.4.2). Antworten zwei Abfragen nacheinander gar nicht, bricht das Einlesen ab, statt jede weitere abzuwarten. Ein internes Gesamtlimit wächst mit der Zahl der Fächer (9,8 s + 7,3 s je Abfrage, also Limit, Nachfenster und Ruhe; 1 Fach: 31,7 s, 8 Fächer: 133,9 s; dazu die Wiederholungsrunde und die Wartezeit auf ein laufendes Einlesen), so dass ein Export mit Antworten bis 6,9 Sekunden nicht daran scheitert. Die Startmeldung nennt keine feste Höchstzahl mehr (sie stimmte bei Wiederholungsrunde und wartendem Lauf nicht). Weil Grindkeep vor dem letzten Abgleich 7 Sekunden ab der letzten Abfrage wartet (siehe unten), dauert ein Export bei offener Bank mindestens etwa 8 Sekunden (gemessen im Nachbau: 1 Fach 8 s bei 0,2 s, 9 s bei 0,5 s, 13 s bei 2,5 s und 20 s bei 6 s Antwortzeit; 8 volle Fächer 16 s, 21 s, 53 s und 109 s; direkt nach dem Öffnen der Bank etwa 15 Sekunden, weil der Export erst das Einlesen beim Öffnen abwartet; ebenso etwa 15 Sekunden kurz nach einer Einzahlung oder einer Bankprobe, weil der Export erst das laufende Nachlesen abwartet). Während des Einlesens, auch in der Wartezeit vor dem letzten Abgleich, nennt Grindkeep alle 3 Sekunden den Fortschritt mit der echten Fachnummer („Inhalt Fach 3 (3 von 8)“, in der Wiederholungsrunde „Wiederholung: Inhalt von Fach 2“, beim Nachlesen „Nachlesen: Log von Fach 1“, am Ende „letzter Abgleich, die Bank bitte noch offen lassen“; wartet der Export noch auf das Einlesen beim Öffnen, „warte auf das Einlesen beim Öffnen“, kurz nach einer Einzahlung oder Bankprobe zuerst „warte auf das laufende Einlesen“). Ein gekauftes Fach, das am Ende des Exports nicht einsehbar ist (etwa für einen Twink ohne Bankrecht, auch wenn es beim Start noch einsehbar war), steht mit einsehbar = 0 ohne Plätze im Code, und sein Log gilt nicht als frisch; sein Bestand bleibt der zuletzt gespeicherte (gab es nie einen, bleibt es leer), und der Hinweis nennt es („Fach 2 (nicht einsehbar)“) statt „frisch“. Das gilt auch, wenn gar kein Fach einsehbar ist; die Startmeldung sagt dann „(kein Fach einsehbar, nur das Geld-Log)“. (Bisher fiel der Bestand nicht einsehbarer Fächer weg, in einer Zwischenfassung von 1.5.0 ohne einsehbares Fach sogar der ganze Bestand.) Meldet das Spiel gar kein gekauftes Fach, etwa kurz nach dem Öffnen, fasst Grindkeep den gespeicherten Bestand nicht an und nennt „Fächer (das Spiel meldet noch keine)“. Kommt während des Exports ein Fach dazu (gekauft oder einsehbar geworden), nennt der Hinweis es („Fach 3 (während des Exports dazugekommen oder einsehbar geworden)“). Fehlt nur die Einsicht in Fächer (keine ausgebliebene Antwort, Bank nicht vorher geschlossen), lautet der Hinweis ruhig: „Hinweis: Nicht alle Fächer konnten eingesehen werden: Fach 2 (nicht einsehbar). Für sie enthält der Code keine Plätze und den zuletzt gespeicherten Bestand, falls es einen gab.“ Fächer ohne Einsicht behalten ihren alten Bestand; wurde daraus etwas in ein einsehbares Fach umgelagert, kann es doppelt erscheinen, bis jemand mit Einsicht in alle Fächer exportiert. Kommt etwas nicht an, entsteht der Code trotzdem, und Grindkeep sagt, welche Teile nicht frisch gelesen werden konnten.
- Wiederholungsrunde beim Webseiten-Export: Was beim ersten Durchgang nicht frisch beantwortet wurde, fragt Grindkeep am Ende einmal neu an (wieder nacheinander, mit denselben Regeln). Erst was danach noch fehlt, nennt der Hinweis. Eine einzelne verlorene Antwort kostet so nur dieses eine Fach eine Wiederholung (bis zur Prüfung von 1.5.0 machte sie alle folgenden Fächer nicht frisch: die erwartete Spätantwort schluckte die Antwort der nächsten Abfrage). „Frisch aus der geöffneten Gildenbank gelesen“ steht nur da, wenn jedes einsehbare Fach und die Logs nach dem Start dieses Exports beantwortet wurden und danach durch einen Abgleich gespeichert wurden (aus diesem Stand entstehen Bestand, Plätze und Vorgänge im Code). Abgleich heißt: Grindkeep liest Inhalt und Logs noch einmal aus dem Speicher des Spiels, ohne neue Abfrage – aber erst, wenn seit dem letzten Signal dieser Art 0,3 Sekunden Ruhe war UND seit der letzten Abfrage dieser Art 7 Sekunden vergangen sind – genau die Grenze, nach der eine Antwort als ausgeblieben gilt. Die Wartezeit zählt ab der letzten Abfrage einer Art, sie läuft also nicht je Fach hintereinander; der Abgleich des Inhalts läuft neben den Logs. (In einer Zwischenfassung hing die Wartezeit von der längsten bisher beobachteten Antwortzeit ab; war der Server beim Export langsamer als beim Öffnen und galt ein fremdes oder doppeltes Signal als Antwort, wurde zu früh gelesen.) Für den Inhalt einmal nach dem Inhalt aller Fächer (vor den Logs) und einmal am Ende, für die Logs am Ende; kommt dazwischen ein Signal, gilt der Abgleich nicht mehr, und es wird erneut abgeglichen. Das Signal nennt kein Fach; eine Einzahlung, ein Klick auf ein Fach oder den Log-Reiter im Spiel oder ein doppeltes Signal während einer Abfrage galt sonst als Antwort, und ein Fach mit alten Plätzen oder ein Log ohne die eigene Buchung konnte als frisch gelten (Funde der Nachprüfungen von 1.5.0, auch bei langsamem Server nach einer Wiederholung). Einen Fall kann Grindkeep nicht erkennen: Bleibt die Antwort des Servers auf eine Abfrage ganz aus und kommt genau in dieser Zeit eine Einzahlung, ein Klick auf ein Fach oder auf den Log-Reiter dazwischen, kann das Addon das nicht unterscheiden. Dann können alte Plätze oder ein Log ohne die neuesten Vorgänge als frisch gelten. Das Spiel nennt in seiner Meldung kein Fach. Ebenso offen: Kommt eine Antwort erst nach mehr als 7 Sekunden, hält Grindkeep sie für die Antwort auf die nächste Abfrage. Bleibt deren eigene Antwort dann aus, kann ein Fach mit alten Plätzen oder ein Log ohne die neuesten Vorgänge als frisch gelten. Gespeichert wird der Inhalt eines Fachs weiterhin gleich nach seiner Antwort, er gilt aber erst nach dem Abgleich als frisch; wird die Bank erst während der Logs geschlossen, bleiben die Fächer also frisch. Endet der Export vorher – Zeitlimit, Gildenbank während des Wartens geschlossen, Fehler –, liest Grindkeep bei offener Bank schon beantwortete Fächer noch aus dem Speicher des Spiels und speichert sie; was dann noch nicht frisch ist, nennt der Hinweis („Inhalt von Fach 2“), und dieses Fach steht ohne Plätze im Code (einsehbar = 0) statt mit alten Plätzen. Hat ein belegter Platz auch beim letzten Abgleich noch keine ItemID (Gegenstand im Spiel noch nicht geladen), gilt das Fach ebenso als nicht frisch, und der Hinweis nennt „Plätze von Fach 2 (ein Gegenstand war noch nicht geladen)“; der Bestand dieses Fachs bleibt dann der zuletzt gespeicherte (der Stapel fällt nicht weg). Ein Log gilt erst als frisch, wenn es nach seiner Antwort im Log-Abgleich noch einmal gelesen wurde; geht die Bank vorher zu (auch während eines Nachlesens nach einer Einzahlung), nennt der Hinweis das Log (in der ersten Fassung von 1.5.0 galten nach einem dieser Abbrüche alte Plätze als frisch).
- Wechsel des Zeitraums im Export-Fenster („Seit letztem Export“/„Alles“) innerhalb von 10 Sekunden nach einem frischen Einlesen liest nicht erneut ein, solange seitdem kein Signal zu Inhalt, Log oder Gold kam, sich der Kontostand nicht geändert hat und dieselben Fächer einsehbar sind (auch eine Ein- und Auszahlung, die sich aufheben, liest neu ein). Der Hinweis lautet dann „… (vor 5 Sekunden, seitdem keine Änderung)“, „(vor 1 Sekunde, …)“ oder „(gerade eben, …)“.
- Bei geschlossener Gildenbank nimmt der Export wie bisher den gespeicherten Stand und nennt dessen Alter („Stand von vor 12 Minuten – für aktuelle Daten die Gildenbank öffnen.“), jetzt das Alter des ältesten Inhalts, der im Code steht (seit der letzten Antwort des Servers für dieses Fach; auch Fächer ohne Plätze, deren Bestand im Code steht, zählen mit). Ein Fach, das der letzte Export bei offener Bank als nicht frisch gemeldet hat, bleibt dabei ohne Plätze (einsehbar = 0), bis es wieder frisch gelesen wurde, und der Hinweis nennt es („Ohne Plätze (beim letzten Export nicht frisch gelesen): Fach 2, Fach 3.“).
- Ein zweiter Export, gestartet während der Lauf eines am Gesamtlimit beendeten Exports noch läuft, wartet dessen Ende ab und fragt dann alles neu an (vorher meldete er fast alles als nicht frisch, ohne etwas zu lesen).
- Nachlesen nach Ein- und Auszahlungen ohne Rückkopplung: Bei offener Gildenbank liest Grindkeep nach jeder Gold- oder Item-Ein-/Auszahlung (1,5 Sekunden nach dem letzten Ereignis) den Inhalt der Fächer aus dem Speicher des Spiels – ohne neue Abfrage – und fragt nur die Logs der Fächer neu an, deren Inhalt sich geändert hat (beim Kontostand das Geld-Log). Eine Log-Abfrage ändert weder Inhalt noch Kontostand, deshalb kann ein Nachlesen nie ein weiteres auslösen, auch nicht bei langsamem Server oder doppelten Ereignissen. Den Kontostand liest Grindkeep bei offener Bank jede Sekunde aus dem Spiel, Goldbewegungen fallen also auch ohne das Ereignis GUILDBANK_UPDATE_MONEY auf. Eine Ein- oder Auszahlung während eines laufenden Einlesens wird vorgemerkt und danach genau einmal nachgeholt (in der ersten Fassung von 1.5.0 ging sie in diesem Fenster verloren).
- Antworten zuordnen: Die Ereignisse des Spiels nennen kein Fach. Grindkeep fragt deshalb streng nacheinander und wartet nach jeder Antwort 0,3 Sekunden Ruhe ab. Eine Antwort bis zum Ende des Nachfensters (7 Sekunden nach der Abfrage) gehört zu ihrer eigenen Abfrage; alles danach gehört zur nächsten – eine verlorene Antwort verschiebt die übrigen nicht. Am Ende jedes Einlesens liest es alle Fächer und Logs noch einmal aus dem Speicher des Spiels.
- Neu: `/gkeep bankprobe` (Fehlersuche, bei offener Gildenbank): fragt einmal alles an und zeigt in wenigen Zeilen, was nur im Spiel zu sehen ist – gekaufte Fächer und die Höchstzahl des Spiels, je Fach einsehbar ja/nein, je Abfrage wie viele Ereignisse nach wie vielen Zehntelsekunden kamen, ob GUILDBANK_UPDATE_MONEY gesehen wurde, Kontostand, die ersten fünf belegten Plätze von Fach 1 und ob das Spiel den Inhalt von Fach 1 behält, während andere Fächer abgefragt werden. Kommt in den 3 Sekunden einer Abfrage keine Antwort, wartet die Probe mit der nächsten, bis die Antwort kommt („spät nach … s“) oder 7 Sekunden vorbei sind („auch später keine Antwort“); eine fehlende Antwort verschiebt die übrigen Zeilen nicht. Läuft beim Aufruf gerade ein Einlesen (etwa das Nachlesen nach einer Einzahlung), meldet die Probe „Warte auf das laufende Einlesen …“ und startet danach von selbst (höchstens 30 Sekunden Warten, sonst eine klare Meldung) – vorher lehnte sie mit „Es läuft bereits ein Scan.“ ab.
- Fächer und Plätze im Webseiten-Code: neue Zeilenarten `F` (je gekauftem Fach: Nummer, Name, einsehbar, belegte Plätze) und `P` (je belegtem Platz: Fach, Platz 1–98, ItemID, Menge) für die Fächer-Ansicht der Webseite, für bis zu 8 Fächer (8 volle Fächer: 784 P-Zeilen, Code rund 27 000 Zeichen bei wenigen verschiedenen Gegenständen, über 55 000 bei 784 verschiedenen, dazu die Vorgänge). Ein Fach ist über seine Nummer bestimmt; ein im Spiel umbenanntes Fach bleibt dasselbe Fach mit neuem Namen. Den Fachnamen liest der Export bei offener Bank immer aktuell aus dem Spiel (ohne Abfrage beim Server), auch wenn der Inhalt von einem frischen Einlesen wenige Sekunden vorher stammt, und merkt ihn sich, damit auch ein späterer Export bei geschlossener Bank den neuen Namen nennt. Ein Fach, das nicht einsehbar ist oder in diesem Bankbesuch nicht vollständig gelesen wurde, steht mit „einsehbar = 0“ und ohne Plätze im Code – Grindkeep rät keine Plätze. Jeder Gegenstand aus einer P-Zeile steht auch im Bestand (S). Steuerzeichen in Texten werden zu Leerzeichen. Gespeicherte Daten aus 1.4.2 haben noch keine Plätze; bis zum nächsten Öffnen der Gildenbank enthält der Code dann gar keine F/P-Zeilen.
- Das Format bleibt Version 1: Alle bisherigen Zeilen sind unverändert (auch `E`), ältere Webseiten ignorieren die neuen Zeilen. Beschreibung in `docs/GKW1.md`, Beispiel in `docs/GKW1-beispiel-1.5.0.txt`.
- Tests mit nachgebauter WoW-API, steuerbarer Uhr und selbsttätigem „Server“ (verzögerte, doppelte und fehlende Antworten, Zwischenspeicher des Spiels): Einzahlung zu jedem Zeitpunkt (auch während des Einlesens beim Öffnen und während eines Exports, mit Zwischenspeicher), Abbruch des Exports durch Zeitlimit, geschlossene Bank und Fehler, verspätete und verlorene Antworten, Server ohne Antwort, langsamer Server (2,1 bis 6 Sekunden), Wiederholungsrunde, keine Abfragen ohne Einzahlung (gezählt über 300 Sekunden bei 1 bis 8 Fächern), 8 volle Fächer, Umbenennen, Diagnosebefehl auch während eines Einlesens; Beispiel-Exporte mit `tests/example.lua`.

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
