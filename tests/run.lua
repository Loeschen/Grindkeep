--[[
    Laufzeit-Tests mit nachgebauter WoW-API.

    Aufruf (aus dem Hauptordner des Addons):
        lua5.1 tests/run.lua forever
        lua5.1 tests/run.lua retail
    oder alles zusammen: sh tests/run.sh

    Jedes Profil laeuft in einem eigenen Prozess, weil das Addon mit
    globalen Tabellen arbeitet. Ist GK_CODES_OUT gesetzt, schreibt der Lauf
    die erzeugten Webseiten-Codes in diese Datei (fuer tests/check_gkw.py,
    den Gegentest mit dem Parser der Webseite).
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
local profile = arg[1] or "forever"
local forever = profile == "forever"

-- Forever auf Deutsch, Retail auf Englisch: so laufen beide Sprachen durch
Stub.locale = forever and "deDE" or "enUS"
Stub.Install(profile)
Stub.LoadAddon(".")
Stub.Fire("ADDON_LOADED", "Grindkeep")
Stub.Fire("PLAYER_LOGIN")
Stub.RunTimers()

local DB = GrindkeepDatabase
local Comm = GrindkeepComm
local Web = GrindkeepWebExport

-- ------------------------------------------------------------
-- Mini-Testrahmen
-- ------------------------------------------------------------
local passed, failed = 0, 0
local out = io.stdout

local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        out:write(("FAIL [%s] %s\n    %s\n"):format(profile, name, tostring(err)))
    end
end

local function eq(actual, expected, what)
    if actual ~= expected then
        error(("%s: erwartet %s, bekommen %s"):format(what or "Wert", tostring(expected), tostring(actual)), 2)
    end
end

local function truthy(v, what) if not v then error((what or "Bedingung") .. " nicht erfuellt", 2) end end

local function split(s, sep)
    local t = {}
    for f in (s .. sep):gmatch("(.-)" .. sep) do t[#t + 1] = f end
    return t
end

-- Nutzlast in Zeilen und Felder zerlegen
local function rowsOf(payload)
    local rows = {}
    for _, line in ipairs(split(payload, "\n")) do
        if line ~= "" then rows[#rows + 1] = split(line, "\t") end
    end
    return rows
end

-- Webseiten-Code wie die Webseite pruefen und dekodieren
local function decodeCode(code)
    local prefix, b64, chk = code:match("^(GKW1):([%w%+/=]+):(%x+)$")
    truthy(prefix, "Huelle GKW1:<Base64>:<Adler-32>")
    local payload = Comm._Base64Decode(b64)
    eq(Web.Adler32(payload), chk, "Pruefsumme")
    return payload
end

-- ------------------------------------------------------------
-- Testdaten: Gildenbank mit Log und Inhalt
-- ------------------------------------------------------------
Stub.bank.logs[1] = {
    { type = "deposit", name = "Krutolo Zitterhand", id = 2770, count = 20, hours = 2 },
    { type = "withdraw", name = "Anna Meier-Schulz", id = 2770, count = 5, hours = 1 },
    { type = "withdraw", name = "Anna Krause", id = 2770, count = 2, hours = 1 },
}
Stub.bank.logs[2] = {
    { type = "deposit", name = Stub.playerName, id = 2589, count = 40, hours = 3 },
}
Stub.bank.money = {
    { type = "deposit", name = Stub.playerName, amount = 125000, hours = 1 },
}
Stub.bank.slots[1] = { { id = 2770, count = 20 }, { id = 2770, count = 15 }, { id = 19019, count = 1 } }
Stub.bank.slots[2] = { { id = 2589, count = 40 }, { id = 13444, count = 12 } }

local function RunBankVisit()
    Stub.queries = {}
    Stub.Fire("GUILDBANKFRAME_OPENED")
    Stub.RunTimers() -- verzoegerter Scan-Start
    -- Jede Abfrage beantwortet der "Server" mit dem passenden Ereignis
    local handled = 0
    while handled < #Stub.queries and handled < 50 do
        handled = handled + 1
        local q = Stub.queries[handled]
        Stub.Fire(q.kind == "log" and "GUILDBANKLOG_UPDATE" or "GUILDBANKBAGSLOTS_CHANGED")
    end
    Stub.Fire("GUILDBANKFRAME_CLOSED")
end

-- ------------------------------------------------------------
-- Gildenbank-Scan (Grundlage fuer den Export)
-- ------------------------------------------------------------
test("Scan speichert die Vorgaenge", function()
    RunBankVisit()
    eq(#DB.GetGuildData().transactions, 5, "Vorgaenge")
end)

test("Zweiter Besuch ohne neue Vorgaenge speichert nichts doppelt", function()
    RunBankVisit()
    eq(#DB.GetGuildData().transactions, 5, "Vorgaenge")
end)

test("Bestand nach dem Scan", function()
    eq(DB.GetInventoryCount(2770), 35, "Kupfererz")
    eq(DB.GetInventoryCount(13444), 12, "Grosser Manatrank")
end)

-- ------------------------------------------------------------
-- Namen (seit 1.4.2: Nachnamen bleiben, Realm nur wenn bekannt)
-- ------------------------------------------------------------
local Names = GrindkeepNames

test("Namen: Leerzeichen und Bindestriche bleiben, nur bekannte Realms fallen weg", function()
    eq(Names.Key("Bobcation Immolation"), "Bobcation Immolation", "ohne Realm")
    eq(Names.Key("Bobcation Immolation-Testrealm"), "Bobcation Immolation", "eigener Realm")
    eq(Names.Key("Anna Meier-Schulz"), "Anna Meier-Schulz", "Bindestrich im Nachnamen")
    eq(Names.Key("Anna Meier-Schulz-Testrealm"), "Anna Meier-Schulz", "Bindestrich + Realm")
    eq(Names.Key("Krutolo Zitterhand-Fremdrealm"), "Krutolo Zitterhand-Fremdrealm", "fremder Realm bleibt Name")
    eq(Names.Key("  Anna   Krause "), "Anna Krause", "Leerzeichen zusammengefasst, nicht entfernt")
    if not forever then
        eq(Names.Key("Krutolo-Nachbarrealm"), "Krutolo-Nachbarrealm", "verbundener Realm bleibt")
    end
end)

test("Namen: Nachnamen trennen, Vorname allein ist unsicher", function()
    local same, exact = Names.Same("Anna Meier-Schulz", "Anna Krause")
    eq(same, false, "zwei Annas")
    same, exact = Names.Same("Anna Meier-Schulz", "Anna Meier-Schulz-Testrealm")
    eq(same, true, "gleich")
    eq(exact, false, "ohne Realm auf einer Seite: nicht exakt")
    same, exact = Names.Same("Anna-Testrealm", "Anna Krause")
    eq(same, true, "Vorname passt")
    eq(exact, false, "aber unsicher")
    eq(Names.Same("Krutolo Zitterhand", "Krutolo Zitterhand-Fremdrealm"), false, "fremder Realm")
end)

test("Bilanzen: Anna Meier-Schulz und Anna Krause getrennt", function()
    local byName = {}
    for _, e in ipairs(DB.GetPlayerList("name")) do byName[e.name] = e end
    truthy(byName["Anna Meier-Schulz"], "Anna Meier-Schulz in der Liste")
    truthy(byName["Anna Krause"], "Anna Krause in der Liste")
    eq(byName["Anna"], nil, "kein zusammengelegtes 'Anna'")
    eq(byName["Anna Meier-Schulz"].summary.itemWithdrawals, 5, "Entnahmen Meier-Schulz")
    eq(byName["Anna Krause"].summary.itemWithdrawals, 2, "Entnahmen Krause")
end)

local function rosterName(name, realm)
    -- Forever: Roster ohne Realm (gemessen), Retail: immer mit Realm
    if forever then return name end
    return name .. "-" .. (realm or Stub.realm)
end
Stub.roster = {
    { name = rosterName("Krutolo Zitterhand"), rank = 1 },
    { name = rosterName("Anna Meier-Schulz"), rank = 0 },
    { name = rosterName("Anna Krause"), rank = 8 },
    { name = rosterName(Stub.playerName), rank = 0 },
}
local Rank = Comm._RosterEntry

test("Rang: voller Name mit/ohne Realm", function()
    eq(Rank("Krutolo Zitterhand-Testrealm"), 1, "Krutolo mit Realm")
    eq(Rank("Anna Meier-Schulz-Testrealm"), 0, "Bindestrich-Nachname")
    eq(Rank("Anna Krause"), 8, "Anna Krause")
end)

test("Rang: nur Vorname - eindeutig erkannt, mehrdeutig niedrigster Rang", function()
    eq(Rank("Krutolo-Testrealm"), 1, "Krutolo eindeutig")
    eq(Rank("Anna-Testrealm"), 8, "Anna mehrdeutig: niedrigster Rang")
end)

test("Rang: Namensvetter von fremdem Realm wird nicht erkannt", function()
    eq(Rank("Krutolo Zitterhand-Fremdrealm"), nil, "fremder Realm")
end)

test("Gilden-Abgleich: Zuordnung nur von vertrauten Absendern", function()
    local function altMsg(twink, main, sender)
        Comm._HandleAddonMessage("ALT:" .. twink .. "=" .. main, "GUILD", sender)
        return DB.GetMain(twink)
    end
    eq(altMsg("Twink Eins", "Krutolo Zitterhand", "Krutolo Zitterhand-Testrealm"), "Krutolo Zitterhand", "Offizier")
    eq(altMsg("Twink Zwei", "Krutolo Zitterhand", "Anna-Testrealm"), "Twink Zwei", "mehrdeutige Anna (Rang 8)")
    eq(altMsg("Twink Drei", "Krutolo Zitterhand", "Krutolo Zitterhand-Fremdrealm"), "Twink Drei", "fremder Realm")
    eq(altMsg("Twink Vier", "Krutolo Zitterhand", Stub.playerName .. "-Testrealm"), "Twink Vier", "eigenes Echo")
end)

test("Beute: Duplikat trotz Realm erkannt, Nachnamen getrennt", function()
    DB.SetSetting("lootTrackingEnabled", true)
    local g = DB.GetGuildData()
    local before = #g.loot
    local function remote(recipient, ts)
        GrindkeepLoot.OnRemoteLoot({ ts = ts, itemID = 19019, itemLink = Stub.Link(19019), count = 1,
            recipient = recipient, reportedBy = "Krutolo Zitterhand" })
    end
    remote("Anna Meier-Schulz-Testrealm", Stub.now)
    remote("Anna Meier-Schulz", Stub.now + 10) -- dieselbe Vergabe
    remote("Anna Krause", Stub.now + 20)       -- andere Person
    eq(#g.loot - before, 2, "neue Loot-Eintraege")
end)

test("Umstieg 1.4.1 -> 1.4.2: gekuerzte Twink-Namen werden wieder voll", function()
    local g = DB.GetGuildData()
    g.alts = { ["Twinkie"] = "Krutolo", ["Anna"] = "Krutolo" } -- so speicherte 1.4.1
    GrindkeepDB.schemaVersion = 5
    DB.OnLoad()
    eq(GrindkeepDB.schemaVersion, 6, "Schema")
    eq(g.alts["Twinkie"], "Krutolo Zitterhand", "eindeutiger Main wieder voll")
    eq(g.alts["Anna"], "Krutolo Zitterhand", "mehrdeutiger Twink bleibt als Vorname stehen")
    eq(table.concat(DB.ambiguousAlts, ","), "Anna", "Hinweis auf mehrdeutige Namen")
    g.alts = {}
end)

-- Sammelliste: Gegenstand, freier Text und ein dem Client unbekannter Gegenstand
DB.AddCollectEntry({ itemID = 2770, itemName = "Kupfererz", target = 200, note = "für Fach 2" })
DB.AddCollectEntry({ itemName = "Gold für Fach 3", target = 1 })
DB.AddCollectEntry({ itemID = 99999, itemName = "Unbekanntes Ding", target = 5 })

-- ------------------------------------------------------------
-- Gegenstandsklasse (seit 1.4.2)
-- ------------------------------------------------------------
test("ClassOf liefert classID und subclassID aus GetItemInfoInstant", function()
    local c, s = Web.ClassOf(2770)
    eq(c, 7, "classID Kupfererz")
    eq(s, 7, "subclassID Kupfererz")
    c, s = Web.ClassOf(19019)
    eq(c, 2, "classID Waffe")
    eq(s, 7, "subclassID Waffe")
    c, s = Web.ClassOf(13444)
    eq(c, 0, "classID 0 (Verbrauchbar) ist ein echter Wert")
    eq(s, 1, "subclassID Trank")
end)

test("ClassOf ohne Daten: nil statt geraten", function()
    eq(Web.ClassOf(99999), nil, "unbekannter Gegenstand")
    eq(Web.ClassOf(0), nil, "ItemID 0")
    eq(Web.ClassOf(nil), nil, "keine ItemID")
    local saved = C_Item.GetItemInfoInstant
    C_Item.GetItemInfoInstant = nil
    eq(Web.ClassOf(2770), nil, "Client ohne GetItemInfoInstant")
    C_Item.GetItemInfoInstant = function() error("kaputt") end
    eq(Web.ClassOf(2770), nil, "Fehler in der API")
    C_Item.GetItemInfoInstant = saved
end)

-- ------------------------------------------------------------
-- Webseiten-Code (GKW1)
-- ------------------------------------------------------------
local function irows(rows)
    local t = {}
    for _, r in ipairs(rows) do if r[1] == "I" then t[tonumber(r[2])] = r end end
    return t
end

local codeWithClass, codeWithout

test("GKW1-Code: Huelle, Pruefsumme, Kopfzeile", function()
    local code, counts = Web.BuildCode("alles")
    codeWithClass = code
    local rows = rowsOf(decodeCode(code))
    eq(rows[1][1], "H", "erste Zeile")
    eq(rows[1][2], "1", "Formatversion bleibt 1")
    eq(rows[1][7], "1.5.0", "Addon-Version")
    eq(rows[1][11], tostring(Stub.interface), "Interface")
    eq(counts.t, 5, "T")
end)

test("I-Zeilen: Qualitaet, classID, subclassID", function()
    local I = irows(rowsOf(decodeCode(codeWithClass)))
    eq(table.concat(I[2770], "\t"), "I\t2770\t1\t7\t7", "Kupfererz")
    eq(table.concat(I[19019], "\t"), "I\t19019\t5\t2\t7", "Donnerzorn")
    eq(table.concat(I[2589], "\t"), "I\t2589\t1\t7\t5", "Leinenstoff")
    eq(table.concat(I[13444], "\t"), "I\t13444\t1\t0\t1", "Manatrank (Klasse 0)")
    eq(I[99999], nil, "unbekannter Gegenstand ohne Seltenheit: keine I-Zeile")
end)

test("I-Zeilen zaehlen nicht in E", function()
    local rows = rowsOf(decodeCode(codeWithClass))
    local n = { T = 0, S = 0, C = 0, I = 0 }
    local e
    for _, r in ipairs(rows) do
        if n[r[1]] then n[r[1]] = n[r[1]] + 1 end
        if r[1] == "E" then e = r end
    end
    truthy(n.I > 0, "I-Zeilen vorhanden")
    eq(e[2], tostring(n.T), "E: T")
    eq(e[3], tostring(n.S), "E: S")
    eq(e[4], tostring(n.C), "E: C")
    eq(#e, 4, "E hat genau drei Zahlen")
    eq(rows[#rows][1], "E", "E ist die letzte Zeile")
end)

test("Ohne GetItemInfoInstant-Daten: I-Zeilen wie in 1.4.1", function()
    Stub.noInstant = true
    codeWithout = Web.BuildCode("alles")
    Stub.noInstant = false
    for _, r in ipairs(rowsOf(decodeCode(codeWithout))) do
        if r[1] == "I" then eq(#r, 3, "Felder in " .. table.concat(r, " ")) end
    end
end)

test("Nutzlast enthaelt keine WoW-Steuerzeichen", function()
    local payload = decodeCode(codeWithClass)
    truthy(not payload:find("|", 1, true), "kein |")
    truthy(not payload:find("\r", 1, true), "kein CR")
end)

-- Codes fuer den Gegentest mit dem Parser der Webseite (tests/check_gkw.py)
if os.getenv("GK_CODES_OUT") then
    local f = assert(io.open(os.getenv("GK_CODES_OUT"), "a"))
    f:write(profile, "\tklassen\t", codeWithClass or "", "\n")
    f:write(profile, "\tohne\t", codeWithout or "", "\n")
    f:close()
end

-- ------------------------------------------------------------
-- Befehle
-- ------------------------------------------------------------
test("/gkeep webseite oeffnet das Fenster mit dem Code", function()
    if _G.GrindkeepTextWindow then _G.GrindkeepTextWindow:Hide() end
    SlashCmdList.GRINDKEEP("webseite alles")
    local win = _G.GrindkeepTextWindow
    truthy(win and win:IsShown(), "Fenster sichtbar")
    truthy(win.edit:GetText():sub(1, 5) == "GKW1:", "Code im Fenster")
end)

test("Alle Befehle laufen ohne Lua-Fehler", function()
    for _, cmd in ipairs({ "", "stock", "stock scan", "missing", "min", "min 2770 100", "list",
        "player Krutolo Zitterhand", "tx Krutolo Zitterhand gold", "alt Twink = Krutolo Zitterhand",
        "unalt Twink", "banktab", "sammel", "bericht bestand", "search Kupfer", "loot recent",
        "loot check Kupfer", "import", "export", "style", "check", "lager", "namen", "webseite",
        "webseite 30", "webseite alles", "reset", "options", "help", "?" }) do
        local ok, err = pcall(SlashCmdList.GRINDKEEP, cmd)
        if not ok then error("/gkeep " .. cmd .. ": " .. tostring(err)) end
    end
end)

test("Chat-Ausgaben enthalten kein loses |", function()
    Stub.printed = {}
    SlashCmdList.GRINDKEEP("?") -- unbekannt: volle Befehlsliste
    SlashCmdList.GRINDKEEP("check")
    SlashCmdList.GRINDKEEP("lager")
    SlashCmdList.GRINDKEEP("namen")
    SlashCmdList.GRINDKEEP("loot")
    SlashCmdList.GRINDKEEP("min")
    truthy(#Stub.printed > 20, "Ausgaben vorhanden")
    for _, line in ipairs(Stub.printed) do
        local plain = line:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h.-|h", "")
        if plain:find("|", 1, true) then error("| in: " .. line) end
    end
end)

test("Allgemeiner Export baut alle Arten und Formate", function()
    local E = GrindkeepExport
    truthy(E and E.Kinds and E.Formats, "Export-Modul")
    for _, kind in ipairs(E.Kinds) do
        for _, format in ipairs(E.Formats) do
            local ok, chunks = pcall(E.Build, kind, format)
            truthy(ok, kind .. "/" .. format .. ": " .. tostring(chunks))
            truthy(type(chunks) == "table", kind .. "/" .. format)
        end
    end
end)

-- ------------------------------------------------------------
-- Geld-Log: fehlende Namen und repair/withdraw (Live-Fund Forever, 10.11.2026)
-- ------------------------------------------------------------
local function goldRecs(amount)
    local list = {}
    for _, tx in ipairs(DB.GetGuildData().transactions) do
        if tx.kind == "gold" and tx.amount == amount then list[#list + 1] = tx end
    end
    return list
end

local function inject(player, action, amount, hours)
    DB.AddTransaction({ ts = DB.Now() - hours * 3600, player = player, kind = "gold", action = action, amount = amount })
end

test("Geld-Log: Name fehlt erst, kommt spaeter - kein Doppelter, Name nachgetragen", function()
    Stub.bank.money = {
        { type = "deposit", name = Stub.playerName, amount = 125000, hours = 1 },
        { type = "deposit", name = nil, amount = 21, hours = 5 },
    }
    RunBankVisit()
    eq(#goldRecs(21), 1, "nach Scan ohne Namen")
    eq(goldRecs(21)[1].player, "?", "erst ohne Namen")
    Stub.bank.money[2].name = "Marquez Gesegnet"
    RunBankVisit()
    eq(#goldRecs(21), 1, "nach Scan mit Namen")
    eq(goldRecs(21)[1].player, "Marquez Gesegnet", "Name nachgetragen")
end)

test("Geld-Log: alte Doppelte mit ? werden beim naechsten Scan entfernt", function()
    inject("Borin Donnerhuf", "deposit", 1000, 6)
    inject("?", "deposit", 1000, 6)
    inject("?", "withdraw", 27, 7)
    inject("Serania Storm", "withdraw", 27, 7)
    table.insert(Stub.bank.money, { type = "deposit", name = "Borin Donnerhuf", amount = 1000, hours = 6 })
    table.insert(Stub.bank.money, { type = "withdraw", name = "Serania Storm", amount = 27, hours = 7 })
    RunBankVisit()
    eq(#goldRecs(1000), 1, "Borin einmal")
    eq(goldRecs(1000)[1].player, "Borin Donnerhuf", "Borin mit Namen")
    eq(#goldRecs(27), 1, "Serania einmal")
    eq(goldRecs(27)[1].player, "Serania Storm", "Serania mit Namen")
end)

test("Geld-Log: repair und withdraw desselben Eintrags zaehlen einmal", function()
    table.insert(Stub.bank.money, { type = "repair", name = "Lootbert Greedy", amount = 661, hours = 8 })
    RunBankVisit()
    eq(#goldRecs(661), 1, "nach repair")
    Stub.bank.money[#Stub.bank.money].type = "withdraw"
    RunBankVisit()
    eq(#goldRecs(661), 1, "nach withdraw kein zweiter")
    -- Altdaten: beide schon gespeichert, das Log sagt jetzt "withdraw"
    inject("Lootbert Greedy", "repair", 875, 9)
    inject("Lootbert Greedy", "withdraw", 875, 9)
    table.insert(Stub.bank.money, { type = "withdraw", name = "Lootbert Greedy", amount = 875, hours = 9 })
    RunBankVisit()
    eq(#goldRecs(875), 1, "Altdaten bereinigt")
    eq(goldRecs(875)[1].action, "withdraw", "wie das Log jetzt")
end)

test("Geld-Log: ? neben gleichem Betrag eines anderen Spielers bekommt den richtigen Namen", function()
    inject("Lootbert Greedy", "deposit", 10000, 4)
    inject("?", "deposit", 10000, 4)
    table.insert(Stub.bank.money, { type = "deposit", name = "Lootbert Greedy", amount = 10000, hours = 4 })
    table.insert(Stub.bank.money, { type = "deposit", name = "Krutolo Zitterhand", amount = 10000, hours = 4 })
    RunBankVisit()
    local names = {}
    for _, tx in ipairs(goldRecs(10000)) do names[tx.player] = (names[tx.player] or 0) + 1 end
    eq(#goldRecs(10000), 2, "zwei Einzahlungen")
    eq(names["Lootbert Greedy"], 1, "Lootbert")
    eq(names["Krutolo Zitterhand"], 1, "Krutolo nachgetragen")
end)

test("Geld-Log: echte gleiche Vorgaenge mit Namen bleiben einzeln", function()
    table.insert(Stub.bank.money, { type = "withdraw", name = "Serania Storm", amount = 333, hours = 2 })
    table.insert(Stub.bank.money, { type = "withdraw", name = "Serania Storm", amount = 333, hours = 2 })
    RunBankVisit()
    eq(#goldRecs(333), 2, "zwei Entnahmen")
    RunBankVisit()
    eq(#goldRecs(333), 2, "nach erneutem Scan")
    local s = DB.GetGuildData().playerSummary
    truthy(s, "Bilanzen vorhanden")
end)

test("Geld-Log: ? kurz vor dem aeltesten sichtbaren Eintrag wird auch entfernt", function()
    DB.AddTransaction({ ts = DB.Now() - 100.5 * 3600, player = "Marquez Gesegnet", kind = "gold", action = "deposit", amount = 4321 })
    DB.AddTransaction({ ts = DB.Now() - 100.2 * 3600, player = "?", kind = "gold", action = "deposit", amount = 4321 })
    table.insert(Stub.bank.money, { type = "deposit", name = "Marquez Gesegnet", amount = 4321, hours = 100 })
    RunBankVisit()
    eq(#goldRecs(4321), 1, "Marquez einmal")
    eq(goldRecs(4321)[1].player, "Marquez Gesegnet", "mit Namen")
end)

test("Geld-Log: Name kommt erst nach dem Scan - wird bei offener Bank nachgetragen", function()
    table.insert(Stub.bank.money, { type = "deposit", name = nil, amount = 5555, hours = 3 })
    Stub.queries = {}
    Stub.Fire("GUILDBANKFRAME_OPENED")
    Stub.RunTimers()
    local handled = 0
    while handled < #Stub.queries and handled < 50 do
        handled = handled + 1
        Stub.Fire(Stub.queries[handled].kind == "log" and "GUILDBANKLOG_UPDATE" or "GUILDBANKBAGSLOTS_CHANGED")
    end
    eq(goldRecs(5555)[1].player, "?", "erst ohne Namen")
    -- Jetzt kennt das Spiel den Namen; der verzoegerte Nachlese-Versuch laeuft
    Stub.bank.money[#Stub.bank.money].name = "Krutolo Zitterhand"
    Stub.RunTimers()
    Stub.Fire("GUILDBANKFRAME_CLOSED")
    eq(#goldRecs(5555), 1, "einmal")
    eq(goldRecs(5555)[1].player, "Krutolo Zitterhand", "Name nachgetragen")
end)

-- ------------------------------------------------------------
-- 1.5.0: Frisch einlesen vor dem Webseiten-Export, Nachlesen nach
-- Ein-/Auszahlungen, Faecher und Plaetze (F/P-Zeilen)
-- ------------------------------------------------------------
Stub.RunTimers() -- Altlasten aus den Tests oben (Bank ist zu: alles wirkungslos)
local Scanner = GrindkeepScanner
local Win = function() return _G.GrindkeepTextWindow end

local function printedLine(text)
    for _, line in ipairs(Stub.printed) do
        if line:find(text, 1, true) then return line end
    end
    return nil
end
local function printedHas(text) return printedLine(text) ~= nil end
local function printedCount(text)
    local n = 0
    for _, line in ipairs(Stub.printed) do
        if line:find(text, 1, true) then n = n + 1 end
    end
    return n
end
local function T(key) return GrindkeepLocale[key] end
-- Text bis zum ersten Platzhalter (fuer Meldungen mit %s/%d)
local function Head(key) return (T(key):match("^(.-)%%") or T(key)) end

local function OpenBank()
    Stub.ResetQueries()
    Stub.Fire("GUILDBANKFRAME_OPENED")
    Stub.Advance(0.6) -- verzoegerter Scan beim Oeffnen
    Stub.Serve()
    Stub.Advance(1.2) -- Echo-Fenster nach dem eigenen Einlesen vorbei
end
local function CloseBank() Stub.Fire("GUILDBANKFRAME_CLOSED") end
local function HideWindow() if Win() then Win():Hide() end end
local function WindowCode()
    local w = Win()
    if not (w and w:IsShown()) then return nil end
    local text = w.edit:GetText()
    if text:sub(1, 5) ~= "GKW1:" then return nil end
    return text
end
local function hasRow(rows, ...)
    local want = table.concat({ ... }, "\t")
    for _, r in ipairs(rows) do
        if table.concat(r, "\t"):sub(1, #want) == want then return true end
    end
    return false
end
local function headerMoney(rows) return rows[1][9] end
local function fullScanQueries() return #Stub.bank.tabs * 2 + 1 end -- Log je Fach, Geld-Log, Inhalt je Fach

test("Ursache belegt: ohne Neu-Einlesen fehlt eine Einzahlung nach dem Oeffnen", function()
    OpenBank()
    -- Nach dem Oeffnen: 1 Gold und 20 Seidenstoff eingezahlt
    table.insert(Stub.bank.money, { type = "deposit", name = Stub.playerName, amount = 10000, hours = 0 })
    table.insert(Stub.bank.logs[2], { type = "deposit", name = Stub.playerName, id = 4306, count = 20, hours = 0 })
    Stub.bank.slots[2][3] = { id = 4306, count = 20 }
    Stub.bank.balance = Stub.bank.balance + 10000
    -- Der gespeicherte Stand (daraus baut BuildPayload) kennt beides nicht
    local rows = rowsOf(Web.BuildPayload("alles"))
    eq(hasRow(rows, "S", "4306"), false, "Seidenstoff im alten Stand")
    eq(headerMoney(rows), "22000000", "Kontostand im alten Stand")
end)

test("Export bei offener Bank fragt neu an und enthaelt die Einzahlung (Gold und Gegenstand)", function()
    -- Fortsetzung: Bank ist offen, die Einzahlung ist noch nicht gelesen
    HideWindow()
    Stub.printed = {}
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("webseite alles")
    truthy(printedHas(T("REFRESH_START")), "Meldung 'Lese Gildenbank neu ein'")
    eq(WindowCode(), nil, "noch kein Code vor den Antworten")
    truthy(#Stub.queries >= 1, "neue Abfrage gestellt")
    Stub.Serve()
    eq(#Stub.queries, fullScanQueries(), "Abfragen: Log je Fach, Geld-Log, Inhalt je Fach")
    local logs, tabs, money = {}, {}, false
    for _, q in ipairs(Stub.queries) do
        if q.kind == "log" and q.tab == MAX_GUILDBANK_TABS + 1 then money = true
        elseif q.kind == "log" then logs[q.tab] = true
        else tabs[q.tab] = true end
    end
    truthy(logs[1] and logs[2], "Item-Log beider Faecher")
    truthy(tabs[1] and tabs[2], "Inhalt beider Faecher")
    truthy(money, "Geld-Log (MAX_GUILDBANK_TABS + 1)")
    local code = WindowCode()
    truthy(code, "Code im Fenster")
    local rows = rowsOf(decodeCode(code))
    truthy(hasRow(rows, "T", tostring(Stub.now), Stub.playerName, "gold", "deposit", "0", "", "0", "0", "10000"), "T: 1 Gold")
    truthy(hasRow(rows, "T", tostring(Stub.now), Stub.playerName, "item", "deposit", "2", "Stoffe", "4306", "20"), "T: 20 Seidenstoff")
    truthy(hasRow(rows, "S", "4306", "Seidenstoff", "20", "20"), "S: Seidenstoff im Bestand")
    truthy(hasRow(rows, "P", "2", "3", "4306", "20"), "P: Seidenstoff auf Platz 3 von Fach 2")
    eq(headerMoney(rows), "22010000", "Kontostand mit dem neuen Gold")
    truthy(printedHas(T("WEB_FRESH_OK")), "Hinweis 'frisch gelesen'")
    eq(printedCount(Head("WEB_DONE")), 1, "genau ein Code")
    CloseBank()
end)

test("Zeitlimit: Antworten bleiben aus - Export trotzdem, mit Hinweis", function()
    OpenBank()
    HideWindow()
    Stub.printed = {}
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("webseite")
    Stub.Serve(function() return true end) -- der Server antwortet gar nicht
    Stub.Advance(Scanner.REFRESH_TIMEOUT - 0.3)
    eq(WindowCode(), nil, "vor dem Zeitlimit noch kein Code")
    Stub.Advance(0.4)
    truthy(WindowCode(), "nach dem Zeitlimit Code im Fenster")
    local note = printedLine(Head("WEB_FRESH_TIMEOUT"))
    truthy(note, "Hinweis Zeitlimit")
    truthy(note:find(string.format(T("REFRESH_PART_TAB"), 1), 1, true), "Fach 1 genannt: " .. note)
    truthy(note:find(string.format(T("REFRESH_PART_TAB"), 2), 1, true), "Fach 2 genannt")
    truthy(note:find(T("REFRESH_PART_MONEYLOG"), 1, true), "Geld-Log genannt")
    eq(note:find(", " .. T("REFRESH_PART_MONEY") .. ".", 1, true), nil, "Kontostand ist gelesen (Client-Wert)")
    eq(Scanner.IsRefreshing(), false, "Lauf beendet")
    CloseBank()
end)

test("Doppeltes Druecken waehrend des Wartens startet keinen zweiten Lauf", function()
    OpenBank()
    HideWindow()
    Stub.printed = {}
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("webseite")
    local first = #Stub.queries
    SlashCmdList.GRINDKEEP("webseite")
    GrindkeepExportUI.Show(nil, "web") -- Knopf im Export-Fenster bzw. Zahnrad-Menue
    eq(#Stub.queries, first, "keine neue Abfrage")
    truthy(printedHas(T("REFRESH_RUNNING")), "Hinweis 'wird gerade neu eingelesen'")
    eq(printedCount(T("REFRESH_START")), 1, "Wartemeldung nur einmal")
    Stub.Serve()
    eq(#Stub.queries, fullScanQueries(), "genau ein voller Lauf")
    eq(printedCount(Head("WEB_DONE")), 1, "ein Code im Chat")
    eq(GrindkeepExportUI.CurrentText():sub(1, 5), "GKW1:", "Export-Fenster hat danach den Code")
    GrindkeepExportUI.Frame:Hide()
    CloseBank()
end)

test("Export-Fenster bei offener Bank: erst Wartemeldung, dann Code", function()
    OpenBank()
    Stub.ResetQueries()
    GrindkeepExportUI.Show(nil, "web")
    eq(GrindkeepExportUI.CurrentText(), "", "waehrend des Wartens kein Code")
    truthy(#Stub.queries >= 1, "neu angefordert")
    Stub.Serve()
    eq(GrindkeepExportUI.CurrentText():sub(1, 5), "GKW1:", "Code nach den Antworten")
    GrindkeepExportUI.Frame:Hide()
    CloseBank()
end)

test("Bank geht waehrend des Wartens zu: Export mit Hinweis", function()
    OpenBank()
    HideWindow()
    Stub.printed = {}
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("webseite")
    CloseBank()
    Stub.Advance(0.1)
    truthy(WindowCode(), "Code trotzdem")
    truthy(printedHas(Head("WEB_FRESH_CLOSED")), "Hinweis 'geschlossen'")
    Stub.Advance(Scanner.REFRESH_TIMEOUT + 1)
    eq(printedCount(Head("WEB_DONE")), 1, "kein zweiter Code durch das Zeitlimit")
end)

test("Geschlossene Bank: gespeicherter Stand mit Altersangabe, keine Abfrage", function()
    CloseBank()
    HideWindow()
    Stub.now = Stub.now + 10 * 60
    Stub.printed = {}
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("webseite")
    eq(#Stub.queries, 0, "keine Abfrage bei geschlossener Bank")
    truthy(WindowCode(), "Code sofort")
    truthy(printedHas(string.format(T("WEB_STORED_AGE"), string.format(T("WEB_AGE_MINUTES"), 10))),
        "Hinweis 'Stand von vor 10 Minuten'")
    GrindkeepExportUI.Show(nil, "web")
    eq(GrindkeepExportUI.CurrentText():sub(1, 5), "GKW1:", "Export-Fenster: Code sofort")
    GrindkeepExportUI.Frame:Hide()
    eq(Web.AgeText(30), T("WEB_AGE_LESS_MINUTE"), "unter einer Minute")
    eq(Web.AgeText(60), T("WEB_AGE_MINUTE"), "eine Minute")
    eq(Web.AgeText(3 * 3600), string.format(T("WEB_AGE_HOURS"), 3), "Stunden")
    eq(Web.AgeText(3 * 86400), string.format(T("WEB_AGE_DAYS"), 3), "Tage")
    Stub.now = Stub.now - 10 * 60
end)

test("Entprellen: fuenf Ereignisse kurz hintereinander -> ein Nachlesen, kein Aufschaukeln", function()
    OpenBank()
    Stub.ResetQueries()
    for i = 1, 5 do
        Stub.Fire(i % 2 == 1 and "GUILDBANKBAGSLOTS_CHANGED" or "GUILDBANK_UPDATE_MONEY")
        Stub.Advance(0.3)
    end
    -- letztes Ereignis vor 0,3 s; nachgelesen wird 1,5 s danach
    Stub.Advance(Scanner.DEBOUNCE_SECONDS - 0.5)
    eq(#Stub.queries, 0, "vor Ablauf der Entprellzeit nichts angefragt")
    Stub.Advance(0.3)
    truthy(#Stub.queries >= 1, "Nachlesen gestartet")
    Stub.Serve()
    eq(#Stub.queries, fullScanQueries(), "genau ein voller Lauf")
    -- Echo der eigenen Abfragen (ein Client schickt Ereignisse doppelt)
    Stub.Fire("GUILDBANKBAGSLOTS_CHANGED")
    Stub.Fire("GUILDBANK_UPDATE_MONEY")
    Stub.Advance(10)
    Stub.Serve()
    eq(#Stub.queries, fullScanQueries(), "kein weiteres Nachlesen durch das Echo")
    -- eine echte spaetere Einzahlung wird wieder nachgelesen
    Stub.bank.balance = Stub.bank.balance + 500
    Stub.Fire("GUILDBANK_UPDATE_MONEY")
    eq(DB.GetGuildData().bankMoney, Stub.bank.balance, "Kontostand sofort gemerkt")
    Stub.Advance(Scanner.DEBOUNCE_SECONDS + 0.1)
    Stub.Serve()
    eq(#Stub.queries, 2 * fullScanQueries(), "zweite Einzahlung: ein weiteres Nachlesen")
    Stub.Advance(10)
    Stub.Serve()
    eq(#Stub.queries, 2 * fullScanQueries(), "danach Ruhe")
    CloseBank()
end)

test("Entprellen: Ereignisse waehrend eines eigenen Einlesens loesen nichts aus", function()
    OpenBank()
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("scan") -- Log-Scan laeuft, wartet auf die erste Antwort
    truthy(#Stub.queries >= 1, "Scan gestartet")
    Stub.Fire("GUILDBANKBAGSLOTS_CHANGED") -- z. B. Antwort auf eine Abfrage des Spiels selbst
    Stub.Fire("GUILDBANK_UPDATE_MONEY")
    Stub.Serve()
    local n = #Stub.queries
    Stub.Advance(10)
    Stub.Serve()
    eq(#Stub.queries, n, "kein Nachlesen hinterher")
    CloseBank()
end)

test("Entprellen: nach dem Schliessen kein Nachlesen mehr", function()
    OpenBank()
    Stub.ResetQueries()
    Stub.Fire("GUILDBANKBAGSLOTS_CHANGED")
    Stub.Advance(0.5)
    CloseBank()
    Stub.Advance(5)
    eq(#Stub.queries, 0, "keine Abfrage nach dem Schliessen")
    -- Ereignisse bei geschlossener Bank planen gar nichts ein
    Stub.Fire("GUILDBANK_UPDATE_MONEY")
    Stub.Advance(5)
    eq(#Stub.queries, 0, "auch spaeter nicht")
end)

test("Auszahlung bei offener Bank wird ohne Export nachgelesen", function()
    OpenBank()
    table.insert(Stub.bank.logs[1], { type = "withdraw", name = "Brakk Felsbrecher", id = 2770, count = 10, hours = 0 })
    Stub.bank.slots[1][2] = { id = 2770, count = 5 }
    Stub.Fire("GUILDBANKBAGSLOTS_CHANGED")
    Stub.Advance(Scanner.DEBOUNCE_SECONDS + 0.1)
    Stub.Serve()
    eq(DB.GetInventoryCount(2770), 25, "Kupfererz nach der Auszahlung")
    local found = false
    for _, tx in ipairs(DB.GetGuildData().transactions) do
        if tx.player == "Brakk Felsbrecher" and tx.count == 10 then found = true end
    end
    truthy(found, "Auszahlung im Log gespeichert")
    CloseBank()
end)

-- Faecher und Plaetze: drei gekaufte Faecher, das dritte nicht einsehbar
local function prow(rows, kind)
    local t = {}
    for _, r in ipairs(rows) do if r[1] == kind then t[#t + 1] = r end end
    return t
end
local codeFaecher

test("F/P-Zeilen: Plaetze 1, 7, 8, 92, 98; nicht einsehbares Fach ohne P", function()
    Stub.bank.tabs[3] = { name = "Offiziere", viewable = false }
    Stub.bank.slots[1] = {}
    Stub.bank.slots[1][1] = { id = 2770, count = 20 }
    Stub.bank.slots[1][7] = { id = 2770, count = 15 }
    Stub.bank.slots[1][8] = { id = 19019, count = 1 }
    Stub.bank.slots[1][92] = { id = 4306, count = 20 }
    Stub.bank.slots[1][98] = { id = 13444, count = 5 }
    Stub.bank.slots[3] = { { id = 2589, count = 99 } } -- darf nie erscheinen
    OpenBank()
    CloseBank()
    for _, q in ipairs(Stub.queries) do
        truthy(not (q.kind == "tab" and q.tab == 3), "nicht einsehbares Fach nicht abgefragt")
    end
    codeFaecher = Web.BuildCode("alles")
    local rows = rowsOf(decodeCode(codeFaecher))
    local F, P = prow(rows, "F"), prow(rows, "P")
    eq(#F, 3, "eine F-Zeile je gekauftem Fach")
    eq(table.concat(F[1], "\t"), "F\t1\tErze\t1\t5", "Fach 1")
    eq(F[2][1] .. F[2][2] .. F[2][4], "F21", "Fach 2 sichtbar")
    eq(table.concat(F[3], "\t"), "F\t3\tOffiziere\t0\t0", "Fach 3 nicht einsehbar")
    local slots1 = {}
    for _, r in ipairs(P) do
        truthy(r[2] ~= "3", "keine P-Zeile fuer Fach 3")
        if r[2] == "1" then slots1[#slots1 + 1] = r[3] .. "=" .. r[4] .. "x" .. r[5] end
    end
    eq(table.concat(slots1, ","), "1=2770x20,7=2770x15,8=19019x1,92=4306x20,98=13444x5", "Plaetze Fach 1")
    -- belegt = Anzahl P je Fach
    for _, f in ipairs(F) do
        local n = 0
        for _, r in ipairs(P) do if r[2] == f[2] then n = n + 1 end end
        eq(f[5], tostring(n), "belegt Fach " .. f[2])
    end
    -- Reihenfolge H, T, S, C, I, F, P, E
    local order, last = { H = 1, T = 2, S = 3, C = 4, I = 5, F = 6, P = 7, E = 8 }, 0
    for _, r in ipairs(rows) do
        truthy(order[r[1]] >= last, "Reihenfolge bei " .. r[1])
        last = order[r[1]]
    end
    -- E unveraendert: genau AnzahlT, AnzahlS, AnzahlC
    local n = { T = 0, S = 0, C = 0 }
    for _, r in ipairs(rows) do if n[r[1]] then n[r[1]] = n[r[1]] + 1 end end
    local e = rows[#rows]
    eq(e[1], "E", "E zuletzt")
    eq(#e, 4, "E hat genau drei Zahlen")
    eq(e[2] .. "/" .. e[3] .. "/" .. e[4], n.T .. "/" .. n.S .. "/" .. n.C, "E zaehlt nur T, S, C")
end)

test("F/P: Platz ohne ItemID macht das Fach unsichtbar statt zu raten", function()
    local savedLink = GetGuildBankItemLink
    GetGuildBankItemLink = function(tab, slot)
        if tab == 2 and slot == 1 then return nil end
        return savedLink(tab, slot)
    end
    OpenBank()
    CloseBank()
    GetGuildBankItemLink = savedLink
    local F = prow(rowsOf(decodeCode(Web.BuildCode("alles"))), "F")
    eq(table.concat(F[2], "\t"), "F\t2\tStoffe\t0\t0", "Fach 2 ohne Platzdaten")
    eq(F[1][4], "1", "Fach 1 weiter sichtbar")
    OpenBank() -- wieder vollstaendig
    CloseBank()
end)

test("F/P: Fach mit Zeitueberschreitung beim Inhalt gilt als sichtbar=0", function()
    Stub.ResetQueries()
    Stub.Fire("GUILDBANKFRAME_OPENED")
    Stub.Advance(0.6)
    -- Inhalt von Fach 1 kommt nie an, alles andere sofort
    for _ = 1, 20 do
        Stub.Serve(function(q) return q.kind == "tab" and q.tab == 1 end)
        Stub.Advance(0.5)
    end
    CloseBank()
    local F = prow(rowsOf(decodeCode(Web.BuildCode("alles"))), "F")
    eq(F[1][4] .. F[1][5], "00", "Fach 1 nicht vollstaendig gelesen")
    eq(F[2][4], "1", "Fach 2 gelesen")
    eq(DB.GetInventoryCount(2770) > 0, true, "Bestand von Fach 1 bleibt (alter Stand)")
    OpenBank()
    CloseBank()
end)

test("I-Zeile auch fuer Gegenstaende, die nur auf einem Platz vorkommen", function()
    local inv = DB.GetGuildData().inventory
    inv.slots[2][50] = { 12360, 3 } -- Arkanitbarren nur als Platz
    local rows = rowsOf(decodeCode(Web.BuildCode("alles")))
    eq(hasRow(rows, "S", "12360"), false, "nicht im Bestand")
    truthy(hasRow(rows, "P", "2", "50", "12360", "3"), "P-Zeile")
    eq(table.concat(irows(rows)[12360], "\t"), "I\t12360\t2\t7\t7", "I-Zeile")
    local n2 = 0
    for _, r in ipairs(prow(rows, "P")) do if r[2] == "2" then n2 = n2 + 1 end end
    eq(prow(rows, "F")[2][5], tostring(n2), "belegt zaehlt den Platz mit")
    inv.slots[2][50] = nil
end)

test("Alte gespeicherte Daten ohne Plaetze: kein Fehler, keine F/P-Zeilen", function()
    local inv = DB.GetGuildData().inventory
    local saved = { inv.tabCount, inv.tabNamesAll, inv.tabRead, inv.slots }
    inv.tabCount, inv.tabNamesAll, inv.tabRead, inv.slots = nil, nil, nil, nil -- so speicherte 1.4.2
    local ok, code = pcall(Web.BuildCode, "alles")
    truthy(ok and code, "Code ohne Fehler: " .. tostring(code))
    local rows = rowsOf(decodeCode(code))
    eq(#prow(rows, "F") + #prow(rows, "P"), 0, "keine F/P-Zeilen")
    eq(rows[#rows][1], "E", "E zuletzt")
    -- halb alte Daten (Felder vorhanden, aber leer oder kaputt) ebenso
    inv.tabCount, inv.tabRead, inv.slots = 2, {}, {}
    eq(#prow(rowsOf(decodeCode(Web.BuildCode("alles"))), "F"), 0, "ohne gelesenes Fach keine F-Zeilen")
    inv.tabCount, inv.tabRead, inv.slots = "x", { true }, { "kaputt" }
    truthy(pcall(Web.BuildCode, "alles"), "kaputte Werte ohne Fehler")
    inv.tabCount, inv.tabNamesAll, inv.tabRead, inv.slots = 1, {}, { true }, { { [5] = "kaputt", [6] = { 2770 } } }
    local ok2, code2 = pcall(Web.BuildCode, "alles")
    truthy(ok2, "kaputte Plaetze ohne Fehler")
    eq(table.concat(prow(rowsOf(decodeCode(code2)), "F")[1], "\t"), "F\t1\t\t1\t0", "kaputte Plaetze verworfen")
    inv.tabCount, inv.tabNamesAll, inv.tabRead, inv.slots = saved[1], saved[2], saved[3], saved[4]
    Stub.bank.tabs[3] = nil
end)

if os.getenv("GK_CODES_OUT") and codeFaecher then
    local f = assert(io.open(os.getenv("GK_CODES_OUT"), "a"))
    f:write(profile, "\tfaecher\t", codeFaecher, "\n")
    f:close()
end

out:write(("[%s] %d bestanden, %d fehlgeschlagen\n"):format(profile, passed, failed))
os.exit(failed == 0 and 0 or 1)
