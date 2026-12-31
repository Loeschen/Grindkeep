--[[
    Tests fuer den Bereich PvP (seit 1.14.0): PvP.lua, PvPUI.lua.

    Aufruf (aus dem Hauptordner des Addons):
        lua5.1 tests/pvp.lua forever
        lua5.1 tests/pvp.lua retail
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
local profile = arg[1] or "forever"
Stub.locale = profile == "forever" and "deDE" or "enUS"
Stub.Install(profile)

-- ---------- Nachgebautes PvP ----------
local G = { hk = 100, honor = 1000, honorCap = 25000, marks = {}, state = 0, dur = 0, place = "none", group = 1, team = 0,
    secret = {}, score = nil, winner = nil, complete = false }
local SECRET = setmetatable({}, { __index = function() error("gesperrter Wert benutzt") end, __add = function() error("gerechnet") end,
    __lt = function() error("verglichen") end, __tostring = function() error("angezeigt") end })
_G.issecretvalue = function(v) return rawequal(v, SECRET) end
_G.GetMoney = function() return 0 end
_G.UnitGUID = function() return G.guid or "Player-1-A" end
_G.UnitFactionGroup = function() return G.team == 0 and "Horde" or "Alliance" end
_G.IsInInstance = function() return G.place ~= "none", G.place end
_G.GetInstanceInfo = function() return G.mapName or "Name", G.place, 0, "", 10, 0, false, G.map end
_G.GetPVPLifetimeStats = function() return G.hk, 7 end
_G.GetBattlefieldArenaFaction = function() return G.team end
_G.LE_PARTY_CATEGORY_HOME = 1
_G.IsInGroup = function(cat) if G.place == "pvp" and cat ~= 1 then return true end return G.group > 1 end
_G.GetNumGroupMembers = function() return G.group end
Enum.PvPMatchState = { Inactive = 0, Waiting = 1, StartUp = 2, Engaged = 3, PostRound = 4, Complete = 5 }
_G.C_PvP = {
    GetActiveMatchState = function() return G.state end, GetActiveMatchDuration = function() return G.dur end,
    GetActiveMatchWinner = function() return G.winner end, IsMatchComplete = function() return G.complete end,
    GetScoreInfoByPlayerGuid = function() return G.score end,
}
_G.C_CurrencyInfo = { GetCurrencyInfo = function(id)
    if id == 1792 then return { name = "Ehre", quantity = G.honor, maxQuantity = G.honorCap } end
    if id == 3473 then return { name = "Rang", quantity = 9, maxQuantity = 13 } end
end, GetCurrencyListSize = function() return 0 end }
_G.C_MajorFactions = { GetMajorFactionProgressionInfo = function(id)
    if id == 2800 then return { renownLevel = 7, currentWeekProgressiveMaxLevel = 9, renownReputationEarned = 10, renownLevelThreshold = 1000 } end end }
C_Item.GetItemCount = function(id) return G.marks[id] or 0 end
_G.ITEM_UNIQUE_MULTIPLE = "Einzigartig (%d)"
_G.C_TooltipInfo = { GetItemByID = function(id) return { lines = { { leftText = "Marke" }, { leftText = id == 20560 and "Einzigartig (40)" or "" } } } end }
_G.C_DeathRecap = { GetRecapEvents = function() return G.recap end }

Stub.LoadAddon(".")
Stub.Fire("ADDON_LOADED", "Grindkeep")
Stub.Fire("PLAYER_LOGIN")
Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
Stub.Advance(5, 0.5)

local PvP, UI, PUI, DB, L = GrindkeepPvP, GrindkeepUI, GrindkeepPvPUI, GrindkeepDatabase, GrindkeepLocale
local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1 else
        failed = failed + 1
        io.stdout:write(("FAIL [pvp %s] %s\n    %s\n"):format(profile, name, tostring(err)))
    end
end
local function eq(a, e, what)
    if a ~= e then error(("%s: erwartet %s, bekommen %s"):format(what or "Wert", tostring(e), tostring(a)), 2) end
end
local function truthy(v, what) if not v then error((what or "Bedingung") .. " nicht erfuellt", 2) end end

local function pass(sec) Stub.now = Stub.now + sec Stub.Advance(math.min(sec, 12), 0.5) end
local function chars() return GrindkeepPvPDB.chars["Player-1-A"] end
local function last() local m = chars().matches return m[#m] end
local function enter(map, state, dur)
    G.place, G.map, G.state, G.dur, G.complete, G.winner, G.score = "pvp", map, state or 1, dur or 0, false, nil, nil
    Stub.Fire("PLAYER_ENTERING_WORLD", false, false)
    pass(1)
end
local function finish(winner, honor, mark, n, dur)
    G.state, G.dur, G.complete, G.winner = 5, dur or 900, true, winner
    Stub.Fire("PVP_MATCH_COMPLETE", winner, dur or 900)
    G.honor = G.honor + honor
    if mark then G.marks[mark] = (G.marks[mark] or 0) + n end
    Stub.Fire("CURRENCY_DISPLAY_UPDATE", 1792)
    Stub.Fire("BAG_UPDATE_DELAYED")
    pass(4)
end
local function leave()
    G.place, G.map, G.state, G.complete = "none", 1, 0, false
    Stub.Fire("PLAYER_ENTERING_WORLD", false, false)
    pass(12)
end
local function kill(n) G.hk = G.hk + n Stub.Fire("PLAYER_PVP_KILLS_CHANGED") end

test("Sieg von Anfang an, mit Gruppe", function()
    G.group = 3
    enter(529)
    G.state = 3
    Stub.Fire("PVP_MATCH_STATE_CHANGED")
    pass(600)
    kill(4)
    Stub.Fire("PLAYER_DEAD")
    finish(0, 500, 20559, 3, 610)
    leave()
    local m = last()
    eq(#chars().matches, 1, "Spiele") eq(m.map, 529) eq(m.res, "win") eq(m.dur, 610, "Dauer") eq(m.honor, 500, "Ehre") eq(m.marks, 3, "Marken")
    eq(m.hk, 4, "Kills") eq(m.dead, 1, "Tode") eq(m.group, 3) eq(m.early, true) truthy(m.mine >= 600, "eigene Zeit")
    eq(chars().current, nil, "abgeschlossen")
    G.group = 1
end)

test("Ehre und Marken kommen erst nach dem Verlassen", function()
    enter(489)
    pass(300)
    G.state, G.winner = 5, 1
    Stub.Fire("PVP_MATCH_COMPLETE", 1, 300)
    G.place, G.state = "none", 0
    Stub.Fire("PLAYER_ENTERING_WORLD", false, false)
    pass(2)
    G.honor, G.marks[20558] = G.honor + 120, 1
    Stub.Fire("CURRENCY_DISPLAY_UPDATE", 1792)
    pass(12)
    eq(last().res, "loss") eq(last().honor, 120) eq(last().marks, 1) eq(last().group, 1, "allein")
end)

test("Spaeter dazugekommen, verlassen", function()
    enter(30, 3, 400)
    pass(60)
    leave()
    eq(last().res, "left") eq(last().early, false) eq(last().map, 30) eq(last().dur, nil, "Spieldauer unbekannt")
    enter(30, 3, 20)
    finish(1, 0, nil, 0)
    eq(last().early, true, "20 Sekunden nach dem Start gilt als Anfang")
    leave()
end)

test("Unentschieden und unbekanntes Ergebnis", function()
    enter(489) finish(255, 10, nil, 0) leave()
    eq(last().res, "draw")
    enter(489) finish(nil, 10, nil, 0) leave()
    eq(last().res, "unknown")
end)

test("Allianz: Sieg ist Mannschaft 1", function()
    G.team = 1
    enter(529) finish(1, 10, nil, 0) leave()
    eq(last().res, "win")
    G.team = 0
end)

test("Gesperrte Werte: kein Fehler, nicht 0", function()
    enter(529)
    local hk, honor = G.hk, G.honor
    G.hk, G.honor, G.score, G.state, G.dur = SECRET, SECRET, { honorableKills = SECRET, killingBlows = SECRET, deaths = SECRET }, SECRET, SECRET
    Stub.Fire("PLAYER_PVP_KILLS_CHANGED") Stub.Fire("CURRENCY_DISPLAY_UPDATE", 1792) Stub.Fire("PVP_MATCH_STATE_CHANGED")
    pass(10)
    UI.ShowTab("pvp") PUI._SetView("overview") PUI._SetView("bgs")
    G.state, G.dur = 5, SECRET
    Stub.Fire("PVP_MATCH_COMPLETE", SECRET, SECRET)
    pass(12)
    eq(last().res, "unknown") eq(last().honor, nil, "Ehre unbekannt") eq(last().hk, nil, "Kills unbekannt") eq(last().dur, nil)
    PUI.Refresh()
    eq(PUI._Recent.rows[1].cells.kd:GetText(), L["PVP_LOCKED"], "Anzeige")
    -- draussen wieder lesbar: die Kills zaehlen zum Schlachtfeld, nicht zur Welt
    G.hk, G.honor = hk + 5, honor
    local before = PvP.Daily("me", 1)[1]
    leave()
    local after = PvP.Daily("me", 1)[1]
    eq(after.bk - before.bk, 5, "Kills Schlachtfeld") eq(after.wk, before.wk, "Kills Welt")
    G.score = nil
end)

test("Nr. 2: direkt danach dasselbe Schlachtfeld ist ein zweites Spiel", function()
    enter(529) pass(400)
    finish(0, 300, 20559, 3, 400)
    pass(60)
    local n = #chars().matches
    eq(last().honor, 300)
    enter(529, 1, 0) -- nie draussen gewesen
    G.state = 3 Stub.Fire("PVP_MATCH_STATE_CHANGED")
    G.score = { honorableKills = 1, killingBlows = 1, deaths = 1 }
    kill(4) pass(300) G.score = nil
    finish(1, 50, 20559, 1, 300) leave()
    eq(#chars().matches, n + 1, "zweites Spiel") eq(last().res, "loss") eq(last().honor, 50) eq(last().marks, 1) eq(last().hk, 4)
    local first = chars().matches[n]
    eq(first.res, "win") eq(first.honor, 300, "Ehre des ersten") eq(first.marks, 3) eq(first.hk, 0, "Kills des ersten")
end)

test("Nr. 2: direkt in ein laufendes Spiel nachgerueckt", function()
    enter(529) pass(100) finish(0, 10, nil, 0, 100) pass(20)
    local n = #chars().matches
    enter(529, 3, 500) G.dur = 510 pass(12)
    finish(1, 20, nil, 0, 700) leave()
    eq(#chars().matches, n + 1) eq(last().honor, 20) eq(last().early, false)
end)

test("Nr. 2: /reload nach dem Ende erzeugt keinen zweiten Eintrag", function()
    enter(529) pass(300) finish(0, 300, nil, 0, 310) pass(5)
    local n = #chars().matches
    -- Zustand danach: fertig; kurz noch "laeuft"; gar nicht lesbar; Karte noch unbekannt
    for i, c in ipairs({ { 5, true, 310, 529 }, { 3, false, 310, 529 }, { 0, false, 0, 529 }, { SECRET, SECRET, SECRET, 529 }, { 5, true, 310, nil } }) do
        local saved = chars().current
        PvP._Reset()
        chars().current = saved
        G.state, G.complete, G.dur, G.map = c[1], c[2], c[3], c[4]
        Stub.Fire("PLAYER_ENTERING_WORLD", false, true) Stub.Fire("PVP_MATCH_ACTIVE") Stub.Fire("PVP_MATCH_STATE_CHANGED")
        pass(2)
        G.state, G.complete, G.dur, G.map = 5, true, 310, 529
        Stub.Fire("PVP_MATCH_STATE_CHANGED") Stub.Fire("PVP_MATCH_COMPLETE", 0, 310)
        pass(12)
        eq(#chars().matches, n, "Fall " .. i)
    end
    leave()
    eq(#chars().matches, n) eq(last().res, "win") eq(last().honor, 300)
end)

test("Tabelle am Ende geht vor eigener Zaehlung", function()
    enter(529)
    kill(2)
    G.score = { honorableKills = 9, killingBlows = 3, deaths = 4 }
    G.state, G.winner, G.complete = 5, 0, true
    Stub.Fire("PVP_MATCH_COMPLETE", 0, 800)
    pass(4) leave()
    eq(last().hk, 9) eq(last().kb, 3) eq(last().dead, 4)
end)

test("/reload mitten im Spiel", function()
    enter(529)
    local n = #chars().matches
    kill(3)
    pass(100)
    local saved = chars().current
    PvP._Reset()
    chars().current = saved
    Stub.Fire("PLAYER_ENTERING_WORLD", false, true)
    pass(5)
    kill(2)
    finish(0, 300, 20559, 3) leave()
    eq(#chars().matches, n + 1, "nur ein Spiel") eq(last().hk, 5, "Kills vor und nach /reload") eq(last().honor, 300) truthy(last().mine >= 100, "Zeit")
end)

test("Ende verpasst: gilt als verlassen, Ehre unbekannt", function()
    enter(489)
    local n, saved = #chars().matches, chars().current
    PvP._Reset()
    chars().current = saved
    G.place = "none"
    Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
    pass(5)
    eq(#chars().matches, n + 1) eq(last().res, "left") eq(last().honor, nil) eq(last().mine, nil) eq(last().hk, nil)
end)

test("Unbekannte Schlachtfeld-Nummer wird ueber die Marken gelernt", function()
    G.mapName = "Irgendwo"
    enter(4711) finish(1, 10, nil, 0) leave()
    eq(PvP.KeyOf(last()), "map4711") eq(PvP.BGName(PvP.KeyOf(last()), last().name), "Irgendwo")
    enter(4711) finish(0, 10, 274895, 3) leave()
    eq(PvP.KeyOf(last()), "di", "gelernt") eq(last().marks, 3)
    eq(PvP.KeyOf(chars().matches[#chars().matches - 1]), "di", "gilt auch rueckwirkend")
end)

test("Nr. 9: Marke aus der Post legt ein unbekanntes Schlachtfeld nicht fest", function()
    local function mail(mark)
        G.place, G.map, G.state, G.complete = "none", 1, 0, false
        Stub.Fire("PLAYER_ENTERING_WORLD", false, false) pass(2)
        G.marks[mark] = (G.marks[mark] or 0) + 1
        Stub.Fire("BAG_UPDATE_DELAYED") pass(12)
    end
    enter(4712) finish(1, 10, nil, 0) mail(20558)
    eq(GrindkeepPvPDB.learned[4712], nil, "eine Marke von draussen reicht nicht") eq(last().marks, nil, "unbekannt, nicht 0")
    enter(4712) finish(0, 10, 274895, 3) leave()
    eq(GrindkeepPvPDB.learned[4712], "di", "im Schlachtfeld gilt sofort")
    -- kommen die Marken immer erst draussen an, reicht das zweite Spiel
    enter(4713) finish(1, 10, nil, 0) mail(274895)
    eq(GrindkeepPvPDB.learned[4713], nil)
    enter(4713) finish(1, 10, nil, 0) mail(274895)
    eq(GrindkeepPvPDB.learned[4713], "di", "zweimal dasselbe") eq(last().marks, 1)
    -- eine falsche Zuordnung von frueher berichtigt sich
    GrindkeepPvPDB.learned[4714] = "wsg"
    enter(4714) finish(0, 10, 274895, 3) leave()
    eq(GrindkeepPvPDB.learned[4714], "di", "berichtigt") eq(last().marks, 3)
end)

test("Nr. 4: Tod durch den Begleiter eines Spielers", function()
    local a = PvP.Daily("me", 1)[1]
    local function die(e) e.event = "SWING_DAMAGE" G.recap = { e } Stub.Fire("PLAYER_DEAD") pass(1) end
    die({ sourceGUID = "Pet-0-1-2-3-4-5" })
    die({ sourceGUID = "Pet-0-1-2-3-4-5", sourceFlags = 0x1148 })
    die({ sourceGUID = "Creature-0-1", sourceFlags = 0x2148 }) -- Totem
    eq(PvP.Daily("me", 1)[1].wd - a.wd, 3, "durch Spieler")
    die({ sourceGUID = "Creature-0-1", sourceFlags = 0xa48 }) -- Monster
    die({ sourceGUID = "Pet-0-1", sourceFlags = SECRET })
    local b = PvP.Daily("me", 1)[1]
    eq(b.wd - a.wd, 4, "Monster zaehlt nicht") eq(b.wu, a.wu)
    G.recap = nil
end)

test("Welt: Kills und Tode getrennt", function()
    local a = PvP.Daily("me", 1)[1]
    kill(2)
    G.recap = { { event = "SWING_DAMAGE", sourceGUID = "Player-2-B" } } Stub.Fire("PLAYER_DEAD") pass(1)
    G.recap = { { event = "SWING_DAMAGE", sourceGUID = "Creature-0-1" } } Stub.Fire("PLAYER_DEAD") pass(1)
    G.recap = { { event = "ENVIRONMENTAL_DAMAGE" } } Stub.Fire("PLAYER_DEAD") pass(1)
    G.recap = nil Stub.Fire("PLAYER_DEAD") pass(1)
    local b = PvP.Daily("me", 1)[1]
    eq(b.wk - a.wk, 2, "Kills") eq(b.wd - a.wd, 1, "durch Spieler") eq(b.wu - a.wu, 1, "unbekannt") eq(b.bd, a.bd, "Schlachtfeld")
    G.place = "party" Stub.Fire("PLAYER_ENTERING_WORLD", false, false) kill(1) Stub.Fire("PLAYER_DEAD") pass(1)
    eq(PvP.Daily("me", 1)[1].wk, b.wk, "Dungeon zaehlt nicht")
    G.place = "none" Stub.Fire("PLAYER_ENTERING_WORLD", false, false)
end)

test("Anmelden: alter Stand der Kills zaehlt nicht", function()
    PvP._Reset()
    local a = PvP.Daily("me", 1)[1].wk
    G.hk = G.hk + 50
    Stub.Fire("PLAYER_ENTERING_WORLD", true, false) pass(5)
    Stub.Fire("PLAYER_PVP_KILLS_CHANGED")
    eq(PvP.Daily("me", 1)[1].wk, a)
end)

test("Obergrenzen: eine Warnung je Schwelle", function()
    pass(3)
    local n = #Stub.printed
    G.honor = 23000 Stub.Fire("CURRENCY_DISPLAY_UPDATE", 1792) pass(2)
    eq(#Stub.printed, n + 1, "fast voll")
    G.honor = 23500 Stub.Fire("CURRENCY_DISPLAY_UPDATE", 1792) pass(2)
    eq(#Stub.printed, n + 1, "nicht noch einmal")
    G.honor = 25000 Stub.Fire("CURRENCY_DISPLAY_UPDATE", 1792) pass(2)
    eq(#Stub.printed, n + 2, "voll")
    G.marks[20559] = 28 Stub.Fire("BAG_UPDATE_DELAYED") pass(2)
    eq(#Stub.printed, n + 3, "Marken")
    DB.SetSetting("pvpCapWarn", false)
    G.marks[20559] = 30 Stub.Fire("BAG_UPDATE_DELAYED") pass(2)
    eq(#Stub.printed, n + 3, "abgeschaltet")
    DB.SetSetting("pvpCapWarn", true)
    eq(PvP.Marks()[1].cap, 40, "Grenze aus dem Tooltip") eq(PvP.Marks()[3].cap, 30, "Ersatzwert") eq(PvP.Marks()[3].capKnown, false)
end)

test("PvP-Rang: Waehrung 3473 ist der Rang selbst, nicht Punkte", function()
    local r = PvP.Rank()
    eq(r.level, 9) eq(r.maxLevel, 13) eq(r.earned, 10) eq(r.need, 1000)
    eq(PvP.RankState(r), 0) eq(PvP.RankState({ level = 12, maxLevel = 13 }), 0)
    eq(PvP.RankState({ level = 13, maxLevel = 13 }), 2) eq(PvP.RankState({}), 0)
end)

test("Auswertung: Quote, Gruppe, Serien, Tageszeit", function()
    GrindkeepPvPDB.chars["Player-9-X"] = { name = "Xaver", since = 0, matches = {}, days = {}, have = {}, goal = {} }
    local ms = GrindkeepPvPDB.chars["Player-9-X"].matches
    local d = date("*t", DB.Now())
    local function add(ago, hour, res, group, honor, mine)
        ms[#ms + 1] = { id = #ms + 1, map = 529, t = time({ year = d.year, month = d.month, day = d.day - ago, hour = hour }), res = res, group = group, honor = honor, mine = mine, dur = 600 }
    end
    add(3, 12, "win", 1, 300, 1200) add(3, 13, "win", 2, 500, 1200) add(2, 19, "loss", 1, 100, 1200) add(2, 20, "left", 1, 0, 600)
    add(1, 21, "win", nil, nil, 1200) add(1, 23, "win", 3, 400, 0) add(40, 12, "loss", 1, 10, 100)
    G.guid = "Player-9-X"
    local a = PvP.Analyze("me", "30")
    eq(a.total.n, 6) eq(a.total.win, 4) eq(a.total.left, 1)
    local rate, n = PvP.Rate(a.total) eq(rate, 0.8) eq(n, 5, "verlassen zaehlt nicht zur Quote")
    eq(PvP.HonorPerHour(a.total), 900 / 4200 * 3600, "Ehre pro Stunde nur mit bekannten Werten")
    eq(a.solo.n, 3) eq(a.group.n, 2, "unbekannte Gruppe fehlt")
    eq(a.streak.now, 2) eq(a.streak.bestWin, 2) eq(a.streak.bestLoss, 1)
    local w = PvP.Weekday(ms[1].t) eq(a.grid[w][1].win, 2, "bis 16 Uhr")
    eq(PvP.Analyze("me", "all").total.n, 7)
    eq(PvP.Slot(time({ year = 2026, month = 12, day = 23, hour = 1 })), 5, "nach Mitternacht = spaet")
    eq(PvP.Weekday(time({ year = 2026, month = 12, day = 24, hour = 1 })), 3, "gehoert zum Mittwoch")
    truthy(PvP.Analyze("all", "all").total.n > 7, "alle Charaktere")
    G.guid = nil
end)

test("Vorwoche: nur wenn schon aufgezeichnet wurde", function()
    eq(PvP.Week("me", 1).known, false) eq(PvP.Week("me", 0).known, true)
    G.guid = "Player-9-X"
    eq(PvP.Week("me", 1).known, true) eq(PvP.Week("me", 0).n, 6)
    G.guid = nil
end)

test("Sparziel", function()
    G.guid = "Player-9-X"
    local c = GrindkeepPvPDB.chars["Player-9-X"]
    eq(PvP.GoalState().reason, "none")
    G.honor, G.marks[20559] = 1000, 10
    PvP.SetGoal({ honor = "5.000", ab = "20", av = "", di = "abc", wsg = "0" })
    eq(c.goal.honor, 5000) eq(c.goal.ab, 20) eq(c.goal.av, nil) eq(c.goal.di, nil) eq(c.goal.wsg, nil)
    eq(PvP.GoalState().reason, "never", "kein Zuwachs")
    c.days[PvP.DayKeyAgo(1)] = { honor = 6000 }
    c.matches[2].marks = 3
    local g = PvP.GoalState()
    eq(g.rows[1].days, 20, "4000 bei 200 am Tag") eq(g.days, 100, "10 Marken bei 0,1 am Tag bestimmen die Dauer")
    c.since = DB.Now()
    eq(PvP.GoalState().reason, "few", "zu kurz aufgezeichnet")
    c.since = 0
    PvP.SetGoal({ honor = 30000 })
    eq(PvP.GoalState().rows[1].over, true, "ueber der Obergrenze")
    PvP.SetGoal({ honor = 500 })
    eq(PvP.GoalState().reason, "done")
    G.guid = nil
end)

test("Ansichten zeichnen, Eingabe des Ziels", function()
    UI.ShowTab("pvp")
    eq(UI.ActiveTab(), "pvp")
    for _, v in ipairs({ "overview", "bgs" }) do
        PUI._SetView(v)
        for _, s in ipairs({ "all", "me" }) do for _, p in ipairs({ "7", "30", "all" }) do PUI._SetScope(s) PUI._SetPeriod(p) end end
        for _, fn in ipairs({ PUI._Page.scroll:GetScript("OnMouseWheel"), PUI._Page.frame:GetScript("OnMouseWheel") }) do fn(PUI._Page.frame, -1) end
    end
    PUI._OpenGoal()
    local d = PUI._Dialog()
    d.edits.honor:SetText("12000")
    d.Save()
    eq(PvP.Goal().honor, 12000) eq(d:IsShown(), false)
    truthy(PUI._Page.need and PUI._Page.need > 100, "Seite gezeichnet")
end)

test("Nr. 10: Kampf schliesst Eingabefenster, Getipptes bleibt", function()
    local Kit = GrindkeepCharUI
    local fight = false
    _G.InCombatLockdown = function() return fight end
    local d = PUI._Dialog()
    local honor = d.edits.honor
    honor:ClearFocus()
    PUI._OpenGoal()
    eq(honor:HasFocus(), true, "ausserhalb des Kampfes wie bisher")
    honor:SetText("777")
    local copy = Kit.ShowCopy(PUI.Frame, "Text")
    Stub.Fire("PLAYER_REGEN_DISABLED") fight = true
    eq(d:IsShown(), false, "Sparziel zu") eq(copy:IsShown(), false, "Kopierfenster zu")
    eq(PvP.Goal().honor, 12000, "nichts ungefragt gespeichert")
    honor:ClearFocus() copy.edit:ClearFocus()
    PUI._OpenGoal() Kit.ShowCopy(PUI.Frame, "Text")
    eq(honor:HasFocus(), false, "im Kampf kein Fokus") eq(copy.edit:HasFocus(), false)
    eq(honor:GetText(), "777", "Getipptes wieder da")
    fight = false copy:Hide() d:Hide()
    PUI._OpenGoal() eq(honor:GetText(), "12000", "nach Abbrechen wieder das gespeicherte Ziel") d:Hide()
    _G.InCombatLockdown = nil
end)

test("Nichts geht an die Gilde oder in den Export", function()
    for _, m in ipairs(Stub.sentAddon) do eq(m.msg, "ALTREQ", "nur die uebliche Twink-Anfrage") end eq(#Stub.sentChat, 0, "Chat")
    for _, f in ipairs({ "Comm.lua", "Export.lua", "WebExport.lua" }) do
        local h = io.open(f) local s = h:read("*a") h:close()
        eq(s:find("PvPDB") or s:find("GrindkeepPvP") or s:find("BerufeDB") or s:find("GrindkeepBerufe"), nil, f)
    end
    for _, f in ipairs({ "PvP.lua", "PvPUI.lua", "Berufe.lua", "BerufeUI.lua", "CharUI.lua" }) do
        local h = io.open(f) local s = h:read("*a") h:close()
        for _, word in ipairs({ "SendAddonMessage", "SendChatMessage", "StaticPopup_", "StaticPopupDialogs", "hooksecurefunc", "SetAttribute", "UISpecialFrames" }) do
            eq(s:find(word, 1, true), nil, f .. " " .. word)
        end
    end
end)

test("Neue Dateien setzen nur eigene globale Namen", function()
    local OWN = { GrindkeepPvP = 1, GrindkeepPvPDB = 1, GrindkeepPvPUI = 1, GrindkeepBerufe = 1, GrindkeepBerufeDB = 1, GrindkeepBerufeUI = 1, GrindkeepCharUI = 1 }
    for _, f in ipairs({ "PvP.lua", "PvPUI.lua", "Berufe.lua", "BerufeUI.lua", "CharUI.lua", "LocalePvPBerufe.lua" }) do
        local p = io.popen("luac5.1 -l -p " .. f)
        for line in p:lines() do
            local name = line:match("SETGLOBAL.*; ([%w_]+)")
            if name and not OWN[name] then error(f .. " setzt " .. name) end
        end
        p:close()
        local h = io.open(f) local s = h:read("*a") h:close()
        for name in s:gmatch("_G%.([%w_]+)%s*=[^=]") do if not OWN[name] then error(f .. " setzt _G." .. name) end end
    end
end)

test("Ohne die PvP-Funktionen des Spiels laeuft alles weiter", function()
    for _, n in ipairs({ "C_PvP", "C_CurrencyInfo", "C_MajorFactions", "C_DeathRecap", "C_TooltipInfo", "GetPVPLifetimeStats", "GetBattlefieldArenaFaction",
        "IsInGroup", "GetNumGroupMembers", "UnitFactionGroup", "issecretvalue", "IsInInstance" }) do _G[n] = nil end
    local count = C_Item.GetItemCount
    C_Item.GetItemCount = nil
    PvP._Reset()
    for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "PVP_MATCH_ACTIVE", "PVP_MATCH_COMPLETE", "PLAYER_DEAD", "PLAYER_PVP_KILLS_CHANGED", "CURRENCY_DISPLAY_UPDATE", "BAG_UPDATE_DELAYED" }) do
        Stub.Fire(ev) pass(3)
    end
    PUI._SetView("overview") PUI._SetView("bgs")
    eq(PvP.Honor(), nil)
    _G.UnitGUID = nil
    PvP._Reset() Stub.Fire("PLAYER_ENTERING_WORLD", true, false) pass(5)
    PUI._SetView("overview") PUI._SetView("bgs")
    C_Item.GetItemCount = count
end)

io.stdout:write(("[pvp %s] %d bestanden, %d fehlgeschlagen\n"):format(profile, passed, failed))
os.exit(failed == 0 and 0 or 1)
