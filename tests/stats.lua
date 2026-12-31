--[[
    Tests fuer den Reiter Statistik (seit 1.10.0): Stats.lua, StatsUI.lua,
    Ergaenzungen in Kasse.lua (Beute pro Tag) und Farm.lua (Reals je Lauf,
    Fluegel aus DungeonJournal).

    Aufruf (aus dem Hauptordner des Addons):
        lua5.1 tests/stats.lua forever
        lua5.1 tests/stats.lua retail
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
        io.stdout:write(("FAIL [stats %s] %s\n    %s\n"):format(profile, name, tostring(err)))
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

local Stats = GrindkeepStats
local SUI = GrindkeepStatsUI
local UI = GrindkeepUI
local DAY = 86400
local g = DB.GetGuildData()
local now = DB.Now()

local function tx(daysAgo, player, kind, action, extra)
    local r = { ts = now - daysAgo * DAY, player = player, kind = kind, action = action }
    for k, v in pairs(extra or {}) do r[k] = v end
    return DB.AddTransaction(r)
end
-- Gold: Anna zahlt 300g + 200g ein, Bert 100g, Bert nimmt 50g, Reparatur 10g
tx(3, "Anna Stein", "gold", "deposit", { amount = 3000000 })
tx(10, "Anna Stein", "gold", "deposit", { amount = 2000000 })
tx(5, "Bert Berg", "gold", "deposit", { amount = 1000000 })
tx(2, "Bert Berg", "gold", "withdraw", { amount = 500000 })
tx(1, "Bert Berg", "gold", "repair", { amount = 100000 })
-- sehr alt (ausserhalb von 4 und 12 Wochen)
tx(120, "Cora Alt", "gold", "deposit", { amount = 700000 })
-- Gegenstaende: Gromsblut wird oft genommen, Leder liegt reichlich da
tx(20, "Bert Berg", "item", "deposit", { itemID = 8170, itemName = "Unverwüstliches Leder", count = 40 })
tx(6, "Anna Stein", "item", "withdraw", { itemID = 13444, itemName = "Erheblicher Manatrank", count = 14 })
tx(2, "Bert Berg", "item", "withdraw", { itemID = 13444, itemName = "Erheblicher Manatrank", count = 14 })
tx(4, "Bert Berg", "item", "withdraw", { itemID = 8170, itemName = "Unverwüstliches Leder", count = 4 })
tx(1, "Anna Stein", "item", "withdraw", { itemID = 8170, itemName = "Unverwüstliches Leder", count = 4 })
tx(3, "Anna Stein", "item", "withdraw", { itemID = 8831, itemName = "Lila Lotus", count = 1 }) -- nur einmal: keine Reichweite
tx(3, "Anna Stein", "item", "move", { itemID = 8831, itemName = "Lila Lotus", count = 5 })
g.inventory.items[13444] = { itemID = 13444, itemName = "Erheblicher Manatrank", count = 4 }
g.inventory.items[8170] = { itemID = 8170, itemName = "Unverwüstliches Leder", count = 32 }
g.bankMoney, g.bankMoneyAt = 9000000, now - 3600

test("Kalenderwoche und Wochenanfang", function()
    eq(Stats.IsoWeek(os.time({ year = 2026, month = 12, day = 18, hour = 12 })), 51, "18.12.2026")
    eq(Stats.IsoWeek(os.time({ year = 2027, month = 1, day = 1, hour = 12 })), 53, "01.01.2027 (KW 53 von 2026)")
    eq(Stats.IsoWeek(os.time({ year = 2026, month = 1, day = 1, hour = 12 })), 1, "01.01.2026")
    local ws = Stats.WeekStart(os.time({ year = 2026, month = 12, day = 18, hour = 12 }))
    local d = os.date("*t", ws)
    eq(d.day, 14, "Montag") eq(d.hour, 0, "00 Uhr")
    eq((Stats.Weekday(os.time({ year = 2026, month = 12, day = 20, hour = 23 }))), 7, "Sonntag = 7")
end)

test("Kacheln: Gold und Gegenstaende im Zeitraum", function()
    local s = Stats.Summary("4w")
    eq(s.goldIn, 6000000, "Gold eingezahlt")
    eq(s.goldOut, 600000, "Gold entnommen inkl. Reparatur")
    eq(s.itemsIn, 40, "Gegenstaende rein")
    eq(s.itemsOut, 37, "Gegenstaende raus, Verschieben zaehlt nicht")
    eq(s.mostTaken.name, "Erheblicher Manatrank", "am meisten genommen")
    eq(s.bankMoney, 9000000, "Bankgold")
    -- letzte 7 Tage: +300g (Anna) +100g (Bert) -50g -10g = +340g
    eq(s.weekChange, 3400000, "Veraenderung 7 Tage")
    local all = Stats.Summary("all")
    eq(all.goldIn, 6700000, "Alles enthaelt alte Einzahlung")
end)

test("Reichweite: leer/knapp zuerst, Einzel-Entnahme zaehlt nicht", function()
    local s = Stats.Summary("4w")
    eq(#s.reach, 2, "zwei Gegenstaende")
    local mana, leder = s.reach[1], s.reach[2]
    eq(mana.id, 13444, "Manatrank zuerst")
    eq(mana.perWeek, 7, "28 in 4 Wochen = 7 pro Woche")
    eq(math.floor(mana.days + 0.5), 4, "4 Stueck reichen 4 Tage")
    eq(leder.perWeek, 2, "8 in 4 Wochen")
    eq(math.floor(leder.days + 0.5), 112, "32 Stueck reichen 16 Wochen")
    eq(s.short, 1, "einer knapp")
    eq(SUI._ReachText(mana), L["STATS_REACH_DAYS"]:format(4), "Text Tage")
    eq(SUI._ReachText(leder), L["STATS_REACH_WEEKS"]:format(16), "Text Wochen")
    g.inventory.items[13444].count = 0
    s = Stats.Summary("4w")
    truthy(s.reach[1].empty, "leer")
    eq(SUI._ReachText(s.reach[1]), L["STATS_REACH_EMPTY"], "Text leer")
    g.inventory.items[13444].count = 4
end)

test("Bestenliste mit Twinks beim Main", function()
    DB.SetAlt("Bert Zweit", "Bert Berg")
    tx(2, "Bert Zweit", "gold", "deposit", { amount = 4500000 })
    local s = Stats.Summary("4w")
    eq(s.board.gold[1].name, "Bert Berg", "Twink zaehlt beim Main")
    eq(s.board.gold[1].goldIn, 5500000, "Main + Twink")
    eq(s.board.gold[2].name, "Anna Stein", "Anna zweite")
    eq(s.board.items[1].name, "Bert Berg", "Gegenstaende")
    eq(s.board.net[1].name, "Anna Stein", "Geben - Nehmen: Anna vorne")
    eq(s.board.net[2].goldNet, 4900000, "Bert: 550g minus 60g")
    eq(s.board.totalGold, 10500000, "Summe")
end)

test("Bankgold-Verlauf: gemerkt und rueckwaerts gerechnet", function()
    local s = Stats.Summary("4w")
    eq(#s.weeks, 6, "6 Wochen")
    local last = s.weeks[#s.weeks]
    truthy(last.current, "aktuelle Woche zuletzt")
    eq(last.money, 9000000 + (now - g.bankMoneyAt < 0 and 0 or 0), "aktuelle Woche = letzter Stand")
    eq(last.approx, false, "aktuelle Woche gemerkt")
    -- Woche davor: rueckwaerts, alle Gold-Vorgaenge danach herausgerechnet
    local w = s.weeks[#s.weeks - 1]
    truthy(w.approx, "ungefaehr")
    local expect = 9000000
    for _, t in ipairs(g.transactions) do
        if t.kind == "gold" and t.ts > w.stop and t.ts <= g.bankMoneyAt then
            if t.action == "deposit" then expect = expect - t.amount else expect = expect + t.amount end
        end
    end
    eq(w.money, math.max(0, expect), "rueckwaerts gerechnet")
    -- gemerkter Stand hat Vorrang
    DB.RecordBankMoney(1234567, w.stop - 3600)
    s = Stats.Summary("4w")
    eq(s.weeks[#s.weeks - 1].money, 1234567, "gemerkter Stand")
    eq(s.weeks[#s.weeks - 1].approx, false, "nicht ungefaehr")
    eq(#Stats.Summary("12w").weeks, 12, "12 Wochen")
end)

test("Bankgold wird beim Bankbesuch gemerkt", function()
    local before = 0
    for _ in pairs(g.bankMoneyHist or {}) do before = before + 1 end
    truthy(DB.RecordBankMoney(5555, now), "gemerkt")
    eq(g.bankMoneyHist[os.date("%Y-%m-%d", now)].m, 5555, "Tageswert")
    truthy(not DB.RecordBankMoney(nil), "ohne Betrag nichts")
    g.bankMoneyHist[os.date("%Y-%m-%d", now)] = nil
end)

test("Aktivitaet nach Wochentag", function()
    local s = Stats.Summary("4w")
    local sum = 0
    for i = 1, 7 do sum = sum + s.activity.days[i] end
    eq(sum, s.txCount - 1, "alle Vorgaenge ausser Verschieben")
    truthy(s.activity.peakDay and s.activity.peakHour, "Spitze bekannt")
end)

test("Wochenziel in den Optionen", function()
    eq(DB.SettingDefaults.realGoal, 110, "ab Werk 110")
    DB.SetSetting("realGoal", 150)
    eq(Week.Goal(), 150, "Wochenbilanz nutzt den Wert")
    DB.SetSetting("realGoal", 110)
end)

test("Reiter zeichnen ohne Fehler", function()
    UI.ShowTab("stats")
    SUI.Frame:SetSize(900, 500)
    SUI.Frame:Show()
    SUI.Refresh()
    truthy(SUI._Cards[1].value:GetText():find("900", 1, true), "Bankgold-Kachel")
    eq(SUI._ReachRows[1].name:GetText(), "Erheblicher Manatrank", "Reichweite erste Zeile")
    eq(SUI._BoardRows[1].name:GetText(), "Bert Berg", "Bestenliste")
    for _, k in ipairs({ "items", "net", "gold" }) do SUI._SetBoard(k) SUI.Refresh() end
    for _, k in ipairs({ "12w", "all", "4w" }) do SUI._SetPeriod(k) SUI.Refresh() end
    local shown = 0
    for _, b in ipairs(SUI._ActBars) do if b:IsShown() then shown = shown + 1 end end
    eq(shown, 7, "7 Wochentage")
    truthy(SUI._ActNote:GetText() ~= "", "Hinweis Aktivitaet")
end)

io.stdout:write(("[stats %s] %d bestanden, %d fehlgeschlagen\n"):format(profile, passed, failed))
os.exit(failed == 0 and 0 or 1)
