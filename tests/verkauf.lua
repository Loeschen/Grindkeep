--[[
    Tests fuer die Verteilung der Verkaeufe (seit 1.15.0): Verkauf.lua.

    Aufruf (aus dem Hauptordner des Addons):
        lua5.1 tests/verkauf.lua forever
        lua5.1 tests/verkauf.lua retail
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
local profile = arg[1] or "forever"

Stub.locale = profile == "forever" and "deDE" or "enUS"
Stub.Install(profile)
C_Timer.NewTicker = C_Timer.NewTicker or function() return { Cancel = function() end } end
_G.GetMoney = function() return 1000000 end
_G.GetRealZoneText = function() return "Winterquell" end

Stub.items[8169] = { name = "Unverwüstliches Leder", quality = 1, type = "Handwerkswaren", class = 7, subclass = 6 }
Stub.items[8838] = { name = "Sonnengras", quality = 1, type = "Handwerkswaren", class = 7, subclass = 9 }

-- Post wie im Spiel: 12 Rueckgaben, die Menge steht an elfter Stelle
Stub.mail = {}
_G.GetInboxNumItems = function() return #Stub.mail end
_G.GetInboxInvoiceInfo = function(i)
    local m = Stub.mail[i]
    if not m or not m.type then return nil end
    return m.type, m.item, "Kaeufer", m.bid, m.bid, m.deposit or 0, m.cut or 0, 0, 0, 0, m.count, false
end
_G.GetInboxHeaderInfo = function(i)
    local m = Stub.mail[i]
    if not m then return nil end
    return nil, nil, "Auktionshaus", m.subject or "Verkauft", m.money, 0, 29.5
end

Stub.LoadAddon(".")
Stub.Fire("ADDON_LOADED", "Grindkeep")
Stub.Fire("PLAYER_LOGIN")
Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
Stub.RunTimers()

local Farm, Kasse, Crates = GrindkeepFarm, GrindkeepKasse, GrindkeepCrates
local LEDER, GRAS = 8169, 8838

local passed, failed = 0, 0
local function test(name, fn)
    -- jeder Test beginnt mit leeren Daten
    _G.GrindkeepKasseDB = { crateItems = { [LEDER] = { name = Stub.items[LEDER].name }, [GRAS] = { name = Stub.items[GRAS].name } } }
    Stub.mail = {}
    Stub.Advance(60)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1 else
        failed = failed + 1
        io.stdout:write(("FAIL [verkauf %s] %s\n    %s\n"):format(profile, name, tostring(err)))
    end
end
local function eq(a, e, what)
    if a ~= e then error(("%s: erwartet %s, bekommen %s"):format(what or "Wert", tostring(e), tostring(a)), 2) end
end

local T = time()
local function crate(ago, items, c)
    c = c or Kasse._CharData()
    c.crates = c.crates or { list = {} }
    local rec = { t = T - ago, n = 1, items = items, gold = 0 }
    table.insert(c.crates.list, rec)
    table.sort(c.crates.list, function(a, b) return a.t < b.t end)
    return rec
end
local function run(ago, id, n, c)
    c = c or Kasse._CharData()
    c.farm = c.farm or { runs = {} }
    local r = { start = T - ago, ende = T - ago + 60, active = 60, gold = 0, items = { [id] = { n = n, name = Stub.items[id].name } } }
    table.insert(c.farm.runs, r)
    table.sort(c.farm.runs, function(a, b) return a.start > b.start end)
    return r
end
local function sold(s, id) return s.sold and s.sold[id] and s.sold[id].n or 0 end
local function got(s, id) return s.sold and s.sold[id] and s.sold[id].money or 0 end
-- Verkaufsbrief: Preis, 5 % Gebuehr und die Einstellgebuehr obendrauf
local function sale(id, count, price, deposit)
    local cut = math.floor(price * 0.05 + 0.5)
    table.insert(Stub.mail, { type = "seller", item = Stub.items[id].name, count = count, bid = price, cut = cut,
        deposit = deposit or 0, money = price - cut + (deposit or 0) })
    return #Stub.mail
end

test("Einstellgebuehr: 12.598 verkauft, 12.420 in der Post, 11.968 Erloes", function()
    local r = run(100, LEDER, 5)
    local i = sale(LEDER, 5, 12598, 452)
    eq(Stub.mail[i].money, 12420, "Beispiel stimmt")
    Farm._MailTaken(i)
    eq(sold(r, LEDER), 5, "Menge")
    eq(got(r, LEDER), 11968, "Erloes")
    eq(r.sold[LEDER].fee, 452, "abgezogene Gebuehr")
end)

test("Betrag ohne Einstellgebuehr wird nicht noch einmal gekuerzt", function()
    local r = run(100, LEDER, 5)
    Stub.mail[1] = { type = "seller", item = Stub.items[LEDER].name, count = 5, bid = 1000, cut = 50, deposit = 30, money = 950 }
    Farm._MailTaken(1)
    eq(got(r, LEDER), 950, "Erloes")
    eq(GrindkeepVerkauf.SoldOf(r, LEDER), 5, "Menge")
end)

test("Menge kommt aus der Rechnung, nicht aus dem Preis geschaetzt", function()
    local r = run(100, LEDER, 50)
    Farm._MailTaken(sale(LEDER, 20, 1000))
    eq(sold(r, LEDER), 20, "Stapel mit 20")
end)

test("Kisten und Farmrunden gemeinsam, das Aelteste zuerst", function()
    local r1 = run(400, LEDER, 2)
    local c1 = crate(300, { [LEDER] = 3 })
    local r2 = run(200, LEDER, 4)
    local c2 = crate(100, { [LEDER] = 5, [GRAS] = 1 })
    Farm._MailTaken(sale(LEDER, 10, 10000))
    eq(sold(r1, LEDER), 2, "Runde 1") eq(sold(c1, LEDER), 3, "Kiste 1")
    eq(sold(r2, LEDER), 4, "Runde 2") eq(sold(c2, LEDER), 1, "Kiste 2, Teilverkauf")
    eq(sold(c2, GRAS), 0, "anderer Gegenstand")
    eq(got(r1, LEDER) + got(c1, LEDER) + got(r2, LEDER) + got(c2, LEDER), 9500, "Geld genau einmal")
end)

test("Jedes Stueck nur einmal: ist alles verkauft, zaehlt nichts mehr", function()
    local c = crate(100, { [LEDER] = 3 })
    Farm._MailTaken(sale(LEDER, 2, 2000))
    Farm._MailTaken(sale(LEDER, 2, 2000))
    eq(sold(c, LEDER), 3, "Menge") eq(got(c, LEDER), 1900 + 950, "Geld nur fuer eigene Stuecke")
    Farm._MailTaken(sale(LEDER, 7, 9999))
    eq(sold(c, LEDER), 3, "nicht mehr") eq(got(c, LEDER), 2850, "kein Geld dazu")
end)

test("Krumme Betraege: kein Kupfer verloren", function()
    local a, b, c = crate(300, { [LEDER] = 1 }), run(200, LEDER, 1), crate(100, { [LEDER] = 1 })
    Stub.mail[1] = { type = "seller", item = Stub.items[LEDER].name, count = 3, bid = 100, cut = 0, deposit = 5, money = 105 }
    Farm._MailTaken(1)
    eq(got(a, LEDER) + got(b, LEDER) + got(c, LEDER), 100, "Summe")
    eq((a.sold[LEDER].fee or 0) + (b.sold[LEDER].fee or 0) + (c.sold[LEDER].fee or 0), 5, "Gebuehr")
end)

test("Zwei gleiche Verkaeufe sind zwei, derselbe Brief zaehlt einmal", function()
    local c = crate(100, { [LEDER] = 10 })
    sale(LEDER, 5, 1000)
    sale(LEDER, 5, 1000)
    Farm._MailTaken(2) Farm._MailTaken(2)
    eq(sold(c, LEDER), 5, "doppelter Klick")
    table.remove(Stub.mail, 2)
    Farm._MailTaken(1)
    eq(sold(c, LEDER), 10, "zweiter Brief")
end)

test("Abgelaufen, zurueckgeschickt, gekauft und noch unterwegs zaehlen nicht", function()
    local c = crate(100, { [LEDER] = 10 })
    Stub.mail = {
        { subject = "Auktion abgelaufen", money = 0 },
        { subject = "Zurueckgeschickt", money = 5000 },
        { type = "buyer", item = Stub.items[LEDER].name, count = 5, bid = 500, money = 500 },
        { type = "seller_temp_invoice", item = Stub.items[LEDER].name, count = 5, bid = 500, money = 500 },
    }
    for i = 1, 4 do Farm._MailTaken(i) end
    eq(c.sold, nil, "nichts verkauft")
    Farm._MailTaken(sale(LEDER, 10, 1000))
    eq(sold(c, LEDER), 10, "alle Stuecke noch da")
end)

test("Mehrere Charaktere: erst die eigenen Funde, dann die anderen, fremder Realm nie", function()
    local realm = GetNormalizedRealmName()
    local mine = crate(100, { [LEDER] = 2 })
    local twink = { name = "Lager", days = {}, cur = {} }
    local far = { name = "Fern", days = {}, cur = {} }
    GrindkeepKasseDB.chars["Lager-" .. realm] = twink
    GrindkeepKasseDB.chars["Fern-Woanders"] = far
    local t1, t2, f1 = crate(900, { [LEDER] = 3 }, twink), run(800, LEDER, 3, twink), crate(999, { [LEDER] = 9 }, far)
    Farm._MailTaken(sale(LEDER, 6, 6000))
    eq(sold(mine, LEDER), 2, "eigene zuerst")
    eq(sold(t1, LEDER), 3, "Twink, aelteste") eq(sold(t2, LEDER), 1, "Twink, Rest")
    eq(sold(f1, LEDER), 0, "fremder Realm")
end)

test("Alte Verkaeufe bleiben und sind als alt erkennbar", function()
    local r = run(100, LEDER, 10)
    r.sold = { [LEDER] = { n = 4, money = 4200 } }
    Farm._MailTaken(sale(LEDER, 2, 2000, 80))
    eq(sold(r, LEDER), 6, "Menge") eq(got(r, LEDER), 4200 + 1900, "Geld")
    local _, _, raw = GrindkeepVerkauf.SoldOf(r, LEDER)
    eq(raw, 4200, "Teil von frueher")
end)

test("Zusammengefasste Kisten behalten ihre Verkaeufe und sind die aeltesten", function()
    local keep = Crates.KEEP
    Crates.KEEP = 1
    local first = crate(500, { [LEDER] = 5 })
    Farm._MailTaken(sale(LEDER, 2, 2000))
    eq(sold(first, LEDER), 2, "vorher")
    -- eine neue Kiste oeffnen, dabei wird die alte zusammengefasst
    local ID = Crates.ITEM_IDS[1]
    Stub.items[ID] = { name = "Kiste", quality = 1, type = "Kiste", class = 0, subclass = 0 }
    local have = 1
    local old = C_Item.GetItemCount
    C_Item.GetItemCount = function(id) return id == ID and have or 0 end
    Crates._Reset()
    Crates.CheckBags()
    Crates.OnUse(ID, true)
    have = 0
    Crates.CheckBags()
    C_Item.GetItemCount, Crates.KEEP = old, keep
    local store = Kasse._CharData().crates
    eq(#store.list, 1, "zusammengefasst")
    eq(sold(store.old, LEDER), 2, "Verkauf mitgenommen") eq(got(store.old, LEDER), 1900, "Geld mitgenommen")
    local r = run(400, LEDER, 5)
    Farm._MailTaken(sale(LEDER, 4, 4000))
    eq(sold(store.old, LEDER), 5, "Rest der alten Kisten zuerst") eq(sold(r, LEDER), 1, "dann die Runde")
end)

io.stdout:write(("[verkauf %s] %d bestanden, %d fehlgeschlagen\n"):format(profile, passed, failed))
os.exit(failed == 0 and 0 or 1)
