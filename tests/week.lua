--[[
    Tests fuer die Wochenbilanz (seit 1.9.0): Week.lua, WeekUI.lua und die
    Ergaenzungen in Kasse.lua (Beute pro Tag) und Farm.lua (Reals je Lauf,
    Fluegel aus DungeonJournal).

    Aufruf (aus dem Hauptordner des Addons):
        lua5.1 tests/week.lua forever
        lua5.1 tests/week.lua retail
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
local profile = arg[1] or "forever"

Stub.locale = profile == "forever" and "deDE" or "enUS"
Stub.Install(profile)
C_Timer.NewTicker = C_Timer.NewTicker or function() return { Cancel = function() end } end

Stub.money = 1000000
_G.GetMoney = function() return Stub.money end
_G.GetRealZoneText = function() return Stub.zone or "Stratholme" end

Stub.items[8170] = { name = "Unverwüstliches Leder", quality = 1, type = "Handwerkswaren", class = 7, subclass = 6, sell = 100 }
Stub.items[8831] = { name = "Lila Lotus", quality = 1, type = "Handwerkswaren", class = 7, subclass = 9, sell = 300 }
Stub.items[14047] = { name = "Runenstoff", quality = 1, type = "Handwerkswaren", class = 7, subclass = 5, sell = 400 }
Stub.items[13444] = { name = "Erheblicher Manatrank", quality = 1, type = "Verbrauchbar", class = 0, subclass = 1, sell = 1000 }
C_Item.GetItemInfo = function(q)
    local id = tonumber(q) or tonumber(tostring(q):match("item:(%d+)"))
    local it = id and Stub.items[id]
    if not it then return nil end
    return it.name, Stub.Link(id), it.quality, 1, 1, it.type, "Unterart", 20, "", 134400, it.sell or 0
end

-- Waehrungen wie im Spiel: Lorenhallreal hat die ID 3469
Stub.currencies = {
    [3469] = { name = "Angelaufener Lorenhallreal", quantity = 10, iconFileID = 133799, maxQuantity = 250 },
}
_G.C_CurrencyInfo = {
    GetCurrencyInfo = function(id)
        local c = Stub.currencies[id]
        if not c then return nil end
        return { name = c.name, quantity = c.quantity, iconFileID = c.iconFileID, maxQuantity = c.maxQuantity or 0 }
    end,
    GetCurrencyListSize = function() return 1 end,
    GetCurrencyListInfo = function() return { name = "Angelaufener Lorenhallreal", isHeader = false, quantity = Stub.currencies[3469].quantity } end,
    GetCurrencyListLink = function() return "|cffffffff|Hcurrency:3469:0|h[x]|h|r" end,
    GetCurrencyIDFromLink = function(link) return tonumber(link:match("currency:(%d+)")) end,
    ExpandCurrencyList = function() end,
}

-- DungeonJournal: laufender Lauf mit Fluegel und Bossen
Stub.djRun = nil
_G.ForeverDungeonJournal_NS = { RunLog = {
    Current = function() return Stub.djRun end,
    IsInside = function() return Stub.djRun ~= nil end,
} }

Stub.LoadAddon(".")
Stub.Fire("ADDON_LOADED", "Grindkeep")
Stub.Fire("PLAYER_LOGIN")
Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
Stub.RunTimers()

local Kasse = GrindkeepKasse
local Farm = GrindkeepFarm
local Week = GrindkeepWeek
local WUI = GrindkeepWeekUI
local KUI = GrindkeepKasseUI
local DB = GrindkeepDatabase
local L = GrindkeepLocale

local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1 else
        failed = failed + 1
        io.stdout:write(("FAIL [week %s] %s\n    %s\n"):format(profile, name, tostring(err)))
    end
end
local function eq(a, e, what)
    if a ~= e then error(("%s: erwartet %s, bekommen %s"):format(what or "Wert", tostring(e), tostring(a)), 2) end
end
local function truthy(v, what) if not v then error((what or "Bedingung") .. " nicht erfuellt", 2) end end

local function loot(id, n)
    local msg = (n and n > 1) and LOOT_ITEM_SELF_MULTIPLE:format(Stub.Link(id), n) or LOOT_ITEM_SELF:format(Stub.Link(id))
    Stub.Fire("CHAT_MSG_LOOT", msg)
end
local function reals(n)
    Stub.currencies[3469].quantity = Stub.currencies[3469].quantity + n
    Stub.Fire("CURRENCY_DISPLAY_UPDATE", 3469, Stub.currencies[3469].quantity, n)
end
local function char() return Kasse._CharData() end

test("Waehrung ist bekannt", function()
    Stub.Fire("CURRENCY_DISPLAY_UPDATE")
    eq(char().cur[3469], 10, "Stand gemerkt")
end)

test("Beute zaehlt pro Tag auch ohne Farmrunde", function()
    eq(Farm.Current(), nil, "keine Runde")
    loot(8170, 5)
    loot(8170, 3)
    loot(8831)
    local d = char().days[Kasse.DayKey()]
    eq(d.items[8170].n, 8, "Leder")
    eq(d.items[8170].name, "Unverwüstliches Leder", "Name")
    eq(d.items[8831].n, 1, "Lotus")
end)

test("Fremde Beute zaehlt nicht pro Tag", function()
    Stub.Fire("CHAT_MSG_LOOT", LOOT_ITEM_MULTIPLE:format("Jemand", Stub.Link(14047), 4))
    eq(char().days[Kasse.DayKey()].items[14047], nil, "fremde Beute")
end)

test("Reals im Dungeonlauf landen in der Runde, Fluegel und Bosse aus DungeonJournal", function()
    local f = char().farm
    f.current = { start = Stub.now, lastActivity = Stub.now, active = 0, items = {}, gold = 0, dj = 5, zone = "Stratholme" }
    Stub.djRun = { id = 5, dungeon = "Stratholme: Undead", kills = {
        { b = "Magistrat Barthilas", t = 1 }, { t = 2 }, { b = "Ramstein", t = 3 } } }
    reals(7)
    Stub.Tick(1)
    Farm.SyncWing()
    local cur = Farm.Current()
    eq(cur.cur[3469], 7, "Reals in der Runde")
    eq(cur.wing, "Stratholme: Undead", "Fluegel")
    eq(cur.bosses, 2, "nur echte Bosse")
    eq(char().days[Kasse.DayKey()].cur[3469].g, 7, "Tageswert weiter richtig")
    local run = Farm.Stop(true)
    Stub.djRun = nil
    truthy(run and Farm.Runs()[1] == run, "gespeichert")
end)

test("Runde nur mit Reals (ohne Beute) wird gespeichert", function()
    local f = char().farm
    f.current = { start = Stub.now, lastActivity = Stub.now, active = 0, items = {}, gold = 0, dj = 6, zone = "Scholomance" }
    reals(13)
    local run, dropped = Farm.Stop(true)
    truthy(run and not dropped, "nicht verworfen")
    eq(Farm.Runs()[1].cur[3469], 13, "Reals")
end)

test("Wochenbilanz: Reals, Ziel und Dungeons", function()
    local s = Week.Summary("week", "me", L)
    eq(s.reals, 20, "Reals der Woche")
    eq(s.goal, 110, "Wochenziel ab Werk")
    eq(#s.dungeons, 2, "zwei Dungeons")
    eq(s.dungeons[1].label, "Scholomance", "zuletzt gelaufen oben")
    eq(s.dungeons[2].label, L["WEEK_WING_STRAT_UD"], "Fluegel mit Namen")
    eq(s.dungeons[2].reals, 7, "Reals Stratholme")
    eq(s.dungeons[2].avg, 7, "Durchschnitt")
    truthy(s.dungeons[1].today, "heute gelaufen")
end)

test("Wochenbilanz: Gesammelt nach Beruf mit Wert", function()
    local s = Week.Summary("week", "me", L)
    local byId = {}
    for _, e in ipairs(s.items) do byId[e.id] = e end
    eq(byId[8170].cat, "skin", "Leder = Kürschnerei")
    eq(byId[8831].cat, "herb", "Lotus = Kräuterkunde")
    eq(byId[8170].n, 8, "Menge")
    eq(byId[8170].value, 800, "Wert (Händlerpreis)")
    eq(#Week.Filter(s.items, "herb"), 1, "Filter Kräuter")
    eq(#Week.Filter(s.items, "cloth"), 0, "Filter Stoff")
end)

test("Vergleich mit dem Zeitraum davor", function()
    local key8 = Kasse.DayKeyAgo(8)
    char().days[key8] = { inn = { loot = 500 }, out = {}, cur = { [3469] = { g = 30, l = 0 } },
        items = { [8170] = { n = 10, name = "Unverwüstliches Leder", q = 1 } } }
    local s = Week.Summary("week", "me", L)
    eq(s.realsPrev, 30, "Reals davor")
    local leder
    for _, e in ipairs(s.items) do if e.id == 8170 then leder = e end end
    eq(leder.prev, 10, "Leder davor")
    eq(leder.diff, -2, "Unterschied")
    local last = Week.Summary("last", "me", L)
    eq(last.reals, 30, "Letzte Woche")
    eq(#last.dungeons, 0, "keine Laeufe letzte Woche")
    local four = Week.Summary("4w", "me", L)
    eq(four.goal, 440, "Ziel fuer 4 Wochen")
    eq(four.reals, 50, "4 Wochen")
end)

test("Mehr als 5 Dungeons: Rest wird zusammengefasst", function()
    local f = char().farm
    for i = 1, 5 do
        table.insert(f.runs, 1, { start = Stub.now + i, dj = 100 + i, zone = "Dungeon " .. i, items = {}, cur = { [3469] = i } })
    end
    local s = Week.Summary("week", "me", L)
    eq(#s.dungeons, 5, "fuenf angezeigt")
    eq(s.dungeons[1].label, "Dungeon 5", "neuester oben")
    eq(s.rest.count, 2, "zwei weitere")
    eq(s.rest.reals, 20, "Reals der weiteren")
    for i = 1, 5 do table.remove(f.runs, 1) end
end)

test("Aeltere Farmrunden (vor 1.9.0) ergaenzen Gesammelt, neuere nicht doppelt", function()
    local f = char().farm
    local since = char().itemsSince
    truthy(since, "Beginn der Tageszaehlung gemerkt")
    table.insert(f.runs, { start = since - 3600, dj = 200, zone = "Alt", items = { [14047] = { n = 12, name = "Runenstoff", q = 1 } } })
    table.insert(f.runs, { start = since + 10, dj = 201, zone = "Neu", items = { [14047] = { n = 99, name = "Runenstoff", q = 1 } } })
    local s = Week.Summary("week", "me", L)
    local stoff
    for _, e in ipairs(s.items) do if e.id == 14047 then stoff = e end end
    eq(stoff and stoff.n, 12, "nur die alte Runde zaehlt")
    eq(stoff.cat, "cloth", "Stoff")
    table.remove(f.runs) table.remove(f.runs)
end)

test("Ziel aendern", function()
    truthy(Week.SetGoal("150"), "gesetzt")
    eq(Week.Goal(), 150, "neues Ziel")
    truthy(not Week.SetGoal("abc"), "Unsinn abgelehnt")
    truthy(not Week.SetGoal(0), "Null abgelehnt")
    eq(Week.Goal(), 150, "bleibt")
    Week.SetGoal(110)
end)

test("Tagesreset: Ersatzwert 04:00 UTC (05:00 MEZ)", function()
    local saved = _G.C_DateAndTime
    _G.C_DateAndTime = nil
    local t = os.time({ year = 2026, month = 12, day = 18, hour = 12 })
    local u = os.date("!*t", t)
    local at, src = Week.LastDailyReset(t)
    eq(src, "fallback", "Quelle")
    local au = os.date("!*t", at)
    eq(au.hour, 4, "Stunde UTC") eq(au.min, 0, "Minute")
    truthy(at <= t and t - at < 86400, "letzter Reset liegt hoechstens einen Tag zurueck")
    -- genau 03:59 UTC: Reset war am Vortag
    local before = t - ((u.hour * 3600 + u.min * 60 + u.sec) - (3 * 3600 + 59 * 60))
    local at2 = Week.LastDailyReset(before)
    eq(before - at2, 23 * 3600 + 59 * 60, "vor 04:00 UTC zaehlt der Vortag")
    _G.C_DateAndTime = saved
end)

test("Tagesreset: Zeit vom Spiel hat Vorrang, Lauf vor dem Reset ist offen", function()
    local saved = _G.C_DateAndTime
    _G.C_DateAndTime = { GetSecondsUntilDailyReset = function() return 3600 end }
    local at, src = Week.LastDailyReset(Stub.now)
    eq(src, "game", "Quelle")
    eq(at, Stub.now + 3600 - 86400, "Zeitpunkt")
    -- Reset war vor 23 Stunden; Lauf vor 23,5 Stunden ist also von gestern
    local f = char().farm
    table.insert(f.runs, 1, { start = Stub.now - 23 * 3600 - 1800, dj = 999, zone = "Alter Lauf", items = {}, cur = { [3469] = 1 } })
    local s = Week.Summary("week", "me", L)
    local alt, scholo
    for _, g in ipairs(s.dungeons) do
        if g.label == "Alter Lauf" then alt = g elseif g.label == "Scholomance" then scholo = g end
    end
    if alt then eq(alt.today, false, "vor dem Reset = offen") end
    truthy(scholo and scholo.today, "nach dem Reset = gelaufen")
    table.remove(f.runs, 1)
    -- kaputte Antwort vom Spiel: Ersatzwert
    _G.C_DateAndTime = { GetSecondsUntilDailyReset = function() error("nicht da") end }
    local _, src2 = Week.LastDailyReset(Stub.now)
    eq(src2, "fallback", "Fehler im Spiel -> Ersatzwert")
    _G.C_DateAndTime = saved
end)

test("Ansicht zeichnen ohne Fehler", function()
    KUI.Frame:SetSize(900, 520)
    KUI.Frame:Show()
    KUI.ShowWeek()
    WUI.Refresh()
    eq(KUI.Mode(), "week", "Modus")
    local rows = WUI._DunRows
    eq(rows[1].name:GetText(), "Scholomance", "erste Zeile")
    eq(rows[1].reals:GetText(), "13", "Reals")
    truthy(WUI._Cards[1].value:GetText():find("20", 1, true), "Kachel Reals")
    local shown = 0
    for _, r in ipairs(WUI._ItemRows) do if r:IsShown() then shown = shown + 1 end end
    truthy(shown >= 1, "Gegenstaende sichtbar")
    eq(WUI._ItemRows[1].name:GetText(), "Unverwüstliches Leder", "wertvollstes oben")
    WUI._SetFilter("herb") WUI.Refresh()
    eq(WUI._ItemRows[1].name:GetText(), "Lila Lotus", "Filter Kräuter")
    WUI._SetFilter("all")
    WUI._SetPeriod("4w") WUI.Refresh()
    WUI._SetPeriod("last") WUI.Refresh()
    WUI._SetScope("all") WUI.Refresh()
    WUI._SetPeriod("week") WUI._SetScope("me") WUI.Refresh()
    KUI.ShowFarm()
    eq(KUI.Mode(), "farm", "zurueck zu Farmen")
end)

io.stdout:write(("[week %s] %d bestanden, %d fehlgeschlagen\n"):format(profile, passed, failed))
os.exit(failed == 0 and 0 or 1)
