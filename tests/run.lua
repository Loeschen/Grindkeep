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

-- 1.5.1: Bei jedem Speichern des Bestands durch 1.5.x muessen die Plaetze
-- jedes gelesenen Fachs zum Bestand passen (Grundlage der Pruefung fuer
-- Daten aus 1.5.0, Database.LayoutMatchesItems). Gezaehlt ueber alle Tests.
local layoutChecks, layoutMismatch = 0, {}
do
    local orig = DB.SetInventorySnapshot
    DB.SetInventorySnapshot = function(...)
        local r = orig(...)
        local inv = DB.GetInventory()
        if r and inv and type(inv.tabRead) == "table" and type(inv.slots) == "table" then
            layoutChecks = layoutChecks + 1
            if not DB.LayoutMatchesItems(inv) then layoutMismatch[#layoutMismatch + 1] = layoutChecks end
        end
        return r
    end
end
local Web = GrindkeepWebExport

-- ------------------------------------------------------------
-- Mini-Testrahmen
-- ------------------------------------------------------------
local passed, failed = 0, 0
local out = io.stdout

-- GK_NUR=<Text>: nur Tests, deren Name den Text enthaelt (z. B. fuer den
-- langen Selbstangriff mit GK_ANGRIFF_LAEUFE)
local only = os.getenv("GK_NUR")
local function test(name, fn)
    if only and not name:find(only, 1, true) then return end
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
    { type = "deposit", name = "Krunolf Wackelzahn", id = 2770, count = 20, hours = 2 },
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

-- Seit 1.5.0 antwortet ein selbsttaetiger "Server" (Stub.SetServer): jede
-- Abfrage nach 0,1 s mit dem passenden Ereignis. Grindkeep liest nach der
-- Antwort erst nach einer kurzen Ruhezeit, deshalb laeuft die Uhr mit.
Stub.SetServer({ lat = 0.1 })

local function Idle()
    local S = GrindkeepScanner
    return not S.IsBusy() and not S.IsRefreshing()
end

-- Uhr laufen lassen, bis kein Einlesen mehr laeuft (hoechstens maxSec)
local function SettleIdle(maxSec)
    maxSec = maxSec or 120
    local t = 0
    repeat
        Stub.Advance(0.1)
        t = t + 0.1
    until (Idle() and t >= 0.3) or t >= maxSec
    return t
end

local function RunBankVisit()
    Stub.ResetQueries()
    Stub.Fire("GUILDBANKFRAME_OPENED")
    Stub.Advance(0.6) -- verzoegerter Scan-Start
    SettleIdle()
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
    eq(Names.Key("Testina Beispiel"), "Testina Beispiel", "ohne Realm")
    eq(Names.Key("Testina Beispiel-Testrealm"), "Testina Beispiel", "eigener Realm")
    eq(Names.Key("Anna Meier-Schulz"), "Anna Meier-Schulz", "Bindestrich im Nachnamen")
    eq(Names.Key("Anna Meier-Schulz-Testrealm"), "Anna Meier-Schulz", "Bindestrich + Realm")
    eq(Names.Key("Krunolf Wackelzahn-Fremdrealm"), "Krunolf Wackelzahn-Fremdrealm", "fremder Realm bleibt Name")
    eq(Names.Key("  Anna   Krause "), "Anna Krause", "Leerzeichen zusammengefasst, nicht entfernt")
    if not forever then
        eq(Names.Key("Krunolf-Nachbarrealm"), "Krunolf-Nachbarrealm", "verbundener Realm bleibt")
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
    eq(Names.Same("Krunolf Wackelzahn", "Krunolf Wackelzahn-Fremdrealm"), false, "fremder Realm")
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
    { name = rosterName("Krunolf Wackelzahn"), rank = 1 },
    { name = rosterName("Anna Meier-Schulz"), rank = 0 },
    { name = rosterName("Anna Krause"), rank = 8 },
    { name = rosterName(Stub.playerName), rank = 0 },
}
local Rank = Comm._RosterEntry

test("Rang: voller Name mit/ohne Realm", function()
    eq(Rank("Krunolf Wackelzahn-Testrealm"), 1, "Krunolf mit Realm")
    eq(Rank("Anna Meier-Schulz-Testrealm"), 0, "Bindestrich-Nachname")
    eq(Rank("Anna Krause"), 8, "Anna Krause")
end)

test("Rang: nur Vorname - eindeutig erkannt, mehrdeutig niedrigster Rang", function()
    eq(Rank("Krunolf-Testrealm"), 1, "Krunolf eindeutig")
    eq(Rank("Anna-Testrealm"), 8, "Anna mehrdeutig: niedrigster Rang")
end)

test("Rang: Namensvetter von fremdem Realm wird nicht erkannt", function()
    eq(Rank("Krunolf Wackelzahn-Fremdrealm"), nil, "fremder Realm")
end)

test("Gilden-Abgleich: Zuordnung nur von vertrauten Absendern", function()
    local function altMsg(twink, main, sender)
        Comm._HandleAddonMessage("ALT:" .. twink .. "=" .. main, "GUILD", sender)
        return DB.GetMain(twink)
    end
    eq(altMsg("Twink Eins", "Krunolf Wackelzahn", "Krunolf Wackelzahn-Testrealm"), "Krunolf Wackelzahn", "Offizier")
    eq(altMsg("Twink Zwei", "Krunolf Wackelzahn", "Anna-Testrealm"), "Twink Zwei", "mehrdeutige Anna (Rang 8)")
    eq(altMsg("Twink Drei", "Krunolf Wackelzahn", "Krunolf Wackelzahn-Fremdrealm"), "Twink Drei", "fremder Realm")
    eq(altMsg("Twink Vier", "Krunolf Wackelzahn", Stub.playerName .. "-Testrealm"), "Twink Vier", "eigenes Echo")
end)

test("Beute: Duplikat trotz Realm erkannt, Nachnamen getrennt", function()
    DB.SetSetting("lootTrackingEnabled", true)
    local g = DB.GetGuildData()
    local before = #g.loot
    local function remote(recipient, ts)
        GrindkeepLoot.OnRemoteLoot({ ts = ts, itemID = 19019, itemLink = Stub.Link(19019), count = 1,
            recipient = recipient, reportedBy = "Krunolf Wackelzahn" })
    end
    remote("Anna Meier-Schulz-Testrealm", Stub.now)
    remote("Anna Meier-Schulz", Stub.now + 10) -- dieselbe Vergabe
    remote("Anna Krause", Stub.now + 20)       -- andere Person
    eq(#g.loot - before, 2, "neue Loot-Eintraege")
end)

-- ------------------------------------------------------------
-- 1.5.1: Twink-Zuordnungen mit Kurznamen aus 1.4.1. Beim Laden wird nichts
-- aufgeloest; erst wenn die Gildenliste der eigenen Gilde vollstaendig wirkt
-- (gleiche Mitgliederzahl bei zwei Pruefungen), und nur ueber den Schluessel,
-- den 1.4.1 gebildet haette (Key141).
-- ------------------------------------------------------------
local fullRoster = Stub.roster
local function WithRoster(extra)
    local r = {}
    for _, e in ipairs(fullRoster) do r[#r + 1] = e end
    for _, n in ipairs(extra or {}) do r[#r + 1] = { name = rosterName(n), rank = 5 } end
    return r
end
-- Gildenliste aus rohen Namen (ohne Realm, wie im Forever-Client)
-- (der eigene Charakter steht immer in der Liste seiner Gilde)
local function RawRoster(names, withoutMe)
    local r = {}
    for _, n in ipairs(names) do r[#r + 1] = { name = n, rank = 5 } end
    if not withoutMe then r[#r + 1] = { name = Stub.playerName, rank = 0 } end
    return r
end
-- Gildenlisten-Ereignis wie im Spiel, dann Entprellung und Nachpruefung
-- (2 + 2 Sekunden) ablaufen lassen
local function RosterEvent(times)
    for _ = 1, times or 1 do Stub.Fire("GUILD_ROSTER_UPDATE") end
    Stub.Advance(5)
end
-- Neue "Sitzung": Daten laden wie beim Einloggen (ADDON_LOADED), Hinweis
-- wieder frei
-- keepMarks: dauerhafte Merker "nicht eindeutig" aus dem vorigen Test behalten
local function LoadSession(alts, schema, keepMarks)
    local g = DB.GetGuildData()
    g.alts = alts
    if not keepMarks then g.unclearShortAlts = nil end
    GrindkeepDB.schemaVersion = schema
    DB.altState.hinted = false
    Stub.printed = {}
    DB.OnLoad()
    return g
end
local function Printed(key)
    local head = GrindkeepLocale[key]:match("^(.-)%%s") or GrindkeepLocale[key]
    for _, line in ipairs(Stub.printed) do
        local at = line:find(head, 1, true)
        if at then return line:sub(at + #head) end
    end
    return nil
end
local function AltsText(g)
    local keys = {}
    for k, v in pairs(g.alts) do keys[#keys + 1] = k .. "=" .. v end
    table.sort(keys)
    return table.concat(keys, ";")
end
-- Eigene Vorgaenge und Loot fuer einen Test, danach zurueck
local function WithTx(players, fn)
    local g = DB.GetGuildData()
    local savedTx, savedLoot = g.transactions, g.loot
    g.transactions, g.loot = {}, {}
    for i, p in ipairs(players) do
        g.transactions[i] = { id = 900000 + i, ts = Stub.now - i, player = p, kind = "item", action = "withdraw",
            itemID = 2770, count = 1, tab = 1 }
    end
    local ok, err = pcall(fn, g)
    g.transactions, g.loot = savedTx, savedLoot
    DB.RebuildSummaries(g)
    g.alts = {}
    Stub.roster = fullRoster
    if not ok then error(err, 0) end
end

test("1.5.1: Key141 bildet den Schluessel genau wie 1.4.1", function()
    -- Werte aus Database.NameKey von 1.4.1 (eigener Realm: Testrealm)
    local cases = {
        { "Anna Krause", "Anna" },
        { "Anna Meier-Schulz", "Anna-Schulz" },
        { "Anna Krause-Testrealm", "Anna" },
        { "Anna Meier-Schulz-Testrealm", "Anna" },
        { "Anna Krause-Fremdrealm", "Anna-Fremdrealm" },
        { "Anna Krause-Fremd Realm", "Anna-FremdRealm" },
        { "Krunolf", "Krunolf" },
        { "Krunolf-Testrealm", "Krunolf" },
        { "  Anna   Krause  ", "Anna" },
        { "Gro'mash Blutfaust", "Gro'mash" },
        { "Ülfrida Zornherz", "Ülfrida" },
        { "Ülfrida Zorn-Herz", "Ülfrida-Herz" },
    }
    for _, c in ipairs(cases) do eq(DB.Key141(c[1]), c[2], c[1]) end
    eq(DB.Key141("?"), nil, "?")
    eq(DB.Key141(""), nil, "leer")
end)

test("1.5.1: Daten aus 1.4.1 (Schema 5): Laden loest nichts auf, auch mit Gildenliste", function()
    Stub.roster = WithRoster({ "Kleinkrunz Wackelzahn" })
    local g = LoadSession({ ["Kleinkrunz"] = "Krunolf", ["Kettchen"] = "Kleinkrunz" }, 5)
    eq(GrindkeepDB.schemaVersion, 6, "Schema")
    eq(AltsText(g), "Kettchen=Krunolf;Kleinkrunz=Krunolf", "nach dem Laden nur geordnet, Kurznamen bleiben")
    eq(#Stub.printed, 0, "kein Hinweis beim Laden")
    RosterEvent()
    eq(DB.GetMain("Kleinkrunz Wackelzahn"), "Krunolf Wackelzahn", "nach der Gildenliste aufgeloest")
    eq(AltsText(g), "Kettchen=Krunolf Wackelzahn;Kleinkrunz Wackelzahn=Krunolf Wackelzahn", "Endstand")
    eq(Printed("CORE_ALTS_UNMATCHED"), "Kettchen", "Hinweis nur mit dem, was offen bleibt")
    g.alts = {}
    Stub.roster = fullRoster
end)

test("1.5.1: Daten aus 1.4.1 (Schema 5), Gildenliste beim Laden leer, danach geliefert", function()
    Stub.roster = {}
    local g = LoadSession({ ["Kleinkrunz"] = "Krunolf" }, 5)
    eq(GrindkeepDB.schemaVersion, 6, "Schema")
    eq(DB.GetMain("Kleinkrunz Wackelzahn"), "Kleinkrunz Wackelzahn", "vor der Gildenliste noch ohne Main")
    RosterEvent() -- Gildenliste noch leer: nichts
    eq(g.alts["Kleinkrunz"] ~= nil, true, "Kurzname wartet")
    Stub.roster = WithRoster({ "Kleinkrunz Wackelzahn" })
    RosterEvent()
    eq(DB.GetMain("Kleinkrunz Wackelzahn"), "Krunolf Wackelzahn", "Zuordnung wirkt")
    eq(g.alts["Kleinkrunz"], nil, "Kurzname entfernt")
    eq(Printed("CORE_ALTS_AMBIGUOUS"), nil, "kein Hinweis: nichts offen")
    eq(Printed("CORE_ALTS_UNMATCHED"), nil, "kein Hinweis: nichts offen")
    eq(DB.ShortAltsOpen(), false, "danach nichts mehr offen")
    g.alts = {}
    Stub.roster = fullRoster
end)

test("1.5.1: Daten, die 1.5.0 schon umgestellt hat (Schema 6, Kurzname steht noch)", function()
    Stub.roster = {}
    local g = LoadSession({ ["Kleinkrunz"] = "Krunolf Wackelzahn" }, 6)
    eq(g.alts["Kleinkrunz"], "Krunolf Wackelzahn", "Laden allein aendert nichts")
    Stub.roster = WithRoster({ "Kleinkrunz Wackelzahn" })
    RosterEvent()
    eq(DB.GetMain("Kleinkrunz Wackelzahn"), "Krunolf Wackelzahn", "Zuordnung wirkt")
    eq(AltsText(g), "Kleinkrunz Wackelzahn=Krunolf Wackelzahn", "nur noch voller Name")
    g.alts = {}
    Stub.roster = fullRoster
end)

test("1.5.1: gleicher Vorname - Anna (ohne Vorgaenge) und Anna Meier-Schulz, Gildenliste beim Laden leer", function()
    WithTx({ "Anna Meier-Schulz", "Brakk Felsbrecher", "Mara Funkenflug", "Krunolf Wackelzahn" }, function()
        Stub.roster = {}
        -- so speicherte 1.4.1: SetAlt("Anna Krause", "Brakk Felsbrecher") und
        -- SetAlt("Anna Meier-Schulz", "Mara Funkenflug")
        local g = LoadSession({ ["Anna"] = "Brakk", ["Anna-Schulz"] = "Mara" }, 5)
        eq(AltsText(g), "Anna-Schulz=Mara;Anna=Brakk", "nach dem Laden unveraendert")
        RosterEvent()
        eq(AltsText(g), "Anna-Schulz=Mara;Anna=Brakk", "Gildenliste leer: unveraendert")
        Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Anna Krause", "Anna Meier-Schulz", "Brakk Felsbrecher",
            "Mara Funkenflug" })
        RosterEvent()
        eq(AltsText(g), "Anna Krause=Brakk Felsbrecher;Anna Meier-Schulz=Mara Funkenflug", "beide richtig, nichts geloescht")
        eq(DB.GetMain("Anna Krause"), "Brakk Felsbrecher", "Anna Krause")
        eq(DB.GetMain("Anna Meier-Schulz"), "Mara Funkenflug", "Anna Meier-Schulz")
        eq(Printed("CORE_ALTS_RESOLVED"), "Anna Krause \226\134\146 Brakk Felsbrecher; Anna Meier-Schulz \226\134\146 Mara Funkenflug",
            "jede Aufloesung genannt")
        eq(Printed("CORE_ALTS_AMBIGUOUS"), nil, "kein Hinweis: nichts offen")
        eq(Printed("CORE_ALTS_UNMATCHED"), nil, "kein Hinweis: nichts offen")
    end)
end)

test("1.5.1: Anna Krause fehlt in Gildenliste und Bank: Anna bleibt, nie auf Anna Meier-Schulz geraten", function()
    WithTx({ "Anna Meier-Schulz", "Brakk Felsbrecher", "Mara Funkenflug" }, function()
        Stub.roster = RawRoster({ "Anna Meier-Schulz", "Brakk Felsbrecher", "Mara Funkenflug" })
        local g = LoadSession({ ["Anna"] = "Brakk", ["Anna-Schulz"] = "Mara" }, 5)
        RosterEvent()
        eq(AltsText(g), "Anna Meier-Schulz=Mara Funkenflug;Anna=Brakk Felsbrecher", "Anna bleibt als Kurzname")
        eq(DB.GetMain("Anna Meier-Schulz"), "Mara Funkenflug", "Anna Meier-Schulz richtig")
        eq(Printed("CORE_ALTS_UNMATCHED"), "Anna", "Hinweis ohne Treffer")
        eq(Printed("CORE_ALTS_AMBIGUOUS"), nil, "kein zweiter Hinweis")
    end)
end)

test("1.5.1: Gildenliste in Teilen - aufgeloest erst bei stabiler Zahl, Hinweis mit dem Endstand", function()
    WithTx({ "Krunolf Wackelzahn" }, function()
        Stub.roster = {}
        local g = LoadSession({ ["Kleinkrunz"] = "Krunolf", ["Geistling"] = "Krunolf" }, 5)
        local runs = DB.altState.runs
        Stub.roster = RawRoster({ "Krunolf Wackelzahn" })
        Stub.Fire("GUILD_ROSTER_UPDATE")
        Stub.Advance(2.5) -- erste Pruefung: 1 Mitglied, noch nicht bestaetigt
        eq(DB.altState.runs, runs, "nach Teil 1 kein Versuch")
        Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Anna Krause", "Kleinkrunz Wackelzahn" })
        Stub.Fire("GUILD_ROSTER_UPDATE")
        Stub.Advance(2) -- zweite Pruefung: 3 Mitglieder, anders als zuvor
        eq(DB.altState.runs, runs, "Zahl geaendert: noch kein Versuch")
        eq(#Stub.printed, 0, "noch kein Hinweis")
        Stub.Advance(2) -- dritte Pruefung: Zahl gleich
        eq(DB.altState.runs, runs + 1, "jetzt ein Versuch")
        eq(AltsText(g), "Geistling=Krunolf Wackelzahn;Kleinkrunz Wackelzahn=Krunolf Wackelzahn", "Endstand")
        eq(Printed("CORE_ALTS_UNMATCHED"), "Geistling", "Hinweis nennt nur, was offen bleibt")
        eq(Stub.PendingTimers(), 0, "danach nichts mehr eingeplant")
    end)
end)

test("1.5.1: zwei Gilden in den Daten - nur die eigene wird aufgeloest, mit ihrer Gildenliste", function()
    local otherKey = "Zweite Gilde-" .. Stub.realm
    local savedInfo = _G.GetGuildInfo
    local ok, err = pcall(function()
        GrindkeepDB.guilds[otherKey] = nil
        local other = DB.EnsureGuildData(otherKey)
        other.alts = { ["Kleinkrunz"] = "Zoltan" }
        Stub.roster = WithRoster({ "Kleinkrunz Wackelzahn", "Zoltan Schattenfell" })
        local g = LoadSession({ ["Kleinkrunz"] = "Krunolf" }, 5)
        eq(AltsText(other), "Kleinkrunz=Zoltan", "andere Gilde nach dem Laden unberuehrt")
        RosterEvent()
        eq(AltsText(g), "Kleinkrunz Wackelzahn=Krunolf Wackelzahn", "eigene Gilde aufgeloest")
        eq(AltsText(other), "Kleinkrunz=Zoltan", "andere Gilde unberuehrt, nicht mit fremder Gildenliste")
        -- Einloggen mit einem Charakter der anderen Gilde
        _G.GetGuildInfo = function() return "Zweite Gilde", "Mitglied", 3, nil end
        Stub.roster = RawRoster({ "Zoltan Schattenfell", "Kleinkrunz Grauhaar", "Brakk Steinfaust" })
        LoadSession(other.alts, 6)
        RosterEvent()
        eq(AltsText(other), "Kleinkrunz Grauhaar=Zoltan Schattenfell", "andere Gilde mit ihrer eigenen Gildenliste")
        eq(AltsText(g), "Kleinkrunz Wackelzahn=Krunolf Wackelzahn", "eigene Gilde bleibt")
    end)
    _G.GetGuildInfo = savedInfo
    GrindkeepDB.guilds[otherKey] = nil
    DB.GetGuildData().alts = {}
    Stub.roster = fullRoster
    if not ok then error(err, 0) end
end)

test("1.5.1: 1.4.1-Schluessel mit Bindestrich-Nachnamen (Anna-Schulz)", function()
    Stub.roster = WithRoster()
    local g = LoadSession({ ["Anna-Schulz"] = "Krunolf" }, 6)
    RosterEvent()
    eq(AltsText(g), "Anna Meier-Schulz=Krunolf Wackelzahn", "Anna-Schulz ist Anna Meier-Schulz")
    eq(DB.GetMain("Anna Meier-Schulz"), "Krunolf Wackelzahn", "Zuordnung wirkt")
    eq(DB.GetMain("Anna Krause"), "Anna Krause", "die andere Anna bleibt frei")
    g.alts = {}
end)

test("1.5.1: nicht eindeutiger Kurzname bleibt, Hinweis einmal nach der Gildenliste", function()
    Stub.roster = {}
    local g = LoadSession({ ["Rolf"] = "Krunolf Wackelzahn" }, 6)
    eq(Printed("CORE_ALTS_AMBIGUOUS"), nil, "kein Hinweis vor der Gildenliste")
    Stub.roster = WithRoster({ "Rolf Eisenfaust", "Rolf Sturmwind" })
    RosterEvent()
    eq(g.alts["Rolf"], "Krunolf Wackelzahn", "bleibt stehen, nicht geraten")
    eq(Printed("CORE_ALTS_AMBIGUOUS"), "Rolf", "Hinweis nennt den Namen")
    eq(Printed("CORE_ALTS_UNMATCHED"), nil, "nicht als 'ohne Treffer' gemeldet")
    Stub.printed = {}
    Stub.roster = WithRoster({ "Rolf Eisenfaust", "Rolf Sturmwind", "Mara Funkenflug" }) -- Gildenliste aendert sich
    RosterEvent()
    eq(Printed("CORE_ALTS_AMBIGUOUS"), nil, "nur einmal je Sitzung")
    g.alts = {}
    Stub.roster = fullRoster
end)

test("1.5.1: Name nirgends gefunden bleibt, eigener Hinweis", function()
    Stub.roster = WithRoster({ "Rolf Eisenfaust", "Rolf Sturmwind" })
    local g = LoadSession({ ["Geistling"] = "Krunolf Wackelzahn", ["Rolf"] = "Krunolf Wackelzahn" }, 6)
    RosterEvent()
    eq(g.alts["Geistling"], "Krunolf Wackelzahn", "bleibt stehen")
    eq(Printed("CORE_ALTS_UNMATCHED"), "Geistling", "Hinweis ohne Treffer")
    eq(Printed("CORE_ALTS_AMBIGUOUS"), "Rolf", "Hinweis nicht eindeutig")
    truthy(GrindkeepLocale["CORE_ALTS_UNMATCHED"] ~= "CORE_ALTS_UNMATCHED", "Text vorhanden")
    g.alts = {}
    Stub.roster = fullRoster
end)

test("1.5.1: vorhandene Zuordnung unter dem vollen Namen - gleicher Main: zusammengelegt", function()
    Stub.roster = {}
    local g = LoadSession({ ["Kleinkrunz"] = "Krunolf", ["Kleinkrunz Wackelzahn"] = "Krunolf Wackelzahn" }, 6)
    Stub.roster = WithRoster({ "Kleinkrunz Wackelzahn" })
    RosterEvent()
    eq(AltsText(g), "Kleinkrunz Wackelzahn=Krunolf Wackelzahn", "dieselbe Aussage nur einmal")
    eq(#Stub.printed, 0, "kein Hinweis")
    g.alts = {}
    Stub.roster = fullRoster
end)

test("1.5.1: vorhandene Zuordnung unter dem vollen Namen - anderer Main: nichts geloescht, Hinweis", function()
    Stub.roster = {}
    local g = LoadSession({ ["Kleinkrunz"] = "Anna Krause", ["Kleinkrunz Wackelzahn"] = "Krunolf Wackelzahn" }, 6)
    Stub.roster = WithRoster({ "Kleinkrunz Wackelzahn" })
    RosterEvent()
    eq(AltsText(g), "Kleinkrunz Wackelzahn=Krunolf Wackelzahn;Kleinkrunz=Anna Krause", "beide Aussagen bleiben")
    eq(Printed("CORE_ALTS_AMBIGUOUS"), "Kleinkrunz", "Hinweis nicht eindeutig")
    g.alts = {}
    Stub.roster = fullRoster
end)

test("1.5.1: von 1.5.0 falsch umgestellte Zuordnung wird nicht ueberschrieben, toter Eintrag bleibt", function()
    WithTx({ "Anna Meier-Schulz", "Brakk Felsbrecher", "Mara Funkenflug" }, function()
        Stub.roster = {}
        -- so hinterliess 1.5.0 den Fall oben (Gildenliste beim Laden leer)
        local g = LoadSession({ ["Anna Meier-Schulz"] = "Brakk Felsbrecher", ["Anna-Schulz"] = "Mara Funkenflug" }, 6)
        Stub.roster = RawRoster({ "Anna Krause", "Anna Meier-Schulz", "Brakk Felsbrecher", "Mara Funkenflug" })
        RosterEvent()
        eq(AltsText(g), "Anna Meier-Schulz=Brakk Felsbrecher;Anna-Schulz=Mara Funkenflug", "nichts geloescht")
        eq(Printed("CORE_ALTS_AMBIGUOUS"), "Anna-Schulz", "Hinweis nennt den Eintrag")
    end)
end)

test("1.5.1: zwei Kurznamen auf denselben vollen Namen: nur bei gleichem Main zusammengelegt", function()
    -- Mit eigenem Realm am Namen bildete 1.4.1 fuer Anna Meier-Schulz den
    -- Schluessel "Anna", ohne Realm "Anna-Schulz"; Anna Krause gibt es hier nicht
    WithTx({ "Anna Meier-Schulz-" .. Stub.realm, "Brakk Felsbrecher", "Mara Funkenflug" }, function()
        Stub.roster = RawRoster({ "Anna Meier-Schulz", "Brakk Felsbrecher", "Mara Funkenflug" })
        local g = LoadSession({ ["Anna"] = "Brakk", ["Anna-Schulz"] = "Mara" }, 6)
        RosterEvent()
        eq(AltsText(g), "Anna-Schulz=Mara Funkenflug;Anna=Brakk Felsbrecher", "verschiedener Main: beide bleiben")
        eq(Printed("CORE_ALTS_AMBIGUOUS"), "Anna, Anna-Schulz", "Hinweis nennt beide")
        g = LoadSession({ ["Anna"] = "Brakk", ["Anna-Schulz"] = "Brakk" }, 6)
        RosterEvent()
        eq(AltsText(g), "Anna Meier-Schulz=Brakk Felsbrecher", "gleicher Main: zusammengelegt")
        eq(Printed("CORE_ALTS_RESOLVED"), "Anna Meier-Schulz \226\134\146 Brakk Felsbrecher", "Aufloesung genannt")
        eq(Printed("CORE_ALTS_AMBIGUOUS"), nil, "kein Hinweis")
    end)
end)

local ARROW = " \226\134\146 "

test("1.5.1: Gildenliste mit Luecken (Zahl stimmt, Namen fehlen noch): erst aufloesen, wenn alle da sind", function()
    WithTx({ "Krunolf Wackelzahn" }, function()
        local names = { "Lena Graumähne", "Krunolf Wackelzahn", "Brakk Felsbrecher", "Lena Funke" }
        Stub.roster = RawRoster(names)
        local filled = false
        local orig = _G.GetGuildRosterInfo
        _G.GetGuildRosterInfo = function(i)
            if i >= 4 and not filled then return nil end -- Lena Funke und der eigene Charakter fehlen noch
            return orig(i)
        end
        local ok, err = pcall(function()
            local g = LoadSession({ ["Lena"] = "Krunolf Wackelzahn" }, 6)
            local runs = DB.altState.runs
            RosterEvent()
            Stub.Advance(10)
            eq(DB.altState.runs, runs, "mit Luecken kein Versuch")
            eq(AltsText(g), "Lena=Krunolf Wackelzahn", "nichts aufgeloest")
            eq(Stub.PendingTimers(), 0, "nach hoechstens 5 Pruefungen kein Timer mehr")
            filled = true -- gleiche Zahl, jetzt mit allen Namen
            RosterEvent()
            eq(DB.altState.runs, runs + 1, "danach ein Versuch, obwohl die Zahl gleich blieb")
            eq(AltsText(g), "Lena=Krunolf Wackelzahn", "zwei Lenas: nicht eindeutig, nicht Lena Graumähne")
            eq(Printed("CORE_ALTS_AMBIGUOUS"), "Lena", "Hinweis")
            eq(Stub.PendingTimers(), 0, "danach nichts mehr eingeplant")
        end)
        _G.GetGuildRosterInfo = orig
        if not ok then error(err, 0) end
    end)
end)

test("1.5.1: eigener Charakter fehlt in der Gildenliste, sonst vollstaendig und stabil: wird aufgeloest und genannt", function()
    WithTx({ "Krunolf Wackelzahn" }, function()
        Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Kleinkrunz Wackelzahn" }, true)
        local g = LoadSession({ ["Kleinkrunz"] = "Krunolf Wackelzahn" }, 6)
        RosterEvent()
        eq(AltsText(g), "Kleinkrunz Wackelzahn=Krunolf Wackelzahn", "aufgeloest")
        eq(Printed("CORE_ALTS_RESOLVED"), "Kleinkrunz Wackelzahn \226\134\146 Krunolf Wackelzahn", "genannt")
    end)
end)

test("1.5.1: jede Aufloesung wird genannt, auch in spaeteren Durchgaengen nach dem Hinweis", function()
    WithTx({ "Krunolf Wackelzahn" }, function()
        Stub.roster = RawRoster({ "Krunolf Wackelzahn" })
        local g = LoadSession({ ["Kleinkrunz"] = "Krunolf", ["Geistling"] = "Krunolf" }, 5)
        RosterEvent()
        eq(Printed("CORE_ALTS_UNMATCHED"), "Geistling, Kleinkrunz", "erster Hinweis")
        -- der Main "Krunolf" wurde voll: auch das ist eine Umstellung und wird genannt
        eq(Printed("CORE_ALTS_RESOLVED"), "Geistling" .. ARROW .. "Krunolf Wackelzahn; Kleinkrunz" .. ARROW .. "Krunolf Wackelzahn",
            "Main-Umstellung genannt")
        Stub.printed = {}
        Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Kleinkrunz Wackelzahn" })
        RosterEvent()
        eq(Printed("CORE_ALTS_RESOLVED"), "Kleinkrunz Wackelzahn" .. ARROW .. "Krunolf Wackelzahn", "spaeter nachgeholt und genannt")
        eq(Printed("CORE_ALTS_UNMATCHED"), nil, "offener Hinweis nicht wiederholt")
        Stub.printed = {}
        Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Kleinkrunz Wackelzahn", "Mara Funkenflug" })
        RosterEvent()
        eq(#Stub.printed, 0, "nichts doppelt genannt")
        eq(AltsText(g), "Geistling=Krunolf Wackelzahn;Kleinkrunz Wackelzahn=Krunolf Wackelzahn", "Endstand")
    end)
end)

test("1.5.1: viele Aufloesungen auf mehrere Zeilen verteilt, ohne |", function()
    WithTx({ "Krunolf Wackelzahn" }, function()
        local alts, names = {}, { "Krunolf Wackelzahn" }
        for _, v in ipairs({ "Aaron", "Bert", "Carla", "Dana", "Emil", "Frida" }) do
            alts[v] = "Krunolf Wackelzahn"
            names[#names + 1] = v .. " Wackelzahn"
        end
        Stub.roster = RawRoster(names)
        LoadSession(alts, 6)
        RosterEvent()
        local head = GrindkeepLocale["CORE_ALTS_RESOLVED"]:match("^(.-)%%s")
        local lines = {}
        for _, l in ipairs(Stub.printed) do
            if l:find(head, 1, true) then lines[#lines + 1] = l end
        end
        eq(#lines, 2, "zwei Zeilen")
        truthy(lines[1]:find("Emil Wackelzahn" .. ARROW .. "Krunolf Wackelzahn", 1, true), "erste Zeile mit fuenf")
        truthy(lines[2]:find("Frida Wackelzahn" .. ARROW .. "Krunolf Wackelzahn", 1, true), "zweite Zeile")
        for _, l in ipairs(lines) do
            local body = l:gsub("^|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "", 1)
            eq(body:find("|", 1, true), nil, "kein | im Text")
        end
    end)
end)

test("1.5.1: einmal nicht eindeutig bleibt Handarbeit, auch nach Austritt und in spaeteren Sitzungen", function()
    WithTx({ "Krunolf Wackelzahn" }, function()
        Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Lena Graumähne", "Lena Funke" })
        local g = LoadSession({ ["Lena"] = "Krunolf Wackelzahn" }, 6)
        RosterEvent()
        eq(Printed("CORE_ALTS_AMBIGUOUS"), "Lena", "nicht eindeutig")
        eq(g.unclearShortAlts and g.unclearShortAlts["Lena"], true, "dauerhaft gemerkt")
        Stub.printed = {}
        Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Lena Graumähne" }) -- Lena Funke tritt aus
        RosterEvent()
        eq(AltsText(g), "Lena=Krunolf Wackelzahn", "nicht still Lena Graumähne")
        eq(Printed("CORE_ALTS_RESOLVED"), nil, "keine Aufloesung")
        -- neue Sitzung: Merker bleibt, Hinweis wieder
        LoadSession(g.alts, 6, true)
        RosterEvent()
        eq(AltsText(g), "Lena=Krunolf Wackelzahn", "auch in der naechsten Sitzung")
        eq(Printed("CORE_ALTS_AMBIGUOUS"), "Lena", "weiter im Hinweis")
        -- von Hand bereinigt: Merker weg
        SlashCmdList.GRINDKEEP("alt Lena Funke = Krunolf Wackelzahn")
        eq(g.unclearShortAlts and g.unclearShortAlts["Lena"], true, "Kurzname steht noch: Merker bleibt")
        SlashCmdList.GRINDKEEP("unalt Lena")
        eq(g.unclearShortAlts, nil, "Merker weg")
        eq(AltsText(g), "Lena Funke=Krunolf Wackelzahn", "Endstand")
    end)
end)

test("1.5.1: Kurzname als Main laesst sich mit den Befehlen berichtigen", function()
    WithTx({ "Krunolf Wackelzahn" }, function()
        Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Rolf Eisenfaust", "Tobi Altmann" })
        local g = LoadSession({ ["Rolf"] = "Ohneort", ["Tobi"] = "Ohneort" }, 6)
        RosterEvent()
        eq(AltsText(g), "Rolf Eisenfaust=Ohneort;Tobi Altmann=Ohneort", "Main bleibt Kurzname")
        eq(Printed("CORE_ALTS_UNMATCHED"), "Ohneort", "Main genannt")
        SlashCmdList.GRINDKEEP("alt Rolf Eisenfaust = Krunolf Wackelzahn")
        SlashCmdList.GRINDKEEP("unalt Tobi Altmann")
        eq(AltsText(g), "Rolf Eisenfaust=Krunolf Wackelzahn", "berichtigt, Kurzname weg")
        eq(DB.ShortAltsOpen(), false, "nichts mehr offen")
    end)
end)

-- Kein Durchgang entfernt eine Zuordnung, ausser beim Zusammenlegen mit
-- einer gleichen (derselbe Twink, derselbe Main)
local function NothingLost(before, g)
    local function fullOf(name)
        if name:find(" ", 1, true) then return name end
        for a, m in pairs(g.alts) do
            if a:find(" ", 1, true) and DB.Key141(a) == name then return a end
            if m:find(" ", 1, true) and DB.Key141(m) == name then return m end
        end
        return name
    end
    for k, v in pairs(before) do
        if g.alts[k] == nil then
            local full = fullOf(k)
            truthy(full ~= k and g.alts[full] ~= nil
                and DB.Key141(DB.GetMain(full)) == DB.Key141(DB.GetMain(fullOf(v))),
                "Zuordnung " .. k .. " -> " .. v .. " ging verloren")
        end
    end
end

test("1.5.1: Aufloesung wuerde einen Kreis bilden (Main getauscht): nichts geht verloren", function()
    WithTx({ "Krunolf Wackelzahn" }, function()
        -- 1.4.1: Pip Kleinfuss Twink von Zorro Nachtwind; danach Main getauscht
        Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Pip Kleinfuss", "Zorro Nachtwind" })
        local alts = { ["Pip"] = "Zorro", ["Zorro Nachtwind"] = "Pip Kleinfuss" }
        local before = { ["Pip"] = "Zorro", ["Zorro Nachtwind"] = "Pip Kleinfuss" }
        local g = LoadSession(alts, 6)
        RosterEvent()
        eq(AltsText(g), "Pip=Zorro;Zorro Nachtwind=Pip Kleinfuss", "beide Zuordnungen bleiben")
        eq(Printed("CORE_ALTS_AMBIGUOUS"), "Pip, Zorro", "Kurznamen als nicht eindeutig gemeldet")
        eq(g.unclearShortAlts and g.unclearShortAlts["Pip"], true, "dauerhaft gemerkt")
        NothingLost(before, g)
        -- ebenso mit vertauschten Rollen
        before = { ["Kleinkrunz"] = "Krunolf", ["Krunolf Wackelzahn"] = "Kleinkrunz Wackelzahn" }
        Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Kleinkrunz Wackelzahn" })
        g = LoadSession({ ["Kleinkrunz"] = "Krunolf", ["Krunolf Wackelzahn"] = "Kleinkrunz Wackelzahn" }, 6)
        RosterEvent()
        eq(AltsText(g), "Kleinkrunz=Krunolf;Krunolf Wackelzahn=Kleinkrunz Wackelzahn", "beide bleiben")
        eq(Printed("CORE_ALTS_AMBIGUOUS"), "Kleinkrunz, Krunolf", "nicht eindeutig")
        NothingLost(before, g)
    end)
end)

test("1.5.1: Zusammenlegen mit gleicher Zuordnung ist das einzige Entfernen", function()
    WithTx({ "Krunolf Wackelzahn" }, function()
        Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Kleinkrunz Wackelzahn", "Twinkie Wackelzahn" })
        local before = { ["Kleinkrunz"] = "Krunolf", ["Kleinkrunz Wackelzahn"] = "Krunolf Wackelzahn",
            ["Twinkie"] = "Kleinkrunz", ["Kettchen"] = "Twinkie" }
        local alts = {}
        for k, v in pairs(before) do alts[k] = v end
        local g = LoadSession(alts, 6)
        RosterEvent()
        eq(g.alts["Kleinkrunz"], nil, "zusammengelegt")
        eq(g.alts["Kleinkrunz Wackelzahn"], "Krunolf Wackelzahn", "gleiche Aussage bleibt")
        eq(DB.GetMain("Twinkie Wackelzahn"), "Krunolf Wackelzahn", "Kette aufgeloest")
        NothingLost(before, g)
    end)
end)

test("1.5.1: dauerhafte Luecke in der Gildenliste: hoechstens 5 Pruefungen je Ereignis, kein Dauerlauf", function()
    WithTx({ "Krunolf Wackelzahn" }, function()
        Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Lena Graumähne", "Kleinkrunz Wackelzahn" })
        local orig = _G.GetGuildRosterInfo
        local calls = 0
        _G.GetGuildRosterInfo = function(i)
            calls = calls + 1
            if i == 2 then return nil end
            return orig(i)
        end
        local ok, err = pcall(function()
            local g = LoadSession({ ["Kleinkrunz"] = "Krunolf Wackelzahn" }, 6)
            Stub.Fire("GUILD_ROSTER_UPDATE")
            Stub.Advance(600)
            local members = #Stub.roster
            truthy(calls <= (DB.ALT_GAP_TRIES + 1) * members, "hoechstens 5 volle Lesungen (" .. calls .. " Abrufe)")
            eq(Stub.PendingTimers(), 0, "kein Timer mehr")
            eq(AltsText(g), "Kleinkrunz=Krunolf Wackelzahn", "nichts aufgeloest")
            calls = 0
            Stub.Fire("GUILD_ROSTER_UPDATE")
            Stub.Advance(600)
            truthy(calls > 0 and calls <= (DB.ALT_GAP_TRIES + 1) * members, "nach neuem Ereignis wieder hoechstens 5")
            eq(Stub.PendingTimers(), 0, "wieder kein Timer")
        end)
        _G.GetGuildRosterInfo = orig
        if not ok then error(err, 0) end
    end)
end)

test("1.5.1: Chat-Zeile scheitert: Aufloesung wird im naechsten Durchgang noch einmal gemeldet", function()
    WithTx({ "Krunolf Wackelzahn" }, function()
        Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Kleinkrunz Wackelzahn" })
        local g = LoadSession({ ["Kleinkrunz"] = "Krunolf Wackelzahn" }, 6)
        local op = _G.print
        local n = 0
        _G.print = function(...)
            n = n + 1
            if n == 1 then error("Chat kaputt") end
            return op(...)
        end
        local ok, err = pcall(function()
            RosterEvent()
            eq(Printed("CORE_ALTS_RESOLVED"), nil, "erste Zeile ging verloren")
            eq(AltsText(g), "Kleinkrunz Wackelzahn=Krunolf Wackelzahn", "aufgeloest")
            RosterEvent() -- naechstes Gildenlisten-Ereignis
            eq(Printed("CORE_ALTS_RESOLVED"), "Kleinkrunz Wackelzahn \226\134\146 Krunolf Wackelzahn", "nachgemeldet")
            Stub.printed = {}
            table.insert(g.transactions, { id = 990011, ts = Stub.now, player = "Krunolf Wackelzahn", kind = "item",
                action = "deposit", itemID = 2770, count = 1, tab = 1 })
            RosterEvent()
            eq(Printed("CORE_ALTS_RESOLVED"), nil, "nur einmal erfolgreich gemeldet")
        end)
        _G.print = op
        if not ok then error(err, 0) end
    end)
end)

-- Zweite Gilde fuer die Wechsel-Tests: fn(other) mit Daten der zweiten Gilde
local function WithSecondGuild(fn)
    local otherKey = "Zweite Gilde-" .. Stub.realm
    local savedInfo, savedInGuild = _G.GetGuildInfo, _G.IsInGuild
    GrindkeepDB.guilds[otherKey] = nil
    local other = DB.EnsureGuildData(otherKey)
    local ok, err = pcall(fn, other)
    _G.GetGuildInfo, _G.IsInGuild = savedInfo, savedInGuild
    GrindkeepDB.guilds[otherKey] = nil
    DB.GetGuildData().alts = {}
    Stub.roster = fullRoster
    if not ok then error(err, 0) end
end
local function InSecondGuild() _G.GetGuildInfo = function() return "Zweite Gilde", "Mitglied", 3, nil end end

test("1.5.1: Realm kommt erst spaeter (kein echter Gildenwechsel): wird aufgeloest und genannt", function()
    -- das Zusammenlegen der Tabelle ohne Realm vergibt IDs neu: Gildendaten
    -- danach vollstaendig zuruecksetzen
    local real = DB.GetGuildData()
    local savedFields = {}
    for k, v in pairs(real) do savedFields[k] = v end
    WithTx({ "Krunolf Wackelzahn" }, function()
        local savedRealm = _G.GetNormalizedRealmName
        local ok, err = pcall(function()
            local g = LoadSession({ ["Kleinkrunz"] = "Krunolf Wackelzahn" }, 6)
            Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Kleinkrunz Wackelzahn" })
            _G.GetNormalizedRealmName = function() return nil end
            Stub.Fire("GUILD_ROSTER_UPDATE") -- Schluessel noch ohne Realm
            _G.GetNormalizedRealmName = savedRealm
            RosterEvent()
            eq(AltsText(DB.GetGuildData()), "Kleinkrunz Wackelzahn=Krunolf Wackelzahn", "aufgeloest")
            eq(Printed("CORE_ALTS_RESOLVED"), "Kleinkrunz Wackelzahn \226\134\146 Krunolf Wackelzahn", "genannt")
        end)
        _G.GetNormalizedRealmName = savedRealm
        GrindkeepDB.guilds["Die Grindgilde"] = nil
        if not ok then error(err, 0) end
    end)
    for k in pairs(real) do real[k] = nil end
    for k, v in pairs(savedFields) do real[k] = v end
    real.alts = {}
end)

test("1.5.1: echter Gildenwechsel A nach B in der Sitzung: in B nichts, nach /reload schon", function()
    WithSecondGuild(function(other)
        other.alts = { ["Kleinkrunz"] = "Zoltan Schattenfell" }
        Stub.roster = RawRoster({ "Krunolf Wackelzahn", "Kleinkrunz Wackelzahn" })
        LoadSession({ ["Geistling"] = "Krunolf Wackelzahn" }, 6)
        RosterEvent()
        eq(Printed("CORE_ALTS_UNMATCHED"), "Geistling", "Hinweis erste Gilde")
        Stub.printed = {}
        InSecondGuild()
        RosterEvent() -- noch die Liste der ersten Gilde
        Stub.roster = RawRoster({ "Zoltan Schattenfell", "Kleinkrunz Grauhaar" })
        RosterEvent()
        Stub.Advance(10)
        eq(AltsText(other), "Kleinkrunz=Zoltan Schattenfell", "in dieser Sitzung nichts aufgeloest")
        eq(#Stub.printed, 0, "kein Hinweis fuer die neue Gilde")
        eq(Stub.PendingTimers(), 0, "kein Timer")
        LoadSession(other.alts, 6) -- /reload in der zweiten Gilde
        RosterEvent()
        eq(AltsText(other), "Kleinkrunz Grauhaar=Zoltan Schattenfell", "nach /reload aufgeloest")
    end)
end)

test("1.5.1: Gildenwechsel A, keine Gilde, B: in B nichts in dieser Sitzung", function()
    WithSecondGuild(function(other)
        other.alts = { ["Kleinkrunz"] = "Zoltan Schattenfell" }
        Stub.roster = RawRoster({ "Krunolf Wackelzahn" })
        LoadSession({ ["Geistling"] = "Krunolf Wackelzahn" }, 6)
        RosterEvent()
        _G.IsInGuild = function() return false end
        _G.GetGuildInfo = function() return nil end
        Stub.roster = {}
        RosterEvent()
        _G.IsInGuild = function() return true end
        InSecondGuild()
        Stub.roster = RawRoster({ "Zoltan Schattenfell", "Kleinkrunz Grauhaar" })
        RosterEvent()
        eq(AltsText(other), "Kleinkrunz=Zoltan Schattenfell", "nichts aufgeloest")
    end)
end)

test("1.5.1: Gildenwechsel, alte Liste in anderer Reihenfolge: nichts aufloesen", function()
    WithSecondGuild(function(other)
        other.alts = { ["Kleinkrunz"] = "Zoltan Schattenfell" }
        local names = { "Krunolf Wackelzahn", "Kleinkrunz Wackelzahn", "Zoltan Schattenfell" }
        Stub.roster = RawRoster(names)
        LoadSession({ ["Geistling"] = "Krunolf Wackelzahn" }, 6)
        RosterEvent()
        InSecondGuild()
        local rev = {}
        for i = #Stub.roster, 1, -1 do rev[#rev + 1] = Stub.roster[i] end
        Stub.roster = rev
        RosterEvent()
        Stub.Advance(10)
        eq(AltsText(other), "Kleinkrunz=Zoltan Schattenfell", "nicht mit der alten Liste aufgeloest")
    end)
end)

test("1.5.1: nichts offen - Gildenlisten-Ereignisse loesen keine Arbeit aus", function()
    Stub.roster = WithRoster()
    local g = LoadSession({ ["Kleinkrunz Wackelzahn"] = "Krunolf Wackelzahn" }, 6)
    RosterEvent()
    local runs = DB.altState.runs
    local timers = Stub.PendingTimers()
    for _ = 1, 5 do Stub.Fire("GUILD_ROSTER_UPDATE") end
    eq(Stub.PendingTimers(), timers, "kein Timer eingeplant")
    for _ = 1, 20 do RosterEvent(5) end
    eq(DB.altState.runs, runs, "kein Aufloese-Versuch")
    -- Kurzname offen: genau ein Versuch, auch bei vielen Ereignissen
    g.alts["Geistling"] = "Krunolf Wackelzahn"
    DB.altState.open = nil
    RosterEvent(10)
    eq(DB.altState.runs, runs + 1, "ein Versuch fuer zehn Ereignisse")
    RosterEvent(10)
    eq(DB.altState.runs, runs + 1, "unveraenderte Quellen: kein weiterer Versuch")
    eq(Stub.PendingTimers(), 0, "nichts mehr eingeplant")
    g.alts = {}
end)

test("1.5.1: Namen ohne Leerzeichen ueberall (Retail): kein Hinweis, danach Ruhe", function()
    local g = DB.GetGuildData()
    local savedTx, savedLoot, savedMe = g.transactions, g.loot, Stub.playerName
    g.transactions, g.loot = {}, {}
    Stub.playerName = "Testina"
    local ok, err = pcall(function()
        Stub.roster = { { name = "Twinky-" .. Stub.realm, rank = 1 }, { name = "Mainy-" .. Stub.realm, rank = 1 },
            { name = rosterName(Stub.playerName), rank = 0 } }
        LoadSession({ ["Twinky"] = "Mainy" }, 6)
        local before = DB.altState.runs
        RosterEvent()
        local runs = DB.altState.runs
        eq(runs, before + 1, "einmal geprueft")
        eq(DB.ShortAltsOpen(), false, "danach nichts offen")
        eq(Printed("CORE_ALTS_UNMATCHED"), nil, "kein Hinweis")
        eq(Printed("CORE_ALTS_AMBIGUOUS"), nil, "kein Hinweis")
        eq(DB.GetMain("Twinky"), "Mainy", "Zuordnung unveraendert")
        Stub.roster = { { name = "Twinky-" .. Stub.realm, rank = 1 }, { name = rosterName(Stub.playerName), rank = 0 } }
        RosterEvent(5)
        eq(DB.altState.runs, runs, "kein weiterer Versuch")
    end)
    g.transactions, g.loot = savedTx, savedLoot
    Stub.playerName = savedMe
    DB.RebuildSummaries(g)
    g.alts = {}
    Stub.roster = fullRoster
    if not ok then error(err, 0) end
end)

test("1.5.1: zweimal laden aendert nichts", function()
    Stub.roster = {}
    local g = LoadSession({ ["Kleinkrunz"] = "Krunolf", ["Rolf"] = "Krunolf", ["Geistling"] = "Krunolf" }, 5)
    Stub.roster = WithRoster({ "Kleinkrunz Wackelzahn", "Rolf Eisenfaust", "Rolf Sturmwind" })
    RosterEvent()
    local first = AltsText(g)
    eq(first, "Geistling=Krunolf Wackelzahn;Kleinkrunz Wackelzahn=Krunolf Wackelzahn;Rolf=Krunolf Wackelzahn", "nach dem ersten Laden")
    LoadSession(g.alts, GrindkeepDB.schemaVersion)
    RosterEvent()
    eq(AltsText(g), first, "nach dem zweiten Laden")
    g.alts = {}
    Stub.roster = fullRoster
end)

test("1.5.1: Spieleruebersicht mit Kurznamen neben vollen Namen wird beim Laden neu aufgebaut", function()
    local g = DB.GetGuildData()
    g.playerSummary["Krunolf"] = { goldDeposited = 0, goldWithdrawn = 0, itemDeposits = 1, itemWithdrawals = 0,
        byCategory = {}, lastActivity = 0, txCount = 1 } -- so zaehlte 1.4.1 einen neuen Vorgang
    g.playerSummary["Unbekannt"] = { goldDeposited = 0, goldWithdrawn = 0, itemDeposits = 0, itemWithdrawals = 0,
        byCategory = {}, lastActivity = 0, txCount = 1 }
    LoadSession(g.alts, 6)
    eq(g.playerSummary["Krunolf"], nil, "Kurzname weg")
    truthy(g.playerSummary["Krunolf Wackelzahn"], "voller Name bleibt")
    eq(g.playerSummary["Unbekannt"], nil, "Uebersicht kommt aus den Vorgaengen")
    -- ohne passenden vollen Namen: kein Neuaufbau
    local marker = { goldDeposited = 0, goldWithdrawn = 0, itemDeposits = 0, itemWithdrawals = 0,
        byCategory = {}, lastActivity = 0, txCount = 1 }
    g.playerSummary["Unbekannt"] = marker
    LoadSession(g.alts, 6)
    eq(g.playerSummary["Unbekannt"], marker, "kein Neuaufbau ohne Kurzname neben vollem Namen")
    DB.RebuildSummaries(g)
end)
Stub.roster = fullRoster
DB.altState.hinted = false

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
    eq(rows[1][7], "1.15.3", "Addon-Version")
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
        "player Krunolf Wackelzahn", "tx Krunolf Wackelzahn gold", "alt Twink = Krunolf Wackelzahn",
        "unalt Twink", "banktab", "sammel", "bericht bestand", "search Kupfer", "loot recent",
        "loot check Kupfer", "import", "export", "style", "check", "lager", "namen", "bankprobe", "webseite",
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
    Stub.bank.money[2].name = "Marius Muster"
    RunBankVisit()
    eq(#goldRecs(21), 1, "nach Scan mit Namen")
    eq(goldRecs(21)[1].player, "Marius Muster", "Name nachgetragen")
end)

test("Geld-Log: alte Doppelte mit ? werden beim naechsten Scan entfernt", function()
    inject("Borin Donnerhuf", "deposit", 1000, 6)
    inject("?", "deposit", 1000, 6)
    inject("?", "withdraw", 27, 7)
    inject("Selina Muster", "withdraw", 27, 7)
    table.insert(Stub.bank.money, { type = "deposit", name = "Borin Donnerhuf", amount = 1000, hours = 6 })
    table.insert(Stub.bank.money, { type = "withdraw", name = "Selina Muster", amount = 27, hours = 7 })
    RunBankVisit()
    eq(#goldRecs(1000), 1, "Borin einmal")
    eq(goldRecs(1000)[1].player, "Borin Donnerhuf", "Borin mit Namen")
    eq(#goldRecs(27), 1, "Selina einmal")
    eq(goldRecs(27)[1].player, "Selina Muster", "Selina mit Namen")
end)

test("Geld-Log: repair und withdraw desselben Eintrags zaehlen einmal", function()
    table.insert(Stub.bank.money, { type = "repair", name = "Kistenbert Beispiel", amount = 661, hours = 8 })
    RunBankVisit()
    eq(#goldRecs(661), 1, "nach repair")
    Stub.bank.money[#Stub.bank.money].type = "withdraw"
    RunBankVisit()
    eq(#goldRecs(661), 1, "nach withdraw kein zweiter")
    -- Altdaten: beide schon gespeichert, das Log sagt jetzt "withdraw"
    inject("Kistenbert Beispiel", "repair", 875, 9)
    inject("Kistenbert Beispiel", "withdraw", 875, 9)
    table.insert(Stub.bank.money, { type = "withdraw", name = "Kistenbert Beispiel", amount = 875, hours = 9 })
    RunBankVisit()
    eq(#goldRecs(875), 1, "Altdaten bereinigt")
    eq(goldRecs(875)[1].action, "withdraw", "wie das Log jetzt")
end)

test("Geld-Log: ? neben gleichem Betrag eines anderen Spielers bekommt den richtigen Namen", function()
    inject("Kistenbert Beispiel", "deposit", 10000, 4)
    inject("?", "deposit", 10000, 4)
    table.insert(Stub.bank.money, { type = "deposit", name = "Kistenbert Beispiel", amount = 10000, hours = 4 })
    table.insert(Stub.bank.money, { type = "deposit", name = "Krunolf Wackelzahn", amount = 10000, hours = 4 })
    RunBankVisit()
    local names = {}
    for _, tx in ipairs(goldRecs(10000)) do names[tx.player] = (names[tx.player] or 0) + 1 end
    eq(#goldRecs(10000), 2, "zwei Einzahlungen")
    eq(names["Kistenbert Beispiel"], 1, "Kistenbert")
    eq(names["Krunolf Wackelzahn"], 1, "Krunolf nachgetragen")
end)

test("Geld-Log: echte gleiche Vorgaenge mit Namen bleiben einzeln", function()
    table.insert(Stub.bank.money, { type = "withdraw", name = "Selina Muster", amount = 333, hours = 2 })
    table.insert(Stub.bank.money, { type = "withdraw", name = "Selina Muster", amount = 333, hours = 2 })
    RunBankVisit()
    eq(#goldRecs(333), 2, "zwei Entnahmen")
    RunBankVisit()
    eq(#goldRecs(333), 2, "nach erneutem Scan")
    local s = DB.GetGuildData().playerSummary
    truthy(s, "Bilanzen vorhanden")
end)

test("Geld-Log: ? kurz vor dem aeltesten sichtbaren Eintrag wird auch entfernt", function()
    DB.AddTransaction({ ts = DB.Now() - 100.5 * 3600, player = "Marius Muster", kind = "gold", action = "deposit", amount = 4321 })
    DB.AddTransaction({ ts = DB.Now() - 100.2 * 3600, player = "?", kind = "gold", action = "deposit", amount = 4321 })
    table.insert(Stub.bank.money, { type = "deposit", name = "Marius Muster", amount = 4321, hours = 100 })
    RunBankVisit()
    eq(#goldRecs(4321), 1, "Marius einmal")
    eq(goldRecs(4321)[1].player, "Marius Muster", "mit Namen")
end)

test("Geld-Log: Name kommt erst nach dem Scan - wird bei offener Bank nachgetragen", function()
    table.insert(Stub.bank.money, { type = "deposit", name = nil, amount = 5555, hours = 3 })
    Stub.ResetQueries()
    Stub.Fire("GUILDBANKFRAME_OPENED")
    Stub.Advance(0.6)
    SettleIdle()
    eq(goldRecs(5555)[1].player, "?", "erst ohne Namen")
    -- Jetzt kennt das Spiel den Namen; der verzoegerte Nachlese-Versuch laeuft
    Stub.bank.money[#Stub.bank.money].name = "Krunolf Wackelzahn"
    Stub.Advance(6)
    Stub.Fire("GUILDBANKFRAME_CLOSED")
    eq(#goldRecs(5555), 1, "einmal")
    eq(goldRecs(5555)[1].player, "Krunolf Wackelzahn", "Name nachgetragen")
end)

-- ------------------------------------------------------------
-- 1.5.0: Frisch einlesen vor dem Webseiten-Export, Nachlesen nach
-- Ein-/Auszahlungen ohne Rueckkopplung, Faecher und Plaetze (F/P-Zeilen),
-- bis zu 8 Faecher, Diagnose /gkeep bankprobe. Die Faelle stammen aus den
-- Nachbauten der Pruefung (verzoegerte, doppelte, fehlende Antworten,
-- Client-Zwischenspeicher).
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

local SERVER = { lat = 0.1 }
local function Server(opts) Stub.SetServer(opts or SERVER) end

-- Bank oeffnen und das Einlesen beim Oeffnen samt allem, was danach
-- eingeplant ist, durchlaufen lassen
local function OpenBank()
    Stub.ResetQueries()
    Stub.Fire("GUILDBANKFRAME_OPENED")
    Stub.Advance(0.6) -- verzoegerter Scan beim Oeffnen
    SettleIdle()
    Stub.Advance(Scanner.DEBOUNCE_SECONDS + 0.5) -- vorgemerkte Pruefung
    SettleIdle()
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
local function fullScanQueries() return #Stub.bank.tabs * 2 + 1 end -- Inhalt je Fach, Log je Fach, Geld-Log
local function qcount(kind, tab)
    local n = 0
    for _, q in ipairs(Stub.queries) do
        if (not kind or q.kind == kind) and (not tab or q.tab == tab) then n = n + 1 end
    end
    return n
end
local function txCount(id, count)
    local n = 0
    for _, tx in ipairs(DB.GetGuildData().transactions) do
        if tx.itemID == id and tx.count == count then n = n + 1 end
    end
    return n
end
local function goldCount(amount)
    local n = 0
    for _, tx in ipairs(DB.GetGuildData().transactions) do
        if tx.kind == "gold" and tx.amount == amount then n = n + 1 end
    end
    return n
end
-- Logs wie im Spiel begrenzt halten (Grindkeep liest die ersten 25)
local function TrimLogs()
    for _, list in pairs(Stub.bank.logs) do
        while #list > 20 do table.remove(list, 1) end
    end
    while #Stub.bank.money > 20 do table.remove(Stub.bank.money, 1) end
end
-- Einzahlung wie im Spiel: Server-Log und Inhalt aendern sich, der Client
-- sieht den neuen Inhalt (auch im Zwischenspeicher) und meldet
-- GUILDBANKBAGSLOTS_CHANGED
local function DepositItem(tab, slot, id, count)
    TrimLogs()
    table.insert(Stub.bank.logs[tab], { type = "deposit", name = Stub.playerName, id = id, count = count, hours = 0 })
    Stub.bank.slots[tab][slot] = { id = id, count = count }
    if Stub.server and Stub.server.cache then Stub.cache.slots[tab][slot] = { id = id, count = count } end
    Stub.Fire("GUILDBANKBAGSLOTS_CHANGED")
end
local function DepositGold(amount)
    TrimLogs()
    table.insert(Stub.bank.money, { type = "deposit", name = Stub.playerName, amount = amount, hours = 0 })
    Stub.bank.balance = Stub.bank.balance + amount
    Stub.Fire("GUILDBANK_UPDATE_MONEY")
end

test("Ursache belegt: ohne Neu-Einlesen fehlt eine Einzahlung nach dem Oeffnen", function()
    Server()
    OpenBank()
    -- Nach dem Oeffnen: 1 Gold und 20 Seidenstoff eingezahlt (ohne Ereignis)
    TrimLogs()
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
    truthy(printedHas(Head("REFRESH_START")), "Meldung 'Lese Gildenbank neu ein'")
    truthy(printedHas(string.format(T("REFRESH_START"), 2)), "Meldung nennt die Faecher")
    eq(printedLine(Head("REFRESH_START")):find(tostring(math.ceil(Scanner.RefreshLimit(5))), 1, true), nil,
        "keine feste Hoechstzahl an Sekunden")
    eq(WindowCode(), nil, "noch kein Code vor den Antworten")
    truthy(#Stub.queries >= 1, "neue Abfrage gestellt")
    SettleIdle()
    eq(#Stub.queries, fullScanQueries(), "Abfragen: Inhalt je Fach, Log je Fach, Geld-Log")
    eq(Stub.queries[1].kind .. Stub.queries[2].kind, "tabtab", "erst der Inhalt")
    truthy(qcount("log", MAX_GUILDBANK_TABS + 1) == 1, "Geld-Log (MAX_GUILDBANK_TABS + 1)")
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
    -- Danach Ruhe: der geaenderte Kontostand waehrend des Einlesens loest nichts aus
    Stub.Advance(30)
    eq(#Stub.queries, fullScanQueries(), "keine weitere Abfrage")
    CloseBank()
end)

test("Zeitlimit je Abfrage: Antworten bleiben aus - Export trotzdem, mit Hinweis", function()
    OpenBank()
    Server({ drop = function() return true end }) -- der Server antwortet gar nicht
    HideWindow()
    Stub.printed = {}
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("webseite")
    Stub.Advance(Scanner.TIMEOUT_SECONDS - 0.3)
    eq(WindowCode(), nil, "vor dem ersten Zeitlimit noch kein Code")
    local t = SettleIdle(60)
    truthy(t + Scanner.TIMEOUT_SECONDS <= Scanner.RefreshLimit(fullScanQueries()), "fertig innerhalb des Gesamtlimits")
    truthy(WindowCode(), "nach den Zeitlimits Code im Fenster")
    local note = printedLine(Head("WEB_FRESH_TIMEOUT"))
    truthy(note, "Hinweis Zeitlimit")
    truthy(note:find(string.format(T("REFRESH_PART_TAB"), 1), 1, true), "Fach 1 genannt: " .. note)
    truthy(note:find(string.format(T("REFRESH_PART_TAB"), 2), 1, true), "Fach 2 genannt")
    truthy(note:find(T("REFRESH_PART_MONEYLOG"), 1, true), "Geld-Log genannt")
    eq(note:find(", " .. T("REFRESH_PART_MONEY") .. ".", 1, true), nil, "Kontostand ist gelesen (Client-Wert)")
    eq(Scanner.IsRefreshing(), false, "Lauf beendet")
    eq(printedCount(T("WEB_FRESH_OK")), 0, "nicht 'frisch'")
    Server()
    CloseBank()
end)

test("Gesamtlimit: endlose Ereignisse halten den Export nicht auf", function()
    OpenBank()
    HideWindow()
    Stub.printed = {}
    -- Ein Client, der ununterbrochen GUILDBANKBAGSLOTS_CHANGED schickt
    local storm = true
    local function tick()
        if not storm then return end
        Stub.Fire("GUILDBANKBAGSLOTS_CHANGED")
        C_Timer.After(0.1, tick)
    end
    tick()
    local t0 = Stub.clock
    SlashCmdList.GRINDKEEP("webseite")
    local limit = Scanner.RefreshLimit(fullScanQueries())
    Stub.Advance(limit + 0.5)
    storm = false
    truthy(WindowCode(), "Code nach dem Gesamtlimit")
    truthy(printedHas(Head("WEB_FRESH_TIMEOUT")), "Hinweis Zeitlimit")
    truthy(Stub.clock - t0 <= limit + 0.6, "nicht laenger als das Gesamtlimit")
    SettleIdle()
    CloseBank()
    Stub.Advance(1)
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
    eq(printedCount(Head("REFRESH_START")), 1, "Wartemeldung nur einmal")
    SettleIdle()
    eq(#Stub.queries, fullScanQueries(), "genau ein voller Lauf")
    eq(printedCount(Head("WEB_DONE")), 1, "ein Code im Chat")
    eq(GrindkeepExportUI.CurrentText():sub(1, 5), "GKW1:", "Export-Fenster hat danach den Code")
    GrindkeepExportUI.Frame:Hide()
    CloseBank()
end)

test("Export-Fenster: Wartemeldung, Code; Zeitraum wechseln liest nicht neu ein", function()
    OpenBank()
    Stub.ResetQueries()
    GrindkeepExportUI.Show(nil, "web")
    eq(GrindkeepExportUI.CurrentText(), "", "waehrend des Wartens kein Code")
    truthy(#Stub.queries >= 1, "neu angefordert")
    SettleIdle()
    eq(GrindkeepExportUI.CurrentText():sub(1, 5), "GKW1:", "Code nach den Antworten")
    local n = #Stub.queries
    -- Zeitraum-Knoepfe "Seit letztem Export" und "Alles" im Fenster
    local buttons, seen = {}, {}
    for _, f in ipairs(Stub.frames) do
        local txt = f.label and f.label._text
        if txt and f._scripts.OnClick and f._parent == GrindkeepExportUI.Frame and not seen[txt]
            and (txt == T("EXPORT_WEB_RANGE_SINCE") or txt == T("EXPORT_WEB_RANGE_ALL")) then
            seen[txt] = true
            buttons[#buttons + 1] = f
        end
    end
    eq(#buttons, 2, "zwei Zeitraum-Knoepfe")
    for i = 1, 3 do
        buttons[i % 2 + 1]._scripts.OnClick(buttons[i % 2 + 1])
        eq(GrindkeepExportUI.CurrentText():sub(1, 5), "GKW1:", "Code sofort nach Klick " .. i)
        Stub.Advance(2)
    end
    eq(#Stub.queries, n, "kein neues Einlesen innerhalb von " .. Scanner.FRESH_REUSE_SECONDS .. " s")
    -- Nach einer Einzahlung gilt das frische Einlesen nicht mehr
    DepositItem(1, 40, 12360, 3)
    buttons[1]._scripts.OnClick(buttons[1])
    eq(GrindkeepExportUI.CurrentText(), "", "nach einer Aenderung wird neu eingelesen")
    SettleIdle()
    truthy(#Stub.queries > n, "neu angefordert")
    -- Spaeter als FRESH_REUSE_SECONDS: wieder ein volles Einlesen
    n = #Stub.queries
    Stub.Advance(Scanner.FRESH_REUSE_SECONDS + 1)
    SettleIdle()
    n = #Stub.queries
    buttons[2]._scripts.OnClick(buttons[2])
    SettleIdle()
    eq(#Stub.queries - n, fullScanQueries(), "nach " .. Scanner.FRESH_REUSE_SECONDS .. " s neu")
    GrindkeepExportUI.Frame:Hide()
    Stub.bank.slots[1][40] = nil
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
    Stub.Advance(Scanner.RefreshLimit(fullScanQueries()) + 1)
    eq(printedCount(Head("WEB_DONE")), 1, "kein zweiter Code durch das Zeitlimit")
end)

test("Zu und gleich wieder auf waehrend des Wartens: nichts haengt", function()
    OpenBank()
    HideWindow()
    Stub.printed = {}
    SlashCmdList.GRINDKEEP("webseite")
    Stub.Advance(0.4)
    CloseBank()
    Stub.Advance(0.2)
    Stub.Fire("GUILDBANKFRAME_OPENED")
    SettleIdle()
    eq(Scanner.IsRefreshing(), false, "kein wartender Export")
    eq(printedCount(Head("WEB_DONE")), 1, "ein Code")
    CloseBank()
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
    -- Noch nie eingelesen
    local g = DB.GetGuildData()
    local a, b = g.lastLogScan, g.inventory.scannedAt
    g.lastLogScan, g.inventory.scannedAt = nil, nil
    eq(Web.StatusNote(nil), T("WEB_STORED_NEVER"), "noch nie eingelesen")
    g.lastLogScan, g.inventory.scannedAt = a, b
end)

-- ------------------------------------------------------------
-- Nachlesen nach Ein-/Auszahlungen: keine Rueckkopplung, nichts verpasst
-- ------------------------------------------------------------
test("Ohne Einzahlung nach dem Oeffnen keine weitere Abfrage (auch langsam, doppelt, gar nicht)", function()
    local cases = {
        { lat = 0.2 }, { lat = 1.9 }, { lat = 2.5 }, { lat = 6 }, { drop = function() return true end },
        { lat = 0.2, dup = 0.05 }, { lat = 0.2, dup = 0.3 }, { lat = 0.2, dup = 1.2 }, { lat = 0.5, dup = 1.5 },
        { lat = 2.5, cache = true }, { lat = 0.2, dup = 1.2, cache = true },
    }
    for _, c in ipairs(cases) do
        local label = string.format("lat=%s dup=%s cache=%s", tostring(c.lat), tostring(c.dup), tostring(c.cache))
        Server(c)
        Stub.ResetQueries()
        Stub.Fire("GUILDBANKFRAME_OPENED")
        Stub.Advance(0.6)
        SettleIdle()
        local afterOpen = #Stub.queries
        -- Ohne jede Antwort bricht das Einlesen nach MAX_MISSES Abfragen ab
        eq(afterOpen, c.drop and Scanner.MAX_MISSES or fullScanQueries(), "Einlesen beim Oeffnen " .. label)
        Stub.Advance(120)
        eq(#Stub.queries, afterOpen, "danach 120 s keine Abfrage " .. label)
        CloseBank()
        Stub.Advance(1)
    end
    Server()
end)

test("Eine Einzahlung zu beliebigem Zeitpunkt: im Bestand und im Log, wenige Abfragen", function()
    -- Zeitpunkte nach dem Oeffnen (Einlesen beginnt nach 0,5 s und dauert
    -- bei 0,2 s Antwortzeit etwa 3 s) und nach dem Ende des Einlesens
    local n = 0
    for _, lat in ipairs({ 0.2, 2.5 }) do
        for _, at in ipairs({ 0.3, 0.8, 1.4, 1.8, 2.3, 2.8, 3.5, "e0.1", "e0.9", "e1.1", "e5" }) do
            n = n + 1
            -- cache = true: das Log sieht der Client erst mit der Antwort auf
            -- eine neue Abfrage (sonst faende der letzte Abgleich die
            -- Einzahlung auch ohne Nachholen)
            Server({ lat = lat, cache = true })
            Stub.ResetQueries()
            Stub.Fire("GUILDBANKFRAME_OPENED")
            local label = "lat=" .. lat .. " t=" .. at
            if type(at) == "number" then
                Stub.Advance(at)
            else
                Stub.Advance(0.6)
                SettleIdle()
                Stub.Advance(tonumber(at:sub(2)))
            end
            local before = #Stub.queries
            local busy = Scanner.IsBusy()
            local count = 100 + n
            DepositItem(2, 60, 4306, count)
            DepositGold(count)
            Stub.Advance(120)
            local extra = #Stub.queries - before
            if not busy and type(at) == "string" then
                eq(extra, 2, "nach dem Einlesen: Log von Fach 2 und Geld-Log, " .. label)
            end
            truthy(extra <= fullScanQueries() + 2, "hoechstens ein Lauf plus Nachlesen: " .. extra .. ", " .. label)
            eq(txCount(4306, count), 1, "Einzahlung im Log, " .. label)
            eq(goldCount(count), 1, "Gold im Log, " .. label)
            eq(DB.GetInventoryCount(4306) >= count, true, "Einzahlung im Bestand, " .. label)
            eq(DB.GetGuildData().bankMoney, Stub.bank.balance, "Kontostand, " .. label)
            CloseBank()
            Stub.bank.slots[2][60] = nil
            Stub.Advance(1)
        end
    end
    Server()
end)

test("Entprellen: fuenf Ereignisse kurz hintereinander -> ein Nachlesen, ohne Aenderung keines", function()
    OpenBank()
    Stub.ResetQueries()
    for i = 1, 5 do
        Stub.Fire(i % 2 == 1 and "GUILDBANKBAGSLOTS_CHANGED" or "GUILDBANK_UPDATE_MONEY")
        Stub.Advance(0.3)
    end
    Stub.Advance(10)
    eq(#Stub.queries, 0, "Ereignisse ohne Aenderung im Client: keine Abfrage")
    -- jetzt mit echter Einzahlung, dazu vier Echos
    DepositItem(1, 30, 2589, 7)
    for _ = 1, 4 do Stub.Fire("GUILDBANKBAGSLOTS_CHANGED"); Stub.Advance(0.3) end
    Stub.Advance(Scanner.DEBOUNCE_SECONDS - 0.5)
    eq(#Stub.queries, 0, "vor Ablauf der Entprellzeit nichts angefragt")
    Stub.Advance(10)
    eq(#Stub.queries, 1, "genau eine Abfrage: das Log von Fach 1")
    eq(Stub.queries[1].kind .. Stub.queries[1].tab, "log1", "Log von Fach 1")
    eq(qcount("tab"), 0, "kein Inhalt angefragt (aus dem Client-Speicher)")
    eq(DB.GetInventoryCount(2589) >= 7, true, "Bestand aus dem Client-Speicher")
    eq(txCount(2589, 7), 1, "Einzahlung im Log")
    Stub.Advance(60)
    eq(#Stub.queries, 1, "danach Ruhe")
    Stub.bank.slots[1][30] = nil
    CloseBank()
end)

test("Ereignis waehrend eines eigenen Einlesens wird vorgemerkt und genau einmal nachgeholt", function()
    Server({ lat = 0.1, cache = true })
    OpenBank()
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("scan") -- volles Einlesen von Hand
    truthy(Scanner.IsBusy(), "Scan laeuft")
    -- Einzahlung, nachdem das Log von Fach 1 schon angefragt ist
    while not (Stub.queries[#Stub.queries] and Stub.queries[#Stub.queries].kind == "log") do Stub.Advance(0.1) end
    Stub.Advance(0.5)
    DepositItem(1, 31, 2589, 8)
    SettleIdle()
    local n = #Stub.queries
    Stub.Advance(30)
    eq(txCount(2589, 8), 1, "Einzahlung im Log")
    truthy(#Stub.queries - n <= 1, "hoechstens eine Abfrage nachgeholt")
    Stub.Advance(60)
    truthy(#Stub.queries - n <= 1, "danach Ruhe")
    truthy(DB.GetInventoryCount(2589) >= 8, "Einzahlung im Bestand")
    Stub.bank.slots[1][31] = nil
    CloseBank()
    Server()
end)

test("Einzahlung waehrend eines Exports: danach im Bestand und im Log, Code ehrlich", function()
    -- Zwischenspeicher wie im Spiel: das Log kennt der Client erst mit der
    -- Antwort. Eingezahlt wird zu verschiedenen Zeitpunkten nach dem Start
    -- des Exports (Inhalt, Logs, Geld-Log, letzter Abgleich).
    local n = 0
    for _, lat in ipairs({ 0.2, 1.0 }) do
        for _, at in ipairs({ 0.1, 0.4, 0.9, 1.5, 2.1, 2.7, 3.4, 4.5 }) do
            n = n + 1
            Server({ lat = lat, cache = true })
            OpenBank()
            HideWindow()
            Stub.printed = {}
            local label = "lat=" .. lat .. " t=" .. at
            SlashCmdList.GRINDKEEP("webseite alles")
            Stub.Advance(at)
            local codeBefore = WindowCode() ~= nil -- Code schon fertig: Einzahlung kam danach
            local count = 300 + n
            DepositItem(2, 61, 4306, count)
            DepositGold(count)
            Stub.Advance(120)
            eq(txCount(4306, count), 1, "Einzahlung im Log, " .. label)
            eq(goldCount(count), 1, "Gold im Log, " .. label)
            eq(DB.GetInventoryCount(4306) >= count, true, "Einzahlung im Bestand, " .. label)
            local code = WindowCode()
            truthy(code, "Code, " .. label)
            local rows = rowsOf(decodeCode(code))
            local inCode = hasRow(rows, "P", "2", "61", "4306", tostring(count))
            if not codeBefore then
                truthy(inCode or not printedHas(T("WEB_FRESH_OK")), "Einzahlung im Code oder ehrlicher Hinweis, " .. label)
            end
            CloseBank()
            Stub.bank.slots[2][61] = nil
            Stub.Advance(1)
        end
    end
    Server()
end)

test("Nach dem Schliessen kein Nachlesen mehr", function()
    OpenBank()
    Stub.ResetQueries()
    DepositItem(1, 32, 2589, 9)
    Stub.Advance(0.5)
    CloseBank()
    Stub.Advance(5)
    eq(#Stub.queries, 0, "keine Abfrage nach dem Schliessen")
    Stub.Fire("GUILDBANK_UPDATE_MONEY")
    Stub.Fire("GUILDBANKBAGSLOTS_CHANGED")
    Stub.Advance(5)
    eq(#Stub.queries, 0, "auch spaeter nicht")
    Stub.bank.slots[1][32] = nil
end)

test("Auszahlung bei offener Bank wird ohne Export nachgelesen", function()
    OpenBank()
    local have = DB.GetInventoryCount(2770)
    TrimLogs()
    table.insert(Stub.bank.logs[1], { type = "withdraw", name = "Brakk Felsbrecher", id = 2770, count = 10, hours = 0 })
    Stub.bank.slots[1][2] = { id = 2770, count = 5 }
    Stub.Fire("GUILDBANKBAGSLOTS_CHANGED")
    Stub.Advance(Scanner.DEBOUNCE_SECONDS + 2)
    eq(DB.GetInventoryCount(2770), have - 10, "Kupfererz nach der Auszahlung")
    local found = false
    for _, tx in ipairs(DB.GetGuildData().transactions) do
        if tx.player == "Brakk Felsbrecher" and tx.count == 10 then found = true end
    end
    truthy(found, "Auszahlung im Log gespeichert")
    CloseBank()
end)

test("Gold ohne GUILDBANK_UPDATE_MONEY: Kontostand im Client wird erkannt", function()
    OpenBank()
    Stub.ResetQueries()
    TrimLogs()
    table.insert(Stub.bank.money, { type = "deposit", name = Stub.playerName, amount = 777, hours = 0 })
    Stub.bank.balance = Stub.bank.balance + 777 -- kein Ereignis
    Stub.Advance(10)
    eq(goldCount(777), 1, "Einzahlung im Geld-Log")
    eq(#Stub.queries, 1, "nur das Geld-Log angefragt")
    eq(DB.GetGuildData().bankMoney, Stub.bank.balance, "Kontostand")
    CloseBank()
end)

test("Doppelte Ereignisse mit Client-Zwischenspeicher: Einzahlung im Code oder ehrlicher Hinweis", function()
    for _, c in ipairs({ { lat = 0.2 }, { lat = 0.2, dup = 0.05 }, { lat = 0.2, dup = 0.1 }, { lat = 0.2, dup = 0.3 },
        { lat = 0.2, dup = 1.2 }, { lat = 0.5, dup = 0.4 }, { lat = 0.5, dup = 0.6 }, { lat = 1.0, dup = 0.5 } }) do
        c.cache = true
        local label = string.format("lat=%s dup=%s", tostring(c.lat), tostring(c.dup))
        Server(c)
        OpenBank()
        -- Einzahlung von 20 Seidenstoff in Fach 2, nur auf dem Server (der
        -- Client erfaehrt sie erst mit der naechsten Antwort)
        TrimLogs()
        local count = 200 + math.floor(c.lat * 10) + math.floor((c.dup or 0) * 100)
        table.insert(Stub.bank.logs[2], { type = "deposit", name = Stub.playerName, id = 4306, count = count, hours = 0 })
        Stub.bank.slots[2][70] = { id = 4306, count = count }
        HideWindow()
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("webseite alles")
        SettleIdle()
        local code = WindowCode()
        truthy(code, "Code " .. label)
        local rows = rowsOf(decodeCode(code))
        local inCode = hasRow(rows, "S", "4306") and hasRow(rows, "P", "2", "70", "4306", tostring(count))
        local logged = false
        for _, r in ipairs(rows) do
            if r[1] == "T" and r[8] == "4306" and r[9] == tostring(count) then logged = true end
        end
        local fresh = printedHas(T("WEB_FRESH_OK"))
        truthy((inCode and logged) or not fresh, "Einzahlung im Code oder ehrlicher Hinweis, " .. label)
        truthy(inCode and logged, "Einzahlung im Code, " .. label)
        Stub.Advance(60)
        CloseBank()
        Stub.bank.slots[2][70] = nil
        Stub.Advance(1)
    end
    Server()
end)

local function prow(rows, kind)
    local t = {}
    for _, r in ipairs(rows) do if r[1] == kind then t[#t + 1] = r end end
    return t
end

-- Liste "Nicht frisch gelesen: ..." aus einem Hinweis (Menge der Teile)
local function missingOf(note)
    local set = {}
    if not note then return set end
    for _, key in ipairs({ "WEB_FRESH_TIMEOUT", "WEB_FRESH_CLOSED", "WEB_FRESH_FAILED", "WEB_FRESH_TABS" }) do
        local head = Head(key)
        local i = note:find(head, 1, true)
        if i then
            local list = note:sub(i + #head):match("^(.-)%. ") or ""
            for part in (list .. ", "):gmatch("(.-), ") do set[part] = true end
        end
    end
    return set
end
local function freshNote()
    for _, key in ipairs({ "WEB_FRESH_TIMEOUT", "WEB_FRESH_CLOSED", "WEB_FRESH_FAILED", "WEB_FRESH_TABS" }) do
        local l = printedLine(Head(key))
        if l then return l end
    end
    return printedLine(T("WEB_FRESH_OK"))
end
-- Gilt der Inhalt von Fach t laut Hinweis als frisch? Dann muss der Code den
-- neuen Inhalt haben; sonst hat das Fach sichtbar=0 und keine P-Zeilen.
local function checkTabHonest(rows, note, t, slot, id, count, label)
    local miss = missingOf(note)
    local listed = miss[string.format(T("REFRESH_PART_TABITEMS"), t)] or miss[string.format(T("REFRESH_PART_TAB"), t)]
    local F = prow(rows, "F")
    local f = F[t]
    if listed then
        truthy(f and f[4] == "0" and f[5] == "0", "Fach " .. t .. " nicht frisch: sichtbar=0, " .. label)
        for _, r in ipairs(prow(rows, "P")) do
            truthy(r[2] ~= tostring(t), "keine alten Plaetze in Fach " .. t .. ", " .. label)
        end
    else
        truthy(hasRow(rows, "S", tostring(id)), "frisch: S-Zeile des neuen Inhalts, " .. label .. " | " .. tostring(note))
        truthy(hasRow(rows, "P", tostring(t), tostring(slot), tostring(id), tostring(count)),
            "frisch: P-Zeile des neuen Inhalts, " .. label .. " | " .. tostring(note))
    end
    return listed
end

-- Fach 1 antwortet erst nach `delay` Sekunden, alles andere nach 0,1 s
local function SlowTab1(delay, opts)
    local plainTab = QueryGuildBankTab
    QueryGuildBankTab = function(t)
        if t ~= 1 then return plainTab(t) end
        table.insert(Stub.queries, { kind = "tab", tab = 1, at = Stub.clock })
        if opts and opts.onlyFirst and opts.done then return plainTab(t) end
        if opts then opts.done = true end
        table.insert(Stub.timers, { due = Stub.clock + delay, fn = function()
            Stub.cache.slots[1] = {}
            for k, v in pairs(Stub.bank.slots[1]) do Stub.cache.slots[1][k] = v end
            Stub.Fire("GUILDBANKBAGSLOTS_CHANGED")
        end })
    end
    return function() QueryGuildBankTab = plainTab end
end

test("Antwort bis zum langen Limit samt Nachfenster gehoert zu ihrer Abfrage, nicht zur naechsten", function()
    -- 2,6 s (frueher nach dem Zeitlimit) und 6,5 s (nach dem langen Limit,
    -- im Nachfenster): Fach 1 gilt als frisch, Fach 2 mit seiner eigenen Antwort
    for _, delay in ipairs({ 2.6, Scanner.TIMEOUT_SECONDS + 0.5 }) do
        Server({ lat = 0.1, cache = true })
        OpenBank()
        Server({ lat = 0.1, cache = true })
        local restore = SlowTab1(delay)
        Stub.bank.slots[1][71] = { id = 13444, count = 2 } -- neu in Fach 1, nur auf dem Server
        Stub.bank.slots[2][71] = { id = 12360, count = 4 } -- neu in Fach 2, nur auf dem Server
        HideWindow()
        Stub.printed = {}
        Stub.ResetQueries()
        SlashCmdList.GRINDKEEP("webseite alles")
        SettleIdle()
        restore()
        truthy(printedHas(T("WEB_FRESH_OK")), "frisch bei " .. delay .. " s: " .. tostring(freshNote()))
        eq(qcount("tab", 1), 1, "Fach 1 nur einmal angefragt (keine Wiederholung) bei " .. delay)
        local rows = rowsOf(decodeCode(WindowCode()))
        truthy(hasRow(rows, "P", "1", "71", "13444", "2"), "Fach 1 mit seiner spaeten Antwort, " .. delay)
        truthy(hasRow(rows, "P", "2", "71", "12360", "4"), "Fach 2 mit seiner eigenen Antwort, " .. delay)
        Stub.bank.slots[1][71] = nil
        Stub.bank.slots[2][71] = nil
        Server()
        CloseBank()
        Stub.Advance(1)
    end
end)

test("Export endet vor dem letzten Abgleich: Zeitlimit, Bank zu, Fehler - nie alter Inhalt als frisch", function()
    local function prepare(lat)
        Server({ lat = lat or 0.2, cache = true })
        OpenBank()
        -- neuer Inhalt in Fach 2 nur auf dem Server (Client erst mit der Antwort)
        Stub.bank.slots[2][72] = { id = 4306, count = 17 }
        HideWindow()
        Stub.printed = {}
    end
    local function cleanup()
        Stub.bank.slots[2][72] = nil
        Server()
        CloseBank()
        Stub.Advance(Scanner.FRESH_REUSE_SECONDS + 1)
    end

    -- 1) Zeitlimit: ein Client, der im letzten Abgleich ununterbrochen
    -- GUILDBANKLOG_UPDATE schickt; alle Antworten sind da, aber der Lauf
    -- endet nicht vor dem Gesamtlimit
    prepare(0.1)
    local storm = false
    local function tick()
        if not storm then return end
        Stub.Fire("GUILDBANKLOG_UPDATE")
        C_Timer.After(0.1, tick)
    end
    local t0 = Stub.clock
    SlashCmdList.GRINDKEEP("webseite alles")
    while #Stub.queries < fullScanQueries() and Stub.clock - t0 < 30 do Stub.Advance(0.1) end
    Stub.Advance(0.5) -- Geld-Log beantwortet, jetzt im letzten Abgleich
    storm = true
    tick()
    while not WindowCode() and Stub.clock - t0 < 60 do Stub.Advance(0.1) end
    local busy = Scanner.IsBusy()
    storm = false
    local code = WindowCode()
    truthy(code, "Code nach dem Zeitlimit")
    truthy(busy, "Code entstand, waehrend der Lauf noch lief (Weg Zeitlimit)")
    local note = freshNote()
    local listed = checkTabHonest(rowsOf(decodeCode(code)), note, 2, 72, 4306, 17, "Zeitlimit")
    eq(listed, nil, "Zeitlimit: Antwort war da, also vor dem Code gespeichert")
    SettleIdle()
    cleanup()

    -- 2) Bank geht zu, nachdem der Inhalt beider Faecher beantwortet ist
    prepare(0.2)
    SlashCmdList.GRINDKEEP("webseite alles")
    while qcount("log") < 1 do Stub.Advance(0.1) end -- Inhalt beantwortet, Logs laufen
    CloseBank()
    Stub.Advance(0.1)
    code = WindowCode()
    truthy(code, "Code nach dem Schliessen")
    note = printedLine(Head("WEB_FRESH_CLOSED"))
    truthy(note, "Hinweis 'geschlossen'")
    listed = checkTabHonest(rowsOf(decodeCode(code)), note, 2, 72, 4306, 17, "Bank zu")
    truthy(listed, "Bank zu: Inhalt von Fach 2 als nicht frisch genannt: " .. tostring(note))
    eq(printedCount(T("WEB_FRESH_OK")), 0, "nicht 'frisch'")
    Stub.bank.slots[2][72] = nil
    Server()
    Stub.Advance(Scanner.RefreshLimit(fullScanQueries()) + 1)

    -- 3a) Fehler mitten im Lauf (beim Lesen des Logs von Fach 1): das Log
    -- gilt nicht als frisch, der schon beantwortete Inhalt wird gespeichert
    prepare(0.2)
    local origInfo = GetGuildBankTabInfo
    SlashCmdList.GRINDKEEP("webseite alles")
    while qcount("log") < 1 do Stub.Advance(0.1) end
    GetGuildBankTabInfo = function() error("absichtlicher Fehler beim Log") end
    SettleIdle()
    GetGuildBankTabInfo = origInfo
    code = WindowCode()
    truthy(code, "Code nach dem Fehler")
    note = printedLine(Head("WEB_FRESH_FAILED"))
    truthy(note, "Hinweis 'nicht moeglich'")
    local miss = missingOf(note)
    truthy(miss[string.format(T("REFRESH_PART_TABLOG"), 1)] or miss[string.format(T("REFRESH_PART_TAB"), 1)],
        "Log von Fach 1 nicht frisch (Verarbeitung abgebrochen): " .. note)
    checkTabHonest(rowsOf(decodeCode(code)), note, 2, 72, 4306, 17, "Fehler im Log")
    eq(Scanner.IsBusy(), false, "kein haengendes Einlesen")
    cleanup()

    -- 3b) Fehler beim Speichern des Bestands (auch der Nachholversuch
    -- scheitert): Inhalt nicht frisch, keine alten Plaetze
    prepare(0.2)
    local origS = DB.SetInventorySnapshot
    DB.SetInventorySnapshot = function() error("absichtlicher Fehler im Bestand") end
    SlashCmdList.GRINDKEEP("webseite alles")
    SettleIdle()
    DB.SetInventorySnapshot = origS
    code = WindowCode()
    truthy(code, "Code mit dem gespeicherten Stand")
    note = printedLine(Head("WEB_FRESH_FAILED"))
    truthy(note, "Hinweis 'nicht moeglich' beim Fehler im Bestand")
    local rows = rowsOf(decodeCode(code))
    for t = 1, 2 do
        truthy(checkTabHonest(rows, note, t, 72, 4306, 17, "Fehler im Bestand"), "Inhalt von Fach " .. t .. " genannt: " .. note)
    end
    eq(printedCount(T("WEB_FRESH_OK")), 0, "nicht 'frisch'")
    cleanup()
end)

test("Spaete Antwort im Nachfenster gehoert zu Fach 1; Fach 2 ohne Antwort bleibt ehrlich nicht frisch", function()
    -- Fach 1 antwortet erst nach dem langen Limit (im Nachfenster), Fach 2
    -- gar nicht, auch nicht in der Wiederholungsrunde
    Server({ lat = 0.1, cache = true })
    OpenBank()
    Server({ lat = 0.1, cache = true, drop = function(q) return q.kind == "tab" and q.tab == 2 end })
    local restore = SlowTab1(Scanner.TIMEOUT_SECONDS + 0.5)
    Stub.bank.slots[2][73] = { id = 12360, count = 6 } -- nur auf dem Server
    HideWindow()
    Stub.printed = {}
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("webseite alles")
    SettleIdle()
    restore()
    local note = printedLine(Head("WEB_FRESH_TIMEOUT")) or ""
    local miss = missingOf(note)
    truthy(miss[string.format(T("REFRESH_PART_TABITEMS"), 2)], "Inhalt von Fach 2 nicht frisch: " .. note)
    eq(miss[string.format(T("REFRESH_PART_TABITEMS"), 1)], nil, "Fach 1 frisch (spaete Antwort gehoert zu ihm): " .. note)
    local n = 0
    for _ in pairs(miss) do n = n + 1 end
    eq(n, 1, "nur dieses eine Teil genannt: " .. note)
    eq(qcount("tab", 2), 2, "Fach 2: einmal plus eine Wiederholung")
    eq(qcount("tab", 1), 1, "Fach 1 nicht wiederholt")
    local rows = rowsOf(decodeCode(WindowCode()))
    eq(prow(rows, "F")[2][4] .. prow(rows, "F")[2][5], "00", "Fach 2 sichtbar=0")
    eq(prow(rows, "F")[1][4], "1", "Fach 1 sichtbar=1")
    Stub.bank.slots[2][73] = nil
    Server()
    CloseBank()
    Stub.Advance(1)
end)

test("Fehler im Rueckruf oder mitten im Einlesen lassen nichts haengen", function()
    OpenBank()
    local orig = Web.BuildCode
    Web.BuildCode = function() error("absichtlicher Fehler") end
    HideWindow()
    SlashCmdList.GRINDKEEP("webseite")
    SettleIdle()
    eq(Scanner.IsRefreshing(), false, "nach Fehler im Rueckruf nichts wartend")
    Web.BuildCode = orig
    Stub.Advance(Scanner.FRESH_REUSE_SECONDS + 1)
    Stub.printed = {}
    SlashCmdList.GRINDKEEP("webseite")
    SettleIdle()
    truthy(WindowCode(), "naechster Export klappt")
    local origS = DB.SetInventorySnapshot
    DB.SetInventorySnapshot = function() DB.SetInventorySnapshot = origS; error("Fehler im Bestand") end
    HideWindow()
    Stub.Advance(Scanner.FRESH_REUSE_SECONDS + 1)
    local ok = pcall(function() SlashCmdList.GRINDKEEP("webseite"); SettleIdle() end)
    truthy(ok, "kein Lua-Fehler bis oben")
    DB.SetInventorySnapshot = origS
    eq(Scanner.IsRefreshing(), false, "kein haengender Export")
    eq(Scanner.IsBusy(), false, "kein haengendes Einlesen")
    truthy(WindowCode(), "Code mit dem gespeicherten Stand")
    CloseBank()
end)

-- ------------------------------------------------------------
-- Faecher und Plaetze
-- ------------------------------------------------------------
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
    -- Jeder Gegenstand aus P steht auch in S
    for _, r in ipairs(P) do truthy(hasRow(rows, "S", r[4]), "S-Zeile fuer " .. r[4]) end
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
    -- Inhalt von Fach 1 kommt nie an, alles andere sofort
    Server({ lat = 0.1, drop = function(q) return q.kind == "tab" and q.tab == 1 end })
    OpenBank()
    CloseBank()
    Server()
    -- Ohne Fach-Kennung ist die naechste Antwort (Fach 2) nicht von der
    -- verspaeteten von Fach 1 zu unterscheiden: auch Fach 2 gilt dann als
    -- nicht frisch. Es bleiben die alten Mengen, aber keine alten Plaetze.
    local F = prow(rowsOf(decodeCode(Web.BuildCode("alles"))), "F")
    truthy(#F == 0 or F[1][4] .. F[1][5] == "00", "Fach 1 nicht vollstaendig gelesen")
    eq(DB.GetInventoryCount(2770) > 0, true, "Bestand von Fach 1 bleibt (alter Stand)")
    -- Mit Antwort nur fuer Fach 1 nicht (Fach 2 laeuft durch): Fach 2 sichtbar
    Server({ lat = 0.1, drop = function(q) return q.kind == "tab" and q.tab == 2 end })
    OpenBank()
    CloseBank()
    Server()
    F = prow(rowsOf(decodeCode(Web.BuildCode("alles"))), "F")
    eq(F[1][4], "1", "Fach 1 gelesen")
    eq(F[2][4] .. F[2][5], "00", "Fach 2 nicht gelesen")
    OpenBank()
    CloseBank()
end)

test("P ohne Bestand: S-Zeile wird ergaenzt, I-Zeile auch", function()
    local inv = DB.GetGuildData().inventory
    inv.slots[2][50] = { 12360, 3 } -- Arkanitbarren nur als Platz (Stand aus zwei Lesungen)
    local saved = inv.items[12360]
    inv.items[12360] = nil
    local rows = rowsOf(decodeCode(Web.BuildCode("alles")))
    truthy(hasRow(rows, "P", "2", "50", "12360", "3"), "P-Zeile")
    truthy(hasRow(rows, "S", "12360", "Arkanitbarren", "3", "3", "0"), "S-Zeile aus den Plaetzen")
    eq(table.concat(irows(rows)[12360], "\t"), "I\t12360\t2\t7\t7", "I-Zeile")
    local n2 = 0
    for _, r in ipairs(prow(rows, "P")) do if r[2] == "2" then n2 = n2 + 1 end end
    eq(prow(rows, "F")[2][5], tostring(n2), "belegt zaehlt den Platz mit")
    local nS = #prow(rows, "S")
    eq(rows[#rows][3], tostring(nS), "E zaehlt die ergaenzte S-Zeile")
    inv.slots[2][50] = nil
    inv.items[12360] = saved
end)

test("Steuerzeichen im Fachnamen werden zu Leerzeichen", function()
    local name = "Hand\001werk\tmit|cffff0000Farbe|r\nZeile\127x\031y"
    Stub.bank.tabs[2].name = name
    OpenBank()
    CloseBank()
    local rows = rowsOf(decodeCode(Web.BuildCode("alles")))
    local F = prow(rows, "F")
    eq(F[2][3], "Hand werk mitFarbe Zeile x y", "Fachname bereinigt")
    local payload = decodeCode(Web.BuildCode("alles"))
    for line in (payload .. "\n"):gmatch("(.-)\n") do
        truthy(not line:gsub("\t", ""):find("%c"), "kein Steuerzeichen ausser Tabulator: " .. line)
    end
    Stub.bank.tabs[2].name = "Stoffe"
    OpenBank()
    CloseBank()
end)

test("Umbenanntes Fach: dasselbe Fach mit neuem Namen, nichts doppelt", function()
    OpenBank()
    CloseBank()
    local g = DB.GetGuildData()
    local nTx, inv2770 = #g.transactions, DB.GetInventoryCount(2770)
    local baseKeys = {}
    for k in pairs(g.logBaseline) do baseKeys[#baseKeys + 1] = k end
    table.sort(baseKeys)
    Stub.bank.tabs[1].name = "Erze und Barren" -- im Spiel umbenannt
    OpenBank()
    -- neue Einzahlung nach der Umbenennung
    DepositItem(1, 33, 2770, 3)
    Stub.Advance(10)
    CloseBank()
    eq(#g.transactions, nTx + 1, "nur die neue Einzahlung kommt dazu")
    eq(DB.GetInventoryCount(2770), inv2770 + 3, "Bestand nicht doppelt")
    local keys = {}
    for k in pairs(g.logBaseline) do keys[#keys + 1] = k end
    table.sort(keys)
    eq(table.concat(keys, ","), table.concat(baseKeys, ","), "Vergleichsstand je Fach-Nummer, kein neuer")
    local rows = rowsOf(decodeCode(Web.BuildCode("alles")))
    local F = prow(rows, "F")
    eq(F[1][2] .. " " .. F[1][3], "1 Erze und Barren", "F-Zeile: Nummer 1, neuester Name")
    eq(#F, 3, "weiter drei Faecher")
    local tabsOf = {}
    for _, r in ipairs(rows) do
        if r[1] == "T" and r[4] == "item" then tabsOf[r[6]] = true end
    end
    truthy(tabsOf["1"] and not tabsOf["Erze und Barren"], "T-Zeilen fuehren das Fach ueber die Nummer")
    -- Fachname in T: neu gelesene Vorgaenge mit dem aktuellen Namen, aeltere
    -- behalten ihren; der Doppelt-Schutz haengt nur an der Nummer
    local oldName, newName = 0, 0
    for _, r in ipairs(rows) do
        if r[1] == "T" and r[4] == "item" and r[6] == "1" then
            if r[7] == "Erze" then oldName = oldName + 1 end
            if r[7] == "Erze und Barren" then newName = newName + 1 end
        end
    end
    eq(newName, 1, "neue Einzahlung mit dem neuen Fachnamen")
    truthy(oldName >= 1, "aeltere Vorgaenge behalten den alten Fachnamen")
    OpenBank() -- noch einmal alles lesen: die alten Vorgaenge (Name jetzt anders) nicht doppelt
    CloseBank()
    eq(#g.transactions, nTx + 1, "nach erneutem Lesen nichts doppelt")
    Stub.bank.slots[1][33] = nil
    Stub.bank.tabs[1].name = "Erze"
end)

test("Fach umbenannt innerhalb von 10 s nach einem frischen Export: Name im naechsten Code aktuell", function()
    local hiddenTab = Stub.bank.tabs[3]
    Stub.bank.tabs[3] = nil -- ein nicht einsehbares Fach liesse den Export nie "frisch" sein
    Server()
    OpenBank()
    HideWindow()
    Stub.printed = {}
    SlashCmdList.GRINDKEEP("webseite alles")
    SettleIdle()
    truthy(printedHas(T("WEB_FRESH_OK")), "erster Export frisch")
    Stub.bank.tabs[1].name = "Erze neu" -- im Spiel umbenannt (keine Server-Abfrage noetig)
    Stub.Advance(2)
    HideWindow()
    Stub.printed = {}
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("webseite alles")
    eq(#Stub.queries, 0, "Inhalt wiederverwendet, keine Abfrage")
    truthy(printedHas(Head("WEB_FRESH_RECENT")), "Hinweis 'vor n Sekunden'")
    local F = prow(rowsOf(decodeCode(WindowCode())), "F")
    eq(F[1][3], "Erze neu", "F-Zeile mit dem aktuellen Namen")
    Stub.bank.tabs[1].name = "Erze"
    CloseBank()
    Stub.bank.tabs[3] = hiddenTab
    Stub.Advance(1)
end)

-- ------------------------------------------------------------
-- Bis zu 8 Faecher, voll belegt (8 x 98 = 784 Plaetze)
-- ------------------------------------------------------------
local ITEM_IDS = { 2770, 2589, 19019, 13444, 4306, 12360 }
local saved8
local function FillEight()
    saved8 = { tabs = Stub.bank.tabs, slots = Stub.bank.slots, logs = Stub.bank.logs }
    Stub.bank.tabs, Stub.bank.slots, Stub.bank.logs = {}, {}, {}
    for t = 1, MAX_GUILDBANK_TABS do
        Stub.bank.tabs[t] = { name = "Fach " .. t, viewable = true }
        Stub.bank.slots[t] = {}
        for slot = 1, 98 do
            Stub.bank.slots[t][slot] = { id = ITEM_IDS[(t + slot) % #ITEM_IDS + 1], count = (slot % 20) + 1 }
        end
        Stub.bank.logs[t] = { { type = "deposit", name = "Krunolf Wackelzahn", id = 2770, count = 30 + t, hours = 1 } }
    end
end
local function RestoreEight()
    Stub.bank.tabs, Stub.bank.slots, Stub.bank.logs = saved8.tabs, saved8.slots, saved8.logs
end
local code8

test("8 voll belegte Faecher: Export vollstaendig, Dauer, Zeitlimit je Fach", function()
    FillEight()
    local durations = {}
    for _, lat in ipairs({ 0, 0.2, 0.5 }) do
        Server({ lat = lat })
        OpenBank()
        HideWindow()
        Stub.printed = {}
        Stub.ResetQueries()
        local t0 = Stub.clock
        SlashCmdList.GRINDKEEP("webseite alles")
        while not WindowCode() and Stub.clock - t0 < 120 do Stub.Advance(0.1) end
        local dt = Stub.clock - t0
        durations[#durations + 1] = string.format("%.1f s bei %.1f s je Antwort", dt, lat)
        -- feste Wartezeit vor dem letzten Abgleich (MISS_BUDGET ab der letzten Abfrage)
        if lat == 0.2 then truthy(dt < 17 + Scanner.MISS_BUDGET, "8 volle Faecher bei 0,2 s: " .. dt) end
        local code = WindowCode()
        truthy(code, "Code bei " .. lat)
        truthy(printedHas(T("WEB_FRESH_OK")), "frisch, kein Zeitlimit bei " .. lat)
        eq(#Stub.queries, 17, "17 Abfragen (8 x Inhalt, 8 x Log, Geld-Log)")
        truthy(dt < Scanner.RefreshLimit(17), "unter dem Gesamtlimit")
        truthy(printedHas(string.format(T("REFRESH_START"), 8)), "Startmeldung mit 8 Faechern")
        if lat > 0 then
            truthy(printedHas(string.format(T("REFRESH_PROGRESS"), string.format(T("PROGRESS_LOG"), 1, 1, 8)))
                or printedHas(string.format(T("REFRESH_PROGRESS"), "")), "Fortschritt im Chat")
            local progress = 0
            for _, l in ipairs(Stub.printed) do if l:find(Head("REFRESH_PROGRESS"), 1, true) then progress = progress + 1 end end
            truthy(progress >= 1 and progress <= 6, "Fortschritt hoechstens alle " .. 3 .. " s: " .. progress)
        end
        local rows = rowsOf(decodeCode(code))
        local F, P = prow(rows, "F"), prow(rows, "P")
        eq(#F, 8, "8 F-Zeilen")
        eq(#P, 784, "784 P-Zeilen")
        for _, f in ipairs(F) do eq(f[4] .. "/" .. f[5], "1/98", "Fach " .. f[2] .. " voll") end
        for _, r in ipairs(P) do truthy(hasRow(rows, "S", r[4]), "S-Zeile fuer " .. r[4]) end
        code8 = code
        Stub.Advance(60)
        eq(#Stub.queries, 17, "danach keine Abfrage")
        CloseBank()
    end
    Server()
    out:write(("[%s] 8 Faecher voll: frisches Einlesen %s; Code %d Zeichen; Gesamtlimit 1 Fach %.1f s, 8 Faecher %.1f s\n")
        :format(profile, table.concat(durations, ", "), #code8, Scanner.RefreshLimit(3), Scanner.RefreshLimit(17)))
end)

test("Export waehrend der Bankprobe wartet und liest danach ein", function()
    OpenBank()
    HideWindow()
    Stub.printed = {}
    SlashCmdList.GRINDKEEP("bankprobe")
    SlashCmdList.GRINDKEEP("webseite")
    Stub.Advance(fullScanQueries() * Scanner.PROBE_WINDOW + 1)
    SettleIdle()
    truthy(WindowCode(), "Code nach der Probe")
    truthy(printedHas(T("WEB_FRESH_OK")), "frisch gelesen")
    CloseBank()
end)

test("8 Faecher: Gesamtlimit wird je Fach bemessen", function()
    local per = Scanner.TIMEOUT_SECONDS + Scanner.LATE_WINDOW + Scanner.SETTLE_SECONDS
    eq(Scanner.STEP_BUDGET, per, "je Abfrage Limit, Nachfenster und Ruhe")
    eq(Scanner.RefreshLimit(3), Scanner.REFRESH_BASE + Scanner.RECONCILE_BUDGET + 3 * per, "1 Fach")
    eq(Scanner.RefreshLimit(17), Scanner.REFRESH_BASE + Scanner.RECONCILE_BUDGET + 17 * per, "8 Faecher")
    truthy(Scanner.RefreshLimit(17) > Scanner.RefreshLimit(3), "mehr Faecher, mehr Zeit")
end)


test("8 Faecher: Diagnose /gkeep bankprobe passt in wenige Zeilen", function()
    Server({ lat = 0.2 })
    OpenBank()
    Stub.printed = {}
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("bankprobe")
    truthy(printedHas(Head("CORE_PROBE_START")), "Startmeldung")
    SlashCmdList.GRINDKEEP("scan")
    truthy(printedHas(T("CORE_SCAN_RUNNING")), "waehrend der Probe kein Scan")
    Stub.Advance(17 * Scanner.PROBE_WINDOW + 1)
    truthy(printedHas(T("CORE_PROBE_HEADER"):match("%%d(.-)%%s")), "Kopfzeile")
    eq(#Stub.printed <= 14, true, "hoechstens 14 Zeilen: " .. #Stub.printed)
    for _, line in ipairs(Stub.printed) do
        local plain = line:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        if plain:find("|", 1, true) then error("| in: " .. line) end
    end
    local n = #Stub.queries
    Stub.Advance(60)
    eq(#Stub.queries, n, "nach der Probe keine Abfrage")
    CloseBank()
    RestoreEight()
    Server()
end)

test("Diagnose /gkeep bankprobe: Inhalt der Ausgabe", function()
    Server({ lat = 0.2, dup = 0.4 })
    Stub.bank.tabs[3] = nil
    Stub.bank.slots[1][2] = { id = 2589, count = 3 } -- sechster belegter Platz
    OpenBank()
    Stub.printed = {}
    SlashCmdList.GRINDKEEP("bankprobe")
    Stub.Advance(5 * Scanner.PROBE_WINDOW + 1)
    local head = printedLine(T("CORE_PROBE_HEADER"):match("%%d(.-)%%s"))
    truthy(head and head:find(tostring(MAX_GUILDBANK_TABS), 1, true), "nennt MAX_GUILDBANK_TABS: " .. tostring(head))
    local tab1 = printedLine(string.format(T("CORE_PROBE_TAB"), 1, "", "", "", ""):sub(1, 8))
    truthy(tab1, "Zeile fuer Fach 1")
    local two = string.format(T("CORE_PROBE_EVENTS"), 2, "0" .. T("CORE_PROBE_DECIMAL") .. "2/0" .. T("CORE_PROBE_DECIMAL") .. "6")
    truthy(tab1:find(two, 1, true), "zwei Ereignisse nach 0,2 und 0,6 s: " .. tab1)
    local slots = printedLine(T("CORE_PROBE_SLOTS"):match("%%d(.-)%%s"))
    truthy(slots and slots:find(string.format(T("CORE_PROBE_SLOT"), 1, "Kupfererz", 20), 1, true), "Platz 1 mit Name: " .. tostring(slots))
    truthy(slots:find(string.format(T("CORE_PROBE_SLOT"), 92, "Seidenstoff", 20), 1, true), "Platz 92: " .. slots)
    truthy(slots:find(string.format(T("CORE_PROBE_SLOT"), 98, "Großer Manatrank", 5), 1, true) == nil, "nur die ersten fuenf")
    truthy(slots:find("6", 1, true), "Anzahl belegter Plaetze")
    truthy(printedHas(Head("CORE_PROBE_MONEY")), "Geld-Zeile")
    truthy(printedHas(Head("CORE_PROBE_KEEP")), "Speicher-Zeile")
    -- Bank geschlossen: Hinweis
    CloseBank()
    Stub.printed = {}
    SlashCmdList.GRINDKEEP("bankprobe")
    truthy(printedHas(T("CORE_BANK_NOT_OPEN")), "geschlossene Bank")
    Stub.bank.slots[1][2] = nil
    Server()
    Stub.Advance(1)
end)

test("Diagnose /gkeep bankprobe: Antworten nach mehr als 3 s gelten als spaet, nicht als Antwort der naechsten Abfrage", function()
    Server({ lat = 6 })
    OpenBank()
    Stub.printed = {}
    SlashCmdList.GRINDKEEP("bankprobe")
    -- je Abfrage: Fenster vorbei, dann auf die Antwort nach 6 s gewartet
    Stub.Advance(5 * (6 + Scanner.SETTLE_SECONDS) + 1)
    eq(Scanner.IsBusy(), false, "Probe beendet")
    local d = T("CORE_PROBE_DECIMAL")
    local late = string.format(T("CORE_PROBE_LATE"), Scanner.PROBE_WINDOW, "6" .. d .. "0")
    local tab1 = printedLine(string.format(T("CORE_PROBE_TAB"), 1, "", "", "", ""):sub(1, 8)) or ""
    local tab2 = printedLine(string.format(T("CORE_PROBE_TAB"), 2, "", "", "", ""):sub(1, 8)) or ""
    local _, nLate1 = tab1:gsub(late:gsub("%p", "%%%0"), "")
    eq(nLate1, 2, "Fach 1: Inhalt und Log spaet nach 6 s: " .. tab1)
    local _, nLate2 = tab2:gsub(late:gsub("%p", "%%%0"), "")
    eq(nLate2, 2, "Fach 2: Inhalt und Log spaet nach 6 s: " .. tab2)
    for _, line in ipairs({ tab1, tab2 }) do
        truthy(not line:find("1x", 1, true), "keine fremde Antwort einer anderen Abfrage zugeordnet: " .. line)
    end
    Stub.Advance(30)
    CloseBank()
    Server()
    Stub.Advance(1)
end)

test("Alte gespeicherte Daten ohne Plaetze: kein Fehler, keine F/P-Zeilen", function()
    CloseBank() -- gespeicherter Stand (bei offener Bank kaemen die Fachnamen aus dem Spiel)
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
    local F0 = prow(rowsOf(decodeCode(Web.BuildCode("alles"))), "F")
    eq(#F0, 2, "ohne gelesenes Fach: je gekauftem Fach eine F-Zeile")
    eq(F0[1][4] .. F0[2][4], "00", "beide sichtbar=0")
    inv.tabCount, inv.tabRead, inv.slots = "x", { true }, { "kaputt" }
    truthy(pcall(Web.BuildCode, "alles"), "kaputte Werte ohne Fehler")
    inv.tabCount, inv.tabNamesAll, inv.tabRead, inv.slots = 1, {}, { true }, { { [5] = "kaputt", [6] = { 2770 } } }
    local ok2, code2 = pcall(Web.BuildCode, "alles")
    truthy(ok2, "kaputte Plaetze ohne Fehler")
    eq(table.concat(prow(rowsOf(decodeCode(code2)), "F")[1], "\t"), "F\t1\t\t1\t0", "kaputte Plaetze verworfen")
    inv.tabCount, inv.tabNamesAll, inv.tabRead, inv.slots = saved[1], saved[2], saved[3], saved[4]
    Stub.bank.tabs[3] = nil
end)

-- ------------------------------------------------------------
-- Pruefung 1.5.0, Schlussrunde: langsamer Server, verlorene Antworten,
-- Server ohne Antwort, Wiederholungsrunde, Bankprobe waehrend eines
-- Einlesens (Nachbauten der Pruefer als bleibende Tests)
-- ------------------------------------------------------------
-- Gildenbank mit n Faechern zu je perTab belegten Plaetzen; fn laeuft
-- damit, danach wird alles zurueckgestellt
local function WithTabs(n, perTab, fn)
    local saved = { tabs = Stub.bank.tabs, slots = Stub.bank.slots, logs = Stub.bank.logs }
    Stub.bank.tabs, Stub.bank.slots, Stub.bank.logs = {}, {}, {}
    for t = 1, n do
        Stub.bank.tabs[t] = { name = "Fach " .. t, viewable = true }
        Stub.bank.slots[t] = {}
        for slot = 1, perTab do
            Stub.bank.slots[t][slot] = { id = ITEM_IDS[(t + slot) % #ITEM_IDS + 1], count = slot }
        end
        Stub.bank.logs[t] = { { type = "deposit", name = "Krunolf Wackelzahn", id = 2770, count = 40 + t, hours = 2 } }
    end
    local ok, err = pcall(fn)
    CloseBank()
    Server()
    Stub.Advance(1)
    Stub.bank.tabs, Stub.bank.slots, Stub.bank.logs = saved.tabs, saved.slots, saved.logs
    if not ok then error(err, 0) end
end

-- Bis der Code da ist (hoechstens maxSec); Rueckgabe: Dauer
local function UntilCode(maxSec)
    local t0 = Stub.clock
    while not WindowCode() and Stub.clock - t0 < (maxSec or 300) do Stub.Advance(0.1) end
    return Stub.clock - t0
end

-- Jede Fach-Aenderung nur auf dem Server: neuer Gegenstand auf Platz 1 und
-- ein Log-Eintrag dazu (der Client kennt beides erst mit der Antwort)
local function ServerChangesAllTabs(n, base)
    for t = 1, n do
        Stub.bank.slots[t][1] = { id = 4306, count = base + t }
        table.insert(Stub.bank.logs[t], { type = "deposit", name = Stub.playerName, id = 4306, count = base + t, hours = 0 })
    end
end

test("Eine verlorene Antwort (Inhalt oder Log von Fach 2): Wiederholung, am Ende alle 8 Faecher frisch", function()
    WithTabs(8, 5, function()
        local base = 500
        for _, kind in ipairs({ "tab", "log" }) do
            base = base + 20
            Server({ lat = 0.2, cache = true })
            OpenBank()
            local dropped = false
            Server({ lat = 0.2, cache = true, drop = function(q)
                if not dropped and q.kind == kind and q.tab == 2 then dropped = true return true end
            end })
            ServerChangesAllTabs(8, base)
            HideWindow()
            Stub.printed = {}
            Stub.ResetQueries()
            SlashCmdList.GRINDKEEP("webseite alles")
            local dt = UntilCode()
            truthy(dropped, "Antwort verworfen")
            truthy(printedHas(T("WEB_FRESH_OK")), kind .. ": frisch nach der Wiederholung: " .. tostring(freshNote()))
            eq(qcount(kind, 2), 2, kind .. ": Fach 2 einmal plus eine Wiederholung")
            -- Wiederholung; beim Inhalt dazu das Log von Fach 2 (sein Inhalt kam
            -- erst nach dem Absenden der Log-Abfrage, siehe ChangedSinceLog)
            eq(#Stub.queries, kind == "tab" and 19 or 18, kind .. ": 17 Abfragen, eine Wiederholung")
            truthy(dt < 9.9 + 3 * Scanner.MISS_BUDGET + 3, kind .. ": Dauer " .. dt)
            local rows = rowsOf(decodeCode(WindowCode()))
            for t = 1, 8 do
                eq(prow(rows, "F")[t][4], "1", kind .. ": Fach " .. t .. " sichtbar")
                truthy(hasRow(rows, "P", tostring(t), "1", "4306", tostring(base + t)), kind .. ": neuer Platz in Fach " .. t)
                eq(txCount(4306, base + t), 1, kind .. ": Vorgang in Fach " .. t)
            end
            Stub.Advance(60)
            eq(#Stub.queries, kind == "tab" and 19 or 18, kind .. ": danach keine Abfrage")
            CloseBank()
            Stub.Advance(1)
        end
        -- Bleibt die Antwort auch in der Wiederholung aus: nur dieses eine Teil
        for _, kind in ipairs({ "tab", "log" }) do
            base = base + 20
            Server({ lat = 0.2, cache = true })
            OpenBank()
            Server({ lat = 0.2, cache = true, drop = function(q) return q.kind == kind and q.tab == 2 end })
            ServerChangesAllTabs(8, base)
            HideWindow()
            Stub.printed = {}
            Stub.ResetQueries()
            SlashCmdList.GRINDKEEP("webseite alles")
            UntilCode()
            local note = freshNote() or ""
            local miss = missingOf(note)
            local want = string.format(T(kind == "tab" and "REFRESH_PART_TABITEMS" or "REFRESH_PART_TABLOG"), 2)
            local n = 0
            for _ in pairs(miss) do n = n + 1 end
            truthy(miss[want] and n == 1, kind .. ": nur '" .. want .. "' genannt: " .. note)
            eq(qcount(kind, 2), 2, kind .. ": Wiederholung hoechstens einmal")
            local rows = rowsOf(decodeCode(WindowCode()))
            for t = 1, 8 do
                if kind == "tab" and t == 2 then
                    eq(prow(rows, "F")[2][4] .. prow(rows, "F")[2][5], "00", "Fach 2 sichtbar=0")
                else
                    truthy(hasRow(rows, "P", tostring(t), "1", "4306", tostring(base + t)), kind .. ": Fach " .. t .. " frisch")
                end
            end
            CloseBank()
            Stub.Advance(1)
        end
    end)
end)

test("Server antwortet gar nicht: nach zwei Abfragen ohne Antwort Abbruch, ehrlicher Hinweis", function()
    WithTabs(8, 5, function()
        Server({ lat = 0.2 })
        OpenBank()
        Server({ drop = function() return true end })
        HideWindow()
        Stub.printed = {}
        Stub.ResetQueries()
        SlashCmdList.GRINDKEEP("webseite alles")
        local dt = UntilCode()
        eq(#Stub.queries, Scanner.MAX_MISSES, "nur zwei Abfragen")
        truthy(dt <= Scanner.MAX_MISSES * Scanner.MISS_BUDGET + 2.5, "schnell abgebrochen: " .. dt)
        truthy(printedHas(string.format(T("CORE_NO_ANSWER"), Scanner.MAX_MISSES)), "Meldung 'Server antwortet nicht'")
        local miss = missingOf(freshNote())
        for t = 1, 8 do truthy(miss[string.format(T("REFRESH_PART_TAB"), t)], "Fach " .. t .. " genannt") end
        truthy(miss[T("REFRESH_PART_MONEYLOG")], "Geld-Log genannt")
        eq(printedCount(T("WEB_FRESH_OK")), 0, "nicht 'frisch'")
        local F = prow(rowsOf(decodeCode(WindowCode())), "F")
        for t = 1, 8 do eq(F[t][4], "0", "Fach " .. t .. " sichtbar=0") end
        Stub.Advance(300)
        eq(#Stub.queries, Scanner.MAX_MISSES, "danach keine Abfrage")
    end)
end)

test("Langsamer Server (2,1 bis 6 s): Bestand nach dem Besuch und nach einer Einzahlung, S/P/T im Code", function()
    local n = 0
    for _, lat in ipairs({ 2.1, 2.5, 4, 6 }) do
        n = n + 1
        local before, own = 600 + n, 610 + n
        -- schon vor dem Besuch auf dem Server, der Client kennt es nicht
        Stub.bank.slots[1][10] = { id = 4306, count = before }
        table.insert(Stub.bank.logs[1], { type = "deposit", name = "Krunolf Wackelzahn", id = 4306, count = before, hours = 0 })
        Server({ lat = lat, cache = true })
        Stub.cache.slots[1][10] = nil
        Stub.cache.logs[1] = {}
        Stub.ResetQueries()
        Stub.Fire("GUILDBANKFRAME_OPENED")
        Stub.Advance(0.6)
        SettleIdle(200)
        local label = "lat=" .. lat
        local other = 0 -- Seidenstoff aus frueheren Tests
        for t, list in pairs(Stub.bank.slots) do
            if Stub.bank.tabs[t] and Stub.bank.tabs[t].viewable then
                for slot, sl in pairs(list) do if sl.id == 4306 and not (t == 1 and slot == 10) then other = other + sl.count end end
            end
        end
        eq(qcount(), fullScanQueries(), "Einlesen beim Oeffnen ohne Wiederholung, " .. label)
        eq(DB.GetInventoryCount(4306), other + before, "Bestand nach dem Besuch, " .. label)
        eq(txCount(4306, before), 1, "Vorgang im Log, " .. label)
        -- eigene Einzahlung (der Client sieht sie sofort)
        DepositItem(1, 11, 4306, own)
        Stub.Advance(Scanner.DEBOUNCE_SECONDS + 0.5)
        SettleIdle(200)
        eq(DB.GetInventoryCount(4306), other + before + own, "Bestand nach der Einzahlung, " .. label)
        eq(txCount(4306, own), 1, "Einzahlung im Log, " .. label)
        HideWindow()
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("webseite alles")
        UntilCode()
        truthy(printedHas(T("WEB_FRESH_OK")), "frisch, " .. label .. ": " .. tostring(freshNote()))
        local rows = rowsOf(decodeCode(WindowCode()))
        truthy(hasRow(rows, "S", "4306", "Seidenstoff", tostring(other + before + own)), "S-Zeile, " .. label)
        truthy(hasRow(rows, "P", "1", "10", "4306", tostring(before)), "P-Zeile Platz 10, " .. label)
        truthy(hasRow(rows, "P", "1", "11", "4306", tostring(own)), "P-Zeile Platz 11, " .. label)
        local tBefore, tOwn = 0, 0
        for _, r in ipairs(rows) do
            if r[1] == "T" and r[8] == "4306" and r[9] == tostring(before) then tBefore = tBefore + 1 end
            if r[1] == "T" and r[8] == "4306" and r[9] == tostring(own) then tOwn = tOwn + 1 end
        end
        eq(tBefore .. "/" .. tOwn, "1/1", "T-Zeilen, " .. label)
        CloseBank()
        Stub.bank.slots[1][10], Stub.bank.slots[1][11] = nil, nil
        Stub.Advance(1)
    end
    Server()
end)

test("Bank in der Log-Phase geschlossen: nach dem Abgleich sichtbar, davor ehrlich sichtbar=0", function()
    -- Abgleich (a) laeuft MISS_BUDGET nach der letzten Inhalts-Abfrage (neben
    -- den Logs). Bank zu danach: Faecher sichtbar; davor: sichtbar=0, genannt.
    WithTabs(8, 5, function()
        for _, case in ipairs({ { lat = 1.0, after = true }, { lat = 0.2, after = false } }) do
            Server({ lat = case.lat, cache = true })
            OpenBank()
            Server({ lat = case.lat, cache = true })
            ServerChangesAllTabs(8, case.after and 700 or 720)
            local base = case.after and 700 or 720
            HideWindow()
            Stub.printed = {}
            Stub.ResetQueries()
            SlashCmdList.GRINDKEEP("webseite alles")
            while qcount("log") < 1 do Stub.Advance(0.1) end -- Inhalt aller Faecher abgefragt
            local lastTab = 0
            for _, q in ipairs(Stub.queries) do if q.kind == "tab" then lastTab = math.max(lastTab, q.at) end end
            if case.after then
                while Stub.clock < lastTab + Scanner.MISS_BUDGET + 0.5 do Stub.Advance(0.1) end
                truthy(not WindowCode(), "Logs laufen noch")
            end
            CloseBank()
            Stub.Advance(0.1)
            local note = printedLine(Head("WEB_FRESH_CLOSED")) or ""
            local miss = missingOf(note)
            local rows = rowsOf(decodeCode(WindowCode()))
            for t = 1, 8 do
                if case.after then
                    eq(prow(rows, "F")[t][4], "1", "Fach " .. t .. " sichtbar")
                    truthy(hasRow(rows, "P", tostring(t), "1", "4306", tostring(base + t)), "neuer Platz in Fach " .. t)
                    eq(miss[string.format(T("REFRESH_PART_TABITEMS"), t)], nil, "Inhalt von Fach " .. t .. " nicht genannt")
                else
                    eq(prow(rows, "F")[t][4], "0", "vor dem Abgleich: Fach " .. t .. " sichtbar=0")
                    truthy(miss[string.format(T("REFRESH_PART_TAB"), t)] or miss[string.format(T("REFRESH_PART_TABITEMS"), t)],
                        "vor dem Abgleich: Fach " .. t .. " genannt: " .. note)
                end
            end
            truthy(miss[string.format(T("REFRESH_PART_TABLOG"), 8)] or miss[string.format(T("REFRESH_PART_TAB"), 8)], "Log von Fach 8 genannt: " .. note)
            CloseBank()
            Server()
            Stub.Advance(Scanner.FRESH_REUSE_SECONDS + 1)
        end
    end)
end)

test("Einzahlung nach dem Abgleich der Faecher, Bank gleich zu: neuer Platz oder sichtbar=0", function()
    -- Abgleich (a) ist gelaufen, die Logs laufen; dann eine Einzahlung in
    -- Fach 1 und 0,1 s spaeter Bank zu: der gespeicherte Abgleich gilt nicht mehr
    for _, lat in ipairs({ 0.2, 1.0 }) do
        Server({ lat = lat, cache = true })
        OpenBank()
        HideWindow()
        Stub.printed = {}
        Stub.ResetQueries()
        SlashCmdList.GRINDKEEP("webseite alles")
        while qcount("log") < 1 do Stub.Advance(0.05) end
        DepositItem(1, 61, 2840, 7)
        Stub.Advance(0.1)
        CloseBank()
        Stub.Advance(0.1)
        local rows = rowsOf(decodeCode(WindowCode()))
        local f = prow(rows, "F")[1]
        truthy(f[4] == "0" or hasRow(rows, "P", "1", "61", "2840", "7"),
            "Fach 1: neuer Platz oder sichtbar=0 bei " .. lat .. " s: " .. table.concat(f, " "))
        eq(f[4], "0", "Fach 1 sichtbar=0 (Abgleich nach der Einzahlung fehlt) bei " .. lat)
        Stub.bank.slots[1][61] = nil
        Server()
        Stub.Advance(1)
    end
end)

test("Platz ohne ItemID beim Export: Fach ehrlich unvollstaendig und im Hinweis genannt", function()
    Server({ lat = 0.2, cache = true })
    OpenBank()
    local first = Stub.bank.slots[2][1]
    local countBefore = DB.GetInventoryCount(first.id)
    local savedLink = GetGuildBankItemLink
    GetGuildBankItemLink = function(tab, slot)
        if tab == 2 and slot == 1 then return nil end
        return savedLink(tab, slot)
    end
    HideWindow()
    Stub.printed = {}
    SlashCmdList.GRINDKEEP("webseite alles")
    UntilCode()
    GetGuildBankItemLink = savedLink
    -- Bestand dieses Fachs bleibt der zuletzt gespeicherte (der Stapel faellt nicht weg)
    eq(DB.GetInventoryCount(first.id), countBefore, "Bestand mit dem Stapel ohne ItemID")
    local rowsS = rowsOf(decodeCode(WindowCode()))
    truthy(hasRow(rowsS, "S", tostring(first.id), (C_Item.GetItemInfo(first.id)), tostring(countBefore)), "S-Zeile mit dem gespeicherten Bestand")
    eq(printedCount(T("WEB_FRESH_OK")), 0, "nicht 'frisch'")
    local note = freshNote() or ""
    truthy(missingOf(note)[string.format(T("REFRESH_PART_TABSLOTS"), 2)], "Plaetze von Fach 2 genannt: " .. note)
    local F = prow(rowsOf(decodeCode(WindowCode())), "F")
    eq(F[2][4] .. F[2][5], "00", "Fach 2 sichtbar=0")
    eq(F[1][4], "1", "Fach 1 sichtbar")
    CloseBank()
    Server()
    OpenBank() -- wieder vollstaendig
    CloseBank()
end)

test("Live gelesener Fachname wird gespeichert: Export bei geschlossener Bank nennt den neuen Namen", function()
    Server()
    OpenBank()
    HideWindow()
    SlashCmdList.GRINDKEEP("webseite alles")
    UntilCode()
    Stub.bank.tabs[1].name = "Umbenannt\127X"
    Stub.Advance(2)
    HideWindow()
    SlashCmdList.GRINDKEEP("webseite alles") -- Weg "recent": Name live aus dem Spiel
    eq(prow(rowsOf(decodeCode(WindowCode())), "F")[1][3], "Umbenannt X", "neuer Name bei offener Bank")
    CloseBank()
    HideWindow()
    SlashCmdList.GRINDKEEP("webseite alles")
    eq(prow(rowsOf(decodeCode(WindowCode())), "F")[1][3], "Umbenannt X", "neuer Name auch bei geschlossener Bank")
    Stub.bank.tabs[1].name = "Erze"
    OpenBank()
    CloseBank()
end)

test("Bankprobe: eine fehlende Antwort verschiebt die uebrigen nicht", function()
    local d = T("CORE_PROBE_DECIMAL")
    local one = string.format(T("CORE_PROBE_EVENTS"), 1, "0" .. d .. "2")
    local none = string.format(T("CORE_PROBE_NONE"), Scanner.PROBE_WINDOW)
    local function TabLine(t) return printedLine(string.format(T("CORE_PROBE_TAB"), t, "", "", "", ""):sub(1, 8)) or "" end
    local function Count(line, text) local _, k = line:gsub(text:gsub("%p", "%%%0"), "") return k end
    WithTabs(8, 7, function()
        -- nur die Log-Antwort von Fach 1 fehlt
        Server({ lat = 0.2 })
        OpenBank()
        Server({ lat = 0.2, drop = function(q) return q.kind == "log" and q.tab == 1 end })
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("bankprobe")
        local g = 0
        while Scanner.IsBusy() and g < 1000 do Stub.Advance(0.1); g = g + 1 end
        eq(Scanner.IsBusy(), false, "Probe beendet")
        local l1 = TabLine(1)
        eq(Count(l1, none), 1, "Fach 1: Log ohne Antwort: " .. l1)
        eq(Count(l1, one), 1, "Fach 1: Inhalt 1x nach 0,2 s: " .. l1)
        for t = 2, 8 do eq(Count(TabLine(t), one), 2, "Fach " .. t .. ": beide 1x nach 0,2 s: " .. TabLine(t)) end
        local money = printedLine(Head("CORE_PROBE_MONEY")) or ""
        eq(Count(money, one), 1, "Geld-Log 1x nach 0,2 s: " .. money)
        CloseBank()
        -- nur der Inhalt von Fach 2 fehlt
        Server({ lat = 0.2 })
        OpenBank()
        Server({ lat = 0.2, drop = function(q) return q.kind == "tab" and q.tab == 2 end })
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("bankprobe")
        g = 0
        while Scanner.IsBusy() and g < 1000 do Stub.Advance(0.1); g = g + 1 end
        eq(Count(TabLine(2), none), 1, "Fach 2: Inhalt ohne Antwort: " .. TabLine(2))
        eq(Count(TabLine(3), one), 2, "Fach 3 richtig zugeordnet: " .. TabLine(3))
    end)
end)

test("Bankprobe waehrend eines Nachlesens wartet und startet von selbst (Pruefablauf Schritt 4 bis 6)", function()
    local ProbeStarted = T("CORE_PROBE_START"):match("%%d(.-)%%d") -- " Abfragen nacheinander, ..."
    local saveTabs = Stub.bank.tabs
    Stub.bank.tabs = { { name = "Erze", viewable = true } }
    for _, lat in ipairs({ 0.1, 0.3, 0.5, 0.8, 1.2, 1.9 }) do
        local label = "lat=" .. lat
        Server({ lat = lat })
        OpenBank()
        DepositGold(10000)
        Stub.Advance(1)
        DepositItem(1, 92, 4306, 20)
        Stub.Advance(3)
        local busy = Scanner.IsBusy()
        if lat >= 0.5 then truthy(busy, "Nachlesen laeuft noch, " .. label) end
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("bankprobe")
        eq(printedHas(T("CORE_SCAN_RUNNING")), false, "keine Ablehnung, " .. label)
        eq(printedHas(T("CORE_PROBE_WAIT")), busy, "Wartemeldung genau dann, wenn eingelesen wird, " .. label)
        local g = 0
        while Scanner.IsBusy() and g < 1000 do Stub.Advance(0.1); g = g + 1 end
        truthy(printedHas(ProbeStarted), "Probe gestartet, " .. label)
        truthy(printedHas(Head("CORE_PROBE_MONEY")), "Geld-Zeile, " .. label)
        eq(printedHas(Head("CORE_PROBE_WAIT_TIMEOUT")), false, "kein Abbruch des Wartens, " .. label)
        CloseBank()
        Stub.bank.slots[1][92] = nil
        Stub.Advance(5)
    end
    Stub.bank.tabs = saveTabs
    Server()
    -- Dauert das laufende Einlesen zu lange: klare Meldung, Probe startet nicht
    WithTabs(8, 3, function()
        Server({ lat = 5.9 })
        OpenBank()
        HideWindow()
        SlashCmdList.GRINDKEEP("webseite alles")
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("bankprobe")
        Stub.Advance(Scanner.PROBE_WAIT_MAX + 1)
        truthy(printedHas(Head("CORE_PROBE_WAIT_TIMEOUT")), "Meldung nach " .. Scanner.PROBE_WAIT_MAX .. " s")
        eq(printedHas(ProbeStarted), false, "Probe nicht gestartet")
        UntilCode()
    end)
    -- Bank zu, waehrend die Probe wartet: abgebrochen, startet spaeter nicht
    Server({ lat = 1.0 })
    OpenBank()
    DepositGold(10000)
    Stub.Advance(Scanner.DEBOUNCE_SECONDS + 0.2)
    Stub.printed = {}
    SlashCmdList.GRINDKEEP("bankprobe")
    truthy(printedHas(T("CORE_PROBE_WAIT")), "wartet")
    CloseBank()
    truthy(printedHas(T("CORE_PROBE_CLOSED")), "abgebrochen")
    Stub.Advance(60)
    eq(printedHas(ProbeStarted), false, "startet nach dem Schliessen nicht")
    Server()
end)

test("Keine Rueckkopplung: Abfragen ueber 300 s bei 1 bis 8 Faechern und jedem Server", function()
    local modes = {
        { lat = 0.2 }, { lat = 2.5 }, { lat = 6 }, { drop = function() return true end },
        { lat = 0.2, dup = 0.05 }, { lat = 0.2, dup = 1.2 }, { lat = 2.5, dup = 0.3 },
    }
    local report = {}
    for _, n in ipairs({ 1, 2, 4, 8 }) do
        WithTabs(n, 3, function()
            for mi, m in ipairs(modes) do
                local dead = m.drop ~= nil
                local label = n .. " Faecher, Modus " .. mi
                m.cache = true
                Server(m)
                Stub.ResetQueries()
                Stub.Fire("GUILDBANKFRAME_OPENED")
                Stub.Advance(300)
                local open = #Stub.queries
                eq(open, dead and Scanner.MAX_MISSES or 2 * n + 1, "Oeffnen: " .. label)
                -- eine Einzahlung (Gegenstand und Gold): wenige Abfragen
                DepositItem(1, 50, 4306, 3)
                DepositGold(5)
                Stub.Advance(300)
                local deposit = #Stub.queries - open
                -- Log von Fach 1 und Geld-Log; ohne Antworten hoechstens so viele
                truthy(deposit <= 2 and (dead or deposit == 2), "Einzahlung: " .. deposit .. ", " .. label)
                -- Export: hoechstens eine Wiederholungsrunde
                HideWindow()
                SlashCmdList.GRINDKEEP("webseite alles")
                Stub.Advance(300)
                local export = #Stub.queries - open - deposit
                eq(export, dead and Scanner.MAX_MISSES or 2 * n + 1, "Export: " .. label)
                local per = {}
                for i = open + deposit + 1, #Stub.queries do
                    local q = Stub.queries[i]
                    local k = q.kind .. q.tab
                    per[k] = (per[k] or 0) + 1
                    truthy(per[k] <= 2, "jede Abfrage hoechstens zweimal je Export: " .. k .. ", " .. label)
                end
                Stub.Advance(300)
                eq(#Stub.queries, open + deposit + export, "danach 300 s Ruhe, " .. label)
                report[#report + 1] = string.format("%s: %d/%d/%d", label, open, deposit, export)
                CloseBank()
                Stub.bank.slots[1][50] = nil
                Stub.Advance(1)
            end
            -- eine Antwort geht beim Export einmal verloren: Wiederholung genau einmal
            local dropped = false
            Server({ lat = 0.2, cache = true })
            OpenBank()
            Server({ lat = 0.2, cache = true, drop = function(q)
                if not dropped and q.kind == "tab" and q.tab == 1 then dropped = true return true end
            end })
            Stub.ResetQueries()
            HideWindow()
            SlashCmdList.GRINDKEEP("webseite alles")
            Stub.Advance(300)
            eq(#Stub.queries, 2 * n + 2, n .. " Faecher: eine Wiederholung")
            eq(qcount("tab", 1), 2, n .. " Faecher: Fach 1 zweimal")
        end)
    end
end)

test("Fremdes Inhalts-Ereignis waehrend der Inhalts-Abfrage: nie alte Plaetze als frisch", function()
    -- Vorher aendert ein anderer jedes Fach auf dem Server (Client weiss nichts).
    -- Waehrend der Inhalts-Abfrage des letzten Fachs kommt ein fremdes
    -- GUILDBANKBAGSLOTS_CHANGED (Ereignis, Einzahlung oder Klick im Spiel).
    -- Ergebnis: neue Plaetze oder sichtbar=0, nie alte Plaetze mit sichtbar=1.
    local base, runs, visibleAfterLog = 800, 0, 0
    for _, n in ipairs({ 1, 2, 8 }) do
        WithTabs(n, 3, function()
            for _, lat in ipairs({ 0.2, 1.0, 2.5 }) do
                for _, stoer in ipairs({ "none", "bagevt", "deposit", "userclick" }) do
                    for _, schluss in ipairs({ "log", 4, 8, 15, "offen", "limit" }) do
                        runs = runs + 1
                        base = base + 10
                        local label = string.format("%d Faecher, %.1f s, %s, Schluss %s", n, lat, stoer, tostring(schluss))
                        Server({ lat = lat, cache = true })
                        OpenBank()
                        Server({ lat = lat, cache = true })
                        ServerChangesAllTabs(n, base)
                        HideWindow()
                        Stub.printed = {}
                        Stub.ResetQueries()
                        local storm = false
                        local function tick()
                            if not storm then return end
                            Stub.Fire("GUILDBANKLOG_UPDATE")
                            C_Timer.After(0.1, tick)
                        end
                        local t0 = Stub.clock
                        SlashCmdList.GRINDKEEP("webseite alles")
                        if schluss == "limit" then storm = true; tick() end -- Ende am Gesamtlimit
                        local fired, closed, sentLast = false, false, nil
                        while not WindowCode() and Stub.clock - t0 < 300 do
                            Stub.Advance(0.05)
                            for _, q in ipairs(Stub.queries) do
                                if not sentLast and q.kind == "tab" and q.tab == n and not q.user then sentLast = q.at end
                            end
                            if sentLast and not fired and Stub.clock >= sentLast + 0.2 then
                                fired = true
                                if stoer == "bagevt" then Stub.Fire("GUILDBANKBAGSLOTS_CHANGED")
                                elseif stoer == "deposit" then DepositItem(1, 60, 2840, 7)
                                elseif stoer == "userclick" then QueryGuildBankTab(1); Stub.queries[#Stub.queries].user = true end
                            end
                            if not closed and schluss == "log" and qcount("log") > 0 then CloseBank(); closed = true end
                            if not closed and type(schluss) == "number" and Stub.clock - t0 >= schluss then CloseBank(); closed = true end
                        end
                        storm = false
                        local rows = rowsOf(decodeCode(WindowCode()))
                        for t = 1, n do
                            local f = prow(rows, "F")[t]
                            if f[4] == "1" then
                                truthy(hasRow(rows, "P", tostring(t), "1", "4306", tostring(base + t)),
                                    "Fach " .. t .. " sichtbar nur mit neuen Plaetzen: " .. label)
                            else
                                eq(f[5], "0", "Fach " .. t .. " sichtbar=0 ohne Plaetze: " .. label)
                                truthy(missingOf(freshNote())[string.format(T("REFRESH_PART_TABITEMS"), t)]
                                    or missingOf(freshNote())[string.format(T("REFRESH_PART_TAB"), t)],
                                    "Fach " .. t .. " im Hinweis genannt: " .. label)
                            end
                        end
                        if schluss == "log" and stoer == "none" then visibleAfterLog = visibleAfterLog + 1 end
                        CloseBank()
                        Stub.bank.slots[1][60] = nil
                        Server()
                        Stub.Advance(Scanner.FRESH_REUSE_SECONDS + 1)
                    end
                end
            end
        end)
    end
    truthy(runs == 216 and visibleAfterLog == 9, "alle Varianten: " .. runs .. "/" .. visibleAfterLog)
end)

test("Nicht frisch gemeldetes Fach bleibt bei geschlossener Bank ohne Plaetze, bis es wieder frisch ist", function()
    WithTabs(3, 4, function()
        Server({ lat = 0.2, cache = true })
        OpenBank()
        Stub.now = Stub.now + 1800
        Server({ lat = 0.2, cache = true, drop = function(q) return q.kind == "tab" and q.tab == 2 end })
        Stub.bank.slots[2][1] = { id = 4306, count = 20 }
        HideWindow()
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("webseite alles")
        UntilCode()
        eq(prow(rowsOf(decodeCode(WindowCode())), "F")[2][4], "0", "offen: Fach 2 sichtbar=0")
        CloseBank()
        Stub.now = Stub.now + 60
        HideWindow()
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("webseite alles")
        local rows = rowsOf(decodeCode(WindowCode()))
        eq(table.concat(prow(rows, "F")[2], "\t"), "F\t2\tFach 2\t0\t0", "zu: Fach 2 weiter ohne Plaetze")
        for _, r in ipairs(prow(rows, "P")) do truthy(r[2] ~= "2", "keine alten Plaetze in Fach 2") end
        eq(prow(rows, "F")[1][4], "1", "Fach 1 sichtbar")
        local note = printedLine(Head("WEB_STORED_AGE")) or ""
        truthy(note:find(string.format(T("WEB_STORED_STALE"), string.format(T("REFRESH_PART_TAB"), 2)), 1, true), "Hinweis nennt Fach 2: " .. note)
        -- Alter des aeltesten Inhalts im Code: der Bestand von Fach 2 stammt vom Oeffnen (31 Minuten)
        truthy(note:find(string.format(T("WEB_STORED_AGE"), string.format(T("WEB_AGE_MINUTES"), 31)), 1, true), "Alter des aeltesten Fachinhalts: " .. note)
        -- wieder frisch gelesen: Plaetze zurueck, auch bei geschlossener Bank
        Server({ lat = 0.2, cache = true })
        OpenBank()
        CloseBank()
        HideWindow()
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("webseite alles")
        rows = rowsOf(decodeCode(WindowCode()))
        eq(prow(rows, "F")[2][4], "1", "nach frischem Lesen wieder sichtbar")
        truthy(hasRow(rows, "P", "2", "1", "4306", "20"), "mit den neuen Plaetzen")
        eq(printedHas(Head("WEB_STORED_STALE")), false, "kein Hinweis mehr")
    end)
end)

test("Gesamtlimit: Antworten bis 6,9 s (im Nachfenster) lassen den Export frisch enden", function()
    local cases = { { 8, 6.2 }, { 8, 6.6 }, { 8, 6.9 }, { 1, 6.9 } }
    for _, c in ipairs(cases) do
        local n, lat = c[1], c[2]
        WithTabs(n, 3, function()
            Server({ lat = 0.2 })
            OpenBank()
            Server({ lat = lat })
            HideWindow()
            Stub.printed = {}
            Stub.ResetQueries()
            SlashCmdList.GRINDKEEP("webseite alles")
            local dt = UntilCode(400)
            truthy(printedHas(T("WEB_FRESH_OK")), n .. " Faecher bei " .. lat .. " s frisch (" .. dt .. " s): " .. tostring(freshNote()))
            truthy(dt < Scanner.RefreshLimit(2 * n + 1), "unter dem Gesamtlimit")
            eq(#Stub.queries, 2 * n + 1, "keine Wiederholung noetig")
        end)
    end
end)

test("Zweiter Export nach einem am Gesamtlimit beendeten Export liest neu ein", function()
    Server({ lat = 0.2, cache = true })
    OpenBank()
    HideWindow()
    Stub.printed = {}
    local storm = true
    local function tick()
        if not storm then return end
        Stub.Fire("GUILDBANKLOG_UPDATE")
        C_Timer.After(0.1, tick)
    end
    SlashCmdList.GRINDKEEP("webseite alles")
    tick() -- endlose Log-Ereignisse: der erste Export endet am Gesamtlimit
    UntilCode(200)
    truthy(Scanner.IsBusy(), "Lauf des ersten Exports laeuft noch")
    Stub.Advance(0.5)
    Stub.bank.slots[2][74] = { id = 12360, count = 9 } -- neu, nur auf dem Server
    HideWindow()
    Stub.printed = {}
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("webseite alles")
    Stub.Advance(0.5)
    storm = false
    UntilCode(200)
    truthy(#Stub.queries >= fullScanQueries(), "neu angefragt: " .. #Stub.queries)
    truthy(printedHas(T("WEB_FRESH_OK")), "zweiter Export frisch: " .. tostring(freshNote()))
    truthy(hasRow(rowsOf(decodeCode(WindowCode())), "P", "2", "74", "12360", "9"), "mit dem neuen Inhalt")
    Stub.bank.slots[2][74] = nil
    CloseBank()
    Server()
    Stub.Advance(1)
end)

-- ------------------------------------------------------------
-- Selbstangriff (nach den Zufallsangriffen der Nachpruefungen, pruef81 und
-- pruef85): je Lauf ein Szenario
--   basis      1 bis 8 Faecher, Antwortzeiten bis 6 s (fest oder je Abfrage
--              schwankend), verlorene Antworten (Wiederholungsrunde), fremde
--              Inhalts- und Log-Ereignisse, Klicks auf Fach und Log, eigene
--              Ein- und Auszahlungen (Gold auch ohne Geld-Ereignis), doppelte
--              Ereignisse, ein "boeser" Client, Bank zu zu jedem Zeitpunkt
--   grenze     1 bis 2 Faecher, Antwortzeiten 6,0 bis 7,5 s, Zeitschritt 0,01 s
--   einzahlzu  Ein- oder Auszahlung, 0,02 bis 1,2 s spaeter Bank zu
--   paar       nach einem frischen Export Ein- und Auszahlung desselben
--              Stapels (oder Golds), dann ein zweiter Export innerhalb von 10 s
--   kauf       waehrend des Exports kommt ein Fach dazu, oft mit Einzahlung
-- Gezaehlt wird:
--   INHALT-ALT  sichtbar=1, aber nicht der neue Inhalt (oder eine eigene
--               Einzahlung fehlt auf ihrem Platz)
--   T-FEHLT     ein Vorgang fehlt in T, ohne dass sein Log im Hinweis steht
--   FRISCH-0    Hinweis "frisch", aber ein Fach sichtbar=0
-- Getrennt gezaehlt wird der in Kauf genommene Restfall: eine Abfrage bekam
-- innerhalb der Grenze (MISS_BUDGET) keine Antwort - die Antwort ging
-- verloren ("nie") oder kam spaeter ("spaet") -, und waehrend das Addon auf
-- SIE wartete (bis zur naechsten eigenen Abfrage), kam ein Ereignis
-- derselben Art. Ohne diesen Restfall muessen alle Zaehler 0 sein.
-- Laeufe: GK_ANGRIFF_LAEUFE (Standard je Profil, siehe Test), Startwert fest.
-- ------------------------------------------------------------
local function Angriff(runs, seed)
    -- Eigener Zufall (fest, unabhaengig von math.random): Park-Miller
    -- (16807 mod 2^31-1) mit gemischtem Startwert und Vorlauf.
    local M = 2147483647
    local state = (seed * 7919 + 104729) % M
    if state == 0 then state = 1 end
    local function step() state = (state * 16807) % M end
    for _ = 1, 25 + seed % 97 do step() end
    local function rnd()
        step()
        return (state - 1) / (M - 1)
    end
    local function pick(t) return t[math.floor(rnd() * #t) + 1] end
    local count = { runs = 0, alt = 0, tfehlt = 0, frisch0 = 0, restNie = 0, restSpaet = 0, restRuns = 0, ok = 0,
                    combos = 0, scen = {} }
    local combos = {}
    local samples = {}
    local unique = 50000 + seed % 1000 * 50
    for run = 1, runs do
        count.runs = count.runs + 1
        local scen = pick({ "basis", "basis", "basis", "basis", "grenze", "einzahlzu", "paar", "kauf",
            "versteckt", "versteckt", "sichtzwischen", "null" })
        count.scen[scen] = (count.scen[scen] or 0) + 1
        local n = scen == "grenze" and pick({ 1, 2 }) or pick({ 1, 2, 4, 8 })
        local L = scen == "grenze" and (6.0 + rnd() * 1.5) or pick({ 0.2, 0.5, 1.0, 2.5, 4.0, 6.0 })
        local Lmin = scen == "grenze" and 6.0 or 0.1
        local fluct = rnd() < 0.5
        local pDrop = rnd() < 0.3 and 0.15 or 0
        local client = pick({ "normal", "normal", "normal", "dup", "evil" })
        local dupAfter = pick({ 0.05, 0.4, 1.2 })
        local tickStep = scen == "grenze" and 0.01 or 0.1
        local combo = table.concat({ scen, n, math.floor(L * 10), tostring(fluct), pDrop, client, dupAfter }, "/")
        if not combos[combo] then combos[combo] = true; count.combos = count.combos + 1 end
        local saved = { tabs = Stub.bank.tabs, slots = Stub.bank.slots, logs = Stub.bank.logs, money = Stub.bank.money }
        Stub.bank.tabs, Stub.bank.slots, Stub.bank.logs = {}, {}, {}
        Stub.bank.money = { { type = "deposit", name = "Krunolf Wackelzahn", amount = 100, hours = 3 } }
        for t = 1, n do
            Stub.bank.tabs[t] = { name = "Fach " .. t, viewable = true }
            Stub.bank.slots[t] = { [2] = { id = 2770, count = 3 }, [3] = { id = 2589, count = 4 } }
            Stub.bank.slots[t][1] = { id = 2589, count = 9 }
            Stub.bank.logs[t] = { { type = "deposit", name = "Krunolf Wackelzahn", id = 2770, count = 3, hours = 2 } }
        end
        -- Oeffnen mit schnellem Server, dann der Angriffs-Server
        Server({ lat = 0.2, cache = true })
        OpenBank()
        Server({ lat = 0.2, cache = true })
        local atkOpen = true
        local events = {}  -- { kind, at, q }: q = beantwortete Abfrage (auch des Nutzers) oder nil (fremd)
        local addonQ = {}
        local function fire(kind, q)
            if not atkOpen then return end
            events[#events + 1] = { kind = kind, at = Stub.clock, q = q }
            Stub.Fire(kind == "BAG" and "GUILDBANKBAGSLOTS_CHANGED" or "GUILDBANKLOG_UPDATE")
        end
        local function copyTab(tab)
            local c = {}
            for k, v in pairs(Stub.bank.slots[tab] or {}) do c[k] = v end
            return c
        end
        local function query(kind, tab, user)
            local q = { kind = kind, tab = tab, at = Stub.clock, user = user }
            table.insert(Stub.queries, q)
            if not user then addonQ[#addonQ + 1] = q end
            local ek = kind == "tab" and "BAG" or "LOG"
            if client == "evil" then table.insert(Stub.timers, { due = Stub.clock, fn = function() fire("BAG", nil) end }) end
            if not user and rnd() < pDrop then q.dropped = true return end
            local lat = fluct and (Lmin + rnd() * (L - Lmin)) or L
            q.lat = lat
            table.insert(Stub.timers, { due = Stub.clock + lat, fn = function()
                if not atkOpen then return end
                if kind == "tab" then Stub.cache.slots[tab] = copyTab(tab)
                elseif tab == MAX_GUILDBANK_TABS + 1 then Stub.cache.money = {}
                    for k, v in ipairs(Stub.bank.money) do Stub.cache.money[k] = v end
                else Stub.cache.logs[tab] = {}
                    for k, v in ipairs(Stub.bank.logs[tab] or {}) do Stub.cache.logs[tab][k] = v end end
                fire(ek, q)
            end })
            if client == "dup" then
                table.insert(Stub.timers, { due = Stub.clock + lat + dupAfter, fn = function() fire(ek, nil) end })
            end
        end
        QueryGuildBankTab = function(t) query("tab", t, false) end
        QueryGuildBankLog = function(t) query("log", t, false) end
        unique = unique + 40
        local base = unique
        local expected = {}
        local nDep = 0
        local function depItem(tab, withdraw)
            nDep = nDep + 1
            local slot = 40 + nDep
            local cnt = base + 10 + nDep
            table.insert(Stub.bank.logs[tab], { type = "deposit", name = Stub.playerName, id = 2840, count = cnt, hours = 0 })
            Stub.bank.slots[tab][slot] = { id = 2840, count = cnt }
            Stub.cache.slots[tab] = Stub.cache.slots[tab] or {}
            Stub.cache.slots[tab][slot] = { id = 2840, count = cnt }
            local e = { kind = "item", tab = tab, id = 2840, count = cnt, slot = slot, need = 1 }
            expected[#expected + 1] = e
            events[#events + 1] = { kind = "BAG", at = Stub.clock }
            Stub.Fire("GUILDBANKBAGSLOTS_CHANGED")
            if withdraw then
                table.insert(Stub.bank.logs[tab], { type = "withdraw", name = Stub.playerName, id = 2840, count = cnt, hours = 0 })
                Stub.bank.slots[tab][slot] = nil
                Stub.cache.slots[tab][slot] = nil
                e.slot, e.need = nil, 2
            end
            return e
        end
        local function depGold(withdraw, noEvent)
            nDep = nDep + 1
            local amount = base + 10 + nDep
            table.insert(Stub.bank.money, { type = "deposit", name = Stub.playerName, amount = amount, hours = 0 })
            Stub.bank.balance = Stub.bank.balance + amount
            local e = { kind = "gold", amount = amount, need = 1 }
            expected[#expected + 1] = e
            if not noEvent then Stub.Fire("GUILDBANK_UPDATE_MONEY") end
            if withdraw then
                -- im Spiel liegt zwischen Ein- und Auszahlung mindestens ein
                -- Ablesen des Kontostands (jede Sekunde)
                Stub.Advance(1.2)
                table.insert(Stub.bank.money, { type = "withdraw", name = Stub.playerName, amount = amount, hours = 0 })
                Stub.bank.balance = Stub.bank.balance - amount
                if not noEvent then Stub.Fire("GUILDBANK_UPDATE_MONEY") end
                e.need = 2
            end
        end
        -- andere Spieler aendern jedes Fach und das Geld-Log (Client weiss nichts)
        local function otherChanges(b)
            for t = 1, n do
                Stub.bank.slots[t][1] = { id = 4306, count = b + t }
                table.insert(Stub.bank.logs[t], { type = "deposit", name = "Krunolf Wackelzahn", id = 4306, count = b + t, hours = 0 })
                expected[#expected + 1] = { kind = "item", tab = t, id = 4306, count = b + t, need = 1 }
            end
            table.insert(Stub.bank.money, { type = "deposit", name = "Anna Meier-Schulz", amount = b, hours = 0 })
            expected[#expected + 1] = { kind = "gold", amount = b, need = 1 }
        end
        otherChanges(base)
        local span = (2 * n + 1) * (L + 0.5) + 8
        local plan = {}
        if scen == "basis" or scen == "grenze" then
            for _ = 1, math.floor(rnd() * 4) do
                plan[#plan + 1] = { at = rnd() * span, what = pick({ "bag", "log", "usertab", "userlog", "depitem", "depgold",
                    "outitem", "goldstill" }), tab = math.floor(rnd() * n) + 1 }
            end
        elseif scen == "einzahlzu" then
            plan[1] = { at = rnd() * span, what = pick({ "depitem", "depgold", "goldstill", "outitem" }), tab = math.floor(rnd() * n) + 1,
                closeAfter = 0.02 + rnd() * 1.18 }
        elseif scen == "kauf" then
            plan[1] = { at = rnd() * span, what = "kauf", deposit = rnd() < 0.7 }
        elseif scen == "versteckt" then
            -- Fach waehrend des Exports nicht einsehbar, oft mit vorheriger
            -- Ein- oder Auszahlung in dieses Fach
            local tab = math.floor(rnd() * n) + 1
            local at = rnd() * span
            if rnd() < 0.7 then
                plan[#plan + 1] = { at = math.max(0, at - 0.2 - rnd() * 3), what = pick({ "depitem", "outitem" }), tab = tab }
            end
            plan[#plan + 1] = { at = at, what = "hide", tab = tab }
        elseif scen == "null" then
            -- das Spiel meldet kurz 0 gekaufte Faecher
            local at = rnd() < 0.3 and 0 or rnd() * span
            plan[#plan + 1] = { at = at, what = "null", dur = 0.5 + rnd() * 6 }
        end
        local realNum = GetNumGuildBankTabs
        local nullUntil = nil
        GetNumGuildBankTabs = function()
            if nullUntil and Stub.clock < nullUntil then return 0 end
            return realNum()
        end
        local closeAt = (scen == "basis" or scen == "grenze") and rnd() < 0.5 and rnd() * span or nil
        local closed = false
        local function runExport()
            HideWindow()
            Stub.printed = {}
            Stub.ResetQueries()
            local t0 = Stub.clock
            SlashCmdList.GRINDKEEP("webseite alles")
            while not WindowCode() and Stub.clock - t0 < 400 do
                Stub.Advance(tickStep, tickStep)
                local now = Stub.clock - t0
                for _, e in ipairs(plan) do
                    if not e.done and now >= e.at and not closed and not WindowCode() then
                        e.done = true
                        if e.what == "bag" then fire("BAG", nil)
                        elseif e.what == "log" then fire("LOG", nil)
                        elseif e.what == "usertab" then query("tab", e.tab, true)
                        elseif e.what == "userlog" then query("log", e.tab, true)
                        elseif e.what == "depitem" then depItem(e.tab)
                        elseif e.what == "outitem" then
                            -- Auszahlung des Platzes 2 (Kupfererz 3)
                            table.insert(Stub.bank.logs[e.tab], { type = "withdraw", name = Stub.playerName, id = 2770, count = 3, hours = 0 })
                            Stub.bank.slots[e.tab][2] = nil
                            if Stub.cache.slots[e.tab] then Stub.cache.slots[e.tab][2] = nil end
                            expected[#expected + 1] = { kind = "item", tab = e.tab, id = 2770, count = 3, need = 2 }
                            events[#events + 1] = { kind = "BAG", at = Stub.clock }
                            Stub.Fire("GUILDBANKBAGSLOTS_CHANGED")
                        elseif e.what == "depgold" then depGold(false, false)
                        elseif e.what == "goldstill" then depGold(false, true)
                        elseif e.what == "hide" then
                            Stub.bank.tabs[e.tab].viewable = false
                        elseif e.what == "null" then
                            nullUntil = Stub.clock + e.dur
                        elseif e.what == "kauf" then
                            local k = #Stub.bank.tabs + 1
                            Stub.bank.tabs[k] = { name = "Neu " .. k, viewable = true }
                            Stub.bank.slots[k] = {}
                            Stub.bank.logs[k] = {}
                            Stub.cache.slots[k], Stub.cache.logs[k] = {}, {}
                            if e.deposit then depItem(k) end
                        end
                        if e.closeAfter then closeAt = now + e.closeAfter end
                    end
                end
                if closeAt and not closed and now >= closeAt and not WindowCode() then
                    closed = true
                    atkOpen = false
                    CloseBank()
                end
            end
            return t0
        end
        local t0 = runExport()
        if scen == "sichtzwischen" and WindowCode() and not closed then
            -- zwischen zwei Exporten wird ein Fach nicht einsehbar (ohne Ereignis)
            local tab = math.floor(rnd() * n) + 1
            Stub.Advance(0.5 + rnd() * 2)
            if rnd() < 0.5 then depItem(tab); Stub.Advance(0.2 + rnd()) end
            Stub.bank.tabs[tab].viewable = false
            Stub.Advance(0.2 + rnd() * 3)
            events, addonQ = {}, {}
            t0 = runExport()
        end
        if scen == "paar" and WindowCode() and not closed then
            -- Ein- und Auszahlung, die sich aufheben, dann ein zweiter Export
            local tab = math.floor(rnd() * n) + 1
            Stub.Advance(0.5 + rnd())
            local gold = rnd() < 0.4
            if gold then depGold(true, rnd() < 0.3) else depItem(tab, true) end
            Stub.Advance(0.5 + rnd() * 3)
            events, addonQ = {}, {}
            t0 = runExport()
        end
        local code = WindowCode()
        local bad = {}
        if not code then
            bad[#bad + 1] = "KEIN-CODE"
        else
            local rows = rowsOf(decodeCode(code))
            local note = freshNote() or ""
            local miss = missingOf(note)
            -- "frisch" auch in den Texten der Wiederverwendung
            local frischOk = printedHas(T("WEB_FRESH_OK")) or printedHas(Head("WEB_FRESH_RECENT"))
                or printedHas(T("WEB_FRESH_RECENT_ONE")) or printedHas(T("WEB_FRESH_RECENT_NOW"))
            for _, f in ipairs(prow(rows, "F")) do
                local t = tonumber(f[2])
                if f[4] == "1" and Stub.bank.tabs[t] and Stub.bank.tabs[t].viewable == false then
                    bad[#bad + 1] = "INHALT-VERSTECKT-SICHTBAR" .. t
                elseif f[4] == "1" then
                    if t <= n and not hasRow(rows, "P", tostring(t), "1", "4306", tostring(base + t)) then bad[#bad + 1] = "INHALT-ALT" .. t end
                    for _, e in ipairs(expected) do
                        if e.slot and e.tab == t and not hasRow(rows, "P", tostring(t), tostring(e.slot), "2840", tostring(e.count)) then
                            bad[#bad + 1] = "INHALT-ALT-EINZ" .. t
                        end
                    end
                elseif frischOk then
                    bad[#bad + 1] = "FRISCH-0-" .. t
                end
            end
            for _, e in ipairs(expected) do
                local found = 0
                for _, r in ipairs(rows) do
                    if r[1] == "T" and e.kind == "item" and r[4] == "item" and r[8] == tostring(e.id) and r[9] == tostring(e.count) then found = found + 1 end
                    if r[1] == "T" and e.kind == "gold" and r[4] == "gold" and r[10] == tostring(e.amount) then found = found + 1 end
                end
                if found < e.need then
                    local named = e.kind == "gold" and miss[T("REFRESH_PART_MONEYLOG")]
                        or miss[string.format(T("REFRESH_PART_TABLOG"), e.tab or 0)] or miss[string.format(T("REFRESH_PART_TAB"), e.tab or 0)]
                        or miss[string.format(T("REFRESH_PART_TABNEW"), e.tab or 0)]
                        or miss[string.format(T("REFRESH_PART_TABHIDDEN"), e.tab or 0)]
                    if not named then bad[#bad + 1] = "T-FEHLT" end
                end
            end
        end
        -- Restfall (eng): eine Abfrage bekam innerhalb der Grenze keine Antwort
        -- (verloren oder spaeter als MISS_BUDGET), UND waehrend das Addon auf
        -- SIE wartete - bis zur naechsten eigenen Abfrage, hoechstens
        -- MISS_BUDGET - kam ein Ereignis derselben Art, das nicht ihre eigene
        -- Antwort war; das Addon hat es als ihre Antwort genommen.
        local restNie, restSpaet = false, false
        for i, q in ipairs(addonQ) do
            local spaet = q.lat and q.lat > Scanner.MISS_BUDGET
            if q.dropped or spaet then
                local ek = q.kind == "tab" and "BAG" or "LOG"
                local wEnd = q.at + Scanner.MISS_BUDGET
                if addonQ[i + 1] then wEnd = math.min(wEnd, addonQ[i + 1].at) end
                for _, e in ipairs(events) do
                    if e.kind == ek and e.q ~= q and e.at >= q.at and e.at < wEnd then
                        if q.dropped then restNie = true else restSpaet = true end
                    end
                end
            end
        end
        local rest = restNie or restSpaet
        if rest then count.restRuns = count.restRuns + 1 end
        if os.getenv("GK_ANGRIFF_DBG") and tonumber(os.getenv("GK_ANGRIFF_DBG")) == run then
            for _, q in ipairs(Stub.queries) do
                io.stderr:write(string.format("  q %.2f %s %s%s%s%s\n", q.at - t0, q.kind, tostring(q.tab), q.user and " Nutzer" or "",
                    q.dropped and " VERLOREN" or "", q.lat and string.format(" (%.2f s)", q.lat) or ""))
            end
            for _, e in ipairs(events) do io.stderr:write(string.format("  e %.2f %s %s\n", e.at - t0, e.kind, e.q and "Antwort" or "fremd")) end
            for _, l in ipairs(Stub.printed) do io.stderr:write("  " .. l .. "\n") end
            io.stderr:write(string.format("  %s, Code nach %.2f s, Abweichung: %s, Restfall nie/spaet: %s/%s; Plan:", scen, Stub.clock - t0,
                table.concat(bad, " "), tostring(restNie), tostring(restSpaet)))
            for _, e in ipairs(plan) do io.stderr:write(string.format(" %s%s@%.2f", e.what, tostring(e.tab), e.at)) end
            io.stderr:write("\n")
        end
        if #bad > 0 then
            if restNie then
                count.restNie = count.restNie + 1
            elseif restSpaet then
                count.restSpaet = count.restSpaet + 1
            else
                for _, b in ipairs(bad) do
                    if b:find("^INHALT") then count.alt = count.alt + 1
                    elseif b == "T-FEHLT" then count.tfehlt = count.tfehlt + 1
                    else count.frisch0 = count.frisch0 + 1 end
                end
                if #samples < 8 then
                    samples[#samples + 1] = string.format("Lauf %d: %s, %d Faecher, %.2f s%s, Verlust %.2f, %s, zu=%s: %s",
                        run, scen, n, L, fluct and " schwankend" or "", pDrop, client, tostring(closeAt), table.concat(bad, " "))
                end
            end
        else
            count.ok = count.ok + 1
        end
        atkOpen = false
        GetNumGuildBankTabs = realNum
        CloseBank()
        Server()
        Stub.now = Stub.now + 60
        Stub.Advance(Scanner.FRESH_REUSE_SECONDS + 1)
        Stub.bank.tabs, Stub.bank.slots, Stub.bank.logs, Stub.bank.money = saved.tabs, saved.slots, saved.logs, saved.money
    end
    return count, samples
end

test("Selbstangriff: nie alter Inhalt als frisch, nie ein fehlender Vorgang ohne Hinweis", function()
    local runs = tonumber(os.getenv("GK_ANGRIFF_LAEUFE") or "") or 150
    local seed = tonumber(os.getenv("GK_ANGRIFF_START") or "") or (forever and 4711 or 815)
    local c, samples = Angriff(runs, seed)
    local sc = {}
    for k, v in pairs(c.scen) do sc[#sc + 1] = k .. " " .. v end
    table.sort(sc)
    out:write(("[%s] Selbstangriff: %d Laeufe (Start %d, %d verschiedene Kombinationen; %s), INHALT-ALT %d, T-FEHLT %d, FRISCH-0 %d; Restfall-Laeufe %d (mit Abweichung: Antwort nie %d, Antwort spaet %d), ohne Abweichung %d\n")
        :format(profile, c.runs, seed, c.combos, table.concat(sc, ", "), c.alt, c.tfehlt, c.frisch0, c.restRuns, c.restNie, c.restSpaet, c.ok))
    for _, s in ipairs(samples) do out:write("    " .. s .. "\n") end
    eq(c.alt + c.tfehlt + c.frisch0, 0, "Abweichungen ausser dem Restfall")
end)

test("Einzahlung waehrend des Nachlesens, Bank gleich zu: das betroffene Log wird genannt", function()
    -- Einzahlung in Fach 1 vor dem letzten Abgleich -> Nachlesen von Log 1.
    -- Waehrend dieses Nachlesens eine Einzahlung in Fach 2, 0,1 s spaeter Bank
    -- zu: Log 2 war schon abgeglichen, gilt danach aber nicht mehr als frisch.
    Server({ lat = 1.0, cache = true })
    OpenBank()
    HideWindow()
    Stub.printed = {}
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("webseite alles")
    while #Stub.queries < fullScanQueries() do Stub.Advance(0.1) end
    Stub.Advance(1.5) -- Geld-Log beantwortet, Warten vor dem letzten Abgleich
    DepositItem(1, 62, 2840, 11)
    local n = #Stub.queries
    local guard = 0
    while #Stub.queries == n and guard < 300 do Stub.Advance(0.1); guard = guard + 1 end
    eq(Stub.queries[#Stub.queries].kind .. Stub.queries[#Stub.queries].tab, "log1", "Nachlesen von Log 1")
    DepositItem(2, 63, 2840, 12)
    Stub.Advance(0.1)
    CloseBank()
    Stub.Advance(0.1)
    local rows = rowsOf(decodeCode(WindowCode()))
    local miss = missingOf(freshNote())
    local t2 = false
    for _, r in ipairs(rows) do if r[1] == "T" and r[8] == "2840" and r[9] == "12" then t2 = true end end
    truthy(t2 or miss[string.format(T("REFRESH_PART_TABLOG"), 2)] or miss[string.format(T("REFRESH_PART_TAB"), 2)],
        "Einzahlung in Fach 2 im Code oder Log von Fach 2 genannt: " .. tostring(freshNote()))
    Stub.bank.slots[1][62], Stub.bank.slots[2][63] = nil, nil
    Server()
    Stub.Advance(Scanner.FRESH_REUSE_SECONDS + 1)
end)

test("Eingereihtes Nachlesen gilt sofort als nicht abgeglichen (Bank zu waehrend des ersten Nachlesens)", function()
    -- Gegenstand und Gold (ohne GUILDBANK_UPDATE_MONEY) eingezahlt, bevor der
    -- letzte Abgleich laeuft: Nachlesen von Log 1 und Geld-Log wird
    -- eingereiht. Bank zu, waehrend das Log von Fach 1 nachgelesen wird: das
    -- Geld-Log (noch nicht abgefragt) muss im Hinweis stehen.
    Server({ lat = 0.2, cache = true })
    OpenBank()
    HideWindow()
    Stub.printed = {}
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("webseite alles")
    while #Stub.queries < fullScanQueries() do Stub.Advance(0.1) end
    Stub.Advance(1.5)
    DepositItem(1, 64, 2840, 13)
    TrimLogs()
    table.insert(Stub.bank.money, { type = "deposit", name = Stub.playerName, amount = 4243, hours = 0 })
    Stub.bank.balance = Stub.bank.balance + 4243 -- ohne Ereignis, nur im Sekunden-Ablesen
    local n = #Stub.queries
    local guard = 0
    while #Stub.queries == n and guard < 300 do Stub.Advance(0.1); guard = guard + 1 end
    eq(Stub.queries[#Stub.queries].kind .. Stub.queries[#Stub.queries].tab, "log1", "erstes Nachlesen: Log von Fach 1")
    Stub.Advance(0.1)
    -- Nach dem Schliessen kennt das Spiel den Kontostand vielleicht nicht mehr:
    -- dann hilft nur, dass das eingereihte Nachlesen schon als nicht
    -- abgeglichen gilt
    local realMoney = GetGuildBankMoney
    GetGuildBankMoney = function() return nil end
    CloseBank()
    GetGuildBankMoney = realMoney
    Stub.Advance(0.1)
    local rows = rowsOf(decodeCode(WindowCode()))
    local miss = missingOf(freshNote())
    local gold = false
    for _, r in ipairs(rows) do if r[1] == "T" and r[4] == "gold" and r[10] == "4243" then gold = true end end
    truthy(gold or miss[T("REFRESH_PART_MONEYLOG")], "Gold im Code oder Geld-Log genannt: " .. tostring(freshNote()))
    Stub.bank.slots[1][64] = nil
    Server()
    Stub.Advance(Scanner.FRESH_REUSE_SECONDS + 1)
end)

test("Kein Fach einsehbar oder nur ein Teil: Bestand bleibt der zuletzt gespeicherte, Hinweis nennt die Faecher", function()
    WithTabs(2, 3, function()
        Stub.bank.slots[1] = { { id = 2770, count = 5 } }
        Stub.bank.slots[2] = { { id = 2589, count = 7 } }
        Server({ lat = 0.2, cache = true })
        OpenBank()
        HideWindow()
        SlashCmdList.GRINDKEEP("webseite alles")
        UntilCode()
        local c2770, c2589 = DB.GetInventoryCount(2770), DB.GetInventoryCount(2589)
        truthy(c2770 > 0 and c2589 > 0, "Bestand vorhanden")
        CloseBank()
        for _, hide in ipairs({ { 2 }, { 1, 2 } }) do
            for _, t in ipairs(hide) do Stub.bank.tabs[t].viewable = false end
            Server({ lat = 0.2, cache = true })
            OpenBank()
            HideWindow()
            Stub.printed = {}
            SlashCmdList.GRINDKEEP("webseite alles")
            UntilCode()
            local label = #hide .. " Fach/Faecher nicht einsehbar"
            eq(DB.GetInventoryCount(2770), c2770, "Bestand Kupfererz unveraendert, " .. label)
            eq(DB.GetInventoryCount(2589), c2589, "Bestand Leinenstoff unveraendert, " .. label)
            local rows = rowsOf(decodeCode(WindowCode()))
            truthy(hasRow(rows, "S", "2770"), "S-Zeile bleibt, " .. label)
            local miss = missingOf(freshNote())
            for _, t in ipairs(hide) do
                eq(prow(rows, "F")[t][4] .. prow(rows, "F")[t][5], "00", "Fach " .. t .. " sichtbar=0, " .. label)
                truthy(miss[string.format(T("REFRESH_PART_TABHIDDEN"), t)], "Fach " .. t .. " genannt, " .. label .. ": " .. tostring(freshNote()))
            end
            eq(printedCount(T("WEB_FRESH_OK")), 0, "nicht 'frisch', " .. label)
            CloseBank()
            -- auch bei geschlossener Bank bleibt der Bestand
            HideWindow()
            SlashCmdList.GRINDKEEP("webseite alles")
            truthy(hasRow(rowsOf(decodeCode(WindowCode())), "S", "2770"), "Bank zu: S-Zeile bleibt, " .. label)
            Stub.Advance(1)
        end
        -- Das Spiel meldet 0 gekaufte Faecher: Bestand nicht angefasst, nicht "frisch"
        for t = 1, 2 do Stub.bank.tabs[t].viewable = true end
        local realNum = GetNumGuildBankTabs
        GetNumGuildBankTabs = function() return 0 end
        Server({ lat = 0.2, cache = true })
        OpenBank()
        HideWindow()
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("webseite alles")
        UntilCode()
        GetNumGuildBankTabs = realNum
        eq(DB.GetInventoryCount(2770), c2770, "0 Faecher gemeldet: Bestand unveraendert")
        eq(printedCount(T("WEB_FRESH_OK")), 0, "0 Faecher gemeldet: nicht 'frisch'")
        truthy(missingOf(freshNote())[T("REFRESH_PART_NOBANK")], "0 Faecher gemeldet: genannt")
        for _, f in ipairs(prow(rowsOf(decodeCode(WindowCode())), "F")) do eq(f[4], "0", "keine alten Plaetze sichtbar") end
    end)
end)

test("Zweiter Export innerhalb von 10 s nach Ein- und Auszahlung, die sich aufheben: liest neu ein", function()
    for _, gold in ipairs({ false, true }) do
        Server({ lat = 0.3, cache = true })
        OpenBank()
        HideWindow()
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("webseite alles")
        UntilCode()
        truthy(printedHas(T("WEB_FRESH_OK")), "erster Export frisch")
        Stub.Advance(1)
        TrimLogs()
        if gold then
            table.insert(Stub.bank.money, { type = "deposit", name = Stub.playerName, amount = 5151, hours = 0 })
            Stub.bank.balance = Stub.bank.balance + 5151
            Stub.Fire("GUILDBANK_UPDATE_MONEY")
            Stub.Advance(1)
            table.insert(Stub.bank.money, { type = "withdraw", name = Stub.playerName, amount = 5151, hours = 0 })
            Stub.bank.balance = Stub.bank.balance - 5151
            Stub.Fire("GUILDBANK_UPDATE_MONEY")
        else
            DepositItem(1, 65, 4306, 21)
            Stub.Advance(1)
            table.insert(Stub.bank.logs[1], { type = "withdraw", name = Stub.playerName, id = 4306, count = 21, hours = 0 })
            Stub.bank.slots[1][65] = nil
            Stub.cache.slots[1][65] = nil
            Stub.Fire("GUILDBANKBAGSLOTS_CHANGED")
        end
        Stub.Advance(2)
        HideWindow()
        Stub.printed = {}
        Stub.ResetQueries()
        SlashCmdList.GRINDKEEP("webseite alles")
        truthy(#Stub.queries > 0, "neu angefragt (" .. (gold and "Gold" or "Gegenstand") .. ")")
        UntilCode()
        local n = 0
        for _, r in ipairs(rowsOf(decodeCode(WindowCode()))) do
            if r[1] == "T" and ((gold and r[10] == "5151") or (not gold and r[8] == "4306" and r[9] == "21")) then n = n + 1 end
        end
        eq(n, 2, "Ein- und Auszahlung im Code (" .. (gold and "Gold" or "Gegenstand") .. ")")
        CloseBank()
        Server()
        Stub.Advance(Scanner.FRESH_REUSE_SECONDS + 1)
    end
end)

test("Fach waehrend des Exports gekauft: nicht 'frisch', das neue Fach wird genannt", function()
    WithTabs(1, 2, function()
        Server({ lat = 0.3, cache = true })
        OpenBank()
        HideWindow()
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("webseite alles")
        Stub.Advance(1)
        Stub.bank.tabs[2] = { name = "Neu", viewable = true }
        Stub.bank.slots[2], Stub.bank.logs[2] = {}, {}
        Stub.cache.slots[2], Stub.cache.logs[2] = {}, {}
        UntilCode()
        eq(printedCount(T("WEB_FRESH_OK")), 0, "nicht 'frisch'")
        truthy(missingOf(freshNote())[string.format(T("REFRESH_PART_TABNEW"), 2)], "Fach 2 genannt: " .. tostring(freshNote()))
    end)
end)

test("Fortschritt auch in der Wartezeit vor dem letzten Abgleich, Altersangabe in Einzahl", function()
    Server({ lat = 0.2, cache = true })
    OpenBank()
    HideWindow()
    Stub.printed = {}
    SlashCmdList.GRINDKEEP("webseite alles")
    UntilCode()
    truthy(printedHas(string.format(T("REFRESH_PROGRESS"), T("PROGRESS_FINAL"))), "Zeile 'letzter Abgleich' im Chat bei kurzem Export")
    Stub.Advance(1)
    HideWindow()
    Stub.printed = {}
    SlashCmdList.GRINDKEEP("webseite alles")
    truthy(printedHas(T("WEB_FRESH_RECENT_ONE")), "vor 1 Sekunde")
    HideWindow()
    Stub.printed = {}
    SlashCmdList.GRINDKEEP("webseite alles")
    truthy(printedHas(T("WEB_FRESH_RECENT_ONE")) or printedHas(T("WEB_FRESH_RECENT_NOW")), "Einzahl oder gerade eben")
    eq(Web.StatusNote({ complete = true, reason = "recent", age = 0 }), T("WEB_FRESH_RECENT_NOW"), "0 Sekunden: gerade eben")
    eq(Web.StatusNote({ complete = true, reason = "recent", age = 1 }), T("WEB_FRESH_RECENT_ONE"), "1 Sekunde")
    eq(Web.StatusNote({ complete = true, reason = "recent", age = 5 }), string.format(T("WEB_FRESH_RECENT"), 5), "5 Sekunden")
    CloseBank()
    Stub.Advance(1)
end)

test("Gold ohne Geld-Ereignis waehrend des Nachlesens, Bank sofort zu: Geld-Log genannt", function()
    -- Einzahlung eines Gegenstands vor dem letzten Abgleich -> Nachlesen von
    -- Log 1; das Geld-Log ist schon abgeglichen. Waehrend des Nachlesens Gold
    -- ohne GUILDBANK_UPDATE_MONEY und sofort Bank zu (noch nicht abgelesen):
    -- der Kontostand weicht vom Stand der Geld-Log-Abfrage ab -> nicht frisch.
    Server({ lat = 0.2, cache = true })
    OpenBank()
    HideWindow()
    Stub.printed = {}
    Stub.ResetQueries()
    SlashCmdList.GRINDKEEP("webseite alles")
    while #Stub.queries < fullScanQueries() do Stub.Advance(0.1) end
    Stub.Advance(1.5)
    DepositItem(1, 66, 2840, 14)
    local n = #Stub.queries
    local guard = 0
    while #Stub.queries == n and guard < 300 do Stub.Advance(0.1); guard = guard + 1 end
    eq(Stub.queries[#Stub.queries].kind .. Stub.queries[#Stub.queries].tab, "log1", "Nachlesen von Log 1")
    TrimLogs()
    table.insert(Stub.bank.money, { type = "deposit", name = Stub.playerName, amount = 4244, hours = 0 })
    Stub.bank.balance = Stub.bank.balance + 4244 -- kein Ereignis, noch nicht abgelesen
    CloseBank()
    Stub.Advance(0.1)
    local rows = rowsOf(decodeCode(WindowCode()))
    local gold = false
    for _, r in ipairs(rows) do if r[1] == "T" and r[4] == "gold" and r[10] == "4244" then gold = true end end
    truthy(gold or missingOf(freshNote())[T("REFRESH_PART_MONEYLOG")], "Gold im Code oder Geld-Log genannt: " .. tostring(freshNote()))
    Stub.bank.slots[1][66] = nil
    Server()
    Stub.Advance(Scanner.FRESH_REUSE_SECONDS + 1)
end)

test("Muster 2 und 3: Client mit Zusatz-Ereignis je Abfrage, langsamer Server nach schnellem Oeffnen", function()
    -- Ursache beider Muster: Das Oeffnen lief schnell (0,2 s), der Export
    -- langsam (4 bis 6 s). Das Zusatz-Ereignis jeder Abfrage galt sofort als
    -- Antwort; mit der "laengsten beobachteten Antwortzeit" (0,2 s) glich das
    -- Addon ab, bevor die echten Antworten da waren. Mit der festen Grenze
    -- (MISS_BUDGET ab der letzten Abfrage) nie.
    for _, c in ipairs({ { lat = 4.0, close = 11.2 }, { lat = 6.0, close = 2.5 }, { lat = 6.0 }, { lat = 4.0 } }) do
        local label = c.lat .. " s, Bank zu " .. tostring(c.close)
        Stub.bank.tabs = { { name = "Erze", viewable = true } }
        Server({ lat = 0.2, cache = true })
        OpenBank()
        Server({ lat = c.lat, cache = true })
        local plainTab, plainLog = QueryGuildBankTab, QueryGuildBankLog
        local function evil(fn) return function(t)
            fn(t)
            table.insert(Stub.timers, { due = Stub.clock, fn = function() Stub.Fire("GUILDBANKBAGSLOTS_CHANGED") end })
        end end
        QueryGuildBankTab, QueryGuildBankLog = evil(plainTab), evil(plainLog)
        local amount = 9100 + math.floor(c.lat * 10) + (c.close and 1 or 0)
        Stub.bank.slots[1][1] = { id = 4306, count = amount % 100 + 1 }
        table.insert(Stub.bank.money, { type = "deposit", name = "Anna Meier-Schulz", amount = amount, hours = 0 })
        TrimLogs()
        HideWindow()
        Stub.printed = {}
        local t0 = Stub.clock
        SlashCmdList.GRINDKEEP("webseite alles")
        while not WindowCode() and Stub.clock - t0 < 200 do
            Stub.Advance(0.1)
            if c.close and Stub.clock - t0 >= c.close and not WindowCode() then CloseBank() end
        end
        QueryGuildBankTab, QueryGuildBankLog = plainTab, plainLog
        local rows = rowsOf(decodeCode(WindowCode()))
        local miss = missingOf(freshNote())
        local f = prow(rows, "F")[1]
        truthy(f[4] == "0" or hasRow(rows, "P", "1", "1", "4306", tostring(amount % 100 + 1)), "nie alter Inhalt sichtbar, " .. label)
        if f[4] == "0" then truthy(miss[string.format(T("REFRESH_PART_TABITEMS"), 1)] or miss[string.format(T("REFRESH_PART_TAB"), 1)], "Fach genannt, " .. label) end
        local gold = false
        for _, r in ipairs(rows) do if r[1] == "T" and r[4] == "gold" and r[10] == tostring(amount) then gold = true end end
        truthy(gold or miss[T("REFRESH_PART_MONEYLOG")], "Gold im Code oder Geld-Log genannt, " .. label .. ": " .. tostring(freshNote()))
        if not c.close then truthy(gold and printedHas(T("WEB_FRESH_OK")), "Bank offen: frisch und vollstaendig, " .. label) end
        CloseBank()
        Stub.bank.slots[1][1] = { id = 2770, count = 20 }
        Server()
        Stub.Advance(Scanner.FRESH_REUSE_SECONDS + 1)
    end
    Stub.bank.tabs = { { name = "Erze", viewable = true }, { name = "Stoffe", viewable = true } }
end)

test("Fach wird waehrend des Exports nicht einsehbar: genannt, sichtbar=0, Log nicht frisch", function()
    -- Nachbau pruef90/versteckt.lua: Einzahlung in Fach 2 nach dessen Log-
    -- Abfrage, kurz danach wird Fach 2 nicht einsehbar (ohne Ereignis)
    for _, c in ipairs({ { lat = 2.5, dep = 12, hide = 13 }, { lat = 0.3, dep = 8.0, hide = 8.5 }, { lat = 2.5, hide = 13 } }) do
        WithTabs(2, 3, function()
            local label = c.lat .. " s, versteckt nach " .. c.hide .. " s"
            Server({ lat = c.lat, cache = true })
            OpenBank()
            Server({ lat = c.lat, cache = true })
            HideWindow()
            Stub.printed = {}
            local t0 = Stub.clock
            SlashCmdList.GRINDKEEP("webseite alles")
            local depDone, hidDone = false, false
            while not WindowCode() and Stub.clock - t0 < 120 do
                Stub.Advance(0.05, 0.05)
                if c.dep and not depDone and Stub.clock - t0 >= c.dep then depDone = true; DepositItem(2, 50, 4306, 777) end
                if not hidDone and Stub.clock - t0 >= c.hide then hidDone = true; Stub.bank.tabs[2].viewable = false end
            end
            local rows = rowsOf(decodeCode(WindowCode()))
            local miss = missingOf(freshNote())
            eq(printedCount(T("WEB_FRESH_OK")), 0, "nicht 'frisch', " .. label)
            truthy(miss[string.format(T("REFRESH_PART_TABHIDDEN"), 2)], "Fach 2 genannt, " .. label .. ": " .. tostring(freshNote()))
            eq(prow(rows, "F")[2][4] .. prow(rows, "F")[2][5], "00", "Fach 2 sichtbar=0, " .. label)
            Stub.bank.tabs[2].viewable = true
        end)
    end
end)

test("Wiederverwendung innerhalb von 10 s nur bei gleichen einsehbaren Faechern", function()
    WithTabs(2, 3, function()
        Server({ lat = 0.2, cache = true })
        OpenBank()
        HideWindow()
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("webseite alles")
        UntilCode()
        truthy(printedHas(T("WEB_FRESH_OK")), "erster Export frisch")
        Stub.Advance(2)
        Stub.bank.tabs[1].viewable = false -- ohne Ereignis
        HideWindow()
        Stub.printed = {}
        Stub.ResetQueries()
        SlashCmdList.GRINDKEEP("webseite alles")
        truthy(#Stub.queries > 0, "neu eingelesen statt wiederverwendet")
        UntilCode()
        eq(printedHas(Head("WEB_FRESH_RECENT")), false, "kein 'vor n Sekunden'")
        truthy(missingOf(freshNote())[string.format(T("REFRESH_PART_TABHIDDEN"), 1)], "Fach 1 genannt")
        eq(prow(rowsOf(decodeCode(WindowCode())), "F")[1][4], "0", "Fach 1 sichtbar=0")
        Stub.bank.tabs[1].viewable = true
    end)
end)

test("Export direkt nach dem Oeffnen: Fortschritt 'warte auf das Einlesen beim Oeffnen'", function()
    Server({ lat = 0.2, cache = true })
    Stub.ResetQueries()
    Stub.printed = {}
    Stub.Fire("GUILDBANKFRAME_OPENED")
    Stub.Advance(0.7) -- Einlesen beim Oeffnen laeuft
    truthy(Scanner.IsBusy(), "Einlesen beim Oeffnen laeuft")
    HideWindow()
    SlashCmdList.GRINDKEEP("webseite alles")
    eq(Scanner.ProgressText(), T("PROGRESS_WAITOPEN"), "Fenster: warte auf das Einlesen beim Oeffnen")
    local sawWait, finalWhileWaiting = false, false
    local t0 = Stub.clock
    while not WindowCode() and Stub.clock - t0 < 60 do
        Stub.Advance(0.1)
        if Scanner.ProgressText() == T("PROGRESS_WAITOPEN") then
            sawWait = true
            if printedHas(string.format(T("REFRESH_PROGRESS"), T("PROGRESS_FINAL"))) then finalWhileWaiting = true end
        end
    end
    truthy(sawWait, "Wartezeit gesehen")
    eq(finalWhileWaiting, false, "kein 'letzter Abgleich' waehrend des Wartens")
    truthy(printedHas(string.format(T("REFRESH_PROGRESS"), T("PROGRESS_WAITOPEN"))), "Chat: warte auf das Einlesen beim Oeffnen")
    CloseBank()
    Stub.Advance(1)
end)

test("Hinweis nur zu nicht einsehbaren Faechern: ruhiger eigener Satz, gemischt der Achtung-Satz", function()
    WithTabs(2, 3, function()
        Stub.bank.tabs[2].viewable = false
        Server({ lat = 0.2, cache = true })
        OpenBank()
        HideWindow()
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("webseite alles")
        UntilCode()
        local note = printedLine(Head("WEB_FRESH_TABS"))
        truthy(note and note:find(string.format(T("REFRESH_PART_TABHIDDEN"), 2), 1, true), "eigener Satz nennt Fach 2: " .. tostring(note))
        eq(printedHas(Head("WEB_FRESH_TIMEOUT")), false, "nicht der Achtung-Satz")
        CloseBank()
        -- gemischt: zusaetzlich bleibt die Antwort fuer das Log von Fach 1 aus
        Server({ lat = 0.2, cache = true })
        OpenBank()
        Server({ lat = 0.2, cache = true, drop = function(q) return q.kind == "log" and q.tab == 1 end })
        HideWindow()
        Stub.printed = {}
        SlashCmdList.GRINDKEEP("webseite alles")
        UntilCode()
        truthy(printedHas(Head("WEB_FRESH_TIMEOUT")), "gemischt: Achtung-Satz")
        eq(printedHas(Head("WEB_FRESH_TABS")), false, "gemischt: nicht der ruhige Satz")
        Stub.bank.tabs[2].viewable = true
    end)
end)

-- 1.5.1: Hat zwischendurch eine aeltere Version (1.4.x) die Bank gelesen,
-- passen die gespeicherten Plaetze nicht mehr zum Bestand
test("1.5.1: Plaetze nach einem Bank-Scan mit aelterer Version gelten als nicht vorhanden", function()
    local inv = DB.GetInventory()
    local saved, savedNow = {}, Stub.now
    for k, v in pairs(inv) do saved[k] = v end
    local function fpRows()
        local n = 0
        for _, r in ipairs(rowsOf(decodeCode((Web.BuildCode("alles"))))) do
            if r[1] == "F" or r[1] == "P" then n = n + 1 end
        end
        return n
    end
    local function layout(count)
        return { tabCount = 1, names = { [1] = "Handwerk" }, read = { [1] = true },
                 slots = { [1] = { [1] = { 2770, count } } } }
    end
    local ok, err = pcall(function()
        DB.SetInventorySnapshot({ [2770] = { count = 3, tabs = { [1] = 3 } } }, { [1] = "Handwerk" }, layout(3))
        truthy(DB.GetBankLayout(), "Normalfall: Plaetze vorhanden")
        eq(fpRows(), 2, "Normalfall: F- und P-Zeile")
        -- Gegenprobe: spaeteres Speichern durch 1.5.x, danach Merker wie im Ablauf
        Stub.now = Stub.now + 30
        DB.SetInventorySnapshot({ [2770] = { count = 3, tabs = { [1] = 3 } } }, { [1] = "Handwerk" }, layout(3))
        inv.tabAt = { [1] = Stub.now - 5 }
        truthy(DB.GetBankLayout(), "Normalfall nach erneutem Speichern: Plaetze vorhanden")
        eq(fpRows(), 2, "Normalfall nach erneutem Speichern: F- und P-Zeile")
        -- 1.4.x (oder 1.5.0) liest die Bank mit unveraendertem Inhalt: setzt
        -- nur items, tabs und scannedAt, layoutAt passt nicht mehr - die
        -- Plaetze passen aber weiter zum Bestand und bleiben
        Stub.now = Stub.now + 30
        inv.items = { [2770] = { itemID = 2770, count = 3, tabs = { [1] = 3 } } }
        inv.scannedAt = Stub.now
        truthy(inv.layoutAt ~= inv.scannedAt, "Kennzeichen passt nicht mehr")
        truthy(DB.GetBankLayout(), "gleicher Inhalt: Plaetze bleiben trotz anderem Kennzeichen")
        eq(fpRows(), 2, "gleicher Inhalt: F- und P-Zeile")
        -- 1.4.x liest die Bank: setzt nur items, tabs und scannedAt (Silbererz 2 statt 3)
        Stub.now = Stub.now + 60
        inv.items = { [2770] = { itemID = 2770, count = 2, tabs = { [1] = 2 } } }
        inv.tabs = { [1] = "Handwerk" }
        inv.scannedAt = Stub.now
        eq(DB.GetBankLayout(), nil, "alte Plaetze gelten als nicht vorhanden")
        eq(fpRows(), 0, "Code ohne F/P-Zeilen wie bei Daten aus 1.4.2")
        -- 1.5.x liest die Bank wieder
        DB.SetInventorySnapshot({ [2770] = { count = 2, tabs = { [1] = 2 } } }, { [1] = "Handwerk" }, layout(2))
        eq(fpRows(), 2, "nach dem naechsten Lesen wieder mit Plaetzen")
        -- Daten aus 1.5.0 (ohne Kennzeichen) bleiben gueltig, solange die
        -- Plaetze zum Bestand passen
        inv.layoutAt = nil
        truthy(DB.GetBankLayout(), "Daten aus 1.5.0: Plaetze vorhanden")
        eq(fpRows(), 2, "Daten aus 1.5.0: F- und P-Zeile")
        -- 1.5.0-Stand, danach liest 1.4.x die Bank mit anderem Inhalt
        Stub.now = Stub.now + 60
        inv.items = { [2770] = { itemID = 2770, count = 1, tabs = { [1] = 1 } } }
        inv.scannedAt = Stub.now
        eq(DB.GetBankLayout(), nil, "Daten aus 1.5.0, danach 1.4.x: alte Plaetze nicht vorhanden")
        eq(fpRows(), 0, "Daten aus 1.5.0, danach 1.4.x: Code ohne F/P-Zeilen")
        -- ... mit gleichem Inhalt: Plaetze passen weiter
        inv.items = { [2770] = { itemID = 2770, count = 2, tabs = { [1] = 2 } } }
        truthy(DB.GetBankLayout(), "gleicher Inhalt: Plaetze bleiben")
        -- ein zusaetzlicher Gegenstand im Fach, den die Plaetze nicht kennen
        inv.items[2775] = { itemID = 2775, count = 4, tabs = { [1] = 4 } }
        eq(DB.GetBankLayout(), nil, "zusaetzlicher Gegenstand: Plaetze nicht vorhanden")
    end)
    for k in pairs(inv) do inv[k] = nil end
    for k, v in pairs(saved) do inv[k] = v end
    Stub.now = savedNow
    if not ok then error(err, 0) end
end)

test("1.5.1: Plaetze passen nach jedem Speichern durch 1.5.x zum Bestand (alle Tests)", function()
    truthy(layoutChecks > 100, "genug Speichervorgaenge gezaehlt (" .. layoutChecks .. ")")
    eq(table.concat(layoutMismatch, ","), "", "Speichervorgaenge mit Abweichung")
end)

test("Chat-Ausgaben der neuen Ablaeufe enthalten kein loses |", function()
    -- Alle bisher gesammelten Ausgaben dieses Teils plus Hilfe und Fehlerfaelle
    SlashCmdList.GRINDKEEP("?")
    for _, line in ipairs(Stub.printed) do
        local plain = line:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h.-|h", "")
        if plain:find("|", 1, true) then error("| in: " .. line) end
    end
    for key, _ in pairs({ REFRESH_START = 1, REFRESH_PROGRESS = 1, PROGRESS_ITEMS = 1, PROGRESS_LOG = 1,
        PROGRESS_MONEYLOG = 1, PROGRESS_FINAL = 1, WEB_FRESH_RECENT = 1, CORE_HELP_BANKPROBE = 1,
        CORE_PROBE_START = 1, CORE_PROBE_HEADER = 1, CORE_PROBE_TAB = 1, CORE_PROBE_MONEY = 1, CORE_PROBE_SLOTS = 1,
        CORE_PROBE_KEEP = 1, CORE_PROBE_KEEP_EMPTY = 1, CORE_PROBE_CLOSED = 1, CORE_PROBE_EVENTS = 1,
        CORE_PROBE_SLOT = 1, CORE_PROBE_VIEW = 1, CORE_PROBE_LATE = 1, CORE_PROBE_NONE = 1,
        CORE_PROBE_WAIT = 1, CORE_PROBE_WAIT_TIMEOUT = 1, CORE_PROBE_RUNNING = 1, CORE_NO_ANSWER = 1,
        REFRESH_PART_TABSLOTS = 1, PROGRESS_RETRY = 1, WEB_FRESH_TIMEOUT = 1, REFRESH_START_ONE = 1,
        WEB_STORED_STALE = 1, WEB_FRESH_TABS = 1, PROGRESS_WAITOPEN = 1, PROGRESS_WAITRUN = 1 }) do
        truthy(T(key) ~= key and not T(key):find("|", 1, true), "Text " .. key)
    end
end)

if os.getenv("GK_CODES_OUT") and codeFaecher then
    local f = assert(io.open(os.getenv("GK_CODES_OUT"), "a"))
    f:write(profile, "\tfaecher\t", codeFaecher, "\n")
    f:close()
end

out:write(("[%s] %d bestanden, %d fehlgeschlagen\n"):format(profile, passed, failed))
os.exit(failed == 0 and 0 or 1)
