--[[
    Grindkeep - Crates.lua (seit 1.11.0)

    "Kisten" in "Meine Kasse": was in den Beschaedigten Vorratskisten aus
    Undermine steckt (Pix Xizzix in Booty Bay, 5 Lorenhallreals je Kiste).

    So wird gezaehlt:
    - Eine Kiste gilt als geoeffnet, wenn sie benutzt wurde UND danach eine
      Kiste weniger in den Taschen liegt. Bank, Loeschen usw. zaehlen nicht.
    - Alles, was der eigene Charakter direkt danach bekommt ("Ihr erhaltet
      Beute" oder "Ihr erhaltet den Gegenstand"), gehoert zu dieser Kiste.
      Beute von Gegnern oder Fundstellen in der Zwischenzeit zaehlt nicht,
      soweit das Spiel die Quelle nennt.
    - Oeffnet man sehr schnell mehrere Kisten, kann ein Fund bei der
      Nachbarkiste landen. Die Summen stimmen trotzdem.
    - Wert: immer mit den Preisen von jetzt (Auctionator minus 5 % Gebuehr,
      sonst Haendlerpreis), wie in Farmen und Wochenbilanz.

    Seit 1.13.0 auch:
    - Andere Kisten: jeder Gegenstand, den man oeffnen kann (das Spiel nennt
      das "hasLoot"), z. B. Abgefangene Kisten, Schliesskassetten, Beutel.
      Jede Sorte hat eine eigene Auswertung (rec.c = Gegenstandsnummer).
    - Truhen in Dungeons und Schlachtzuegen (store.chests): was man selbst
      aus einer Truhe nimmt. Kraeuter, Erzadern und Angelplaetze zaehlen
      nicht. Ausgewuerfelte Beute fehlt, sie laesst sich nicht sicher
      zuordnen. Der Wert steckt weiter auch im Dungeonlauf unter "Farmen".

    Dazu: was Pix Xizzix fuer Reals verkauft, umgerechnet in Kisten, wie
    viele Reals noch fehlen, und eine Warnung kurz vor der Obergrenze.
    Die Obergrenze kommt aus dem Spiel (maxQuantity der Waehrung).

    Daten pro Charakter in GrindkeepKasseDB.chars[...].crates, nur auf dem
    eigenen Rechner, nichts davon geht in den Webseiten-Code.
]]

local DB = _G.GrindkeepDatabase
local Texte = _G.GrindkeepTexte
local L = _G.GrindkeepLocale
local Kasse = _G.GrindkeepKasse
local Farm = _G.GrindkeepFarm

local Crates = {}
_G.GrindkeepCrates = Crates

-- Beschaedigte Vorratskiste aus Undermine. Davon gibt es zwei Gegenstaende
-- mit gleichem Namen; verkauft wird zurzeit 293714 (im Spiel gesehen,
-- 22.12.2026). Kommt spaeter ein dritter dazu, erkennt ihn IsCrate am Namen.
Crates.ITEM_IDS = { 293714, 272151 }
Crates.REAL_ID = 3469       -- Angelaufener Lorenhallreal
Crates.PRICE = 5            -- Reals je Kiste
Crates.CAP_FALLBACK = 165   -- nur falls das Spiel keine Obergrenze nennt
Crates.CAP_WARN = 15        -- so viele Reals vor der Obergrenze warnen
Crates.WINDOW = 5           -- Sekunden: Beute so kurz nach dem letzten Lebenszeichen gehoert zur Kiste
Crates.PENDING = 10         -- Sekunden: so lange auf "eine Kiste weniger" warten
Crates.KEEP = 3000          -- einzeln gemerkte Kisten, aeltere werden zusammengefasst
Crates.KEEP_CHESTS = 2000   -- so viele Truhen werden gemerkt
Crates.CHEST_AFTER = 2      -- Sekunden nach dem Schliessen, in denen Beute noch zur Truhe gehoert
Crates.AVG_DAYS = 14        -- Reals pro Tag: Durchschnitt so vieler Tage

-- Was Pix Xizzix fuer Reals verkauft (Preise je Art, Stand Dezember 2026)
Crates.OFFERS = {
    { key = "CRATE_OFFER_TRINKET", price = 125 },
    { key = "CRATE_OFFER_BELT", price = 100 },
    { key = "CRATE_OFFER_RING", price = 75 },
    { key = "CRATE_OFFER_CLOAK", price = 75 },
    { key = "CRATE_OFFER_RELIC", price = 50, classes = { DRUID = true, SHAMAN = true, PALADIN = true } },
}

local listeners = {}
function Crates.OnChange(fn) listeners[#listeners + 1] = fn end
local function Changed()
    for _, fn in ipairs(listeners) do pcall(fn) end
end

Crates._Changed = Changed -- fuer Verkauf.lua

local function Clock() return (GetTime and GetTime()) or 0 end

local function Plain(v)
    if type(issecretvalue) == "function" then
        local ok, secret = pcall(issecretvalue, v)
        if ok and secret then return nil end
    end
    return v
end

local function Enabled() return Kasse and Kasse.Enabled and Kasse.Enabled() end

-- ============================================================
-- Daten
-- ============================================================
local function CharCrates()
    local c = Kasse and Kasse._CharData and Kasse._CharData()
    if not c then return nil end
    c.crates = c.crates or {}
    c.crates.list = c.crates.list or {}
    return c.crates
end

local function Meta()
    if type(_G.GrindkeepKasseDB) ~= "table" then return {} end
    _G.GrindkeepKasseDB.crateItems = _G.GrindkeepKasseDB.crateItems or {}
    return _G.GrindkeepKasseDB.crateItems
end

-- Aeltere Kisten zu einer Summe zusammenfassen
local function Fold(store)
    while #store.list > Crates.KEEP do
        local rec = table.remove(store.list, 1)
        local old
        if rec.c then
            store.oldKinds = store.oldKinds or {}
            old = store.oldKinds[rec.c] or { n = 0, gold = 0, items = {} }
            store.oldKinds[rec.c] = old
        else
            old = store.old or { n = 0, gold = 0, items = {} }
            store.old = old
        end
        old.n = old.n + (rec.n or 1)
        old.gold = old.gold + (rec.gold or 0)
        for id, n in pairs(rec.items or {}) do
            local e = old.items[id] or { n = 0, k = 0 }
            e.n = e.n + n
            e.k = e.k + 1
            if rec.p and rec.p[id] then -- Marktpreis vom Tag des Oeffnens (seit 1.15.0)
                e.pn, e.pm = (e.pn or 0) + n, (e.pm or 0) + rec.p[id] * n
            end
            old.items[id] = e
        end
        if _G.GrindkeepVerkauf then _G.GrindkeepVerkauf.MergeSold(old, rec) end -- seit 1.15.0
    end
end

-- ============================================================
-- Kisten erkennen
-- ============================================================
local pending = {}   -- benutzt, aber es liegt noch keine Kiste weniger in der Tasche
local cur            -- zuletzt benutzte Kiste: { rec, kind, at, last, confirmed }
local lastSaved      -- zuletzt gezaehlte Kiste
local counts = {}    -- Kisten in den Taschen beim letzten Blick, je Sorte ("u" = Undermine)
local chest          -- offene oder eben geschlossene Truhe: { guid, ids, rec, closedAt }
local chestRecs = {}  -- Truhen dieser Sitzung nach GUID (zweimal geoeffnet = eine Truhe)
local lastCast       -- letzter eigener Zauber mit Ziel: { target, spell, at }
local foreign = false -- offenes Beutefenster gehoert zu Gegner oder Fundstelle
local recent = {}      -- eigene Beute der letzten Sekunden ohne erkannte Kiste (Auffangnetz)
local bankOpen = false
local otherUse        -- Zeitpunkt, zu dem ein anderer Gegenstand benutzt wurde

local known = {}
for _, id in ipairs(Crates.ITEM_IDS) do known[id] = true end

local function NameOf(id)
    if not (C_Item and C_Item.GetItemInfo) then return nil end
    local ok, name = pcall(C_Item.GetItemInfo, id)
    return ok and type(name) == "string" and name ~= "" and name or nil
end

-- Ist das so eine Kiste? Bekannte Nummern oder derselbe Name.
function Crates.IsCrate(id)
    id = tonumber(id)
    if not id then return false end
    if known[id] then return true end
    local name = NameOf(id)
    if not name then return false end
    for _, k in ipairs(Crates.ITEM_IDS) do
        if NameOf(k) == name then
            known[id] = true
            Crates.ITEM_IDS[#Crates.ITEM_IDS + 1] = id
            return true
        end
    end
    return false
end

-- Sorte einer Kiste: "u" fuer die aus Undermine, sonst die Gegenstandsnummer
local function KindOf(id) return Crates.IsCrate(id) and "u" or tonumber(id) end

-- Wie oft liegen diese Gegenstaende in den Taschen (ohne Bank)?
local function CountItems(ids)
    if C_Item and C_Item.GetItemCount then
        local sum, all = 0, true
        for id in pairs(ids) do
            local ok, n = pcall(C_Item.GetItemCount, id)
            n = ok and tonumber(Plain(n))
            if n then sum = sum + n else all = false end
        end
        if all then return sum end
    end
    if not (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemInfo) then return nil end
    local sum = 0
    for bag = 0, 5 do
        local ok, slots = pcall(C_Container.GetContainerNumSlots, bag)
        for slot = 1, (ok and tonumber(slots)) or 0 do
            local ok2, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
            if ok2 and type(info) == "table" and ids[tonumber(Plain(info.itemID)) or 0] then
                sum = sum + (tonumber(info.stackCount) or 1)
            end
        end
    end
    return sum
end

function Crates.BagCount() return CountItems(known) end

local function CountOf(kind)
    if kind == "u" then return CountItems(known) end
    return CountItems({ [kind] = true })
end
Crates.CountOf = CountOf

local function HasLoot(op) return next(op.rec.items) ~= nil or (op.rec.gold or 0) > 0 end

local function Active()
    if foreign or not cur then return nil end
    if Clock() - cur.last > Crates.WINDOW then return nil end
    return cur
end
Crates.IsOpening = function() return Active() ~= nil end

local function AddTo(rec, id, count)
    rec.items[id] = (rec.items[id] or 0) + count
    -- Marktpreis von heute merken (seit 1.15.0), fuer den Vergleich mit dem Erloes
    local price = _G.GrindkeepAuktion and _G.GrindkeepAuktion.Price(id)
    if price and not (rec.p and rec.p[id]) then
        rec.p = rec.p or {}
        rec.p[id] = price
    end
end

-- Benutzte, aber nie bestaetigte Kisten aufraeumen: ein Fund, der durch
-- schnelles Klicken dort gelandet ist, gehoert zur Kiste davor.
local function Prune()
    local now = Clock()
    for i = #pending, 1, -1 do
        local op = pending[i]
        if now - op.last > Crates.PENDING then
            table.remove(pending, i)
            if HasLoot(op) and lastSaved and lastSaved.kind == op.kind and op.at - lastSaved.last <= Crates.PENDING then
                for id, n in pairs(op.rec.items) do AddTo(lastSaved.rec, id, n) end
                lastSaved.rec.gold = (lastSaved.rec.gold or 0) + (op.rec.gold or 0)
                Changed()
            end
            if cur == op then cur = nil end
        end
    end
end

local function Remember(id, name)
    local m = Meta()
    m[id] = m[id] or {}
    if name and name ~= "" then m[id].name = name end
    if C_Item and C_Item.GetItemInfo then
        local ok, iname, _, quality = pcall(C_Item.GetItemInfo, id)
        if ok and iname then m[id].name = iname m[id].q = quality or m[id].q end
    end
end

local function Begin(kind)
    if not Enabled() then return end
    Prune()
    local now = Clock()
    if counts[kind] == nil then counts[kind] = CountOf(kind) end
    if kind ~= "u" then Remember(kind) end
    if cur and cur.kind == kind and not cur.confirmed and not HasLoot(cur) and now - cur.last <= Crates.PENDING then
        cur.last = now -- Doppelklick auf dieselbe Kiste
        return
    end
    cur = { kind = kind, rec = { t = time(), n = 0, items = {}, gold = 0, c = kind ~= "u" and kind or nil }, at = now, last = now }
    pending[#pending + 1] = cur
    if C_Timer and C_Timer.After then C_Timer.After(Crates.PENDING + 1, Prune) end
end

local function Confirm(op)
    local store = CharCrates()
    if not store then return end
    if not op.confirmed then
        op.confirmed = true
        store.list[#store.list + 1] = op.rec
        Fold(store)
        for i, p in ipairs(pending) do
            if p == op then table.remove(pending, i) break end
        end
    end
    op.rec.n = op.rec.n + 1
    op.last = Clock()
    lastSaved = op
end

function Crates._FromRecent()
    local now = Clock()
    local op
    for _, e in ipairs(recent) do
        if now - e.at <= 3 then
            op = op or { kind = "u", rec = { t = time(), n = 0, items = {}, gold = 0 }, at = e.at, last = now }
            AddTo(op.rec, e.id, e.n)
        end
    end
    recent = {}
    if op then cur = op end
    return op
end

-- Nach jeder Taschenaenderung: liegt von einer Sorte eine Kiste weniger drin?
local function CheckKind(kind)
    local n = CountOf(kind)
    if not n then return false end
    local before = counts[kind]
    counts[kind] = n
    if not before or n >= before or not Enabled() then return false end
    Prune()
    local changed = false
    for _ = 1, before - n do
        local op, first
        for _, p in ipairs(pending) do
            if p.kind == kind then
                first = first or p
                if HasLoot(p) then op = p break end
            end
        end
        op = op or first
        if not op and cur and cur.kind == kind and Clock() - cur.last <= Crates.WINDOW then op = cur end
        -- Auffangnetz: eine Kiste ist weg und gerade kam eigene Beute, aber
        -- weder Klick noch Beutefenster waren zu erkennen
        if not op and kind == "u" and not bankOpen then op = Crates._FromRecent() end
        if not op then break end
        Confirm(op)
        changed = true
    end
    return changed
end

function Crates.CheckBags()
    if counts.u == nil then counts.u = CountOf("u") end
    local changed = false
    for kind in pairs(counts) do changed = CheckKind(kind) or changed end
    if changed then Changed() end
end

-- Ein Gegenstand aus den Taschen wurde benutzt. box = true: man kann ihn oeffnen
function Crates.OnUse(id, box)
    id = tonumber(Plain(id))
    if not id then return end
    if box or Crates.IsCrate(id) then
        otherUse = nil
        foreign = false
        Begin(KindOf(id))
    else
        otherUse = Clock()
    end
end

-- Beutefenster: woher kommt der Inhalt?
-- Rueckgabe: "item" oder "world", dazu die GUID
local function LootSource()
    if type(GetLootSourceInfo) ~= "function" then return nil end
    local ok, guid = pcall(GetLootSourceInfo, 1)
    guid = ok and Plain(guid) or nil
    if type(guid) ~= "string" then return nil end
    local kind = guid:match("^(%a+)%-")
    if kind == "Item" then return "item", guid end
    if kind == "Creature" or kind == "GameObject" or kind == "Vehicle" or kind == "Player" or kind == "Corpse" then return "world", guid end
    return nil
end

-- ------------------------------------------------------------
-- Truhen in Dungeons und Schlachtzuegen (seit 1.13.0)
-- ------------------------------------------------------------
-- Kraeuterkunde, Bergbau und Angeln: das sind Fundstellen, keine Truhen
local GATHER = {}
for _, id in ipairs({ 2366, 2368, 3570, 11993, 13614, 2575, 2576, 3564, 10248, 7620, 7731, 7732, 18248 }) do GATHER[id] = true end

local function InInstance()
    if not IsInInstance then return false end
    local ok, _, kind = pcall(IsInInstance)
    return ok and (kind == "party" or kind == "raid")
end

local function InstanceName()
    if GetInstanceInfo then
        local ok, name = pcall(GetInstanceInfo)
        name = ok and Plain(name) or nil
        if type(name) == "string" and name ~= "" then return name end
    end
    local ok, zone = pcall(GetRealZoneText)
    return ok and type(zone) == "string" and zone or "?"
end

-- Inhalt des offenen Fensters: Gegenstandsnummern und ob es eine Fundstelle ist
local function WindowItems()
    local ids, gather, quest, count = {}, false, 0, 0
    if not (GetNumLootItems and GetLootSlotLink) then return ids, false end
    local ok, n = pcall(GetNumLootItems)
    for slot = 1, ok and tonumber(Plain(n)) or 0 do
        local ok2, link = pcall(GetLootSlotLink, slot)
        link = ok2 and Plain(link) or nil
        local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
        if id then
            ids[id] = true
            count = count + 1
            local api = C_Item and C_Item.GetItemInfoInstant
            if api then
                local ok3, _, _, _, _, _, class, sub = pcall(api, id)
                if ok3 and class == 7 and (sub == 7 or sub == 9) then gather = true end -- Metall & Stein, Kraeuter
                if ok3 and class == 12 then quest = quest + 1 end
            end
        end
    end
    return ids, gather or (count > 0 and quest == count)
end

local function OnChestWindow(guid)
    if not Enabled() or not guid:match("^GameObject%-") or not InInstance() then chest = nil return end
    if chest and chest.guid == guid then
        chest.closedAt = nil
        for id in pairs((WindowItems())) do chest.ids[id] = true end
        return
    end
    chest = nil
    if IsFishingLoot then
        local ok, fishing = pcall(IsFishingLoot)
        if ok and fishing then return end
    end
    local cast = lastCast and Clock() - lastCast.at <= 15 and lastCast or nil
    if cast and GATHER[cast.spell] then return end
    local ids, gather = WindowItems()
    if gather then return end
    local object = tonumber(guid:match("^GameObject%-%d+%-%d+%-%d+%-%d+%-(%d+)"))
    local run = Farm and Farm.Current and Farm.Current()
    chest = { guid = guid, ids = ids, rec = chestRecs[guid] or {
        t = time(), n = 1, items = {}, gold = 0, o = object, name = cast and cast.target or nil,
        z = InstanceName(), w = run and run.dj and run.wing or nil, dj = run and run.dj or nil,
    } }
end

local function ChestOpen()
    if not chest then return nil end
    if chest.closedAt and Clock() - chest.closedAt > Crates.CHEST_AFTER then chest = nil end
    return chest
end

-- Gemerkt wird eine Truhe erst, wenn man selbst etwas daraus bekommt
local function SaveChest()
    if chestRecs[chest.guid] then return end
    local store = CharCrates()
    if not store then return end
    chestRecs[chest.guid] = chest.rec
    store.chests = store.chests or {}
    store.chests[#store.chests + 1] = chest.rec
    while #store.chests > Crates.KEEP_CHESTS do table.remove(store.chests, 1) end
end

-- Von Farm.lua, sobald der Fluegel eines Dungeonlaufs feststeht
function Crates.OnWing(dj, wing)
    local store = CharCrates()
    for i = #(store and store.chests or {}), 1, -1 do
        local rec = store.chests[i]
        if rec.dj ~= dj then break end
        rec.w = wing
    end
end

function Crates.OnLootWindow()
    local src, guid = LootSource()
    if src == "world" then
        foreign = true
        OnChestWindow(guid)
        return
    end
    if src ~= "item" then return end
    foreign, chest = false, nil
    if otherUse and Clock() - otherUse <= Crates.WINDOW then cur = nil return end -- etwas anderes geoeffnet
    if Active() then return end
    -- Kiste ohne Klick in die Tasche geoeffnet (Makro, Leiste): vorgemerkt,
    -- gezaehlt wird erst, wenn wirklich eine Kiste weniger da ist
    local id
    if C_Item and C_Item.GetItemIDByGUID then
        local ok, v = pcall(C_Item.GetItemIDByGUID, guid)
        id = ok and tonumber(Plain(v)) or nil
    end
    if id then Begin(KindOf(id)) elseif (counts.u or 0) > 0 then Begin("u") end
end

function Crates.OnLootClosed()
    foreign = false
    if chest then chest.closedAt = Clock() end
end

-- ------------------------------------------------------------
-- Beute aus dem Chat
-- ------------------------------------------------------------
local function Parse(message)
    if type(message) ~= "string" then return nil end
    for _, name in ipairs({ "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "LOOT_ITEM_SELF", "LOOT_ITEM_PUSHED_SELF" }) do
        local link, count = Texte.Read(name, message)
        if link then
            local id = tonumber(link:match("item:(%d+)"))
            if id then return id, tonumber(count) or 1, link:match("|h%[(.-)%]|h") end
        end
    end
    return nil
end
Crates.ParseLoot = Parse

function Crates.OnLoot(message)
    local op, box = Active(), ChestOpen()
    if not op and not box and (foreign or (counts.u or 0) <= 0) then return end
    local id, count, name = Parse(Plain(message))
    if not id then return end
    if box and not op then
        if not box.ids[id] then return end -- von einem Mitspieler, Gegner oder ausgewuerfelt
        AddTo(box.rec, id, count)
        SaveChest()
        Remember(id, name)
        Changed()
        return
    end
    if Crates.IsCrate(id) then return end
    if op then
        AddTo(op.rec, id, count)
        op.last = Clock()
    else
        local now = Clock()
        if #recent > 0 and now - recent[#recent].at > 3 then recent = {} end
        recent[#recent + 1] = { id = id, n = count, at = now }
    end
    Remember(id, name)
    if op and op.confirmed then Changed() end
end

-- Von Kasse.lua bei jeder Goldbuchung (Gold direkt aus der Kiste). true = gehoert zur Kiste
function Crates.OnMoney(delta, category)
    if not tonumber(delta) or delta <= 0 or (category ~= "loot" and category ~= "other") then return end
    local op = Active()
    if op then
        op.rec.gold = (op.rec.gold or 0) + delta
        op.last = Clock()
        if op.confirmed then Changed() end
        return true
    end
    local box = category == "loot" and ChestOpen()
    if box then
        box.rec.gold = (box.rec.gold or 0) + delta
        SaveChest()
        Changed()
    end
end

-- ============================================================
-- Obergrenze der Reals
-- ============================================================
function Crates.Cap()
    local meta = Kasse and Kasse.CurrencyMeta and Kasse.CurrencyMeta(Crates.REAL_ID)
    return meta and tonumber(meta.max) or Crates.CAP_FALLBACK
end

function Crates.Have()
    local c = Kasse and Kasse._CharData and Kasse._CharData()
    return c and c.cur and tonumber(c.cur[Crates.REAL_ID]) or 0
end

local function Say(msg)
    print("|cff2ecc71[Grindkeep]|r " .. msg)
end

-- Von Kasse.lua nach jeder Aenderung: qty = neuer Stand
function Crates.OnCurrency(id, delta, qty)
    if tonumber(id) ~= Crates.REAL_ID then return end
    qty = tonumber(qty) or Crates.Have()
    local store = CharCrates()
    if not store then return end
    local cap = Crates.Cap()
    if qty < cap - Crates.CAP_WARN then
        store.warned = nil
    elseif (tonumber(delta) or 0) > 0 and DB.GetSetting("realCapWarn") ~= false then
        -- je Stufe nur einmal: kurz davor (1) und voll (2)
        local level = qty >= cap and 2 or 1
        if (store.warned or 0) < level then
            store.warned = level
            if level == 2 then
                Say(string.format(L["CRATE_CAP_FULL"], qty, cap))
            else
                Say(string.format(L["CRATE_CAP_NEAR"], qty, cap, math.floor(qty / Crates.PRICE)))
            end
        end
    end
    Changed()
end

-- ============================================================
-- Auswertung
-- ============================================================
local function Unit(id, cache)
    if cache[id] == nil then
        local v = 0
        if Farm and Farm.UnitValue then
            local ok, u = pcall(Farm.UnitValue, id)
            if ok and tonumber(u) then v = u end
        end
        cache[id] = v
    end
    return cache[id]
end

-- Durchschnittliche Reals pro Tag dieses Charakters (nil = noch keine Daten)
function Crates.RealsPerDay()
    local c = Kasse and Kasse._CharData and Kasse._CharData()
    if not c then return nil end
    local sum, first = 0, nil
    for i = 0, Crates.AVG_DAYS - 1 do
        local d = c.days and c.days[(Kasse.DayKeyAgo(i))]
        if d then first = i end
        local e = d and d.cur and d.cur[Crates.REAL_ID]
        sum = sum + (e and tonumber(e.g) or 0)
    end
    if not first or sum <= 0 then return nil end
    return sum / (first + 1)
end

-- Gemeinsame Auswertung. each(c, add, addOld) liefert die Eintraege eines Charakters
local function Gather(period, scope, each)
    local days = tonumber(period)
    local fromKey = days and Kasse.DayKeyAgo(days - 1) or nil
    local prices, meta = {}, Meta()
    local r = { opened = 0, value = 0, gold = 0, items = {}, last = {}, best = nil }
    local byId = {}
    local function item(id)
        local e = byId[id]
        if not e then
            e = { id = id, n = 0, k = 0, name = meta[id] and meta[id].name, q = meta[id] and meta[id].q, unit = Unit(id, prices) }
            byId[id] = e
            r.items[#r.items + 1] = e
        end
        return e
    end
    for _, c in pairs(Kasse._CharsFor(scope) or {}) do
        if c.crates then
            each(c.crates, function(rec, i)
                if fromKey and Kasse.DayKey(rec.t) < fromKey then return end
                r.opened = r.opened + (rec.n or 1)
                r.gold = r.gold + (rec.gold or 0)
                local v = rec.gold or 0
                for id, n in pairs(rec.items or {}) do
                    local e = item(id)
                    e.n, e.k = e.n + n, e.k + 1
                    v = v + e.unit * n
                end
                local entry = { rec = rec, t = rec.t or 0, i = i, value = v, char = c.name }
                r.last[#r.last + 1] = entry
                -- beste Kiste nur aus einzeln erkannten Kisten
                if (rec.n or 1) == 1 and v > 0 and (not r.best or v > r.best.value) then r.best = entry end
            end, function(old)
                if days or not old then return end
                r.opened = r.opened + (old.n or 0)
                r.gold = r.gold + (old.gold or 0)
                for id, o in pairs(old.items or {}) do
                    local e = item(id)
                    e.n, e.k = e.n + (o.n or 0), e.k + (o.k or 0)
                end
            end)
        end
    end
    r.value = r.gold
    for _, e in ipairs(r.items) do
        e.value = e.unit * e.n
        e.chance = r.opened > 0 and math.min(1, e.k / r.opened) or 0
        r.value = r.value + e.value
    end
    table.sort(r.items, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        if a.n ~= b.n then return a.n > b.n end
        return a.id < b.id
    end)
    table.sort(r.last, function(a, b)
        if a.t ~= b.t then return a.t > b.t end
        return a.i > b.i
    end)
    r.perCrate = r.opened > 0 and r.value / r.opened or nil
    return r
end

-- period: "7", "30" (Tage inkl. heute) oder "all"; scope: "me", "all"
-- kind: nil = Kisten aus Undermine, "other" = alle anderen, sonst die Gegenstandsnummer
function Crates.Summary(period, scope, kind)
    local r = Gather(period, scope, function(store, add, addOld)
        if kind == nil then addOld(store.old) end
        for id, old in pairs(store.oldKinds or {}) do
            if kind == "other" or kind == id then addOld(old) end
        end
        for i, rec in ipairs(store.list or {}) do
            if rec.c == kind or (kind == "other" and rec.c) then add(rec, i) end
        end
    end)
    r.spent = r.opened * Crates.PRICE
    r.perReal = r.perCrate and r.perCrate / Crates.PRICE or nil
    return r
end

-- Alle anderen Kistensorten: { id, name, q, opened, value, perCrate, sell, better }
-- better: true = Oeffnen bringt im Schnitt mehr als ungeoeffnet verkaufen
function Crates.Kinds(period, scope)
    local seen, list, meta, prices = {}, {}, Meta(), {}
    local function see(id)
        if not id or seen[id] then return end
        seen[id] = true
        local s = Crates.Summary(period, scope, id)
        if s.opened <= 0 then return end
        local sell = Unit(id, prices)
        list[#list + 1] = { id = id, name = meta[id] and meta[id].name, q = meta[id] and meta[id].q, opened = s.opened,
            value = s.value, perCrate = s.perCrate, sell = sell, better = s.perCrate > sell, last = s.last[1] and s.last[1].t or 0 }
    end
    for _, c in pairs(Kasse._CharsFor(scope) or {}) do
        for id in pairs(c.crates and c.crates.oldKinds or {}) do see(id) end
        for _, rec in ipairs(c.crates and c.crates.list or {}) do see(rec.c) end
    end
    table.sort(list, function(a, b)
        if a.opened ~= b.opened then return a.opened > b.opened end
        if a.value ~= b.value then return a.value > b.value end
        return a.id < b.id
    end)
    return list
end

-- Truhen: label = nil fuer alle, sonst nur dieser Dungeon oder Fluegel
local function ChestLabel(rec)
    local W = _G.GrindkeepWeek
    if W and W.RunLabel then return W.RunLabel({ wing = rec.w, zone = rec.z }, L) end
    return rec.w or rec.z or "?"
end
Crates.ChestLabel = ChestLabel

function Crates.Chests(period, scope, label)
    return Gather(period, scope, function(store, add)
        for i, rec in ipairs(store.chests or {}) do
            if not label or ChestLabel(rec) == label then add(rec, i) end
        end
    end)
end

-- Truhen je Dungeon: { label, opened, value, perCrate, last }
function Crates.ChestGroups(period, scope)
    local seen, list = {}, {}
    for _, c in pairs(Kasse._CharsFor(scope) or {}) do
        for _, rec in ipairs(c.crates and c.crates.chests or {}) do
            local label = ChestLabel(rec)
            if not seen[label] then
                seen[label] = true
                local s = Crates.Chests(period, scope, label)
                if s.opened > 0 then
                    list[#list + 1] = { label = label, opened = s.opened, value = s.value, perCrate = s.perCrate, last = s.last[1].t }
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        return a.label < b.label
    end)
    return list
end

-- Angebote von Pix Xizzix fuer diesen Charakter. perReal: Kupfer je Real (oder nil)
function Crates.Offers(perReal)
    local have, perDay = Crates.Have(), Crates.RealsPerDay()
    local _, class
    if UnitClass then _, class = UnitClass("player") end
    local list = {}
    for _, o in ipairs(Crates.OFFERS) do
        if not o.classes or o.classes[class] then
            local missing = math.max(0, o.price - have)
            list[#list + 1] = {
                key = o.key, price = o.price, missing = missing,
                worth = perReal and perReal * o.price or nil,
                days = (missing > 0 and perDay) and math.ceil(missing / perDay) or nil,
            }
        end
    end
    return list, have, perDay
end

function Crates.ItemMeta(id) return Meta()[id] end

-- ============================================================
-- Ereignisse
-- ============================================================
local frame = CreateFrame("Frame")
for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "BAG_UPDATE_DELAYED", "CHAT_MSG_LOOT", "LOOT_READY", "LOOT_OPENED", "LOOT_CLOSED",
    "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "UNIT_SPELLCAST_SENT" }) do
    pcall(frame.RegisterEvent, frame, ev)
end
frame:SetScript("OnEvent", function(_, event, message, target, _, spell)
    if event == "CHAT_MSG_LOOT" then
        Crates.OnLoot(message)
    elseif event == "BAG_UPDATE_DELAYED" then
        Crates.CheckBags()
    elseif event == "LOOT_READY" or event == "LOOT_OPENED" then
        Crates.OnLootWindow()
    elseif event == "LOOT_CLOSED" then
        Crates.OnLootClosed()
    elseif event == "UNIT_SPELLCAST_SENT" then
        if message == "player" then
            target = Plain(target)
            lastCast = { target = type(target) == "string" and target ~= "" and target or nil, spell = tonumber(Plain(spell)), at = Clock() }
        end
    elseif event == "BANKFRAME_OPENED" then
        bankOpen = true
    elseif event == "BANKFRAME_CLOSED" then
        bankOpen = false
    elseif event == "PLAYER_ENTERING_WORLD" then
        counts = { u = CountOf("u") }
    end
end)

-- Rechtsklick in der Tasche (auch Baganator und andere Taschen-Addons)
local function UsedSlot(bag, slot)
    if not (bag and slot and C_Container) then return end
    -- Beim Haendler, in der Bank, im Handel und in der Post heisst ein
    -- Rechtsklick verkaufen, einlagern oder anhaengen, nicht oeffnen
    if bankOpen or (Kasse and Kasse.IsTrading and Kasse.IsTrading(true)) then return end
    local id, box
    if C_Container.GetContainerItemInfo then
        local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
        if ok and type(info) == "table" then id, box = info.itemID, Plain(info.hasLoot) == true end
    end
    if not id and C_Container.GetContainerItemID then
        local ok, v = pcall(C_Container.GetContainerItemID, bag, slot)
        id = ok and v or nil
    end
    Crates.OnUse(id, box)
end
if hooksecurefunc and C_Container and C_Container.UseContainerItem then
    pcall(hooksecurefunc, C_Container, "UseContainerItem", UsedSlot)
end

-- Nur fuer Tests
Crates._UsedSlot = UsedSlot
Crates._Patterns = function(p) patterns = p end
Crates._Reset = function()
    pending, cur, lastSaved, counts, foreign, otherUse, patterns = {}, nil, nil, {}, false, nil, nil
    chest, chestRecs, lastCast = nil, {}, nil
    recent, bankOpen = {}, false
end
