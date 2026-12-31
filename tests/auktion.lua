--[[
    Tests fuer die Verbindung mit Auctionator (seit 1.15.0): Auktion.lua,
    Erloes.lua, ErloesUI.lua, Markt.lua, MarktUI.lua.

    Aufruf (aus dem Hauptordner des Addons):
        lua5.1 tests/auktion.lua forever
        lua5.1 tests/auktion.lua retail
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
local AU = require("auctionator")
local profile = arg[1] or "forever"
local de = profile == "forever"
Stub.locale = de and "deDE" or "enUS"
Stub.Install(profile)
require("layout").Install(Stub) -- mit echten Breiten, sonst kuerzt sich alles weg
Stub.now = os.time({ year = 2026, month = 12, day = 23, hour = 20, min = 0 })
C_Timer.NewTicker = C_Timer.NewTicker or function() return { Cancel = function() end } end
_G.GetMoney = function() return 1000000 end
_G.GetRealZoneText = function() return "Winterquell" end
_G.UnitGUID = function() return "Player-1-A" end
local combat = false
_G.InCombatLockdown = function() return combat end
local printed = {}
_G.print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end

local LEDER, GRAS, BARREN, SCHWERT, RING, QUEST, PHIOLE, TRANK, STAUB, ESSENZ = 8169, 8838, 12360, 7001, 7002, 7003, 7004, 7005, 7101, 7102
local function I(id, name, class, sell, q) Stub.items[id] = { name = name, quality = q or 1, type = "x", class = class, subclass = 0, sell = sell or 0 } end
I(LEDER, "Unverwüstliches Leder", 7, 200) I(GRAS, "Sonnengras", 7, 100) I(BARREN, "Arkanitbarren", 7, 500, 2)
I(SCHWERT, "Grünes Schwert", 2, 3000, 2) I(RING, "Blauer Ring", 4, 4000, 3) I(QUEST, "Questkram", 12, 0)
I(PHIOLE, "Phiole", 7, 40) I(TRANK, "Trank", 0, 50) I(STAUB, "Traumstaub", 7) I(ESSENZ, "Essenz", 7)
C_Item.GetItemInfo = function(q)
    local id = tonumber(q) or tonumber(tostring(q):match("item:(%d+)"))
    local it = Stub.items[id or 0]
    if it then return it.name, Stub.Link(id), it.quality, 60, 55, it.type, "", 20, "", 134400, it.sell, it.class end
end
C_Item.GetDetailedItemLevelInfo = function() return 60 end

AU.Install()
Stub.LoadAddon(".")
Stub.Fire("ADDON_LOADED", "Grindkeep")
Stub.Fire("PLAYER_LOGIN")
Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
Stub.Advance(12, 0.5)
Stub.RunTimers()

local Farm, Kasse, Crates, DB, KUI = GrindkeepFarm, GrindkeepKasse, GrindkeepCrates, GrindkeepDatabase, GrindkeepKasseUI
local Auktion, Erloes, Markt, L = GrindkeepAuktion, GrindkeepErloes, GrindkeepMarkt, GrindkeepLocale
local CRATE = Crates.ITEM_IDS[1]
I(CRATE, "Beschädigte Vorratskiste", 0)
local have = 0
C_Item.GetItemCount = function(id) return id == CRATE and have or 0 end

local passed, failed = 0, 0
local function test(name, fn)
    _G.GrindkeepKasseDB = { crateItems = {} }
    GrindkeepBerufeDB.recipes, GrindkeepBerufeDB.chars, GrindkeepBerufeDB.plans = {}, {}, {}
    GrindkeepDB.settings.auctionList, GrindkeepDB.settings.auctionDrafts = nil, nil
    Stub.bags, printed, combat = {}, {}, false
    AU.Install()
    AU.disenchant = {}
    local ok, err = pcall(function()
        Crates._Reset()
        GrindkeepBerufe._ClearPrices()
        if Auktion then Auktion._Reset() end
        fn()
    end)
    if ok then passed = passed + 1 else
        failed = failed + 1
        io.stdout:write(("FAIL [auktion %s] %s\n    %s\n"):format(profile, name, tostring(err)))
    end
end
local function eq(a, e, what)
    if a ~= e then error(("%s: erwartet %s, bekommen %s"):format(what or "Wert", tostring(e), tostring(a)), 2) end
end
local function near(a, e, what)
    if type(a) ~= "number" or math.abs(a - e) > 0.5 then error(("%s: erwartet etwa %s, bekommen %s"):format(what or "Wert", tostring(e), tostring(a)), 2) end
end
local function truthy(v, what) if not v then error((what or "Bedingung") .. " nicht erfuellt", 2) end end
local function me() return Kasse._CharData() end

-- eine Kiste wirklich oeffnen, wie im Spiel
local function open(items)
    have = 1
    Crates._Reset()
    Crates.CheckBags()
    Crates.OnUse(CRATE, true)
    for id, n in pairs(items) do
        Crates.OnLoot((n > 1 and LOOT_ITEM_SELF_MULTIPLE:gsub("%%d", tostring(n)) or LOOT_ITEM_SELF):gsub("%%s", (Stub.Link(id):gsub("%%", "%%%%")), 1))
    end
    have = 0
    Crates.CheckBags()
    local list = me().crates.list
    return list[#list]
end
local function crate(ago, items, c, kind)
    c = c or me()
    c.crates = c.crates or { list = {} }
    local rec = { t = time() - ago, n = 1, items = items, gold = 0, c = kind }
    table.insert(c.crates.list, rec)
    return rec
end
local function round(id, n)
    Farm.Start()
    Farm.AddItem(id, n, Stub.items[id].name)
    return Farm.Stop()
end
local function sell(id, n, money) Farm.RecordSale(Stub.items[id].name, n, money) end
-- mehrere eigene Einstellungen: ratio = eigener Preis im Verhaeltnis zum Markt
local function habit(ratio, n, ago)
    for i = 1, n or 6 do
        local id = 50000 + i
        AU.Scan(id, 1000, ago or 2)
        AU.Post(id, math.floor(1000 * ratio + 0.5), ago or 2)
    end
    Auktion._Reset()
end
local function texts(strip)
    local out = {}
    for i, c in ipairs(strip.cols) do out[i] = c.label:GetText() .. "=" .. c.value:GetText() end
    return out
end
local function copy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do out[k] = copy(v) end
    return out
end
local function same(a, b, path)
    if type(a) ~= type(b) then return path end
    if type(a) ~= "table" then return a ~= b and path or nil end
    for k, v in pairs(a) do local d = same(v, b[k], path .. "." .. tostring(k)) if d then return d end end
    for k in pairs(b) do if a[k] == nil then return path .. "." .. tostring(k) end end
end

-- ============================================================
-- Preise merken
-- ============================================================
test("Kiste merkt sich den Marktpreis vom Tag des Oeffnens", function()
    AU.Scan(LEDER, 1000)
    local rec = open({ [LEDER] = 3 })
    eq(rec.items[LEDER], 3, "Inhalt") eq(rec.p[LEDER], 1000, "Preis am Tag")
    AU.Scan(LEDER, 5000)
    AU.Updated()
    local s = Erloes.Crates("all", "me")
    eq(s.market, 3000, "Marktwert bleibt der vom Tag") eq(s.late, 0, "nicht nachtraeglich")
end)

test("Schon geoeffnete Kisten bekommen den Preis vom Update und sind nachtraeglich", function()
    crate(86400 * 5, { [LEDER] = 2 })
    AU.Scan(LEDER, 1000)
    eq(Erloes.FillLate(), 1, "nachgetragen")
    AU.Scan(LEDER, 9000)
    eq(Erloes.FillLate(), 0, "nur einmal")
    local s = Erloes.Crates("all", "me")
    eq(s.market, 2000, "Preis vom Update") eq(s.late, 2, "nachtraeglich")
    eq(me().crates.list[1].p, nil, "alte Kiste selbst bleibt unveraendert")
end)

test("Fehlt der Preis beim Update, zaehlt der erste danach bekannte", function()
    crate(100, { [STAUB] = 2 })
    AU.Updated()
    Erloes.FillLate()
    eq(Erloes.Crates("all", "me").noPrice, 2, "noch ohne Preis")
    AU.Scan(STAUB, 700)
    Erloes.FillLate()
    eq(Erloes.Crates("all", "me").market, 1400, "jetzt mit Preis")
end)

test("Zusammengefasste Kisten behalten Marktpreis und Verkaeufe", function()
    AU.Scan(LEDER, 1000)
    local keep = Crates.KEEP
    Crates.KEEP = 1
    crate(900, { [LEDER] = 1 }) -- ohne eigenen Preis
    open({ [LEDER] = 2 })
    AU.Scan(LEDER, 3000)
    Erloes.FillLate()
    open({ [LEDER] = 4 })
    Crates.KEEP = keep
    eq(#me().crates.list, 1, "zusammengefasst")
    local s = Erloes.Crates("all", "me")
    eq(s.n, 7, "Stueck") eq(s.market, 1 * 3000 + 2 * 1000 + 4 * 3000, "Marktwert")
end)

test("Farmrunde haelt den Marktpreis am Ende fest, alte Runden werden umgerechnet", function()
    AU.Scan(LEDER, 1000)
    local run = round(LEDER, 4)
    AU.Scan(LEDER, 100)
    eq(run.prices[LEDER].m, 1000, "gemerkt") eq(Erloes.Run(run).market, 4000, "Marktwert")
    run.prices[LEDER].m = nil -- so sah es bis 1.14 aus
    near(Erloes.Run(run).market, 4000, "aus dem Wert nach Gebuehr")
end)

test("Preise anderer Realms werden nicht nachgetragen", function()
    local far = { name = "Fern", days = {}, cur = {} }
    me()
    GrindkeepKasseDB.chars["Fern-Woanders"] = far
    crate(100, { [LEDER] = 1 }, far)
    crate(100, { [LEDER] = 1 })
    AU.Scan(LEDER, 1000)
    Erloes.FillLate()
    truthy(me().crates.late[LEDER], "eigener Realm") eq(far.crates.late, nil, "fremder Realm")
end)

-- ============================================================
-- Ueblicher Abschlag
-- ============================================================
test("Abschlag aus den eigenen Einstellpreisen, mit Grundlage im Tooltip", function()
    habit(0.9, 7)
    local d = Auktion.Discount()
    truthy(d.known, "bekannt") near(d.value * 1000, 100, "10 Prozent") eq(d.n, 7, "Einstellungen") eq(d.items, 7, "Gegenstaende")
    local line = GrindkeepErloesUI.DiscountLine()
    truthy(line:find("10 %%") and line:find("7") and line:find("21%.12%."), "Zahl, Anzahl und Zeitraum: " .. line)
    near(Auktion.Expected(1000, "ah"), 855, "minus 5 % und 10 %") eq(Auktion.Expected(1000, "vendor"), 1000, "Haendler ohne Abzug")
end)

test("Die eigene guenstige Auktion verdeckt den Abschlag nicht", function()
    for i = 1, 6 do
        AU.Scan(50000 + i, 1000, 0) -- Marktpreis vor dem Einstellen
        AU.Scan(50000 + i, 800, 0)  -- danach steht die eigene Auktion ganz vorn
        AU.Post(50000 + i, 800, 0)
    end
    near(Auktion.Discount().value * 100, 20, "Abschlag")
end)

test("Zu wenige, zu alte oder unpassende Einstellungen: kein Abschlag", function()
    habit(0.8, 4)
    local d = Auktion.Discount()
    eq(d.known, nil, "vier reichen nicht") eq(d.value, 0) eq(d.n, 4)
    truthy(GrindkeepErloesUI.DiscountLine():find("4"), "Tooltip nennt die Anzahl")
    AU.Install() habit(0.8, 9, 30)
    eq(Auktion.Discount().known, nil, "30 Tage alt")
    AU.Install() habit(0.01, 9)
    eq(Auktion.Discount().known, nil, "Tippfehler zaehlen nicht")
    AU.Install()
    for i = 1, 9 do AU.Post(50000 + i, 500, 2) end
    Auktion._Reset()
    eq(Auktion.Discount().known, nil, "ohne Marktpreis vom selben Tag")
end)

test("Wer zum Marktpreis oder darueber einstellt, hat keinen Abschlag", function()
    habit(1.1, 6)
    local d = Auktion.Discount()
    truthy(d.known) eq(d.value, 0)
end)

test("Mehrere Schluessel je Einstellung zaehlen einmal, Haustiere gar nicht", function()
    for i = 1, 5 do
        local id = 50000 + i
        AU.Scan(id, 1000, 2) AU.Scan("gr:" .. id .. ":Bear", 2000, 2) AU.Scan("g:" .. id .. ":60", 2000, 2)
        AU.Post(id, 1800, 2)
        AU.Post(i % 2 == 0 and "gr:" .. id .. ":Bear" or "g:" .. id .. ":60", 1800, 2)
        AU.Scan("p:" .. i, 1000, 2) AU.Post("p:" .. i, 100, 2)
    end
    Auktion._Reset()
    local d = Auktion.Discount()
    eq(d.n, 5, "Einstellungen") near(d.value * 100, 10, "Vergleich mit dem genauen Preis")
end)

-- ============================================================
-- Drei Zahlen
-- ============================================================
test("Kisten: Marktpreis, erwartet, erhalten und offen", function()
    habit(0.9)
    AU.Scan(LEDER, 1000)
    crate(500, { [LEDER] = 10 }).p = { [LEDER] = 1000 }
    sell(LEDER, 4, 3500)
    local s = Erloes.Crates("all", "me")
    eq(s.market, 10000) near(s.expected, 8550) eq(s.got, 3500) eq(s.openN, 6, "offen")
    near(s.soldExpected, 3420, "dafuer geschaetzt") near(s.openExpected, 5130, "noch zu erwarten")
end)

test("Gleicher Gegenstand aus Kiste und Runde: jedes Stueck und jedes Geld einmal", function()
    AU.Scan(LEDER, 1000)
    crate(500, { [LEDER] = 5 })
    local run = round(LEDER, 5)
    sell(LEDER, 7, 7000)
    local a, b, w = Erloes.Crates("all", "me"), Erloes.Run(run), Erloes.Week("week", "me")
    eq(a.soldN, 5, "Kiste zuerst") eq(b.soldN, 2, "dann die Runde")
    eq(a.got + b.got, 7000, "Geld") eq(w.n, 10, "Woche Stueck") eq(w.soldN, 7, "Woche verkauft") eq(w.got, 7000, "Woche Geld") eq(w.openN, 3, "Woche offen")
end)

test("Wochenbilanz: nur Kisten und Runden aus dem Zeitraum", function()
    AU.Scan(LEDER, 1000)
    crate(86400 * 10, { [LEDER] = 5 })
    crate(3600, { [LEDER] = 2 })
    eq(Erloes.Week("week", "me").n, 2, "diese Woche") eq(Erloes.Week("last", "me").n, 5, "letzte Woche") eq(Erloes.Week("4w", "me").n, 7, "vier Wochen")
end)

test("Mehrere Charaktere: nur bei Alle zusammengezaehlt", function()
    AU.Scan(LEDER, 1000)
    crate(100, { [LEDER] = 1 })
    local twink = { name = "Lager", days = {}, cur = {} }
    GrindkeepKasseDB.chars["Lager-" .. GetNormalizedRealmName()] = twink
    crate(200, { [LEDER] = 3 }, twink)
    sell(LEDER, 2, 2000)
    eq(Erloes.Crates("all", "me").n, 1) eq(Erloes.Crates("all", "all").n, 4)
    eq(Erloes.Crates("all", "me").soldN, 1) eq(Erloes.Crates("all", "all").soldN, 2)
end)

test("Andere Kisten nach Sorte, Truhen ohne eigenen Verkauf", function()
    AU.Scan(LEDER, 1000)
    crate(100, { [LEDER] = 1 })
    crate(100, { [LEDER] = 2 }, nil, 999)
    me().crates.chests = { { t = time(), n = 1, items = { [LEDER] = 4 }, gold = 0, z = "Scholomance" } }
    eq(Erloes.Crates("all", "me").n, 1) eq(Erloes.Crates("all", "me", 999).n, 2) eq(Erloes.Crates("all", "me", "other").n, 2)
    local s = Erloes.Chests("all", "me")
    eq(s.n, 4) eq(s.chests, true)
end)

test("Der Streifen steht in Kisten, Farmen und Woche und nennt das Offene", function()
    habit(0.9)
    AU.Scan(LEDER, 1000)
    crate(500, { [LEDER] = 10 }).p = { [LEDER] = 1000 }
    sell(LEDER, 4, 3500)
    round(LEDER, 3)
    GrindkeepUI.Frame:Show() GrindkeepUI.ShowTab("kasse")
    KUI.ShowCrates()
    local t = texts(GrindkeepCratesUI._Strip)
    truthy(t[1]:find(de and "Marktpreis" or "Market price"), t[1]) truthy(t[2]:find(de and "Erwarteter" or "Expected"), t[2])
    truthy(t[3]:find("35"), t[3]) truthy(t[4]:find(de and "6 von 10" or "6 of 10"), t[4])
    truthy(GrindkeepCratesUI._Strip.cols[2].tip[3]:find("10 %%"), "Abschlag im Tooltip")
    KUI.ShowFarm()
    truthy(texts(GrindkeepFarmUI._Strip)[4]:find(de and "3 von 3" or "3 of 3"), texts(GrindkeepFarmUI._Strip)[4])
    KUI.ShowWeek()
    truthy(texts(GrindkeepWeekUI._Strip)[4]:find(de and "9 von 13" or "9 of 13"), texts(GrindkeepWeekUI._Strip)[4])
end)

test("Alter Scan: Hinweis ab drei Tagen, frischer Scan ohne Hinweis", function()
    crate(500, { [LEDER] = 1, [GRAS] = 1 })
    AU.Scan(LEDER, 1000, 5) AU.Scan(GRAS, 1000, 9)
    GrindkeepUI.Frame:Show() GrindkeepUI.ShowTab("kasse") KUI.ShowCrates()
    local strip = GrindkeepCratesUI._Strip
    eq(strip.age, 5, "juengster Preis") truthy(strip.cols[1].label:GetText():find("5"), strip.cols[1].label:GetText())
    AU.db[tostring(LEDER)].h, AU.db[tostring(GRAS)].h = {}, {} -- Verlauf nach 21 Tagen weg, Preis noch da
    KUI.Refresh()
    truthy(strip.age > 21, "aelter als drei Wochen")
    AU.Scan(LEDER, 1000, 0)
    KUI.Refresh()
    eq(strip.cols[1].label:GetText(), L["ERLOES_MARKET"], "frisch")
end)

-- ============================================================
-- Auctionator fehlt oder ist anders
-- ============================================================
test("Ohne Auctionator: Haendlerpreise und ein Hinweis", function()
    AU.Remove()
    Auktion._Reset()
    local rec = open({ [LEDER] = 3 })
    eq(rec.p, nil, "kein Marktpreis") eq(Erloes.FillLate(), 0)
    local s = Erloes.Crates("all", "me")
    eq(s.market, 600, "Haendlerpreis") eq(s.expected, 600, "ohne Gebuehr")
    GrindkeepUI.Frame:Show() GrindkeepUI.ShowTab("kasse") KUI.ShowCrates()
    truthy(GrindkeepCratesUI._Strip.cols[1].label:GetText():find("Auctionator"), "Hinweis")
    KUI.ShowFarm() KUI.ShowWeek()
    eq(Auktion.Discount().value, 0) eq(Auktion.Trend(LEDER).state, "none") eq(Auktion.MakeList({ { name = "x", n = 1 } }), nil)
end)

test("Auctionator mit unerwarteten Daten: keine Fehler, keine falschen Zahlen", function()
    local crash = function() error("kaputt") end
    crate(100, { [LEDER] = 2 })
    local cases = {
        function() _G.Auctionator = true end,
        function() _G.Auctionator = { API = "neu" } end,
        function() _G.Auctionator = setmetatable({}, { __index = crash }) end,
        function() for k in pairs(Auctionator.API.v1) do Auctionator.API.v1[k] = crash end end,
        function() for k in pairs(Auctionator.API.v1) do Auctionator.API.v1[k] = function() return "viel" end end end,
        function() for k in pairs(Auctionator.API.v1) do Auctionator.API.v1[k] = function() return {} end end end,
        function() for k in pairs(Auctionator.API.v1) do Auctionator.API.v1[k] = function() return 0 / 0 end end end,
        function() Auctionator.Database = nil end,
        function() Auctionator.Database = { GetPriceHistory = crash } end,
        function() Auctionator.Database = { GetPriceHistory = function() return { 1, "x", { rawDay = "gestern", maxSeen = {} }, { rawDay = 1 } } end } end,
        function() Auctionator.Constants = nil end,
        function() _G.AUCTIONATOR_POSTING_HISTORY = "leer" end,
        function() _G.AUCTIONATOR_POSTING_HISTORY = { ["1"] = "x", ["2"] = { 5, { price = "a" }, { price = 3 }, { time = 3 } }, [7] = {}, [true] = 1, ["g:"] = {} } end,
    }
    GrindkeepDB.settings.auctionDrafts = true
    Stub.bags = { [0] = { { id = LEDER, count = 3 }, { id = SCHWERT, count = 1 } } }
    GrindkeepUI.Frame:Show() GrindkeepUI.ShowTab("kasse")
    for i, set in ipairs(cases) do
        AU.Install() AU.Scan(LEDER, 1000) habit(0.9)
        set()
        Auktion._Reset() GrindkeepBerufe._ClearPrices()
        local ok, err = pcall(function()
            Auktion._Updated()
            for _, m in ipairs({ "farm", "week", "crates", "market" }) do KUI.SetMode(m) end
            local d = Auktion.Discount()
            assert(d.value >= 0 and d.value < 1, "Abschlag")
            local s = Erloes.Crates("all", "me")
            assert(s.market == s.market and s.market >= 0, "Marktwert")
            Auktion.Trend(LEDER) Markt.Disenchant() Auktion.MakeList({ { name = "Leder", n = 1 } })
        end)
        if not ok then error("Fall " .. i .. ": " .. tostring(err)) end
        me().crates.late = nil
    end
end)

test("Nur lesen: Preise und Einstellpreise von Auctionator bleiben unberuehrt", function()
    habit(0.9)
    AU.Scan(LEDER, 1000)
    local db, posts = copy(AU.db), copy(AUCTIONATOR_POSTING_HISTORY)
    GrindkeepDB.settings.auctionDrafts = true
    Stub.bags = { [0] = { { id = LEDER, count = 3 }, { id = SCHWERT, count = 1 } } }
    open({ [LEDER] = 3 })
    sell(LEDER, 1, 900)
    AU.Updated()
    GrindkeepUI.Frame:Show() GrindkeepUI.ShowTab("kasse")
    for _, m in ipairs({ "farm", "week", "crates", "market" }) do KUI.SetMode(m) end
    eq(same(db, AU.db, "db"), nil, "Preise") eq(same(posts, AUCTIONATOR_POSTING_HISTORY, "posts"), nil, "Einstellpreise")
    eq(AU.calls.create, nil, "keine Liste ohne Klick") eq(next(AU.lists), nil)
end)

test("Alte Daten aus 1.14 bleiben, wie sie sind", function()
    crate(86400, { [LEDER] = 5 }).sold = { [LEDER] = { n = 2, money = 2100 } }
    me().crates.old = { n = 7, gold = 3, items = { [LEDER] = { n = 9, k = 7 } }, sold = nil }
    me().farm = { runs = { { start = time() - 90000, ende = time() - 89000, active = 900, gold = 5, value = 955, items = { [LEDER] = { n = 1, name = Stub.items[LEDER].name } }, prices = { [LEDER] = { v = 950, s = "ah" } } } } }
    AU.Scan(LEDER, 1000)
    local before = copy(GrindkeepKasseDB)
    Erloes.FillLate()
    GrindkeepUI.Frame:Show() GrindkeepUI.ShowTab("kasse")
    for _, m in ipairs({ "farm", "week", "crates" }) do KUI.SetMode(m) end
    for _, c in pairs(GrindkeepKasseDB.chars) do if c.crates then c.crates.late = nil end end
    eq(same(before, GrindkeepKasseDB, "db"), nil, "nichts veraendert")
    local s = Erloes.Crates("all", "me")
    eq(s.n, 14) eq(s.got, 2100) eq(s.rawGot, 2100, "alter Erloes mit Einstellgebuehr gekennzeichnet")
end)

-- ============================================================
-- Entwuerfe
-- ============================================================
local function hasMode(key) for _, m in ipairs(KUI.Modes()) do if m.key == key then return true end end return false end

test("Entwuerfe sind am Anfang aus und lassen sich umschalten", function()
    eq(DB.SettingDefaults.auctionDrafts, false, "Vorgabe") eq(hasMode("market"), false, "Ansicht versteckt")
    DB.SetSetting("auctionDrafts", true)
    GrindkeepMarktUI.Apply()
    eq(hasMode("market"), true)
    GrindkeepUI.Frame:Show() GrindkeepUI.ShowTab("kasse") KUI.SetMode("market")
    DB.SetSetting("auctionDrafts", false)
    GrindkeepMarktUI.Apply()
    eq(hasMode("market"), false) eq(KUI.Mode(), "gold", "zurueck auf Gold")
end)

test("Preisverlauf: teuer, billig, normal, zu wenig", function()
    for ago = 10, 1, -1 do AU.Scan(LEDER, 1000 + ago, ago) AU.Scan(GRAS, 1000, ago) AU.Scan(BARREN, 1000, ago) end
    AU.Scan(LEDER, 1500) AU.Scan(GRAS, 700) AU.Scan(BARREN, 1050)
    AU.Scan(TRANK, 100, 2) AU.Scan(TRANK, 900)
    eq(Auktion.Trend(LEDER).state, "high") eq(Auktion.Trend(GRAS).state, "low") eq(Auktion.Trend(BARREN).state, "normal")
    eq(Auktion.Trend(TRANK).state, "few", "ein frueherer Tag") eq(Auktion.Trend(PHIOLE).state, "none")
    near(Auktion.Trend(GRAS).diff * 100, -30, "Abstand") eq(#Auktion.History(LEDER), 11) eq(Auktion.History(LEDER)[1].ago, 10)
end)

local function learn(reag, out)
    local id = 9001
    GrindkeepBerufeDB.recipes[id] = { name = "Rezept", prof = 171, out = out, min = 1, max = 1, reag = reag }
    GrindkeepBerufeDB.chars["Player-1-A"] = { name = "Ich", dbKey = "Ich-" .. GetNormalizedRealmName(), profs = { [171] = { name = "Alchemie", rank = 1, max = 300 } },
        recipes = { [id] = true }, bags = {}, bagsBound = {}, bank = {}, bankBound = {}, knows = {}, cds = {}, diary = {} }
    return GrindkeepBerufeDB.recipes[id], id
end

test("Verkaufsliste: nach Wert, ohne Gebundenes, Berufsmaterial und Questdinge", function()
    learn({ { id = GRAS, n = 2 } }, TRANK)
    AU.Scan(LEDER, 1000) AU.Scan(GRAS, 9000) AU.Scan(BARREN, 50000) AU.Scan(RING, 90000) AU.Scan(TRANK, 40)
    Stub.bags = { [0] = { { id = LEDER, count = 10 }, { id = GRAS, count = 20 }, { id = RING, count = 1, bound = true }, { id = QUEST, count = 1 } },
        [1] = { { id = BARREN, count = 1 }, { id = LEDER, count = 5 }, { id = TRANK, count = 2 }, { id = STAUB, count = 1 } } }
    local r = Markt.SellList()
    local ids = {}
    for i, e in ipairs(r.list) do ids[i] = e.id end
    eq(table.concat(ids, ","), table.concat({ BARREN, LEDER, TRANK }, ","), "Reihenfolge")
    eq(r.list[2].n, 15, "Stapel zusammen") near(r.list[2].value, 15 * 950, "Wert")
    eq(r.list[3].where, "vendor", "Haendler zahlt mehr") eq(r.list[3].value, 100)
    eq(r.mats, 1, "Material") eq(r.bound, 2, "gebunden und Quest")
end)

test("Ansicht Auktionshaus zeigt Liste und Verlauf", function()
    DB.SetSetting("auctionDrafts", true)
    for ago = 10, 1, -1 do AU.Scan(LEDER, 1000, ago) end
    AU.Scan(LEDER, 2000)
    Stub.bags = { [0] = { { id = LEDER, count = 10 } } }
    GrindkeepUI.Frame:Show() GrindkeepUI.ShowTab("kasse") GrindkeepMarktUI.Apply() KUI.SetMode("market")
    eq(#GrindkeepMarktUI._Sell.list, 1)
    truthy(GrindkeepMarktUI._Verdict:GetText():find("100 %%"), GrindkeepMarktUI._Verdict:GetText())
end)

test("Einkaufsliste per Klick: genaue Suche mit Menge", function()
    learn({ { id = GRAS, n = 2 }, { id = LEDER, n = 3 }, { id = PHIOLE, n = 1 } }, TRANK)
    local vendor = GrindkeepBerufe.VENDOR[PHIOLE]
    GrindkeepBerufe.VENDOR[PHIOLE] = true
    local name = Markt.ListFromNeed(GrindkeepBerufe.Need({ [9001] = 4 }))
    GrindkeepBerufe.VENDOR[PHIOLE] = vendor
    eq(name, "Grindkeep")
    local list = AU.lists.Grindkeep
    eq(#list, 2, "Haendlerware fehlt")
    local all = table.concat(list, "\n")
    truthy(all:find('"Sonnengras";.*;8'), all) truthy(all:find('"Unverwüstliches Leder";.*;12'), all)
    truthy(printed[1]:find("Grindkeep") and printed[1]:find("2"), "Meldung im Chat")
end)

test("Eine eigene Liste des Spielers wird nie ersetzt, die von Grindkeep schon", function()
    AU.lists.Grindkeep = { "Meine Sachen" }
    eq(Auktion.MakeList({ { name = "Sonnengras", n = 1 } }), "Grindkeep 2", "ausgewichen")
    eq(AU.lists.Grindkeep[1], "Meine Sachen", "unberuehrt")
    eq(Auktion.MakeList({ { name = "Arkanitbarren", n = 2 } }), "Grindkeep 2", "eigene Liste ersetzt")
    eq(#AU.lists["Grindkeep 2"], 1) truthy(AU.lists["Grindkeep 2"][1]:find("Arkanitbarren"))
    table.insert(AU.lists["Grindkeep 2"], "von Hand dazu")
    eq(Auktion.MakeList({ { name = "Sonnengras", n = 1 } }), "Grindkeep 3", "von Hand geaenderte Liste bleibt")
end)

test("Einkaufsliste: nicht im Kampf, nichts Leeres, unpassende Namen werden genannt", function()
    combat = true
    local name, why = Auktion.MakeList({ { name = "Sonnengras", n = 1 } })
    eq(name, nil) eq(why, "combat")
    combat = false
    name, why = Auktion.MakeList({ { name = "Sonnengras", n = 0 } })
    eq(why, "empty")
    local _, _, n, skipped = Auktion.MakeList({ { name = "Sonnengras", n = 1 }, { name = "a;b", n = 1 }, { id = 77, n = 1 } })
    eq(n, 1) eq(#skipped, 2)
    eq(AU.calls.create, 1, "nur eine Liste angelegt")
end)

test("Sammelliste als Einkaufsliste", function()
    local old = DB.GetCollectList
    DB.GetCollectList = function() return { { itemID = GRAS, itemName = "Sonnengras", missing = 5 }, { itemID = LEDER, missing = 0 }, { itemID = BARREN, missing = 2, done = true } } end
    local name = Markt.ListFromCollect()
    DB.GetCollectList = old
    eq(name, "Grindkeep") eq(#AU.lists.Grindkeep, 1) truthy(AU.lists.Grindkeep[1]:find("Sonnengras.*5"))
end)

-- ============================================================
-- Berufe
-- ============================================================
test("Lohnt sich das: der Gewinn rechnet mit dem Abschlag", function()
    AU.Scan(GRAS, 1000) AU.Scan(TRANK, 10000)
    local r = learn({ { id = GRAS, n = 2 } }, TRANK)
    eq(GrindkeepBerufe.Calc(r).profit, 7500, "ohne Abschlag")
    habit(0.9)
    GrindkeepBerufe._ClearPrices()
    local c = GrindkeepBerufe.Calc(r)
    eq(c.value, 8550) eq(c.cost, 2000, "Einkauf ohne Abschlag") eq(c.profit, 6550)
end)

test("Fehlt ein Preis, steht auch mit Abschlag kein Gewinn da", function()
    habit(0.9)
    AU.Scan(TRANK, 10000)
    local r = learn({ { id = STAUB, n = 1 } }, TRANK)
    eq(GrindkeepBerufe.Calc(r).profit, nil, "Material ohne Preis")
    r.reag = { { id = GRAS, n = 1 } } -- nur Haendlerpreis bekannt
    GrindkeepBerufe._ClearPrices()
    eq(GrindkeepBerufe.Calc(r).profit, nil, "nur Haendlerpreis")
    AU.Scan(GRAS, 100)
    r.out = ESSENZ
    GrindkeepBerufe._ClearPrices()
    eq(GrindkeepBerufe.Calc(r).profit, nil, "Produkt ohne Preis")
    near(Auktion.Discount().value * 100, 10, "Abschlag war bekannt")
end)

local function tables() -- wie in Auctionator fuer Forever: Stufe von, bis, dann Prozent, Menge, Material
    Auctionator.Constants.DisenchantingProbabilityKeys = { LOW = 1, HIGH = 2 }
    Auctionator.Constants.DisenchantingProbability = { [2] = { [2] = { { 50, 70, 75, 2, STAUB, 25, 1, ESSENZ } } }, [4] = { [3] = { { 50, 70, 100, 1, ESSENZ } } } }
end

test("Entzaubern oder verkaufen: mit Gebuehr, Abschlag und Gebundenem", function()
    habit(0.9)
    tables()
    AU.Scan(STAUB, 5000) AU.Scan(ESSENZ, 20000) AU.Scan(SCHWERT, 8000) AU.Scan(RING, 90000)
    AU.disenchant = { [SCHWERT] = 12500, [RING] = 20000 }
    Stub.bags = { [0] = { { id = SCHWERT, count = 1 }, { id = RING, count = 1 }, { id = RING, count = 1, bound = true }, { id = LEDER, count = 1 } } }
    local by = {}
    for _, e in ipairs(Markt.Disenchant()) do by[e.id .. (e.bound and "b" or "")] = e end
    eq(by[tostring(SCHWERT)].better, "de") near(by[tostring(SCHWERT)].de, 12500 * 0.95 * 0.9)
    eq(by[tostring(RING)].better, "ah", "freier Ring") eq(by[RING .. "b"].better, "de", "gebundener Ring") eq(by[RING .. "b"].sell, 4000, "nur der Haendler")
end)

test("Entzaubern: fehlt ein Materialpreis, steht kein Wert da", function()
    tables()
    AU.Scan(STAUB, 5000) AU.Scan(SCHWERT, 8000) -- Essenz ohne Preis: Auctionator rechnet zu wenig
    AU.disenchant = { [SCHWERT] = 7500 }
    Stub.bags = { [0] = { { id = SCHWERT, count = 1 } } }
    local e = Markt.Disenchant()[1]
    eq(e.de, nil, "Wert") eq(e.why, "missing") eq(e.better, nil, "keine Empfehlung")
    Auctionator.Constants.DisenchantingProbability = nil -- Retail: Auctionator prueft selbst
    near(Markt.Disenchant()[1].de, 7125, "ohne Tabelle gilt Auctionators Wert")
end)

-- ============================================================
-- Regeln
-- ============================================================
test("Neue Dateien: nur eigene globale Namen, nichts von Blizzard, nichts nach aussen", function()
    local OWN = { GrindkeepAuktion = 1, GrindkeepErloes = 1, GrindkeepErloesUI = 1, GrindkeepMarkt = 1, GrindkeepMarktUI = 1, GrindkeepVerkauf = 1 }
    for _, f in ipairs({ "Auktion.lua", "Erloes.lua", "ErloesUI.lua", "Markt.lua", "MarktUI.lua", "Verkauf.lua", "LocaleAuktion.lua" }) do
        local h = assert(io.open(f), f) local s = h:read("*a") h:close()
        for name in s:gmatch("_G%.([%w_]+)%s*=[^=]") do if not OWN[name] then error(f .. " setzt _G." .. name) end end
        for _, word in ipairs({ "SendAddonMessage", "SendChatMessage", "StaticPopup", "SetAttribute", "UISpecialFrames", "EditBox", "PostItem", "PlaceBid", "StartCommoditiesPurchase", "MultiSearch" }) do
            eq(s:find(word, 1, true), nil, f .. " " .. word)
        end
        local p = io.popen("luac5.1 -l -p " .. f)
        for line in p:lines() do local name = line:match("SETGLOBAL.*; ([%w_]+)") if name then error(f .. " setzt " .. name) end end
        p:close()
    end
    for _, f in ipairs({ "Comm.lua", "Export.lua", "WebExport.lua" }) do
        local h = io.open(f) local s = h:read("*a") h:close()
        for _, word in ipairs({ "GrindkeepAuktion", "GrindkeepErloes", "GrindkeepMarkt", "GrindkeepVerkauf", "auctionList" }) do eq(s:find(word, 1, true), nil, f .. " " .. word) end
    end
end)

io.stdout:write(("[auktion %s] %d bestanden, %d fehlgeschlagen\n"):format(profile, passed, failed))
os.exit(failed == 0 and 0 or 1)
