--[[
    Nachgebautes Auctionator fuer die Tests (seit 1.15.0): gleiche Namen,
    gleiche Rueckgaben und gleiche Fehler wie Version 360, soweit Grindkeep
    sie benutzt. Kein Code aus Auctionator.

        local AU = require("auctionator")
        AU.Install()                     leere Preisdatenbank
        AU.Scan(id, preis, vorTagen)     ein Scan sieht diesen Preis
        AU.Post(key, preis, vorTagen)    eigene Auktion eingestellt
        AU.Remove()                      Addon ist nicht installiert
]]

local AU = { calls = {} }
local ZERO = os.time({ year = 2020, month = 1, day = 1, hour = 0 })
local function today() return math.floor((time() - ZERO) / 86400) end

local function verify(caller) assert(type(caller) == "string" and caller ~= "", "callerID fehlt") end

function AU.Install()
    AU.calls, AU.lists, AU.updates = {}, {}, {}
    local db = {}
    AU.db = db
    local Database = { db = db }
    function Database:GetPrice(key) return self.db[key] and self.db[key].m end
    function Database:GetPriceHistory(key)
        local e, out, days = self.db[key], {}, {}
        if not e then return {} end
        for day in pairs(e.h) do days[#days + 1] = tonumber(day) end
        table.sort(days, function(a, b) return a > b end)
        for _, day in ipairs(days) do
            local k = tostring(day)
            out[#out + 1] = { date = k, rawDay = day, minSeen = e.l[k] or e.h[k], maxSeen = e.h[k], available = e.a[k] }
        end
        return out
    end
    local function call(name) AU.calls[name] = (AU.calls[name] or 0) + 1 end
    local v1 = {}
    function v1.GetAuctionPriceByItemID(caller, id)
        verify(caller) assert(type(id) == "number", "Usage")
        call("price")
        return Auctionator.Database and Auctionator.Database:GetPrice(tostring(id)) or nil
    end
    function v1.GetAuctionPriceByItemLink(caller, link)
        verify(caller) assert(type(link) == "string", "Usage")
        return Auctionator.Database and Auctionator.Database:GetPrice(link:match("item:(%d+)")) or nil
    end
    function v1.GetAuctionAgeByItemID(caller, id)
        verify(caller) assert(type(id) == "number", "Usage")
        local list = Auctionator.Database and Auctionator.Database:GetPriceHistory(tostring(id)) or {}
        return list[1] and today() - list[1].rawDay or nil
    end
    function v1.GetDisenchantPriceByItemLink(caller, link)
        verify(caller) assert(type(link) == "string", "Usage")
        return AU.disenchant and AU.disenchant[tonumber(link:match("item:(%d+)"))]
    end
    function v1.RegisterForDBUpdate(caller, fn) verify(caller) assert(type(fn) == "function") AU.updates[#AU.updates + 1] = fn end
    function v1.ConvertToSearchString(caller, t)
        assert(type(t) == "table" and type(t.searchString) == "string", "Usage")
        return (t.isExact and '"' .. t.searchString .. '"' or t.searchString) .. ";" .. (t.categoryKey or "") .. ";;;;;;;;;;;;" .. (t.quantity or "")
    end
    function v1.CreateShoppingList(caller, name, items)
        verify(caller) assert(type(name) == "string" and type(items) == "table", "Usage")
        call("create")
        AU.lists[name] = {}
        for i, s in ipairs(items) do AU.lists[name][i] = s end
    end
    function v1.GetShoppingListItems(caller, name)
        verify(caller) assert(AU.lists[name], "List does not exist: " .. tostring(name))
        local out = {}
        for i, s in ipairs(AU.lists[name]) do out[i] = s end
        return out
    end
    _G.Auctionator = { API = { v1 = v1 }, Database = Database, Constants = { SCAN_DAY_0 = ZERO } }
    _G.AUCTIONATOR_POSTING_HISTORY = { __dbversion = 1 }
end

function AU.Remove() _G.Auctionator, _G.AUCTIONATOR_POSTING_HISTORY = nil, nil end

-- wie DatabaseMixin:SetPrice: m = zuletzt gesehen, h/l = hoechster und niedrigster guenstigster Preis des Tages
function AU.Scan(id, price, ago)
    local key, day = tostring(id), tostring(today() - (ago or 0))
    local e = AU.db[key] or { l = {}, h = {}, a = {}, m = 0 }
    AU.db[key] = e
    e.m = price
    if not e.h[day] or price > e.h[day] then e.h[day] = price end
    if price < e.h[day] and (not e.l[day] or price < e.l[day]) then e.l[day] = price end
    e.a[day] = 10
end

function AU.Post(key, price, ago)
    key = tostring(key)
    local list = AUCTIONATOR_POSTING_HISTORY[key] or {}
    AUCTIONATOR_POSTING_HISTORY[key] = list
    list[#list + 1] = { price = price, quantity = 1, bidPrice = 0, time = time() - (ago or 0) * 86400 }
end

function AU.Updated() for _, fn in ipairs(AU.updates) do fn() end end

return AU
