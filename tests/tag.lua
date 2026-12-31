--[[
    Tests fuer den Tageswechsel mit dem taeglichen Reset (seit 1.15.3):
    Tag.lua und alle Teile, die danach rechnen, dazu die einmalige
    Umstellung der alten Lorenhallreals.

    Aufruf (aus dem Hauptordner des Addons), deutsche Ortszeit noetig:
        TZ=Europe/Berlin lua5.1 tests/tag.lua forever
        TZ=Europe/Berlin lua5.1 tests/tag.lua retail
    Nur die Zaehlung der Tage, in jeder Zeitzone (zweite Angabe = Reset in UTC):
        TZ=Australia/Sydney lua5.1 tests/tag.lua zone 15
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
local profile = arg[1] or "forever"
local zoneOnly = profile == "zone"
if zoneOnly then profile = "retail" end
Stub.locale = profile == "forever" and "deDE" or "enUS"
Stub.Install(profile)
local REAL, HONOR = 3469, 1792

local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1 else
        failed = failed + 1
        io.stdout:write(("FAIL [tag %s] %s\n    %s\n"):format(arg[1] or profile, name, tostring(err)))
    end
end
local function eq(a, e, what)
    if a ~= e then error(("%s: erwartet %s, bekommen %s"):format(what or "Wert", tostring(e), tostring(a)), 2) end
end
local function truthy(v, what) if not v then error((what or "Bedingung") .. " nicht erfuellt", 2) end end

-- Ortszeit -> Sekunden: at(2026, 12, 24, 22, 56)
local function at(y, m, d, h, mi, s) return os.time({ year = y, month = m, day = d, hour = h or 12, min = mi or 0, sec = s or 0 }) end
-- UTC -> Sekunden
local function utc(y, m, d, h)
    local yy = m <= 2 and y - 1 or y
    local doy = math.floor((153 * ((m + 9) % 12) + 2) / 5) + d - 1
    local days = 365 * yy + math.floor(yy / 4) - math.floor(yy / 100) + math.floor(yy / 400) + doy - 719468
    return (days * 24 + (h or 12)) * 3600
end
local function now(t) Stub.now = t end

-- Das Spiel nennt die Sekunden bis zum naechsten Reset; hour = Stunde in UTC
local function gameReset(hour)
    if not hour then _G.C_DateAndTime = nil return end
    _G.C_DateAndTime = { GetSecondsUntilDailyReset = function()
        local left = (hour * 3600 - Stub.now) % 86400
        return left == 0 and 86400 or left
    end }
end

Stub.money = 1000000
_G.GetMoney = function() return Stub.money end
_G.UnitGUID = function() return "Player-1-A" end
_G.GetRealZoneText = function() return Stub.zone or "Testzone" end
Stub.currencies = { [REAL] = { name = "Lorenhallreal", quantity = 100 }, [HONOR] = { name = "Ehre", quantity = 500 } }
_G.C_CurrencyInfo = {
    GetCurrencyInfo = function(id)
        local c = Stub.currencies[id]
        return c and { name = c.name, quantity = c.quantity, iconFileID = 1, maxQuantity = 0 } or nil
    end,
    GetCurrencyListSize = function() return 0 end,
}
Stub.items[8170] = { name = "Leder", quality = 1, type = "Handwerkswaren", class = 7, subclass = 6, sell = 100 }
now(at(2026, 12, 1, 12))
gameReset(4)
Stub.LoadAddon(".")

local Tag, Kasse, Farm, Week, PvP = GrindkeepTag, GrindkeepKasse, GrindkeepFarm, GrindkeepWeek, GrindkeepPvP
local L, Kit, DB = GrindkeepLocale, GrindkeepCharUI, GrindkeepDatabase

-- Jede halbe Stunde von from bis to: jeder Tag kommt genau einmal vor, ist
-- genau 24 Stunden lang, und die Namen sind aufeinanderfolgende Daten.
local function checkDays(from, to)
    local seen, prev, since, n = {}, nil, nil, 0
    for t = from, to, 1800 do
        now(t)
        local key = Tag.Key()
        if key ~= prev then
            truthy(not seen[key], "Tag doppelt: " .. key)
            seen[key] = true
            if prev then
                local y, m, d = prev:match("(%d+)-(%d+)-(%d+)")
                eq(key, os.date("%Y-%m-%d", os.time({ year = y, month = m, day = d + 1, hour = 12 })), "naechster Tag nach " .. prev)
                if since then eq(t - since, 86400, "Laenge des Tages " .. prev) end
                since = t
            end
            prev, n = key, n + 1
        end
    end
    return n
end

if zoneOnly then
    test("Hilfsfunktion utc", function() eq(os.date("!%Y-%m-%d %H", utc(2028, 2, 29, 23)), "2028-02-29 23") end)
    local hour = tonumber(arg[2]) or 4
    test("Reset " .. hour .. " UTC: zwei Jahre ohne Luecke und ohne Doppel", function()
        gameReset(hour)
        eq(checkDays(utc(2026, 6, 1, hour), utc(2028, 6, 1, hour) - 1), 731, "Zahl der Tage")
    end)
    test("Reset " .. hour .. " UTC: der Tag heisst nach dem Datum, an dem er beginnt, ab 16 Uhr nach dem naechsten", function()
        for _, month in ipairs({ 1, 7 }) do
            local start = utc(2027, month, 15, hour)
            now(start + 60)
            local d = os.date("*t", start)
            local h = d.hour - (d.isdst and 1 or 0)
            eq(Tag.Key(), os.date("%Y-%m-%d", os.time({ year = d.year, month = d.month, day = d.day + (h >= 16 and 1 or 0), hour = 12 })), "Monat " .. month)
        end
    end)
    test("Reset " .. hour .. " UTC: Rueckblick ueber 400 Tage passt dazu", function()
        for _, t in ipairs({ utc(2027, 1, 15, 3), utc(2027, 4, 10, 16), utc(2027, 11, 20, 22) }) do
            now(t)
            for i = 0, 400 do
                local key, noon = Tag.Ago(i)
                eq(Tag.Key(Tag.Start(i)), key, "Beginn vor " .. i)
                eq(Tag.Key(Tag.Start(i) - 1), (Tag.Ago(i + 1)), "davor " .. i)
                eq(os.date("%Y-%m-%d %H", noon), key .. " 12", "Mittag vor " .. i)
            end
        end
    end)
    io.stdout:write(("[tag %s UTC+%d] %d bestanden, %d fehlgeschlagen\n"):format(tostring(os.getenv("TZ")), hour, passed, failed))
    os.exit(failed == 0 and 0 or 1)
end

if os.date("%H", 1766617200) ~= "00" or os.date("%H", 1782864000) ~= "02" then
    io.stdout:write("FAIL [tag] Aufruf mit TZ=Europe/Berlin noetig\n")
    os.exit(1)
end

-- ============================================================
-- Wann wechselt der Tag?
-- ============================================================
for _, mode in ipairs({ "Spiel", "Ersatzwert" }) do
    local function use() gameReset(mode == "Spiel" and 4 or nil) end
    test(mode .. ": kurz vor und kurz nach dem Reset", function()
        use()
        now(at(2026, 12, 26, 4, 59, 59)) eq(Tag.Key(), "2026-12-25", "eine Sekunde vorher")
        now(at(2026, 12, 26, 5, 0, 0)) eq(Tag.Key(), "2026-12-26", "genau zum Reset")
        eq(Tag.Key(at(2026, 12, 26, 4, 59, 59)), "2026-12-25", "Zeitpunkt vor dem Reset")
        now(at(2026, 12, 26, 0, 0, 0)) eq(Tag.Key(), "2026-12-25", "Mitternacht")
        local last, source = Tag.LastReset()
        eq(last, at(2026, 12, 25, 5), "letzter Reset")
        eq(source, mode == "Spiel" and "game" or "fallback", "Quelle")
        eq(Tag.Clock(), "05:00", "Uhrzeit im Winter")
    end)
    test(mode .. ": Jahreswechsel und Schalttag", function()
        use()
        now(at(2027, 1, 1, 2)) eq(Tag.Key(), "2026-12-31", "Silvesternacht")
        eq((Tag.Ago(1)), "2026-12-30", "gestern")
        now(at(2027, 1, 1, 5)) eq(Tag.Key(), "2027-01-01", "Neujahr")
        eq((Tag.Ago(1)), "2026-12-31", "gestern")
        now(at(2028, 3, 1, 3)) eq(Tag.Key(), "2028-02-29", "Schalttag")
    end)
    test(mode .. ": Zeitumstellung im Maerz", function()
        use()
        now(at(2027, 3, 28, 1, 30)) eq(Tag.Key(), "2027-03-27", "vor der Umstellung")
        now(at(2027, 3, 28, 5, 59)) eq(Tag.Key(), "2027-03-27", "5:59 Sommerzeit")
        now(at(2027, 3, 28, 6, 0)) eq(Tag.Key(), "2027-03-28", "6:00 Sommerzeit")
        eq(Tag.Clock(), "06:00", "Uhrzeit im Sommer")
        eq(Tag.Key(at(2027, 3, 27, 4, 59)), "2027-03-26", "im Rueckblick gilt noch die Winterzeit")
        eq(Tag.Key(at(2027, 3, 27, 5, 0)), "2027-03-27", "im Rueckblick gilt noch die Winterzeit")
        eq(checkDays(at(2027, 3, 20, 5), at(2027, 4, 5, 5)), 16, "Tage")
    end)
    test(mode .. ": Zeitumstellung im Oktober", function()
        use()
        now(at(2027, 10, 31, 4, 59)) eq(Tag.Key(), "2027-10-30", "4:59 Winterzeit")
        now(at(2027, 10, 31, 5, 0)) eq(Tag.Key(), "2027-10-31", "5:00 Winterzeit")
        eq(Tag.Key(at(2027, 10, 30, 5, 59)), "2027-10-29", "im Rueckblick gilt noch die Sommerzeit")
        -- die Stunde von 2 bis 3 Uhr gibt es in dieser Nacht zweimal
        for i = 0, 7 do eq(Tag.Key(at(2027, 10, 31, 1) + i * 1800), "2027-10-30", "doppelte Stunde " .. i) end
        eq(checkDays(at(2027, 10, 20, 6), at(2027, 11, 10, 5)), 22, "Tage")
    end)
end

test("Kein brauchbarer Wert vom Spiel: Ersatzwert", function()
    now(at(2026, 12, 26, 2))
    for _, fn in ipairs({ function() return 0 end, function() return nil end, function() return -5 end,
        function() return 999999 end, function() return "abc" end, function() error("nicht da") end }) do
        _G.C_DateAndTime = { GetSecondsUntilDailyReset = fn }
        eq(Tag.Key(), "2026-12-25", "Tag")
        eq(select(2, Tag.LastReset()), "fallback", "Quelle")
    end
    _G.C_DateAndTime = {} eq(Tag.Key(), "2026-12-25", "ohne Funktion")
end)

test("Gerundete Sekunden vom Spiel verschieben den Reset nicht", function()
    now(at(2026, 12, 26, 4, 59, 59))
    for off = -2, 2 do
        _G.C_DateAndTime = { GetSecondsUntilDailyReset = function() return math.max(1, 1 + off) end }
        eq(Tag.Key(), "2026-12-25", "vor dem Reset " .. off)
        eq(Tag.Clock(), "05:00", "Uhrzeit " .. off)
    end
end)

-- ============================================================
-- Alle Teile benutzen denselben Tag
-- ============================================================
local function char() return Kasse._CharData() end
local function login(t)
    if t then now(t) end
    Kasse._Reset()
    Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
    Stub.Advance(12, 0.5)
end
local function money(n) Stub.money = Stub.money + n Stub.Fire("PLAYER_MONEY") end
local function gain(id, n)
    Stub.currencies[id].quantity = Stub.currencies[id].quantity + n
    Stub.Fire("CURRENCY_DISPLAY_UPDATE", id, Stub.currencies[id].quantity, n)
end
local function loot(id, n) Stub.Fire("CHAT_MSG_LOOT", LOOT_ITEM_SELF_MULTIPLE:format(Stub.Link(id), n)) end
local function fresh(t)
    _G.GrindkeepKasseDB, _G.GrindkeepPvPDB = nil, nil
    PvP._Reset()
    login(t)
end
gameReset(4)
Stub.Fire("ADDON_LOADED", "Grindkeep")
Stub.Fire("PLAYER_LOGIN")

test("Gold, Waehrung und Beute: Spielen ueber Mitternacht und ueber den Reset", function()
    fresh(at(2026, 12, 25, 23, 0))
    money(100) gain(REAL, 2) gain(HONOR, 10) loot(8170, 1)
    now(at(2026, 12, 26, 2, 0))
    money(1000) gain(REAL, 3) gain(HONOR, 20) loot(8170, 4)
    eq(Kasse.Summary("today", "me").totalIn, 1100, "nachts zaehlt der Abend noch zu heute")
    now(at(2026, 12, 26, 5, 1))
    money(10000) gain(REAL, 5) gain(HONOR, 40) loot(8170, 7)
    local d = char().days
    eq(d["2026-12-25"].inn.other, 1100, "Gold am 25.")
    eq(d["2026-12-26"].inn.other, 10000, "Gold am 26.")
    eq(d["2026-12-25"].cur[REAL].g, 5, "Reals am 25.")
    eq(d["2026-12-26"].cur[REAL].g, 5, "Reals am 26.")
    eq(d["2026-12-25"].cur[HONOR].g, 30, "Ehre am 25.")
    eq(d["2026-12-25"].items[8170].n, 5, "Leder am 25.")
    eq(d["2026-12-26"].items[8170].n, 7, "Leder am 26.")
    eq(d["2026-12-27"], nil, "kein dritter Tag")
    now(at(2026, 12, 26, 12))
    eq(Kasse.Summary("today", "me").totalIn, 10000, "Heute")
    eq(Kasse.Summary("yesterday", "me").totalIn, 1100, "Gestern")
    local daily = Kasse.Daily(7, "me")
    eq(#daily, 7, "sieben Balken") eq(daily[6].net, 1100, "Balken Gestern")
    eq(os.date("%a", daily[6].time), "Fri", "Wochentag unter dem Balken")
end)

test("Wochenbilanz: Tag, Zeitraum, Wochentag, Dungeons und Erloes", function()
    fresh(at(2026, 12, 26, 2, 30))
    local days = char().days
    days["2026-12-25"] = { inn = {}, out = {}, cur = { [REAL] = { g = 9, l = 0 } } }
    char().farm = { runs = {
        { start = at(2026, 12, 26, 1, 5), ende = at(2026, 12, 26, 1, 40), dj = 2, zone = "Nacht", items = { [8170] = { n = 2 } }, cur = { [REAL] = 9 } },
        { start = at(2026, 12, 25, 4, 50), ende = at(2026, 12, 25, 4, 58), dj = 1, zone = "Davor", items = { [8170] = { n = 3 } }, cur = { [REAL] = 1 } },
    } }
    char().itemsSince = 1
    local s = Week.Summary("week", "me", L)
    eq(os.date("%d.%m.", s.firstTime) .. os.date("%d.%m.", s.lastTime), "19.12.25.12.", "Zeitraum oben, nachts")
    eq(s.perDay[7].reals, 9, "Balken Heute") eq(s.perDay[7].ago, 0, "Heute")
    for _, g in ipairs(s.dungeons) do eq(g.today, g.label == "Nacht", "Heute gelaufen: " .. g.label) end
    now(at(2026, 12, 26, 5, 0))
    s = Week.Summary("week", "me", L)
    eq(os.date("%d.%m.", s.firstTime) .. os.date("%d.%m.", s.lastTime), "20.12.26.12.", "Zeitraum oben, nach dem Reset")
    eq(s.perDay[6].reals, 9, "Balken Gestern")
    for _, g in ipairs(s.dungeons) do eq(g.today, false, "offen: " .. g.label) end
    -- der aelteste Tag beginnt mit dem Reset: der Lauf von 4:50 gehoert zum 24.
    now(at(2026, 12, 31, 12))
    s = Week.Summary("week", "me", L)
    eq(#s.dungeons, 1, "nur ein Lauf in der Woche ab 25.12.") eq(s.dungeons[1].label, "Nacht", "Lauf")
    eq(GrindkeepErloes.Week("week", "me").n, 2, "Erloes: nur Beute dieses Laufs")
    eq(#Week.Summary("last", "me", L).dungeons, 1, "der andere in der Woche davor")
end)

test("Kisten: 7 Tage beginnen mit dem Reset", function()
    fresh(at(2026, 12, 26, 12))
    char().crates = { list = {
        { t = at(2026, 12, 20, 5, 1), n = 1, c = "x", items = { [8170] = 1 } },
        { t = at(2026, 12, 20, 4, 59), n = 1, c = "x", items = { [8170] = 1 } },
    } }
    eq(GrindkeepCrates.Summary("7", "me", "x").opened, 1, "Kisten")
    eq(GrindkeepErloes.Crates("7", "me", "x").n, 1, "Erloes der Kisten")
    now(at(2026, 12, 26, 4, 30))
    eq(GrindkeepCrates.Summary("7", "me", "x").opened, 2, "vor dem Reset beginnt die Woche einen Tag frueher")
end)

test("Farmrunden und Tagebuch: Heute, Gestern, echte Uhrzeit und echtes Datum", function()
    fresh(at(2026, 12, 26, 12))
    local function run(t) return { start = t, ende = t + 600, active = 600, items = { [8170] = { n = 1 } }, gold = 0, zone = "Z" } end
    local FUI, KUI = GrindkeepFarmUI, GrindkeepKasseUI
    local night, evening, before = run(at(2026, 12, 26, 2, 0)), run(at(2026, 12, 25, 23, 30)), run(at(2026, 12, 25, 2, 0))
    char().farm = { runs = { night, evening, before } }
    local function label(r)
        FUI._Select(1)
        char().farm.runs = { r }
        FUI.Refresh()
        return FUI._ItemTitle:GetText()
    end
    GrindkeepUI.ShowTab("kasse")
    KUI.Frame:Show()
    KUI.ShowFarm()
    truthy(label(night):find("26.12. 02:00", 1, true), "Fund um 2 Uhr: " .. label(night))
    truthy(label(evening):find(L["FARM_YESTERDAY_AT"]:format("23:30"), 1, true), "Abend davor: " .. label(evening))
    truthy(label(before):find("25.12. 02:00", 1, true), "Nacht davor: " .. label(before))
    now(at(2026, 12, 26, 2, 30))
    truthy(label(evening):find(L["FARM_TODAY_AT"]:format("23:30"), 1, true), "nachts ist der Abend noch heute")
    -- Berufe und PvP (Kit.When)
    truthy(Kit.When(at(2026, 12, 26, 2, 0), true):find(os.date(L["CHAR_DATE"], at(2026, 12, 26, 2, 0)), 1, true), "auch noch in derselben Nacht das echte Datum")
    eq(Kit.When(at(2026, 12, 25, 23, 0)), L["KASSE_TODAY"] .. " 23:00", "der Abend ist noch heute")
    now(at(2026, 12, 26, 12))
    eq(Kit.When(at(2026, 12, 26, 5, 30)), L["KASSE_TODAY"] .. " 05:30", "heute")
    local t = at(2026, 12, 26, 2, 0)
    truthy(Kit.When(t, true):find(os.date(L["CHAR_DATE"], t) .. " 02:00", 1, true), "echtes Datum und echte Uhrzeit")
end)

test("PvP: Tage, Zeitraeume und Tageszeiten", function()
    fresh(at(2026, 12, 26, 2, 0))
    local c = PvP._CharData()
    PvP._Reset()
    Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
    Stub.Advance(5, 0.5)
    gain(HONOR, 50)
    eq(c.days["2026-12-25"].honor, 50, "Ehre nachts zaehlt zum Abend davor")
    eq(c.days["2026-12-26"], nil, "kein neuer Tag vor dem Reset")
    local function m(t) return { id = t, t = t, res = "win", map = 1, mine = 600, honor = 10 } end
    c.matches = { m(at(2026, 12, 20, 4, 59)), m(at(2026, 12, 20, 5, 0)), m(at(2026, 12, 26, 2, 0)) }
    now(at(2026, 12, 26, 12))
    eq(PvP.Week("me", 0).n, 2, "diese Woche") eq(PvP.Week("me", 1).n, 1, "Vorwoche")
    eq(#PvP.Analyze("me", "7").list, 2, "7 Tage")
    local daily = PvP.Daily("me", 7)
    eq(daily[7].ago, 0, "heute") eq(os.date("%d.%m. %H", daily[6].t), "25.12. 12", "Datum am Balken")
    -- Wochentag und Uhrzeit: 1 = Montag, 5 = ab 22 Uhr
    for _, x in ipairs({
        { at(2026, 12, 25, 23, 0), 5, 5, "Freitagabend" },
        { at(2026, 12, 26, 0, 30), 5, 5, "nach Mitternacht noch Freitag" },
        { at(2026, 12, 26, 4, 59), 5, 5, "kurz vor dem Reset" },
        { at(2026, 12, 26, 5, 0), 6, 1, "nach dem Reset Samstag" },
        { at(2027, 7, 10, 5, 30), 5, 5, "Sommer, 5:30 Uhr ist noch vor dem Reset" },
        { at(2027, 7, 10, 6, 0), 6, 1, "Sommer, 6 Uhr" },
        { at(2027, 7, 10, 17, 0), 6, 2, "nachmittags" },
    }) do
        eq(PvP.Weekday(x[1]), x[2], x[4] .. ", Wochentag")
        eq(PvP.Slot(x[1]), x[3], x[4] .. ", Uhrzeit")
    end
    -- Sparziel: Zahl der Tage seit Beginn der Aufzeichnung
    c.since = at(2026, 12, 26, 2, 0)
    PvP.SetGoal({ honor = 99999 })
    eq(PvP.GoalState().span, 2, "gestern (nachts) und heute")
end)

test("Berufe: Tagebuch von heute und eine Zeile je Tag", function()
    fresh(at(2026, 12, 26, 12))
    local B = GrindkeepBerufe
    GrindkeepBerufeDB = nil
    local c = B._CharData()
    B._Store().recipes[1] = { id = 1, name = "R", mats = {} }
    c.diary = { { id = 1, t = at(2026, 12, 26, 4, 59), n = 1, made = 1 }, { id = 1, t = at(2026, 12, 26, 5, 0), n = 1, made = 1 } }
    eq(#B.Diary("me", "1").list, 1, "heute") eq(#B.Diary("me", "7").list, 2, "7 Tage")
end)

test("Ein Hinweis nennt die Uhrzeit des Resets", function()
    now(at(2026, 12, 26, 12))
    local WUI = GrindkeepWeekUI
    WUI._SetPeriod("week")
    GrindkeepKasseUI.Frame:Show()
    GrindkeepKasseUI.ShowWeek()
    WUI.Refresh()
    local tip = WUI._Bars[7].tip
    eq(tip and tip[3], L["TAG_RESET_TIP"]:format("05:00"), "Tooltip am Balken Heute")
    eq(WUI._Bars[6].tip[3], nil, "nur bei Heute")
    truthy(L["HELP_T_WINDOWS"]:lower():find("reset", 1, true), "Hilfe")
end)

test("Bankgold-Verlauf der Gilde bleibt beim Kalender", function()
    now(at(2026, 12, 26, 2, 0))
    truthy(DB.RecordBankMoney(777), "gespeichert")
    local g = DB.GetGuildData()
    eq(g.bankMoneyHist["2026-12-26"].m, 777, "26. nach dem Kalender") eq(g.bankMoneyHist["2026-12-25"], nil, "nicht der 25.")
    g.bankMoneyHist = nil
end)

-- ============================================================
-- Umstellung der alten Tageswerte
-- ============================================================
local function R(d1, h1, m1, d2, h2, m2, n) -- Tag im Dezember 2026
    return { start = at(2026, 12, d1, h1, m1), ende = at(2026, 12, d2, h2, m2), dj = d1 * 10000 + h1 * 100 + m1, zone = "Z", items = {}, cur = { [REAL] = n } }
end
local function day(g, gold) return { inn = { loot = gold or 0 }, out = { repair = 3 }, cur = { [REAL] = { g = g, l = 2 }, [HONOR] = { g = 7, l = 0 } }, items = { [8170] = { n = 4 } } } end
local BEISPIEL = {
    R(24, 22, 56, 24, 23, 26, 6), R(24, 23, 47, 25, 0, 22, 7), R(25, 1, 5, 25, 1, 40, 9), R(25, 2, 15, 25, 2, 52, 3),
    R(25, 19, 55, 25, 20, 36, 6), R(25, 20, 36, 25, 21, 2, 7), R(25, 21, 23, 25, 22, 25, 12), R(25, 23, 30, 26, 0, 34, 6),
    R(26, 1, 24, 26, 1, 59, 3),
}
-- Alten Stand herstellen: { ["2026-12-24"] = Reals }, Laeufe (neueste zuerst wie im Addon)
local function old(values, runs, key)
    local c = { name = "Alt", days = {}, cur = { [REAL] = Stub.currencies[REAL].quantity }, farm = { runs = {} } }
    for d, g in pairs(values) do c.days[d] = day(g, 1000 + g) end
    for _, r in ipairs(runs) do table.insert(c.farm.runs, 1, r) end
    _G.GrindkeepKasseDB = { version = 1, currencies = {}, chars = { [key or "Alt-Testrealm"] = c } }
    return c
end
local function g(c, d) return c.days[d] and c.days[d].cur[REAL] and c.days[d].cur[REAL].g or 0 end
local function sum(c) local n = 0 for d in pairs(c.days) do n = n + g(c, d) end return n end

test("Testfall aus dem Spiel: Donnerstag 7 -> 25, Freitag 50 -> 35", function()
    local c = old({ ["2026-12-24"] = 7, ["2026-12-25"] = 50, ["2026-12-26"] = 3 }, BEISPIEL)
    login(at(2026, 12, 26, 23, 0))
    eq(g(c, "2026-12-24"), 25, "Donnerstag") eq(g(c, "2026-12-25"), 35, "Freitag") eq(g(c, "2026-12-26"), 0, "Samstag")
    eq(sum(c), 60, "Summe der Woche")
    eq(Week.Summary("week", "all", L).reals, 60, "Summe in der Ansicht")
    -- alles andere bleibt
    for d, v in pairs({ ["2026-12-24"] = 7, ["2026-12-25"] = 50, ["2026-12-26"] = 3 }) do
        eq(c.days[d].inn.loot, 1000 + v, "Gold " .. d) eq(c.days[d].out.repair, 3, "Ausgaben " .. d)
        eq(c.days[d].cur[HONOR].g, 7, "Ehre " .. d) eq(c.days[d].cur[REAL].l, 2, "ausgegebene Reals " .. d)
        eq(c.days[d].items[8170].n, 4, "Beute " .. d)
        eq(GrindkeepKasseDB.dayFix.chars["Alt-Testrealm"].days[d].cur[REAL].g, v, "Kopie " .. d)
    end
    eq(#GrindkeepKasseDB.dayFix.chars["Alt-Testrealm"].moved, 4, "vier Laeufe verschoben")
end)

test("Zweites Starten rechnet nicht noch einmal um", function()
    local c = GrindkeepKasseDB.chars["Alt-Testrealm"]
    local fix, moved = GrindkeepKasseDB.dayFix, GrindkeepKasseDB.dayFix.at
    for _, t in ipairs({ at(2026, 12, 26, 23, 5), at(2026, 12, 27, 2, 0), at(2026, 12, 28, 12, 0) }) do
        login(t)
        eq(g(c, "2026-12-24"), 25, "Donnerstag") eq(g(c, "2026-12-25"), 35, "Freitag") eq(sum(c), 60, "Summe")
        eq(GrindkeepKasseDB.dayFix, fix, "Kopie unberuehrt") eq(fix.at, moved, "Zeitpunkt")
        eq(fix.chars["Alt-Testrealm"].days["2026-12-25"].cur[REAL].g, 50, "Kopie bleibt alt")
    end
end)

test("Testfall ohne die Reset-Funktion des Spiels", function()
    gameReset(nil)
    local c = old({ ["2026-12-24"] = 7, ["2026-12-25"] = 50, ["2026-12-26"] = 3 }, BEISPIEL)
    login(at(2026, 12, 26, 23, 0))
    eq(g(c, "2026-12-24"), 25, "Donnerstag") eq(g(c, "2026-12-25"), 35, "Freitag")
    gameReset(4)
end)

test("Spiel nennt den Reset erst spaeter: es wird gewartet und nur einmal gerechnet", function()
    local real = C_DateAndTime
    local ready = false
    _G.C_DateAndTime = { GetSecondsUntilDailyReset = function() return ready and real.GetSecondsUntilDailyReset() or 0 end }
    local c = old({ ["2026-12-24"] = 7, ["2026-12-25"] = 50, ["2026-12-26"] = 3 }, BEISPIEL)
    now(at(2026, 12, 26, 23, 0))
    Kasse._Reset()
    Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
    eq(GrindkeepKasseDB.dayFix, nil, "noch nicht") eq(g(c, "2026-12-24"), 7, "noch alt")
    ready = true
    Stub.Advance(6, 0.5)
    eq(g(c, "2026-12-24"), 25, "Donnerstag") eq(GrindkeepKasseDB.dayFix.source, "game", "Quelle")
    gameReset(4)
end)

test("Nicht eindeutig bleibt stehen", function()
    -- Lauf ueber Mitternacht, davor waere Platz fuer alle: nichts beweisbar
    local c = old({ ["2026-12-24"] = 20, ["2026-12-25"] = 20 }, { R(24, 23, 30, 25, 0, 30, 5) })
    login(at(2026, 12, 26, 12))
    eq(g(c, "2026-12-24"), 20, "Donnerstag") eq(g(c, "2026-12-25"), 20, "Freitag")
    eq(next(GrindkeepKasseDB.dayFix.chars), nil, "keine Kopie noetig")
    -- Lauf ueber den Reset
    c = old({ ["2026-12-25"] = 5 }, { R(25, 4, 30, 25, 5, 30, 5) })
    login(at(2026, 12, 26, 12))
    eq(g(c, "2026-12-25"), 5, "ueber den Reset") eq(c.days["2026-12-24"], nil, "kein neuer Tag")
    -- Lauf ueber Mitternacht und Reset
    c = old({ ["2026-12-25"] = 5 }, { R(24, 23, 30, 25, 5, 30, 5) })
    login(at(2026, 12, 26, 12))
    eq(g(c, "2026-12-25"), 5, "ueber beides")
    -- Reals ohne Lauf
    c = old({ ["2026-12-25"] = 9 }, {})
    login(at(2026, 12, 26, 12))
    eq(g(c, "2026-12-25"), 9, "ohne Lauf")
end)

test("Widerspruch: Laeufe mit mehr Reals als der Tag", function()
    local c = old({ ["2026-12-24"] = 1, ["2026-12-25"] = 5 }, { R(25, 1, 0, 25, 1, 30, 9), R(25, 2, 0, 25, 2, 30, 2) })
    login(at(2026, 12, 26, 12))
    eq(g(c, "2026-12-24"), 1, "Donnerstag") eq(g(c, "2026-12-25"), 5, "Freitag")
end)

test("Widerspruch auch durch einen Lauf am Tag", function()
    local c = old({ ["2026-12-24"] = 1, ["2026-12-25"] = 5 }, { R(25, 1, 0, 25, 1, 30, 3), R(25, 20, 0, 25, 20, 30, 9) })
    login(at(2026, 12, 26, 12))
    eq(g(c, "2026-12-24"), 1, "Donnerstag") eq(g(c, "2026-12-25"), 5, "Freitag")
end)

test("Was schon mit der neuen Zaehlung gebucht ist, bleibt", function()
    local c = old({ ["2026-12-25"] = 5, ["2026-12-26"] = 5 }, { R(26, 1, 0, 26, 1, 30, 5) })
    GrindkeepKasseDB.daySince = at(2026, 12, 26, 0, 30)
    login(at(2026, 12, 26, 12))
    eq(g(c, "2026-12-25"), 5, "Freitag") eq(g(c, "2026-12-26"), 5, "Samstag")
end)

test("Kein Tag vorhanden: der Abend davor wird angelegt", function()
    local c = old({ ["2026-12-25"] = 9 }, { R(25, 1, 0, 25, 1, 30, 9) })
    login(at(2026, 12, 26, 12))
    eq(g(c, "2026-12-24"), 9, "Donnerstag") eq(g(c, "2026-12-25"), 0, "Freitag")
    Kasse.Summary("7", "all") Week.Summary("week", "all", L)
end)

test("Nur die letzten 7 Tage, die Summe der Woche bleibt", function()
    -- heute 26.12.: die Woche beginnt am 20.12.
    local c = old({ ["2026-12-19"] = 1, ["2026-12-20"] = 8, ["2026-12-21"] = 4 }, { R(20, 1, 0, 20, 2, 0, 8), R(21, 1, 0, 21, 2, 0, 4) })
    login(at(2026, 12, 26, 12))
    eq(g(c, "2026-12-19"), 1, "19. liegt vor der Woche") eq(g(c, "2026-12-20"), 12, "20. bekommt den Lauf vom 21.")
    eq(g(c, "2026-12-21"), 0, "21.") eq(Week.Summary("week", "all", L).reals, 12, "Summe der Woche")
end)

test("Alle eigenen Charaktere, jeder fuer sich", function()
    old({ ["2026-12-25"] = 9 }, { R(25, 1, 0, 25, 1, 30, 9) }, "Eins-Testrealm")
    local one = GrindkeepKasseDB.chars["Eins-Testrealm"]
    local keep = GrindkeepKasseDB
    old({ ["2026-12-25"] = 9 }, {}, "Zwei-Testrealm")
    local two = GrindkeepKasseDB.chars["Zwei-Testrealm"]
    _G.GrindkeepKasseDB = keep
    keep.chars["Zwei-Testrealm"] = two
    login(at(2026, 12, 26, 12))
    eq(g(one, "2026-12-24"), 9, "Eins") eq(g(two, "2026-12-25"), 9, "Zwei")
end)

test("Update nachts: laufende Runde zaehlt mit, danach wird richtig gebucht", function()
    local name = Stub.playerName .. "-" .. Stub.realm
    local c = old({ ["2026-12-25"] = 4, ["2026-12-26"] = 5 }, {}, name)
    c.farm.current = { start = at(2026, 12, 26, 1, 0), lastActivity = at(2026, 12, 26, 1, 0), active = 0, items = {}, gold = 0, zone = "Z", cur = { [REAL] = 5 } }
    login(at(2026, 12, 26, 1, 30))
    eq(g(c, "2026-12-25"), 9, "zum 25. verschoben")
    gain(REAL, 2)
    eq(g(c, "2026-12-25"), 11, "neue Reals direkt am 25.") eq(g(c, "2026-12-26"), 0, "26. noch leer")
    login(at(2026, 12, 26, 2, 0))
    eq(g(c, "2026-12-25"), 11, "nicht noch einmal")
end)

test("Gold alter Laeufe nachtragen (1.13.0) sucht am damals gebuchten Tag", function()
    local c = old({ ["2026-12-25"] = 0 }, { R(25, 1, 0, 25, 1, 30, 0) }, Stub.playerName .. "-" .. Stub.realm)
    c.days["2026-12-25"].inn = { other = 500 }
    c.farm.runs[1].gold = 0
    local id = c.farm.runs[1].dj
    _G.ForeverDungeonJournal_NS = { RunLog = { Current = function() end, Runs = function() return { { id = id, money = 300 } } end } }
    login(at(2026, 12, 26, 12))
    _G.ForeverDungeonJournal_NS = nil
    eq(c.days["2026-12-25"].inn.loot, 300, "Beute am 25.") eq(c.days["2026-12-25"].inn.other, 200, "Sonstiges")
    eq(c.days["2026-12-24"], nil, "24. unberuehrt")
end)

test("Neu installiert: nichts umzurechnen, kein Fehler", function()
    fresh(at(2026, 12, 26, 12))
    truthy(GrindkeepKasseDB.dayFix, "erledigt") eq(next(GrindkeepKasseDB.dayFix.chars), nil, "keine Kopie")
end)

test("Zufall: Summe bleibt, nichts wird negativ, verschoben wird nur Beweisbares", function()
    math.randomseed(7)
    local total = 0
    for round = 1, 300 do
        -- Wahrheit wuerfeln: Laeufe mit bekanntem Zeitpunkt jedes Reals
        local days, night, runs = {}, {}, {}
        local t = at(2026, 12, 21, 18)
        while t < at(2026, 12, 26, 11) do
            local len = math.random(10, 150) * 60
            local run = { start = t, ende = t + len, items = {}, cur = { [REAL] = 0 } }
            local function real(x) -- gebucht nach dem Kalender; true = gehoert in den Tag davor
                local k = os.date("%Y-%m-%d", x)
                days[k] = (days[k] or 0) + 1
                return k ~= Tag.Key(x)
            end
            now(at(2026, 12, 26, 12))
            for _ = 1, math.random(0, 9) do 
                run.cur[REAL] = run.cur[REAL] + 1
                if real(t + math.random(0, len)) then night[t] = (night[t] or 0) + 1 end
            end
            runs[#runs + 1] = run
            t = t + len + math.random(1, 300) * 60
            if math.random(4) == 1 then real(t) end -- Real ohne Lauf
        end
        local c = old(days, runs)
        local before = sum(c)
        login(at(2026, 12, 26, 12))
        eq(sum(c), before, "Summe, Runde " .. round)
        for d in pairs(c.days) do truthy(g(c, d) >= 0, "nicht negativ") end
        -- nie mehr als wirklich nach Mitternacht kam; ganz nachts gelaufen = genau alles
        local moved = {}
        local fix = GrindkeepKasseDB.dayFix.chars["Alt-Testrealm"]
        for _, m in ipairs(fix and fix.moved or {}) do
            truthy(m.n <= (night[m.start] or 0), "Lauf: zu viel verschoben, Runde " .. round)
            moved[m.start], total = m.n, total + m.n
        end
        for _, run in ipairs(runs) do
            local a, z = os.date("%Y-%m-%d", run.start), os.date("%Y-%m-%d", run.ende)
            if a == z and Tag.Key(run.start) ~= a and Tag.Key(run.ende) ~= z then
                eq(moved[run.start] or 0, run.cur[REAL], "Lauf nachts, Runde " .. round)
            end
        end
    end
    truthy(total > 1000, "es wurde auch wirklich verschoben")
end)

io.stdout:write(("[tag %s] %d bestanden, %d fehlgeschlagen\n"):format(profile, passed, failed))
os.exit(failed == 0 and 0 or 1)
