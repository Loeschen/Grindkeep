--[[
    Grindkeep - Markt.lua (seit 1.15.0)

    Fragen an die eigenen Taschen, Preise aus Auktion.lua:
    - Entzaubern oder verkaufen? (Berufe, Verzauberkunst)
    - Verkaufsliste und Einkaufsliste (Entwuerfe, Schalter in den Optionen)

    Hier wird nichts gespeichert und nichts verkauft.
]]

local L = _G.GrindkeepLocale
local DB = _G.GrindkeepDatabase
local Farm = _G.GrindkeepFarm
local Auktion = _G.GrindkeepAuktion
local Berufe = _G.GrindkeepBerufe

local M = {}
_G.GrindkeepMarkt = M

local function Plain(v)
    if type(issecretvalue) == "function" then
        local ok, secret = pcall(issecretvalue, v)
        if ok and secret then return nil end
    end
    return v
end

local function ItemApi(fn, ...)
    local f = type(_G.C_Item) == "table" and _G.C_Item[fn]
    if type(f) ~= "function" then return false end
    return pcall(f, ...)
end

-- Klasse eines Gegenstands (2 = Waffe, 4 = Ruestung, 12 = Quest)
local function ClassOf(id)
    local ok, _, _, _, _, _, class = ItemApi("GetItemInfoInstant", id)
    return ok and tonumber(Plain(class)) or nil
end

-- Echter Name oder nil, solange das Spiel ihn noch nicht kennt
local function NameOf(what)
    local ok, name, _, quality = ItemApi("GetItemInfo", what)
    name = ok and Plain(name) or nil
    return type(name) == "string" and name ~= "" and name or nil, ok and tonumber(Plain(quality)) or nil
end

-- Alles in den eigenen Taschen (ohne Bank), je Stapel ein Eintrag
local function Bags()
    local list = {}
    if type(_G.C_Container) ~= "table" or not C_Container.GetContainerNumSlots or not C_Container.GetContainerItemInfo then return list end
    local bags = { [0] = true, true, true, true, true }
    local St = _G.GrindkeepStorage
    if St and St._BagIds then
        local ok, own = pcall(St._BagIds)
        if ok and type(own) == "table" then bags = own end
    end
    for bag in pairs(bags) do
        local ok, slots = pcall(C_Container.GetContainerNumSlots, bag)
        for slot = 1, ok and tonumber(Plain(slots)) or 0 do
            local ok2, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
            if ok2 and type(info) == "table" then
                local id, n, link = tonumber(Plain(info.itemID)), tonumber(Plain(info.stackCount)) or 1, Plain(info.hyperlink)
                local bound = Plain(info.isBound)
                if id then
                    list[#list + 1] = { id = id, n = n, link = type(link) == "string" and link or nil,
                        bound = bound ~= false, q = tonumber(Plain(info.quality)) } -- unklar = gebunden
                end
            end
        end
    end
    return list
end

local function IsGear(class) return class == 2 or class == 4 end

-- Bester Weg, ein Stueck loszuwerden: Betrag und "ah" oder "vendor"
local function Best(id, link, bound)
    local _, source, vendor = Farm.VendorValue(id)
    local price = not bound and Auktion.Price(id, link) or nil
    local ah = price and Auktion.Expected(price, "ah")
    if ah and ah >= (vendor or 0) then return ah, "ah", price, vendor end
    if source then return vendor, "vendor", price, vendor end
    return nil, nil, price, nil
end

-- ============================================================
-- Verkaufsliste
-- ============================================================
-- Material fuer gelernte Rezepte der eigenen Charaktere auf diesem Realm
local function Needed()
    local need, known = {}, false
    local ok, list = pcall(Berufe.Recipes, "all", "all")
    for _, e in ipairs(ok and list or {}) do
        known = true
        for _, m in ipairs(e.r.reag or {}) do
            need[m.id] = true
            for _, alt in ipairs(m.alt or {}) do need[alt] = true end
        end
    end
    return need, known
end

-- { list = { { id, name, q, n, unit, value, where, price, vendor }, ... },
--   total, bound = Stueckarten gebunden, mats = fuer Berufe, recipes = true/false }
function M.SellList()
    local need, known = Needed()
    local r = { list = {}, total = 0, bound = 0, mats = 0, recipes = known }
    local byKey, seenBound, seenMat = {}, {}, {}
    for _, b in ipairs(Bags()) do
        local class = ClassOf(b.id)
        if b.bound or class == 12 then
            if not seenBound[b.id] then seenBound[b.id] = true r.bound = r.bound + 1 end
        elseif need[b.id] then
            if not seenMat[b.id] then seenMat[b.id] = true r.mats = r.mats + 1 end
        else
            -- Ausruestung mit Endung ("des Baeren") hat eigene Preise
            local link = IsGear(class) and b.link or nil
            local name, q = NameOf(link or b.id)
            local key = b.id .. ":" .. (link and name or "")
            local e = byKey[key]
            if not e then
                local unit, where, price, vendor = Best(b.id, link)
                if unit and unit > 0 then
                    e = { id = b.id, name = name or ("#" .. b.id), q = q or b.q, n = 0, unit = unit, where = where, price = price, vendor = vendor }
                    byKey[key] = e
                    r.list[#r.list + 1] = e
                end
            end
            if e then e.n = e.n + b.n end
        end
    end
    for _, e in ipairs(r.list) do
        e.value = e.unit * e.n
        r.total = r.total + e.value
    end
    table.sort(r.list, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        if a.name ~= b.name then return a.name < b.name end
        return a.id < b.id
    end)
    return r
end

-- ============================================================
-- Entzaubern oder verkaufen?
-- ============================================================
-- { { id, name, q, bound, sell, where, de, why, better }, ... }
-- better = "de", "ah", "vendor" oder nil (nicht vergleichbar)
function M.Disenchant()
    local list, seen = {}, {}
    for _, b in ipairs(Bags()) do
        local class = ClassOf(b.id)
        if IsGear(class) and b.link then
            local name, q = NameOf(b.link)
            q = q or b.q
            local key = b.link .. tostring(b.bound)
            if q and q >= 2 and q <= 4 and not seen[key] then
                seen[key] = true
                local sell, where, price = Best(b.id, b.link, b.bound)
                local de, why = Auktion.Disenchant(b.link, class, q)
                local e = { id = b.id, name = name or ("#" .. b.id), q = q, bound = b.bound, sell = sell, where = where, de = de, why = why }
                -- Ohne Auktionspreis ist nur bei Gebundenem klar, was Verkaufen bringt
                e.noPrice = not b.bound and not price
                if de and sell and not e.noPrice then e.better = de > sell and "de" or where
                elseif de and b.bound then e.better = "de" end
                list[#list + 1] = e
            end
        end
    end
    local function gain(e) return e.better and math.abs((e.de or 0) - (e.sell or 0)) or -1 end
    table.sort(list, function(a, b)
        local x, y = gain(a), gain(b)
        if x ~= y then return x > y end
        if a.name ~= b.name then return a.name < b.name end
        return a.id < b.id
    end)
    return list
end

-- ============================================================
-- Einkaufsliste an Auctionator
-- ============================================================
local function Say(msg) print("|cff2ecc71[Grindkeep]|r " .. msg) end

local function Send(entries)
    local name, why, n, skipped = Auktion.MakeList(entries)
    if name then Say(string.format(L["MARKT_LIST_DONE"], name, n)) else Say(L["MARKT_LIST_" .. why]) end
    if skipped and #skipped > 0 then Say(string.format(L["MARKT_LIST_SKIPPED"], table.concat(skipped, ", "))) end
    return name, why
end

-- need: Rueckgabe von Berufe.Need. Haendlerware bleibt weg, die gibt es
-- billiger beim Haendler
function M.ListFromNeed(need)
    local entries = {}
    for _, m in ipairs(need and need.list or {}) do
        if m.missing > 0 and not Berufe.VENDOR[m.id] then
            entries[#entries + 1] = { id = m.id, name = NameOf(m.id) or (Berufe._Store().names[m.id] or {}).n, n = m.missing }
        end
    end
    return Send(entries)
end

function M.ListFromCollect()
    local entries = {}
    for _, e in ipairs(DB.GetCollectList(false) or {}) do
        if not e.done and (tonumber(e.missing) or 0) > 0 then
            entries[#entries + 1] = { id = e.itemID, name = (e.itemID and NameOf(e.itemID)) or e.itemName, n = e.missing }
        end
    end
    return Send(entries)
end

function M.ListTip() return { L["MARKT_TO_AUCTIONATOR"], string.format(L["MARKT_LIST_TIP"], Auktion.LIST) } end
