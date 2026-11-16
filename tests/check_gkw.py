"""Gegentest: Grindkeep-Webseiten-Codes mit dem Parser der Webseite lesen.

Aufruf:  python3 tests/check_gkw.py <Pfad zu grindhub-bot> <Datei mit Codes>
Die Datei schreibt tests/run.lua, wenn GK_CODES_OUT gesetzt ist (eine Zeile je
Code: Profil<TAB>Art<TAB>Code). Zusaetzlich wird das offizielle 1.4.0-Beispiel
docs/grindkeep/GKW1-beispiel.txt aus grindhub-bot gelesen (Abwaertskompatibilitaet)
und das 1.5.0-Beispiel docs/GKW1-beispiel-1.5.0.txt aus dem Addon.
Seit 1.5.0 prueft es ausserdem die Zeilen F und P (Faecher und Plaetze) nach
den Regeln aus docs/GKW1.md - unabhaengig davon, ob gkw.py sie schon liest.
sh tests/run.sh ruft das automatisch auf, wenn GRINDHUB_BOT gesetzt ist.
"""

import base64
import pathlib
import re
import sys

bot = pathlib.Path(sys.argv[1]).resolve()
sys.path.insert(0, str(bot))
from grindhub.services import gkw  # noqa: E402

failures = 0


def check(cond, msg):
    global failures
    if not cond:
        failures += 1
        print(f"FAIL [gkw.py] {msg}")


EXPECTED = {2770: (7, 7), 19019: (2, 7), 2589: (7, 5), 13444: (0, 1)}
ADDON_VERSION = "1.5.1"


def rows_of(code: str) -> list[list[str]]:
    """Nutzlast selbst dekodieren (Huelle wie in docs/GKW1.md)."""
    prefix, b64, _chk = re.sub(r"\s+", "", code).split(":")
    assert prefix == "GKW1"
    payload = base64.b64decode(b64).decode("utf-8")
    return [line.split("\t") for line in payload.split("\n") if line]


def check_layout(label: str, rows: list[list[str]], require: bool) -> int:
    """F/P-Regeln (seit 1.5.0). Rueckgabe: Anzahl F-Zeilen."""
    kinds = [r[0] for r in rows]
    order = {"H": 0, "T": 1, "S": 2, "C": 3, "I": 4, "F": 5, "P": 6, "E": 7}
    seq = [order[k] for k in kinds if k in order]
    check(seq == sorted(seq), f"{label}: Reihenfolge H,T,S,C,I,F,P,E")
    check(kinds[-1] == "E", f"{label}: E ist die letzte Zeile")
    e = rows[-1]
    check(len(e) == 4 and [int(x) for x in e[1:]] == [kinds.count("T"), kinds.count("S"), kinds.count("C")],
          f"{label}: E zaehlt genau T, S, C: {e}")
    tabs = [r for r in rows if r[0] == "F"]
    slots = [r for r in rows if r[0] == "P"]
    if require:
        check(len(tabs) > 0, f"{label}: F-Zeilen erwartet")
    if not tabs:
        check(not slots, f"{label}: P ohne F")
        return 0
    nums = [int(r[1]) for r in tabs]
    check(nums == list(range(1, len(tabs) + 1)), f"{label}: Fach-Nr. lueckenlos ab 1: {nums}")
    visible = {}
    for r in tabs:
        check(len(r) == 5 and r[3] in ("0", "1"), f"{label}: F-Zeile {r}")
        visible[int(r[1])] = (r[3] == "1", int(r[4]))
    seen = set()
    count = {t: 0 for t in visible}
    quality = {int(r[1]) for r in rows if r[0] == "I"}
    for r in slots:
        check(len(r) == 5, f"{label}: P-Zeile {r}")
        tab, slot, item, n = (int(x) for x in r[1:5])
        check(tab in visible, f"{label}: P fuer Fach ohne F-Zeile: {r}")
        check(visible.get(tab, (False, 0))[0], f"{label}: P in Fach mit sichtbar=0: {r}")
        check(1 <= slot <= 98, f"{label}: Platz ausserhalb 1..98: {r}")
        check((tab, slot) not in seen, f"{label}: doppelter Platz {r}")
        check(item > 0 and n >= 1, f"{label}: ItemID/Menge {r}")
        check(item in quality, f"{label}: I-Zeile fuer {item} fehlt")
        seen.add((tab, slot))
        count[tab] = count.get(tab, 0) + 1
    for tab, (vis, used) in visible.items():
        check(used == count[tab], f"{label}: Fach {tab} belegt={used}, P-Zeilen={count[tab]}")
        if not vis:
            check(used == 0, f"{label}: Fach {tab} sichtbar=0 mit belegt={used}")
    return len(tabs)


for line in pathlib.Path(sys.argv[2]).read_text(encoding="utf-8").splitlines():
    profile, kind, code = line.split("\t")
    try:
        export = gkw.parse(code)
    except gkw.GkwError as e:
        check(False, f"{profile}/{kind}: abgelehnt: {e}")
        continue
    label = f"{profile}/{kind}"
    check(export.header.addon_version == ADDON_VERSION, f"{label}: Addon-Version {export.header.addon_version}")
    check(export.qualities.get(19019) == 5, f"{label}: Qualitaet 19019 = {export.qualities.get(19019)}")
    check(99999 not in export.qualities, f"{label}: unbekannter Gegenstand ohne Qualitaet")
    if kind in ("klassen", "faecher"):
        for item_id, cls in EXPECTED.items():
            check(export.classes.get(item_id) == cls, f"{label}: Klasse {item_id} = {export.classes.get(item_id)}")
    else:
        check(export.classes == {}, f"{label}: ohne Klassen erwartet, bekommen {export.classes}")
    n_tabs = check_layout(label, rows_of(code), require=(kind == "faecher"))
    print(f"[gkw.py] {label}: {len(export.transactions)} T, {len(export.stock)} S, {len(export.collect)} C, "
          f"{len(export.qualities)} Qualitaeten, {len(export.classes)} Klassen, {n_tabs} Faecher (eigene F/P-Pruefung)")

# Alter Code aus 1.4.0 (ohne I-Zeilen) muss weiter gelten
old = gkw.parse((bot / "docs/grindkeep/GKW1-beispiel.txt").read_text(encoding="utf-8"))
check(old.header.addon_version == "1.4.0" and not old.qualities and not old.classes, "1.4.0-Beispiel")
print(f"[gkw.py] 1.4.0-Beispiel: {len(old.transactions)} T, {len(old.stock)} S, {len(old.collect)} C")

# Beispiel aus 1.5.0 (mit F/P): die Webseite muss es annehmen, F/P nach den Regeln
addon = pathlib.Path(__file__).resolve().parent.parent
new_code = (addon / "docs/GKW1-beispiel-1.5.0.txt").read_text(encoding="utf-8")
try:
    new = gkw.parse(new_code)
    check(new.header.addon_version == "1.5.0", "1.5.0-Beispiel: Version")
    print(f"[gkw.py] 1.5.0-Beispiel: {len(new.transactions)} T, {len(new.stock)} S, {len(new.collect)} C, "
          f"{check_layout('1.5.0-Beispiel', rows_of(new_code), require=True)} Faecher")
except gkw.GkwError as e:
    check(False, f"1.5.0-Beispiel abgelehnt: {e}")

# Spielerschluessel: Webseite (player_key) und Addon (Names.Key, siehe
# tests/run.lua) muessen dieselben Schluessel bilden. Eigener Realm "Testrealm".
SAME_KEYS = {
    "Bobcation Immolation": "Bobcation Immolation",
    "Bobcation Immolation-Testrealm": "Bobcation Immolation",
    "Anna Meier-Schulz": "Anna Meier-Schulz",
    "Anna Meier-Schulz-Testrealm": "Anna Meier-Schulz",
    "Anna Krause": "Anna Krause",
    "  Anna   Krause ": "Anna Krause",
    "Krutolo Zitterhand-Fremdrealm": "Krutolo Zitterhand-Fremdrealm",
    "?": "",
}
for raw, expected in SAME_KEYS.items():
    got = gkw.player_key(raw, "Testrealm")
    check(got == expected, f"player_key({raw!r}) = {got!r}, Addon erwartet {expected!r}")
check(gkw.player_key("Anna Meier-Schulz", "Testrealm") != gkw.player_key("Anna Krause", "Testrealm"),
      "Anna Meier-Schulz und Anna Krause getrennt")
print(f"[gkw.py] Spielerschluessel: {len(SAME_KEYS)} Faelle gegen das Addon geprueft")

print(f"[gkw.py] {'alles in Ordnung' if failures == 0 else str(failures) + ' Fehler'}")
sys.exit(1 if failures else 0)
