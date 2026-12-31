--[[
    Tests fuer Farmrunden (seit 1.7.0): Farm.lua und FarmUI.lua.

    Aufruf (aus dem Hauptordner des Addons):
        lua5.1 tests/farm.lua forever
        lua5.1 tests/farm.lua retail
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
local profile = arg[1] or "forever"

Stub.locale = profile == "forever" and "deDE" or "enUS"
Stub.Install(profile)
C_Timer.NewTicker = C_Timer.NewTicker or function() return { Cancel = function() end } end

Stub.money = 1000000
_G.GetMoney = function() return Stub.money end
_G.GetRealZoneText = function() return Stub.zone or "Winterquell" end

-- Gegenstaende mit Haendlerpreis (11. Rueckgabewert wie im Spiel)
Stub.items[4304] = { name = "Dickes Leder", quality = 1, type = "Handwerkswaren", class = 7, subclass = 6, sell = 150 }
Stub.items[8838] = { name = "Sonnengras", quality = 1, type = "Handwerkswaren", class = 7, subclass = 9, sell = 75 }
Stub.items[8169] = { name = "Unverwüstliches Leder", quality = 1, type = "Handwerkswaren", class = 7, subclass = 6, sell = 0 }
Stub.items[9999] = { name = "Grauer Kram", quality = 0, type = "Plunder", class = 15, subclass = 0, sell = 37 }
C_Item.GetItemInfo = function(q)
    local id = tonumber(q) or tonumber(tostring(q):match("item:(%d+)"))
    local it = id and Stub.items[id]
    if not it then return nil end
    return it.name, Stub.Link(id), it.quality, 1, 1, it.type, "Unterart", 20, "", 134400, it.sell or 0
end

-- Auctionator wie im Spiel (Schnittstelle Version 1)
Stub.ahPrices = { [8169] = 1544, [8838] = 2899 }
Stub.ahCalls = {}
_G.Auctionator = { API = { v1 = {
    GetAuctionPriceByItemID = function(caller, id)
        table.insert(Stub.ahCalls, caller)
        return Stub.ahPrices[id]
    end,
    GetAuctionAgeByItemID = function(_, id) return Stub.ahPrices[id] and 0 or nil end,
} } }

-- Post mit Rechnungen
Stub.mail = {}
_G.GetInboxInvoiceInfo = function(i)
    local m = Stub.mail[i]
    if not m then return nil end
    return m.type, m.item, "Kaeufer", m.money, m.money, 0, 0, 0, 0, 0, m.count
end
_G.GetInboxHeaderInfo = function(i)
    local m = Stub.mail[i]
    if not m then return nil end
    return nil, nil, "Auktionshaus", "Verkauft", m.money, 0, 30, false, false, false, false, false, false
end

Stub.LoadAddon(".")
Stub.Fire("ADDON_LOADED", "Grindkeep")
Stub.Fire("PLAYER_LOGIN")
Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
Stub.RunTimers()

local Farm = GrindkeepFarm
local FUI = GrindkeepFarmUI
local KUI = GrindkeepKasseUI
local DB = GrindkeepDatabase

local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1 else
        failed = failed + 1
        io.stdout:write(("FAIL [farm %s] %s\n    %s\n"):format(profile, name, tostring(err)))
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
-- Zeit laufen lassen: Spieluhr und Sekundentakt
local function wait(sec)
    for _ = 1, sec do
        Stub.now = Stub.now + 1
        Stub.Tick(1)
    end
end

test("Ohne Runde zaehlt nichts", function()
    loot(8169, 5)
    eq(Farm.Current(), nil, "keine Runde")
end)

test("Runde starten", function()
    truthy(Farm.Start(), "gestartet")
    eq(Farm.Start(), false, "kein zweiter Start")
    eq(Farm.Current().zone, "Winterquell", "Gebiet")
end)

test("Beute aus dem Chat, auch mehrere", function()
    loot(8169, 5)
    loot(8169, 3)
    loot(8838)
    local cur = Farm.Current()
    eq(cur.items[8169].n, 8, "Leder")
    eq(cur.items[8838].n, 1, "Sonnengras")
    eq(cur.items[8169].name, "Unverwüstliches Leder", "Name")
end)

test("Beute anderer Spieler zaehlt nicht", function()
    Stub.Fire("CHAT_MSG_LOOT", LOOT_ITEM_MULTIPLE:format("Jemand", Stub.Link(4304), 4))
    eq(Farm.Current().items[4304], nil, "fremde Beute")
end)

test("Gold aus Beute zaehlt, Haendlergold nicht", function()
    Stub.Fire("LOOT_OPENED")
    Stub.money = Stub.money + 1979
    Stub.Fire("PLAYER_MONEY")
    Stub.Fire("LOOT_CLOSED")
    Stub.Advance(10)
    Stub.Fire("MERCHANT_SHOW")
    Stub.money = Stub.money + 5000
    Stub.Fire("PLAYER_MONEY")
    Stub.Fire("MERCHANT_CLOSED")
    Stub.Advance(10)
    eq(Farm.Current().gold, 1979, "Beutegold")
end)

test("Aktive Zeit: 5 Minuten ohne Sammeln, dann steht die Uhr", function()
    local cur = Farm.Current()
    cur.active = 0
    cur.lastActivity = Stub.now
    wait(120)
    eq(math.floor(cur.active), 120, "zwei Minuten")
    wait(600)
    eq(math.floor(cur.active), 300, "nur bis zur Leerlaufgrenze")
    truthy(Farm.IsIdle(), "Leerlauf erkannt")
    loot(4304, 2)
    truthy(not Farm.IsIdle(), "wieder aktiv")
    wait(60)
    eq(math.floor(cur.active), 360, "laeuft weiter")
end)

test("Pause: Uhr steht, Beute zaehlt nicht", function()
    local cur = Farm.Current()
    local before = cur.active
    Farm.TogglePause()
    truthy(Farm.IsPaused(), "pausiert")
    wait(100)
    loot(8169, 10)
    eq(cur.active, before, "Zeit")
    eq(cur.items[8169].n, 8, "nichts dazu")
    Farm.TogglePause()
    wait(40)
    eq(math.floor(cur.active), math.floor(before) + 40, "nach der Pause")
end)

test("Wert: Auctionator minus 5 %, sonst Haendlerpreis", function()
    local ev = Farm.Evaluate(Farm.Current())
    local byId = {}
    for _, e in ipairs(ev.items) do byId[e.id] = e end
    eq(byId[8169].unit, math.floor(1544 * 0.95 + 0.5), "Leder nach Gebuehr")
    eq(byId[8169].source, "ah", "Quelle Auktionshaus")
    eq(byId[4304].unit, 150, "Dickes Leder Haendlerpreis")
    eq(byId[4304].source, "vendor", "Quelle Haendler")
    local expect = 8 * byId[8169].unit + 1 * byId[8838].unit + 2 * 150 + 1979
    eq(ev.value, expect, "Gesamtwert")
    truthy(ev.perHour and ev.perHour > 0, "Gold pro Stunde")
    eq(Stub.ahCalls[1], "Grindkeep", "Auctionator mit eigenem Namen gefragt")
end)

test("Beenden: Preise werden festgehalten", function()
    local run = Farm.Stop()
    truthy(run, "beendet")
    eq(Farm.Current(), nil, "keine laufende Runde")
    eq(Farm.Runs()[1], run, "oben in der Liste")
    local value = run.value
    Stub.ahPrices[8169] = 9999
    eq(Farm.Evaluate(run).value, value, "alter Preis bleibt")
    Stub.ahPrices[8169] = 1544
end)

test("Verkauf per Post wird der Runde zugeordnet, doppelt zaehlt nicht", function()
    Stub.mail[1] = { type = "seller", item = "Unverwüstliches Leder", count = 5, money = 7334 }
    Farm._MailTaken(1)
    Farm._MailTaken(1)
    local run = Farm.Runs()[1]
    eq(run.sold[8169].n, 5, "Menge")
    eq(run.sold[8169].money, 7334, "Erloes")
    Stub.Advance(5)
    Stub.mail[2] = { type = "buyer", item = "Unverwüstliches Leder", count = 2, money = 0 }
    Farm._MailTaken(2)
    eq(run.sold[8169].n, 5, "Kaufrechnung zaehlt nicht")
end)

test("Verkauf ueber zwei Runden, aelteste zuerst; Menge unbekannt wird geschaetzt", function()
    Farm.Start()
    loot(8169, 4)
    Farm.Stop()
    local newer, older = Farm.Runs()[1], Farm.Runs()[2]
    Stub.mail[3] = { type = "seller", item = "Unverwüstliches Leder", count = 6, money = 8800 }
    Farm._MailTaken(3)
    eq(older.sold[8169].n, 8, "alte Runde voll")
    eq(newer.sold[8169].n, 3, "Rest in der neuen")
    local unit = math.floor(1544 * 0.95 + 0.5)
    Stub.mail[4] = { type = "seller", item = "Sonnengras", count = nil, money = 2754 }
    Farm._MailTaken(4)
    eq(older.sold[8838].n, 1, "Menge geschaetzt")
    truthy(unit > 0, "Stueckwert")
end)

test("Ohne Auctionator: Haendlerpreise, kein Fehler", function()
    local saved = _G.Auctionator
    _G.Auctionator = nil
    truthy(not Farm.HasAuctionator(), "erkannt")
    local unit, source = Farm.UnitValue(8169)
    eq(unit, 0, "kein Preis")
    eq(source, nil, "keine Quelle")
    eq(Farm.UnitValue(9999), 37, "grauer Kram")
    _G.Auctionator = saved
end)

test("Ansicht Farmen und kleine Leiste", function()
    KUI.ShowFarm()
    eq(KUI.Mode(), "farm", "Ansicht")
    truthy(GrindkeepKasseFrame:IsShown(), "Seite offen")
    FUI.Refresh()
    truthy(FUI._Cards[2].value:GetText() ~= "", "Wert-Kachel")
    truthy(FUI._RunRows[1]:IsShown(), "fruehere Runde sichtbar")
    truthy(not FUI._Mini:IsShown(), "keine Leiste ohne Runde")
    Farm.Start()
    loot(8838, 3)
    FUI.UpdateMini()
    truthy(FUI._Mini:IsShown(), "Leiste waehrend der Runde")
    truthy(FUI._MiniText:GetText():find("3"), "Anzahl in der Leiste")
    FUI._Select(1)
    FUI.Refresh()
    FUI._Select(nil)
    Farm.Stop()
    FUI.UpdateMini()
    truthy(not FUI._Mini:IsShown(), "Leiste weg nach dem Ende")
    DB.SetSetting("farmBarShown", false)
    Farm.Start()
    FUI.UpdateMini()
    truthy(not FUI._Mini:IsShown(), "abgeschaltet")
    Farm.Stop()
    DB.SetSetting("farmBarShown", true)
    KUI._SetRange("today")
    DB.SetSetting("kasseMode", "gold")
end)

test("Befehle /gkeep farm", function()
    SlashCmdList.GRINDKEEP("farm start")
    truthy(Farm.IsRunning(), "start")
    SlashCmdList.GRINDKEEP("farm pause")
    truthy(Farm.IsPaused(), "pause")
    SlashCmdList.GRINDKEEP("farm pause")
    truthy(not Farm.IsPaused(), "weiter")
    SlashCmdList.GRINDKEEP("farm ende")
    truthy(not Farm.IsRunning(), "ende")
    SlashCmdList.GRINDKEEP("farm ende")
    SlashCmdList.GRINDKEEP("farm")
    eq(KUI.Mode(), "farm", "Ansicht geoeffnet")
end)

test("Hoechstens KEEP_RUNS Runden (seit 1.13.0 500)", function()
    eq(Farm.KEEP_RUNS, 500, "Grenze")
    Farm.KEEP_RUNS = 50
    for _ = 1, 55 do Farm.Start() loot(4304) Farm.Stop() end
    eq(#Farm.Runs(), 50, "Anzahl")
    local before = #Farm.Runs()
    Farm.Start()
    local _, dropped = Farm.Stop()
    truthy(dropped, "leere Runde verworfen")
    eq(#Farm.Runs(), before, "nicht gespeichert")
    Farm.KEEP_RUNS = 500
end)

test("Direkt in die Tasche: zaehlt, aber nicht beim Haendler", function()
    _G.LOOT_ITEM_PUSHED_SELF = _G.LOOT_ITEM_PUSHED_SELF or "Ihr erhaltet einen Gegenstand: %s"
    _G.LOOT_ITEM_PUSHED_SELF_MULTIPLE = _G.LOOT_ITEM_PUSHED_SELF_MULTIPLE or "Ihr erhaltet Gegenstände: %sx%d"
    Farm._ResetPatterns()
    local function push(n) Stub.Fire("CHAT_MSG_LOOT", LOOT_ITEM_PUSHED_SELF_MULTIPLE:format(Stub.Link(4304), n)) end
    local function total() local d = GrindkeepKasse._CharData().days[GrindkeepKasse.DayKey()] return d and d.items and d.items[4304] and d.items[4304].n or 0 end
    Stub.Advance(10)
    Farm.Start()
    local before = total()
    push(4)
    eq(total() - before, 4, "gezaehlt")
    eq(Farm.Current().items[4304].n, 4, "auch in der Runde")
    Stub.Fire("MERCHANT_SHOW") push(20) Stub.Fire("MERCHANT_CLOSED") push(5)
    eq(total() - before, 4, "Einkauf nicht")
    Stub.Advance(10)
    push(2)
    eq(total() - before, 6, "danach wieder")
    Farm.Stop()
end)

test("Gold alter Laeufe aus DungeonJournal nachtragen, hoechstens was unter Sonstiges steht", function()
    local c = GrindkeepKasse._CharData()
    local key = GrindkeepKasse.DayKey()
    local savedRuns, savedDay, savedNS = c.farm.runs, c.days[key], _G.ForeverDungeonJournal_NS
    c.days[key] = { inn = { other = 5000, loot = 1000 }, out = {}, cur = {} }
    c.farm.runs = {
        { dj = 3, start = time(), ende = time(), active = 60, gold = 100, value = 100, items = {} },
        { dj = 2, start = time(), ende = time(), active = 60, gold = 900, value = 1900, items = {} },
        { start = time(), active = 60, gold = 7, value = 7, items = {} },
    }
    c.farm.goldFix = nil
    _G.ForeverDungeonJournal_NS = { RunLog = { Current = function() end, IsInside = function() return false end,
        Runs = function() return { { id = 2, money = 2900 }, { id = 3, money = 90000 }, { id = 9, money = 5 } } end } }
    eq(Farm.BackfillGold(), 5000, "verschoben")
    eq(c.farm.runs[2].gold, 2900, "Lauf 2 vollstaendig") eq(c.farm.runs[2].value, 3900, "Wert dazu")
    eq(c.farm.runs[1].gold, 3100, "Lauf 3 nur der Rest")
    eq(c.farm.runs[3].gold, 7, "eigene Runde unveraendert")
    eq(c.days[key].inn.other, nil, "Sonstiges leer") eq(c.days[key].inn.loot, 6000, "Beute")
    eq(Farm.BackfillGold(), 0, "nur einmal") eq(c.farm.runs[2].gold, 2900, "nicht doppelt")
    c.farm.runs, c.days[key], _G.ForeverDungeonJournal_NS = savedRuns, savedDay, savedNS
end)

test("Mausrad blaettert durch fruehere Runden", function()
    eq(#Farm.Runs() > 12, true, "genug Runden")
    KUI.ShowFarm()
    local UI = GrindkeepFarmUI
    UI.Refresh()
    eq(UI._RunRows[1].runIndex, 1, "oben")
    local panel = UI._RunRows[1]:GetParent()
    panel._scripts.OnMouseWheel(panel, -1)
    eq(UI._RunRows[1].runIndex, 4, "drei weiter")
    for _ = 1, 40 do panel._scripts.OnMouseWheel(panel, -1) end
    truthy(UI._RunRows[1].runIndex <= #Farm.Runs(), "nicht ueber das Ende")
    for _ = 1, 40 do panel._scripts.OnMouseWheel(panel, 1) end
    eq(UI._RunRows[1].runIndex, 1, "zurueck")
end)

test("Farmdaten bleiben privat", function()
    for _, file in ipairs({ "WebExport.lua", "Export.lua", "Comm.lua" }) do
        local f = assert(io.open(file))
        local src = f:read("*a")
        f:close()
        truthy(not src:find("GrindkeepFarm", 1, true), file)
    end
end)

io.stdout:write(("[farm %s] %d bestanden, %d fehlgeschlagen\n"):format(profile, passed, failed))
os.exit(failed == 0 and 0 or 1)
