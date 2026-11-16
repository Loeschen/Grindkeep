--[[
    Beispiel-Exporte fuer die Webseite (seit 1.5.0), mit erfundenen Daten.

    Aufruf (aus dem Hauptordner des Addons):
        lua5.1 tests/example.lua
    Ist GK_EXAMPLE_DIR gesetzt, landen dort zwei Codes:
        export_neu.txt  - mit Faechern und Plaetzen (F/P-Zeilen, 1.5.0)
        export_alt.txt  - derselbe Stand nach altem Muster (ohne F/P), so wie
                          ihn gespeicherte Daten aus 1.4.2 ergeben
    Damit wird die Webseite gegengeprueft. Ausserdem prueft der Lauf das
    Beispiel docs/GKW1-beispiel-1.5.0.txt (Huelle, Pruefsumme, F/P-Regeln).
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
Stub.locale = "deDE"
Stub.Install("forever")
-- Erfundene Gilde und Namen wie im Beispiel in docs/GKW1.md
Stub.playerName = "Mara Funkenflug"
Stub.realm = "Nethergarde"
Stub.now = 1794787200 -- 15.11.2026
_G.GetGuildInfo = function() return "Vermächtnis der Allianz", "Offizier", 1, nil end
Stub.LoadAddon(".")
Stub.Fire("ADDON_LOADED", "Grindkeep")
Stub.Fire("PLAYER_LOGIN")
Stub.RunTimers()

local DB = GrindkeepDatabase
local Web = GrindkeepWebExport
local Comm = GrindkeepComm

local failures = 0
local function check(cond, msg)
    if not cond then
        failures = failures + 1
        io.stdout:write("FAIL [beispiel] " .. msg .. "\n")
    end
end

local function decode(code)
    local prefix, b64, chk = code:match("^(GKW1):([%w%+/=]+):(%x+)$")
    check(prefix ~= nil, "Huelle GKW1:<Base64>:<Adler-32>")
    if not prefix then return "" end
    local payload = Comm._Base64Decode(b64)
    check(Web.Adler32(payload) == chk, "Pruefsumme")
    return payload
end

local function lines(payload)
    local t = {}
    for l in (payload .. "\n"):gmatch("(.-)\n") do if l ~= "" then t[#t + 1] = l end end
    return t
end

-- F/P-Regeln aus docs/GKW1.md
local function checkLayout(label, payload)
    local tabs, perTab, seen, items, nF = {}, {}, {}, {}, 0
    for _, l in ipairs(lines(payload)) do
        local f = {}
        for v in (l .. "\t"):gmatch("(.-)\t") do f[#f + 1] = v end
        if f[1] == "I" then items[tonumber(f[2])] = true end
        if f[1] == "F" then
            nF = nF + 1
            check(tonumber(f[2]) == nF, label .. ": Fach-Nr. lueckenlos")
            tabs[nF] = { visible = f[4] == "1", used = tonumber(f[5]) }
            perTab[nF] = 0
        elseif f[1] == "P" then
            local tab, slot, item, n = tonumber(f[2]), tonumber(f[3]), tonumber(f[4]), tonumber(f[5])
            check(tabs[tab] and tabs[tab].visible, label .. ": P nur in sichtbaren Faechern")
            check(slot >= 1 and slot <= 98, label .. ": Platz 1..98")
            check(not seen[tab .. ":" .. slot], label .. ": Platz doppelt")
            check(item > 0 and n >= 1, label .. ": ItemID und Menge")
            check(items[item], label .. ": I-Zeile fuer " .. item)
            seen[tab .. ":" .. slot] = true
            perTab[tab] = (perTab[tab] or 0) + 1
        end
    end
    for t, info in pairs(tabs) do
        check(info.used == perTab[t], label .. ": belegt = Anzahl P in Fach " .. t)
    end
    return nF
end

-- ------------------------------------------------------------
-- Gildenbank mit drei gekauften Faechern, das dritte nicht einsehbar
-- ------------------------------------------------------------
Stub.bank.tabs = {
    { name = "Handwerk", viewable = true },
    { name = "Verbrauchbares", viewable = true },
    { name = "Offiziere", viewable = false },
}
Stub.bank.logs[1] = {
    { type = "deposit", name = "Krutolo Zitterhand", id = 2770, count = 20, hours = 5 },
    { type = "withdraw", name = "Brakk Felsbrecher", id = 2770, count = 5, hours = 2 },
    { type = "deposit", name = "Mara Funkenflug", id = 4306, count = 20, hours = 0 },
}
Stub.bank.logs[2] = {
    { type = "deposit", name = "Grumsch Eisenfaust", id = 13444, count = 15, hours = 3 },
}
Stub.bank.money = {
    { type = "withdraw", name = "Brakk Felsbrecher", amount = 2500, hours = 4 },
    { type = "repair", name = "Grumsch Eisenfaust", amount = 1234, hours = 2 },
    { type = "deposit", name = "Mara Funkenflug", amount = 10000, hours = 0 },
}
Stub.bank.slots[1] = {}
Stub.bank.slots[1][1] = { id = 2770, count = 20 }
Stub.bank.slots[1][2] = { id = 2770, count = 15 }
Stub.bank.slots[1][7] = { id = 2589, count = 20 }
Stub.bank.slots[1][8] = { id = 4306, count = 20 }
Stub.bank.slots[1][92] = { id = 12360, count = 3 }
Stub.bank.slots[1][98] = { id = 19019, count = 1 }
Stub.bank.slots[2] = {}
Stub.bank.slots[2][1] = { id = 13444, count = 10 }
Stub.bank.slots[2][15] = { id = 13444, count = 5 }
-- Weitere Qualitaeten fuer die Farben der Webseite: grau, blau, lila
Stub.items[3000] = { name = "Zerbrochener Fangzahn", quality = 0, type = "Plunder", class = 15, subclass = 0 }
Stub.items[7910] = { name = "Sternrubin", quality = 3, type = "Handwerkswaren", class = 7, subclass = 7 }
Stub.items[13926] = { name = "Goldene Perle", quality = 4, type = "Handwerkswaren", class = 7, subclass = 7 }
Stub.bank.slots[2][2] = { id = 3000, count = 7 }
Stub.bank.slots[2][43] = { id = 7910, count = 2 }
Stub.bank.slots[2][98] = { id = 13926, count = 1 }
Stub.bank.balance = 12345678

DB.SetMinimum(2770, 100, "Kupfererz")
DB.SetMinimum(13444, 40, "Großer Manatrank")
DB.AddCollectEntry({ itemID = 2770, itemName = "Kupfererz", target = 200, note = "für Fach 2" })
DB.AddCollectEntry({ itemName = "Gold für Fach 3", target = 1 })

-- Bank oeffnen, der "Server" beantwortet jede Abfrage, Bank schliessen
Stub.SetServer({ lat = 0.1 })
Stub.ResetQueries()
Stub.Fire("GUILDBANKFRAME_OPENED")
Stub.Advance(10)
Stub.Fire("GUILDBANKFRAME_CLOSED")

local codeNew = Web.BuildCode("alles")
local payloadNew = decode(codeNew)
check(checkLayout("export_neu", payloadNew) == 3, "export_neu: drei F-Zeilen")

-- Derselbe Stand nach altem Muster: gespeicherte Daten ohne Plaetze (1.4.2)
local inv = DB.GetGuildData().inventory
inv.tabCount, inv.tabNamesAll, inv.tabRead, inv.slots = nil, nil, nil, nil
local codeOld = Web.BuildCode("alles")
local payloadOld = decode(codeOld)
check(checkLayout("export_alt", payloadOld) == 0, "export_alt: keine F-Zeilen")

-- Bis auf F/P (und die I-Zeile fuer Gegenstaende nur aus P) gleich
local stripped = {}
for _, l in ipairs(lines(payloadNew)) do
    if not l:match("^[FP]\t") then stripped[#stripped + 1] = l end
end
check(table.concat(stripped, "\n") == payloadOld, "export_alt = export_neu ohne F/P")

-- Beispiel in docs/
local f = assert(io.open("docs/GKW1-beispiel-1.5.0.txt"))
local docCode = f:read("*a"):gsub("%s+", "")
f:close()
local docPayload = decode(docCode)
check(checkLayout("GKW1-beispiel-1.5.0", docPayload) > 0, "Doku-Beispiel hat F-Zeilen")

local dir = os.getenv("GK_EXAMPLE_DIR")
if dir and dir ~= "" then
    for name, code in pairs({ ["export_neu.txt"] = codeNew, ["export_alt.txt"] = codeOld }) do
        local out = assert(io.open(dir .. "/" .. name, "w"))
        out:write(code, "\n")
        out:close()
    end
    for name, payload in pairs({ ["export_neu.nutzlast.txt"] = payloadNew, ["export_alt.nutzlast.txt"] = payloadOld }) do
        local out = assert(io.open(dir .. "/" .. name, "w"))
        out:write(payload, "\n")
        out:close()
    end
    io.stdout:write("[beispiel] geschrieben nach " .. dir .. "\n")
end

io.stdout:write(("[beispiel] %s\n"):format(failures == 0 and "alles in Ordnung" or (failures .. " Fehler")))
os.exit(failures == 0 and 0 or 1)
