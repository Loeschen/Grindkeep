--[[
    Grindkeep - Verkauf.lua (seit 1.15.0)

    Verkaeufe aus der Post auf Kisten und Farmrunden verteilen.

    So wird gezaehlt:
    - Jedes Stueck aus einer Kiste oder Farmrunde ist genau einmal
      verkaeuflich. Das Aelteste zuerst, Kisten und Runden gemeinsam.
    - Zuerst zaehlen die Funde des Charakters, der die Post abholt. Reichen
      sie nicht, folgen die anderen eigenen Charaktere auf demselben Realm
      (Lager-Twink, der fuer andere verkauft).
    - Truhen in Instanzen zaehlen hier nicht extra: ihr Inhalt steckt schon
      im Dungeonlauf unter "Farmen" und waere sonst doppelt.
    - Die Post zahlt die Einstellgebuehr mit zurueck. Sie ist kein Erloes
      und wird abgezogen: 12.598 minus 5 % sind 11.968, in der Post liegen
      12.420, davon sind 452 Einstellgebuehr.
    - Abgelaufene Auktionen und zurueckgeschickte Post haben keine
      Verkaufsrechnung und zaehlen nicht.

    Gespeichert wird bei der Kiste (rec.sold) oder Runde (run.sold):
        sold[id] = { n = Stueck, money = Erloes, fee = abgezogene
                     Einstellgebuehr, raw = Teil von money aus der Zeit vor
                     1.15.0, v = 2 }
    In "raw" steckt die Einstellgebuehr noch drin, sie wurde damals nicht
    gemerkt und laesst sich nicht mehr herausrechnen.
]]

local Kasse = _G.GrindkeepKasse
local Farm = _G.GrindkeepFarm
local Crates = _G.GrindkeepCrates

local V = {}
_G.GrindkeepVerkauf = V

V.SAME_MAIL = 10 -- Sekunden: derselbe Brief an derselben Stelle zaehlt nur einmal

local function Num(v)
    if type(issecretvalue) == "function" then
        local ok, secret = pcall(issecretvalue, v)
        if ok and secret then return nil end
    end
    return tonumber(v)
end

local function LiveName(id)
    if not (C_Item and C_Item.GetItemInfo) then return nil end
    local ok, name = pcall(C_Item.GetItemInfo, id)
    return ok and type(name) == "string" and name or nil
end

-- ============================================================
-- Offene Stuecke
-- ============================================================
-- Alle noch nicht verkauften Stuecke dieses Namens bei einem Charakter,
-- aelteste zuerst: { { store = Tabelle mit .sold, id, left, t }, ... }
local function OpenLots(char, itemName)
    local lots = {}
    local match = {}
    local function isIt(id, name)
        if name == itemName then return true end
        if match[id] == nil then
            local meta = Crates and Crates.ItemMeta and Crates.ItemMeta(id)
            match[id] = (meta and meta.name == itemName) or LiveName(id) == itemName
        end
        return match[id]
    end
    local function add(store, id, n, t)
        local sold = store.sold and store.sold[id]
        local left = (tonumber(n) or 0) - (sold and tonumber(sold.n) or 0)
        if left > 0 then lots[#lots + 1] = { store = store, id = id, left = left, t = t, i = #lots + 1 } end
    end
    local crates = char.crates
    if crates then
        -- zusammengefasste Kisten sind immer die aeltesten
        local olds = {}
        if crates.old then olds[1] = crates.old end
        for _, old in pairs(crates.oldKinds or {}) do olds[#olds + 1] = old end
        for _, old in ipairs(olds) do
            for id, e in pairs(old.items or {}) do if isIt(id) then add(old, id, e.n, 0) end end
        end
        for _, rec in ipairs(crates.list or {}) do
            for id, n in pairs(rec.items or {}) do if isIt(id) then add(rec, id, n, tonumber(rec.t) or 0) end end
        end
    end
    local farm = char.farm
    if farm then
        local function run(r)
            for id, e in pairs(r.items or {}) do if isIt(id, e.name) then add(r, id, e.n, tonumber(r.start) or 0) end end
        end
        for i = #(farm.runs or {}), 1, -1 do run(farm.runs[i]) end
        if farm.current then run(farm.current) end
    end
    table.sort(lots, function(a, b)
        if a.t ~= b.t then return a.t < b.t end
        return a.i < b.i
    end)
    return lots
end

local function RealmOf(key, char)
    if type(key) ~= "string" then return nil end
    local name = type(char.name) == "string" and char.name or ""
    if name ~= "" and key:sub(1, #name + 1) == name .. "-" then return key:sub(#name + 2) end
    return key:match("%-([^%-]*)$")
end

-- Eigene Charaktere auf dem Realm, auf dem man gerade spielt
function V.RealmChars()
    local mine, list = Kasse._CharData(), {}
    if not mine then return list end
    local all, myRealm = Kasse._CharsFor("all") or {}, nil
    for key, c in pairs(all) do if c == mine then myRealm = RealmOf(key, c) end end
    for key, c in pairs(all) do
        if c == mine or (type(c) == "table" and RealmOf(key, c) == myRealm) then list[#list + 1] = c end
    end
    return list
end

local function AllLots(itemName)
    local mine = Kasse._CharData()
    if not mine then return {} end
    local lots, myRealm = OpenLots(mine, itemName), nil
    local all = Kasse._CharsFor("all") or {}
    for key, c in pairs(all) do if c == mine then myRealm = RealmOf(key, c) end end
    local others = {}
    for key, c in pairs(all) do
        if c ~= mine and type(c) == "table" and RealmOf(key, c) == myRealm then
            for _, lot in ipairs(OpenLots(c, itemName)) do
                lot.key = key
                others[#others + 1] = lot
            end
        end
    end
    table.sort(others, function(a, b)
        if a.t ~= b.t then return a.t < b.t end
        if a.key ~= b.key then return a.key < b.key end
        return a.i < b.i
    end)
    for _, lot in ipairs(others) do lots[#lots + 1] = lot end
    return lots
end

-- ============================================================
-- Verkauf verbuchen
-- ============================================================
local function Book(lot, n, money, fee)
    lot.store.sold = lot.store.sold or {}
    local s = lot.store.sold[lot.id]
    if not s then
        s = { n = 0, money = 0, v = 2 }
        lot.store.sold[lot.id] = s
    elseif s.v ~= 2 then
        s.raw, s.v = s.money, 2
    end
    s.n = s.n + n
    s.money = s.money + money
    if fee > 0 then s.fee = (s.fee or 0) + fee end
end

-- money: Erloes ohne Einstellgebuehr, fee: die abgezogene Gebuehr.
-- Rueckgabe: so viele Stueck wurden zugeordnet. Was nicht aus Kisten oder
-- Runden stammt, bleibt aussen vor, auch sein Anteil am Geld.
function V.Record(itemName, count, money, fee)
    money, fee = tonumber(money), tonumber(fee) or 0
    if type(itemName) ~= "string" or itemName == "" or not money or money <= 0 then return 0 end
    local lots = AllLots(itemName)
    if #lots == 0 then return 0 end
    count = tonumber(count)
    if not count or count < 1 then
        -- Menge unbekannt: aus dem Geld und dem Stueckwert schaetzen
        local unit = Farm.UnitValue(lots[1].id)
        count = (unit and unit > 0) and math.max(1, math.floor(money / unit + 0.5)) or 1
    end
    count = math.floor(count)
    -- fortlaufend runden, damit kein Kupfer verloren geht oder dazukommt
    local done, gaveMoney, gaveFee = 0, 0, 0
    for _, lot in ipairs(lots) do
        if done >= count then break end
        local take = math.min(count - done, lot.left)
        done = done + take
        local m = math.floor(money * done / count + 0.5) - gaveMoney
        local f = math.floor(fee * done / count + 0.5) - gaveFee
        gaveMoney, gaveFee = gaveMoney + m, gaveFee + f
        Book(lot, take, m, f)
    end
    if Farm._Changed then Farm._Changed() end
    if Crates and Crates._Changed then Crates._Changed() end
    return done
end

-- ============================================================
-- Post
-- ============================================================
-- Erloes und Einstellgebuehr aus einer Verkaufsrechnung
function V.Net(money, bid, deposit, cut)
    money, bid, deposit, cut = Num(money) or 0, Num(bid), Num(deposit) or 0, Num(cut)
    if deposit <= 0 or deposit >= money then return money, 0 end
    -- Gebuehr ist in diesem Betrag gar nicht enthalten: nichts abziehen
    if bid and cut and bid > 0 and money == bid - cut then return money, 0 end
    return money - deposit, deposit
end

local seen = {}

function V.MailTaken(index)
    if not index or type(GetInboxInvoiceInfo) ~= "function" then return 0 end
    -- Rueckgaben: Art, Gegenstand, Kaeufer, Gebot, Sofortkauf, Einstellgebuehr,
    -- Auktionsgebuehr, Verzoegerung, Stunde, Minute, Menge
    local ok, kind, itemName, _, bid, _, deposit, cut, _, _, _, count = pcall(GetInboxInvoiceInfo, index)
    if not ok or kind ~= "seller" or type(itemName) ~= "string" then return 0 end
    local money
    if GetInboxHeaderInfo then
        local okH, _, _, _, _, m = pcall(GetInboxHeaderInfo, index)
        if okH then money = Num(m) end
    end
    if not money or money <= 0 then return 0 end
    count = Num(count)
    -- Derselbe Brief zweimal (Klick und "Alles abholen") zaehlt nur einmal.
    -- Zwei gleiche Verkaeufe hintereinander sind aber zwei Briefe: anderer
    -- Platz, oder das Postfach ist inzwischen kuerzer.
    local size
    if type(GetInboxNumItems) == "function" then
        local okN, n = pcall(GetInboxNumItems)
        size = okN and Num(n) or nil
    end
    local key = table.concat({ tostring(index), tostring(size), itemName, tostring(money), tostring(count) }, ":")
    local now = GetTime and GetTime() or 0
    if seen[key] and now - seen[key] < V.SAME_MAIL then return 0 end
    for k, t in pairs(seen) do if now - t >= V.SAME_MAIL then seen[k] = nil end end
    seen[key] = now
    local net, fee = V.Net(money, bid, deposit, cut)
    return V.Record(itemName, count, net, fee)
end

if hooksecurefunc then
    if TakeInboxMoney then pcall(hooksecurefunc, "TakeInboxMoney", V.MailTaken) end
    if AutoLootMailItem then pcall(hooksecurefunc, "AutoLootMailItem", V.MailTaken) end
end

-- ============================================================
-- Auswertung
-- ============================================================
-- Verkauft von diesem Gegenstand: Stueck, Erloes, davon aus der Zeit vor
-- 1.15.0 (enthaelt noch die Einstellgebuehr)
function V.SoldOf(store, id)
    local s = store and store.sold and store.sold[id]
    if not s then return 0, 0, 0 end
    return s.n or 0, s.money or 0, s.v == 2 and (s.raw or 0) or (s.money or 0)
end

-- Beim Zusammenfassen alter Kisten die Verkaeufe mitnehmen
function V.MergeSold(into, from)
    for id, s in pairs(from.sold or {}) do
        into.sold = into.sold or {}
        local t = into.sold[id] or { n = 0, money = 0, v = 2 }
        into.sold[id] = t
        t.n = t.n + (s.n or 0)
        t.money = t.money + (s.money or 0)
        local raw = s.v == 2 and (s.raw or 0) or (s.money or 0)
        if raw > 0 then t.raw = (t.raw or 0) + raw end
        if s.fee then t.fee = (t.fee or 0) + s.fee end
    end
end

V._Reset = function() seen = {} end -- nur fuer Tests
