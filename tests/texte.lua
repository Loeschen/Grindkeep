--[[
    Tests fuer Blizzards eigene Texte (seit 1.15.2): Texte.lua und alle
    Stellen, die damit Chat und Tooltips lesen.

    Jeder benutzte Text laeuft in drei Schreibweisen durch die echte Stelle
    im Addon:
        einfach      "Benötigt %s (%d)"
        nummeriert   "Benötigt %1$s (%2$d)"      so steht es im deutschen Spiel
        vertauscht   "(%2$d) Benötigt %1$s"      andere Reihenfolge der Werte

    Der Wortlaut hier ist nachgebaut, nicht aus dem Spiel kopiert. Geprueft
    wird die Schreibweise der Platzhalter, nicht der Wortlaut.

    Aufruf (aus dem Hauptordner des Addons):
        lua5.1 tests/texte.lua forever nummeriert
        lua5.1 tests/texte.lua retail einfach
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
local profile, spelling = arg[1] or "forever", arg[2] or "nummeriert"
local german = profile == "forever"
Stub.locale = german and "deDE" or "enUS"
Stub.Install(profile)

-- ------------------------------------------------------------
-- Alle Blizzard-Texte, die Grindkeep liest: deutsch, englisch, vertauscht.
-- tests/static.lua prueft, dass hier keiner fehlt.
-- ------------------------------------------------------------
local TEXTS = {
    LOOT_ITEM = { "%s erhält Beute: %s.", "%s receives loot: %s.", "Beute: %2$s (für %1$s)." },
    LOOT_ITEM_MULTIPLE = { "%s erhält Beute: %sx%d.", "%s receives loot: %sx%d.", "Beute: %3$dx %2$s (für %1$s)." },
    LOOT_ITEM_SELF = { "Ihr erhaltet Beute: %s.", "You receive loot: %s.", "%1$s wurde erbeutet." },
    LOOT_ITEM_SELF_MULTIPLE = { "Ihr erhaltet Beute: %sx%d.", "You receive loot: %sx%d.", "%2$dx %1$s wurde erbeutet." },
    LOOT_ITEM_PUSHED_SELF = { "Ihr erhaltet einen Gegenstand: %s.", "You receive item: %s.", "%1$s wurde eingesteckt." },
    LOOT_ITEM_PUSHED_SELF_MULTIPLE = { "Ihr erhaltet einen Gegenstand: %sx%d.", "You receive item: %sx%d.", "%2$dx %1$s wurde eingesteckt." },
    GOLD_AMOUNT = { "%d Gold", "%d Gold", "Gold: %1$d" },
    SILVER_AMOUNT = { "%d Silber", "%d Silver", "Silber: %1$d" },
    COPPER_AMOUNT = { "%d Kupfer", "%d Copper", "Kupfer: %1$d" },
    ITEM_MIN_SKILL = { "Benötigt %s (%d)", "Requires %s (%d)", "(%2$d) Benötigt %1$s" },
    ITEM_SPELL_KNOWN = { "Bereits bekannt", "Already known", "Bereits bekannt" },
    ITEM_UNIQUE_MULTIPLE = { "Einzigartig (%d)", "Unique (%d)", "(%1$d) einzigartig" },
}

local function numbered(fmt)
    local n = 0
    return (fmt:gsub("%%([sd])", function(c) n = n + 1 return "%" .. n .. "$" .. c end))
end
for name, t in pairs(TEXTS) do
    local text = t[german and 1 or 2]
    if spelling == "nummeriert" then text = numbered(text) elseif spelling == "vertauscht" then text = t[3] end
    _G[name] = text
end

-- Was das Spiel daraus macht (string.format kennt in Lua 5.1 kein %1$s)
local function say(name, ...)
    local args, n = { ... }, 0
    return (_G[name]:gsub("%%(%d*)%$?([sd])", function(pos)
        n = n + 1
        return tostring(args[tonumber(pos) or n])
    end))
end

-- ------------------------------------------------------------
-- Spiel nachbauen
-- ------------------------------------------------------------
_G.GetMoney = function() return 0 end
_G.UnitGUID = function() return "Player-1-A" end
_G.C_CurrencyInfo = { GetCurrencyInfo = function() end, GetCurrencyListSize = function() return 0 end }
local tooltip = {}
_G.C_TooltipInfo = { GetItemByID = function(id)
    local lines = { { leftText = "Name" } }
    for _, text in ipairs(tooltip[id] or {}) do lines[#lines + 1] = { leftText = text } end
    return { lines = lines }
end }
Stub.items[601] = { name = "Rezept: Trank", quality = 1, type = "Rezept", class = 9, subclass = 6 }
Stub.items[602] = { name = "Rezept: Elixier", quality = 1, type = "Rezept", class = 9, subclass = 6 }

Stub.LoadAddon(".")
Stub.Fire("ADDON_LOADED", "Grindkeep")

-- Mitschreiben, welche Texte wirklich gelesen werden (gibt es erst seit 1.15.2)
local used = {}
if GrindkeepTexte then
    local read = GrindkeepTexte.Read
    GrindkeepTexte.Read = function(name, ...) used[name] = true return read(name, ...) end
end

local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1 else
        failed = failed + 1
        io.stdout:write(("FAIL [texte %s %s] %s\n    %s\n"):format(profile, spelling, name, tostring(err)))
    end
end
local function eq(a, e, what)
    if a ~= e then error(("%s: erwartet %s, bekommen %s"):format(what or "Wert", tostring(e), tostring(a)), 2) end
end

local LINK = Stub.Link(2589)

-- ------------------------------------------------------------
-- Jeder Text an der Stelle, die ihn benutzt
-- ------------------------------------------------------------
for _, m in ipairs({ { "LOOT_ITEM_SELF", 1, false }, { "LOOT_ITEM_SELF_MULTIPLE", 7, false },
    { "LOOT_ITEM_PUSHED_SELF", 1, true }, { "LOOT_ITEM_PUSHED_SELF_MULTIPLE", 7, true } }) do
    test(m[1] .. " in Kisten", function()
        local id, n, name = GrindkeepCrates.ParseLoot(say(m[1], LINK, m[2]))
        eq(id, 2589, "Gegenstand") eq(n, m[2], "Menge") eq(name, "Leinenstoff", "Name")
    end)
    test(m[1] .. " in Farmen", function()
        local id, n, name, pushed = GrindkeepFarm.ParseLoot(say(m[1], LINK, m[2]))
        eq(id, 2589, "Gegenstand") eq(n, m[2], "Menge") eq(name, "Leinenstoff", "Name") eq(pushed, m[3], "direkt in die Tasche")
    end)
end

for _, m in ipairs({ { "LOOT_ITEM", 1 }, { "LOOT_ITEM_MULTIPLE", 7 }, { "LOOT_ITEM_SELF", 1 }, { "LOOT_ITEM_SELF_MULTIPLE", 7 } }) do
    test(m[1] .. " in der Beute-Liste", function()
        local DB = GrindkeepDatabase
        DB.SetSetting("lootTrackingEnabled", true)
        DB.SetSetting("lootMinQuality", 0)
        Stub.inRaid = true
        local loot = DB.GetGuildData().loot
        local before, own = #loot, m[1]:find("SELF") ~= nil
        Stub.Fire("CHAT_MSG_LOOT", own and say(m[1], LINK, m[2]) or say(m[1], "Anna Krause", LINK, m[2]))
        eq(#loot, before + 1, "Eintraege")
        local e = loot[#loot]
        eq(e.itemID, 2589, "Gegenstand") eq(e.count, m[2], "Menge")
        eq(e.recipient, own and Stub.playerName or "Anna Krause", "Empfaenger")
    end)
end

test("GOLD_AMOUNT, SILVER_AMOUNT, COPPER_AMOUNT in der Kasse", function()
    local gold, silver, copper = say("GOLD_AMOUNT", 1), say("SILVER_AMOUNT", 12), say("COPPER_AMOUNT", 5)
    local Parse = GrindkeepKasse.ParseMoney
    eq(Parse("Euer Anteil an der Beute beträgt " .. gold .. ", " .. silver .. ", " .. copper .. "."), 11205, "alle drei")
    eq(Parse(gold), 10000, "nur Gold") eq(Parse(silver), 1200, "nur Silber") eq(Parse(copper), 5, "nur Kupfer")
    eq(Parse(say("GOLD_AMOUNT", "1.234")), 12340000, "Tausenderpunkt")
    eq(Parse("Unsinn"), nil, "nichts zu lesen")
end)

test("ITEM_MIN_SKILL und ITEM_SPELL_KNOWN bei Rezepten", function()
    tooltip[601] = { say("ITEM_MIN_SKILL", "Alchemie", 300) }
    tooltip[602] = { say("ITEM_MIN_SKILL", "Alchemie", 285), say("ITEM_SPELL_KNOWN") }
    Stub.bags = { [0] = { { id = 601, count = 1 }, { id = 602, count = 1 } } }
    GrindkeepBerufe.ScanItems("bags")
    local books, knows = GrindkeepBerufeDB.books, GrindkeepBerufeDB.chars["Player-1-A"].knows
    eq(books[601] and books[601].skill, 300, "Fertigkeit") eq(knows[601], false, "noch nicht bekannt")
    eq(books[602] and books[602].skill, 285, "Fertigkeit") eq(knows[602], true, "bekannt")
end)

test("ITEM_UNIQUE_MULTIPLE bei den Marken", function()
    tooltip[20560] = { say("ITEM_UNIQUE_MULTIPLE", 40) }
    local mark = GrindkeepPvP.Marks()[1]
    eq(mark.id, 20560) eq(mark.cap, 40, "Obergrenze") eq(mark.capKnown, true, "aus dem Tooltip")
end)

test("Farben in Tooltips stoeren nicht", function()
    tooltip[601] = { "|cffff2020" .. say("ITEM_MIN_SKILL", "Alchemie", 290) .. "|r" }
    GrindkeepBerufe.CheckBooks()
    eq(GrindkeepBerufeDB.books[601].skill, 290)
    tooltip[20559] = { "|cnRED_FONT_COLOR:" .. say("ITEM_UNIQUE_MULTIPLE", 50) .. "|r" }
    eq(GrindkeepPvP.Marks()[3].cap, 50)
end)

test("Fehlt ein Text im Spiel, passiert nichts", function()
    local saved = {}
    for name in pairs(TEXTS) do saved[name] = _G[name] _G[name] = nil end
    local ok, err = pcall(function()
        eq(GrindkeepCrates.ParseLoot("x"), nil) eq(GrindkeepFarm.ParseLoot("x"), nil) eq(GrindkeepKasse.ParseMoney("1 Gold"), nil)
        GrindkeepBerufe.CheckBooks() GrindkeepPvP.Marks()
        Stub.Fire("CHAT_MSG_LOOT", "x")
    end)
    for name, v in pairs(saved) do _G[name] = v end
    if not ok then error(err, 0) end
end)

test("Liste oben ist vollstaendig und ohne Karteileichen", function()
    if not GrindkeepTexte then error("Texte.lua fehlt") end
    for name in pairs(used) do if not TEXTS[name] then error(name .. " wird gelesen, aber hier nicht geprueft") end end
    for name in pairs(TEXTS) do if not used[name] then error(name .. " steht hier, wird aber nie gelesen") end end
end)

-- ------------------------------------------------------------
-- Die gemeinsame Funktion selbst
-- ------------------------------------------------------------
test("Match: Sonderfaelle", function()
    local M = GrindkeepTexte.Match
    local a, b = M("300 von Alchemie", "%2$d von %1$s")
    eq(a, "Alchemie") eq(b, 300, "Reihenfolge der Nummern")
    eq(M("50 % (3)", "50 %% (%d)"), 3, "Prozentzeichen") eq(M("a.b", "a%sb"), ".") eq(M("axb", "a.b"), nil, "Punkt ist kein Joker")
    eq(M("Bereits bekannt", "Bereits bekannt"), true, "ohne Platzhalter") eq(M("Bereits bekannt!", "Bereits bekannt"), nil)
    eq(M("5 Stücke", "%d |4Stück:Stücke;"), 5, "Einzahl und Mehrzahl") eq(M("1 Stück", "%1$d |4Stück:Stücke;"), 1)
    eq(M("a [x] ^$()%-+*?", "a [%s] ^$()%%-+*?"), "x", "Sonderzeichen") eq(M("Wert 1,5", "Wert %.1f"), "1,5")
    eq(M("100%", "100%"), true, "einzelnes Prozentzeichen am Ende")
    eq(M(nil, "%s"), nil) eq(M("x", nil), nil) eq(M("x", ""), nil)
    eq(M("davor 12 Silber danach", "%d Silber"), nil, "ganze Zeile") eq(M("davor 12 Silber danach", "%d Silber", true), 12, "mittendrin")
end)

test("Lower: Umlaute und Akzente", function()
    local Lower = GrindkeepTexte.Lower
    eq(Lower("ÄÖÜß ÉÀ ABC"), "äöüß éà abc") eq(Lower("3×4 ÷ “x”"), "3×4 ÷ “x”", "andere Zeichen bleiben")
end)

test("Number: Tausenderpunkt", function()
    local N = GrindkeepTexte.Number
    for text, n in pairs({ ["1.000"] = 1000, ["1,000"] = 1000, ["1 000"] = 1000, ["1.234.567"] = 1234567, ["200"] = 200, [" 12 "] = 12,
        ["1.5"] = 1.5, ["0"] = 0, ["1000.000"] = 1000 }) do eq(N(text), n, text) end
    for _, text in ipairs({ "", "abc", "1.000x", "1,5", "." }) do eq(N(text), nil, text) end
    eq(N(5), 5) eq(N(nil), nil)
end)

-- ------------------------------------------------------------
-- Suche und Eingaben
-- ------------------------------------------------------------
test("Suche findet Umlaute, gross wie klein", function()
    local DB = GrindkeepDatabase
    DB.AddTransaction({ ts = DB.Now(), player = "Özlem Muster", kind = "item", action = "deposit", itemID = 990001, itemName = "Übungsschwert", count = 1, tab = 1, tabName = "Rüstung" })
    for _, text in ipairs({ "übungs", "Übungs", "ÜBUNGS", "özlem", "RÜSTUNG" }) do eq(#DB.SearchTransactions({ text = text }), 1, text) end
    DB.AddLoot({ ts = DB.Now(), itemID = 990001, itemName = "Übungsschwert", recipient = "Özlem Muster", count = 1 })
    for _, text in ipairs({ "übungs", "ÖZLEM" }) do eq(#DB.SearchLoot(text), 1, text) end
end)

test("Mindestbestand 1.000 ist tausend und loescht nichts", function()
    local DB = GrindkeepDatabase
    local cmd = SlashCmdList["GRINDKEEP"]
    cmd("min 2770 200") eq(DB.GetMinimums()[2770].count or DB.GetMinimums()[2770].required, 200)
    cmd("min 2770 1.000")
    local e = DB.GetMinimums()[2770]
    eq(e and (e.count or e.required), 1000)
    cmd("min " .. Stub.Link(2770) .. " 2.500") eq(DB.GetMinimums()[2770].count or DB.GetMinimums()[2770].required, 2500, "mit Link")
    cmd("min 2770 0") eq(DB.GetMinimums()[2770], nil, "0 entfernt weiter")
end)

test("Wochenziel 1.000 ist tausend", function()
    local old = GrindkeepWeek.Goal()
    eq(GrindkeepWeek.SetGoal("1.000"), true) eq(GrindkeepWeek.Goal(), 1000)
    GrindkeepWeek.SetGoal(old)
end)

io.stdout:write(("[texte %s %s] %d bestanden, %d fehlgeschlagen\n"):format(profile, spelling, passed, failed))
os.exit(failed == 0 and 0 or 1)
