# Grindkeep → Webseite: Austauschformat GKW1

Stand: Grindkeep 1.7.0 (Beta), 08.12.2026 (Format unverändert). Davor 1.6.0 und 1.5.1, 16.11.2026 (Format unverändert; F/P-Zeilen fehlen auch, wenn zwischendurch eine ältere Grindkeep-Version die Bank gelesen hat). Davor 1.5.0, 16.11.2026 (Ergänzung: Zeilen F und P für Fächer und Plätze, bis zu 8 Fächer, Fach-Nummer als Kennung). Davor 1.4.2, 08.10.2026 (Klasse und Unterklasse in der I-Zeile). Ursprünglich Grindkeep 1.4.0, 30.09.2026. Erzeugt im Spiel mit `/gkeep webseite` (Standard: seit dem letzten Export mit 7 Tagen Überlappung), `/gkeep webseite alles` oder `/gkeep webseite <Tage>`. Quelle: `WebExport.lua` im Addon.

## Hülle

```
GKW1:<Base64 der Nutzlast>:<Adler-32 der Nutzlast als 8 Hex-Zeichen, klein>
```

- Base64 nach Standard-Alphabet (`A-Z a-z 0-9 + /`, Auffüllung mit `=`).
- Adler-32 über die rohen Bytes der Nutzlast (UTF-8). Stimmt die Prüfsumme nicht: Code unvollständig kopiert → ablehnen mit verständlicher Meldung.
- Beim Einfügen können Leerzeichen/Zeilenumbrüche entstehen: vor dem Zerlegen alle Whitespaces entfernen.

## Nutzlast

UTF-8-Text, Zeilen mit `\n`, Felder mit Tabulator. Erstes Feld = Zeilenart. Fehlende Zahlen stehen als `0`, fehlende Texte leer. Texte enthalten nie Tabulator, Zeilenumbruch oder andere Steuerzeichen (alle Zeichen < 0x20 und 0x7F werden zu Leerzeichen) und keine WoW-Steuerzeichen.

| Art | Felder (nach der Art) |
|---|---|
| `H` | Formatversion (`1`), Gildenname, Realm (normalisiert, ohne Leerzeichen), Exporteur (Charaktername), Exportzeit (Unix), Addon-Version, „seit“ (Unix, 0 = alles), Bankguthaben in Kupfer (leer = unbekannt), Zeitpunkt des Guthabens (Unix, 0 = unbekannt), Interface-Nummer des Clients (z. B. 120100 = Retail 12.1, 16001 = WoW Forever) |
| `T` | Zeit (Unix), Spieler (roh aus dem Bank-Log, in Forever evtl. „Vorname Nachname“), Art (`item`/`gold`), Aktion (`deposit`, `withdraw`, `move`, `repair`, …), Fach-Nr. (0 bei Gold), Fachname, ItemID (0 bei Gold), Menge, Kupfer (bei Gold), Itemname |
| `S` | ItemID, Itemname, Gesamt, davon Gildenbank, davon Lager-Twinks, Mindestbestand (0 = keiner) |
| `C` | Eintrag-ID (je Gilde im Addon), ItemID (0 = freier Text, z. B. „Gold für Fach 3“), Name/Text, Ziel, Vorhanden, Erledigt (`0`/`1`), Notiz |
| `I` | ItemID, Qualität (`0`–`7`: grau, weiß, grün, blau, lila, orange, Artefakt, Erbstück), **optional** classID, subclassID. **Seit Grindkeep 1.4.1**, eine Zeile je Gegenstand aus T/S/C, nur wenn die Qualität bekannt ist. classID und subclassID **seit 1.4.2** (siehe unten). Codes aus 1.4.0 (ohne I-Zeilen) und 1.4.1 (I-Zeilen mit zwei Feldern) bleiben gültig. Zählt **nicht** in `E`. |
| `F` | Fach-Nr., Fachname, sichtbar (`0`/`1`), belegt. **Seit Grindkeep 1.5.0**, eine Zeile je gekauftem Gildenbankfach (siehe unten). Zählt **nicht** in `E`. |
| `P` | Fach-Nr., Platz (1–98), ItemID, Menge. **Seit Grindkeep 1.5.0**, eine Zeile je belegtem Platz eines Fachs mit sichtbar = 1 (siehe unten). Zählt **nicht** in `E`. |
| `E` | Anzahl T, Anzahl S, Anzahl C (Kontrolle: muss zu den gelesenen Zeilen passen) |

Reihenfolge in der Nutzlast: H, T…, S…, C…, I…, F…, P…, E (E bleibt die letzte Zeile).

### Klasse und Unterklasse in der I-Zeile (seit 1.4.2)

```
I	<ItemID>	<Qualität>	<classID>	<subclassID>
```

- Quelle: `C_Item.GetItemInfoInstant(itemID)`, Rückgabewerte 6 und 7. Das braucht keine Serverabfrage.
- Beide Felder stehen zusammen oder gar nicht. Kennt der Client den Gegenstand nicht, endet die Zeile wie in 1.4.1 nach der Qualität. Die Webseite soll dann auf ihre eigene Zuordnung zurückfallen.
- `0` ist ein echter Wert (classID 0 = Verbrauchbares). Ein fehlendes Feld heißt „unbekannt“, nicht `0`.
- Die Zahlen sind die Blizzard-Kennungen (`Enum.ItemClass`, je Klasse eigene Unterklassen). Beispiele: `7 7` = Handwerkswaren › Metall & Stein, `7 5` = Handwerkswaren › Stoff, `2 7` = Waffe › Einhandschwert, `0 1` = Verbrauchbares › Trank.
- Eine I-Zeile entsteht weiterhin nur, wenn die Qualität bekannt ist. Ein leeres Qualitätsfeld würde als `0` (grau) gelesen.
- Ältere Leser, die nur zwei Felder lesen, übersehen die Zusatzfelder einfach. Die Formatversion bleibt `1`.

### Fächer und Plätze: Zeilen F und P (seit 1.5.0)

Die Formatversion bleibt `1`. Es kommen zwei neue Zeilenarten dazu; ältere Leser ignorieren unbekannte Zeilenarten. Alle bisherigen Zeilen (H, T, S, C, I, E) bleiben Feld für Feld unverändert (auch E: weiter genau Anzahl T, Anzahl S, Anzahl C).

Ohne F- und P-Zeilen kommt der Code, wenn die gespeicherten Daten noch keine Plätze haben (aus 1.4.2) und seit 1.5.1 auch, wenn zwischendurch eine andere Grindkeep-Version (1.4.x oder 1.5.0) die Bank gelesen hat und die gespeicherten Plätze nicht mehr zum Bestand passen (passen sie weiter, bleiben sie). Beides gilt bis zum nächsten Öffnen der Gildenbank mit 1.5.1 oder neuer.

**Zeile F – ein gekauftes Gildenbankfach**

```
F	<Fach-Nr>	<Fachname>	<sichtbar>	<belegt>
```

- Fach-Nr.: 1 … Anzahl gekaufter Fächer (`GetNumGuildBankTabs`), lückenlos, eine Zeile je gekauftem Fach. Höchstens 8 (so viele erlaubt das Spiel laut Betreiber höchstens). Die Fach-Nummer ist die Kennung des Fachs: Fächer können im Spiel umbenannt werden; Zuordnung immer über die Nummer, gezeigt wird der Name aus dem neuesten Export (Entscheidung des Betreibers, 16.11.).
- Fachname: wie im Spiel (bereinigt wie alle Texte), darf leer sein.
- sichtbar: `1` = der Exporteur darf das Fach ansehen und es wurde vollständig gelesen; `0` = nicht einsehbar oder nicht gelesen (dann gibt es für dieses Fach keine P-Zeilen und die Webseite zeigt statt leerer Plätze den Satz „Dieses Fach konnte beim Export nicht eingesehen werden.“).
- belegt: Anzahl belegter Plätze in diesem Fach = Anzahl der P-Zeilen dieses Fachs (Kontrolle; bei sichtbar = 0 steht 0).

**Zeile P – ein belegter Platz**

```
P	<Fach-Nr>	<Platz>	<ItemID>	<Menge>
```

- Platz: 1 … 98, die Platznummer des Spiels (`GetGuildBankItemInfo(tab, slot)`).
- Nur belegte Plätze, nur in Fächern mit sichtbar = 1. ItemID > 0, Menge ≥ 1.
- Lage im Raster (14 Spalten × 7 Zeilen, wie im Spiel spaltenweise von oben nach unten): Spalte = (Platz − 1) div 7 (0 … 13), Zeile = (Platz − 1) mod 7 (0 … 6). Platz 1 = oben links, Platz 7 = unten links, Platz 8 = oben in der zweiten Spalte, Platz 92 = oben rechts, Platz 98 = unten rechts. Die Webseite zeichnet 7 Doppelspalten (Spalten 0+1, 2+3, …) mit kleinem Abstand dazwischen.
- Qualität und Klasse je Gegenstand kommen wie bisher über die I-Zeile (auch für Gegenstände, die nur in P vorkommen, eine I-Zeile schreiben).

**Reihenfolge in der Nutzlast:** H, T…, S…, C…, I…, F…, P…, E (E bleibt die letzte Zeile).

**Regeln für die Webseite**

- Export ohne F-Zeilen (bis Grindkeep 1.4.2): weiter voll lesbar; es gibt dann keine Platzdaten → Hinweis „Für die Fächer-Ansicht bitte mit Grindkeep neu exportieren“ und Liste.
- F ohne passende P-Anzahl (belegt ≠ gelesene P-Zeilen des Fachs), Platz außerhalb 1 … 98, doppelter Platz, Fach-Nr. ohne F-Zeile: Import nicht abbrechen, aber die Platzdaten dieses Imports verwerfen und in der Vorschau klar melden („Platzdaten unvollständig – nach dem Übernehmen gibt es keine Fächer-Ansicht, bis ein vollständiger Export kommt“). Entscheidung 16.11.: Fehlerhafte Platzdaten werden behandelt wie ein Export ohne Platzdaten – es bleibt kein älterer Fächer-Stand neben einer neueren Liste stehen.
- Platzdaten sind eine Momentaufnahme wie der Bestand: bei jedem übernommenen Import mit Platzdaten komplett ersetzen.
- Das Bankguthaben kommt wie bisher aus der H-Zeile.

**Zusicherung des Addons (16.11.)**

- Jeder Gegenstand, der in einer P-Zeile vorkommt, steht auch in einer S-Zeile (Bestand) – die Webseite nimmt Name und Symbol von dort.
- Texte (Fachname) enthalten keine Steuerzeichen (alle Zeichen < 0x20 und 0x7F werden durch Leerzeichen ersetzt).

**Wann Grindkeep F/P schreibt**

- Grundlage ist der zuletzt gespeicherte Inhalt der Fächer: beim Öffnen der Bank und vor dem Webseiten-Export bei offener Bank vom Server neu angefordert, nach Ein- und Auszahlungen aus dem Speicher des Clients nachgelesen. Bei geschlossener Bank ist das der Stand des letzten Einlesens – derselbe, aus dem auch die S-Zeilen stammen.
- Ein Fach gilt nur als sichtbar = 1, wenn der Server seinen Inhalt in diesem Bankbesuch geliefert hat und jeder belegte Platz eine ItemID lieferte. Sonst sichtbar = 0 ohne P-Zeilen (keine geratenen Plätze).
- Beim Export mit frischem Einlesen (Bank offen) gilt zusätzlich: Ein Fach hat nur sichtbar = 1, wenn sein Inhalt nach dem Start dieses Exports beantwortet und danach durch einen Abgleich gespeichert wurde (Lesen aus dem Speicher des Clients, frühestens 7 Sekunden nach der letzten Abfrage dieser Art und nach 0,3 Sekunden Ruhe ohne weiteres Ereignis dieser Art; eine Abfrage ohne Antwort wird am Ende einmal wiederholt). Ebenso gelten die Logs (T-Zeilen) erst nach einem solchen Abgleich der Logs als frisch. Ist der Inhalt eines Fachs danach nicht frisch (keine Antwort, Bank vor dem Abgleich geschlossen, Fehler) oder hat ein belegter Platz auch beim letzten Abgleich keine ItemID, steht es mit sichtbar = 0 ohne P-Zeilen im Code (keine alten Plätze), und der Hinweis im Spiel nennt es. Ein so gemeldetes Fach bleibt auch bei späteren Exporten mit geschlossener Bank sichtbar = 0, bis es wieder frisch gelesen wurde. Ein gekauftes Fach, das am Ende des Exports nicht einsehbar ist (auch wenn es beim Start einsehbar war), steht mit sichtbar = 0 im Code; sein Bestand in den S-Zeilen bleibt der zuletzt gespeicherte. Wurde daraus etwas in ein einsehbares Fach umgelagert, kann es doppelt erscheinen, bis jemand mit Einsicht in alle Fächer exportiert.
- Der Fachname in F kommt bei offener Bank immer aktuell aus dem Spiel (GetGuildBankTabInfo, keine Server-Abfrage), auch wenn der Inhalt von einem frischen Einlesen kurz vorher stammt; Grindkeep merkt ihn sich, ein späterer Export bei geschlossener Bank nennt also ebenfalls den neuen Namen.
- Stammen die gespeicherten Daten noch aus 1.4.2 ohne Plätze (oder ist kein Fach gekauft), schreibt Grindkeep gar keine F/P-Zeilen. Wurde kein Fach vollständig gelesen (auch: kein Fach einsehbar), steht trotzdem je gekauftem Fach eine F-Zeile mit sichtbar = 0 im Code.
- Die T-Zeilen nennen das Fach ebenfalls über die Nummer; ihr Feld Fachname ist der Name zur Zeit des Vorgangs (bei neu gelesenen Vorgängen der aktuelle Name des Fachs; gespeicherte ältere Vorgänge behalten ihren Namen, der Doppelt-Schutz hängt nur an der Nummer). Nach einer Umbenennung haben ältere T-Zeilen also noch den alten Namen – angezeigt werden soll der Name aus der neuesten F-Zeile derselben Nummer.

Beispiel (Nutzlast-Ausschnitt):

```
I	4306	1	7	5
F	1	Fach 1	1	3
P	1	1	12345	1
P	1	2	12346	1
P	1	92	4306	20
E	0	1	0
```

Unbekannte Zeilenarten ignorieren (spätere Versionen dürfen Arten ergänzen). Die Formatversion bleibt `1` (die I-Zeile ist eine Ergänzung). Andere Formatversion als `1`: ablehnen mit Hinweis „Grindkeep bzw. Webseite aktualisieren“.

## Wichtige Eigenheiten

- **Zeiten sind Näherungen.** WoW liefert im Bank-Log nur „vor X Jahren/Monaten/Tagen/Stunden“. Derselbe Vorgang kann in zwei Exporten um bis zu ~1,5 Std. (jung) bzw. ~10 % seines Alters (älter als 28 Tage, mindestens 3 Tage) abweichen. Grindkeep selbst gleicht so ab: `Toleranz = 5400 s`, ab einem Alter von 28 Tagen `max(3 Tage, 10 % des Alters)`.
- **Doppelt-Schutz:** Inhaltsschlüssel ohne Zeit = (Art, Aktion mit `withdrawal`→`withdraw`, Spielerschlüssel, ItemID bzw. Kupfer, Menge, Fach-Nr.; nie der Fachname). Ein neuer Vorgang gilt als bekannt, wenn ein gespeicherter mit gleichem Schlüssel innerhalb der Toleranz liegt; jeder gespeicherte wird höchstens einmal zugeordnet (dem zeitlich nächsten). Mehrere gleiche Vorgänge in derselben Stunde bleiben so einzeln.
- **Spielerschlüssel (seit Grindkeep 1.4.2):** der volle Name mit Nachname und Bindestrich, wie im Bank-Log (z. B. „Anna Meier-Schulz“; Leerzeichen nur vereinheitlicht), und nur bei einem fremden Realm `-Realm` dahinter. Leer/`?`/`Unbekannt` = kein Spieler. Die T-Zeilen enthielten auch in 1.4.1 schon den vollen Namen aus dem Bank-Log. Bis 1.4.1 war nur der interne Schlüssel im Addon (Twink-Zuordnungen, Spielerübersicht) der Vorname, bei einem Bindestrich-Nachnamen „Vorname-Teil nach dem Bindestrich“ (z. B. „Anna-Schulz“) – im Addon fielen dadurch z. B. „Anna Meier-Schulz“ und „Anna Krause“ zusammen, im Code nicht.
- **Überlappung ist Absicht:** Der Standard-Export enthält die letzten 7 Tage vor dem letzten Export erneut. Der Doppelt-Schutz muss das abfangen.
- **Bestand und Sammelliste sind Momentaufnahmen:** bei jedem Import komplett ersetzen (mit „Stand: <Exportzeit>, von <Exporteur>“).
- Geister-Einträge (ohne Spieler und ohne echte Item-ID/Menge, Zeit vor 2000) filtert Grindkeep schon heraus; die Webseite verwirft sie trotzdem defensiv.

## Beispiel

`GKW1-beispiel.txt` (daneben) dekodiert zu:

```
H	1	Beispielgilde	Beispielrealm	Testhans	1790720000	1.4.0	0	22000000	0	120100
T	1790000000	Testhans	item	deposit	1	Fach 1	13888	200	0	Schwarzer Barrakuda
T	1790000100	Krunolf Wackelzahn	gold	withdraw	0		0	0	150000
S	13888	Schwarzer Barrakuda	200	200	0	0
C	1	2770	Kupfererz	200	120	0	für Fach 2
C	2	0	Gold für Fach 3	1	0	0
E	2	1	2
```

Prüfsumme des Beispiels: `72cc5880`.

Das Beispiel stammt aus 1.4.0 und hat deshalb keine I-Zeilen. Ab 1.4.2 sehen I-Zeilen so aus (vor der `E`-Zeile, nicht mitgezählt):

```
I	2770	1	7	7
I	19019	5	2	7
I	99998	3
```

Die letzte Zeile zeigt einen Gegenstand, den der Client nicht kannte: Qualität aus dem Link, ohne Klasse.

Vollständiges Beispiel ab 1.5.0 mit Fächern und Plätzen: `GKW1-beispiel-1.5.0.txt` (daneben) dekodiert zu:

```
H	1	Beispielgilde	Beispielrealm	Mara Funkenflug	1794787200	1.5.0	0	12345678	1794787200	16001
T	1794787200	Mara Funkenflug	item	deposit	1	Handwerk	4306	20	0	Seidenstoff
T	1794787200	Mara Funkenflug	gold	deposit	0		0	0	10000	
S	2770	Kupfererz	35	35	0	100
S	4306	Seidenstoff	20	20	0	0
S	12360	Arkanitbarren	3	3	0	0
I	2770	1	7	7
I	4306	1	7	5
I	12360	2	7	7
F	1	Handwerk	1	4
F	2	Offiziere	0	0
P	1	1	2770	20
P	1	2	2770	15
P	1	8	4306	20
P	1	92	12360	3
E	2	3	0
```

Prüfsumme des Beispiels: `cb196b5d`. Fach 2 ist für den Exporteur nicht einsehbar: sichtbar = 0, belegt = 0, keine P-Zeilen.

## Referenz-Dekoder (Python)

```python
import base64, re

def adler32_hex(data: bytes) -> str:
    a, b = 1, 0
    for byte in data:
        a = (a + byte) % 65521
        b = (b + a) % 65521
    return f"{b * 65536 + a:08x}"

def decode_gkw(code: str) -> list[list[str]]:
    code = re.sub(r"\s+", "", code)
    prefix, b64, chk = code.split(":")
    if prefix != "GKW1":
        raise ValueError("Kein Grindkeep-Code (GKW1)")
    payload = base64.b64decode(b64)
    if adler32_hex(payload) != chk.lower():
        raise ValueError("Code unvollständig kopiert (Prüfsumme passt nicht)")
    return [line.split("\t") for line in payload.decode("utf-8").split("\n")]
```
