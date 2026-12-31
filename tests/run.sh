#!/bin/sh
# Alle Tests: Syntax (luac5.1 -p), statische Pruefungen, Laufzeit-Tests
# fuer WoW Forever und Retail, Beispiel-Exporte (tests/example.lua; mit
# GK_EXAMPLE_DIR=<Ordner> werden export_neu.txt und export_alt.txt geschrieben). Mit GRINDHUB_BOT=<Pfad zu grindhub-bot>
# zusaetzlich der Gegentest mit dem Parser der Webseite (gkw.py).
# Aufruf: sh tests/run.sh
set -e
cd "$(dirname "$0")/.."
for f in *.lua tests/*.lua; do
    luac5.1 -p "$f"
done
echo "[syntax] alle Dateien fehlerfrei"
lua5.1 tests/static.lua
lua5.1 tests/example.lua
lua5.1 tests/kasse.lua forever
lua5.1 tests/kasse.lua retail
lua5.1 tests/farm.lua forever
lua5.1 tests/farm.lua retail
TZ=Europe/Berlin lua5.1 tests/tag.lua forever
TZ=Europe/Berlin lua5.1 tests/tag.lua retail
# Zaehlung der Tage in anderen Zeitzonen, zweite Angabe = Reset in UTC (EU 4, USA und Ozeanien 15, Asien 23)
for zone in "Europe/Berlin 4" "Europe/London 4" "Atlantic/Canary 4" "Europe/Berlin 15" "Europe/London 15" \
    "America/Los_Angeles 15" "America/New_York 15" "America/Sao_Paulo 15" "Australia/Sydney 15" "Asia/Seoul 23" "UTC 4"; do
    TZ="${zone% *}" lua5.1 tests/tag.lua zone "${zone#* }"
done
lua5.1 tests/verkauf.lua forever
lua5.1 tests/verkauf.lua retail
lua5.1 tests/auktion.lua forever
lua5.1 tests/auktion.lua retail
lua5.1 tests/geld.lua forever
lua5.1 tests/geld.lua retail
lua5.1 tests/week.lua forever
lua5.1 tests/week.lua retail
lua5.1 tests/crates.lua forever
lua5.1 tests/crates.lua retail
lua5.1 tests/design.lua forever
lua5.1 tests/design.lua retail
lua5.1 tests/stats.lua forever
lua5.1 tests/stats.lua retail
lua5.1 tests/pvp.lua forever
lua5.1 tests/pvp.lua retail
lua5.1 tests/berufe.lua forever
lua5.1 tests/berufe.lua retail
lua5.1 tests/texte.lua forever einfach
lua5.1 tests/texte.lua forever nummeriert
lua5.1 tests/texte.lua forever vertauscht
lua5.1 tests/texte.lua retail einfach
lua5.1 tests/texte.lua retail nummeriert
lua5.1 tests/texte.lua retail vertauscht
lua5.1 tests/gemerkt.lua forever
lua5.1 tests/gemerkt.lua retail
lua5.1 tests/ansicht.lua
if [ -n "$GRINDHUB_BOT" ]; then
    codes=$(mktemp)
    GK_CODES_OUT="$codes" lua5.1 tests/run.lua forever
    GK_CODES_OUT="$codes" lua5.1 tests/run.lua retail
    python3 tests/check_gkw.py "$GRINDHUB_BOT" "$codes"
    rm -f "$codes"
else
    lua5.1 tests/run.lua forever
    lua5.1 tests/run.lua retail
    echo "[gkw.py] uebersprungen (GRINDHUB_BOT nicht gesetzt)"
fi
