--[[
    Grindkeep - Auktion.lua (seit 1.15.0)

    Verbindung mit dem Addon Auctionator, nur lesend. Einzige Ausnahme ist
    die Einkaufsliste, die man selbst per Klick anlegt (Auktion.MakeList).

    - Preis, Alter und Entzauber-Wert kommen aus der offiziellen
      Schnittstelle Auctionator.API.v1.
    - Fuer zwei Dinge gibt es dort nichts, sie kommen aus internen Daten:
      der Preisverlauf (Auctionator.Database:GetPriceHistory) und die eigenen
      Einstellpreise (AUCTIONATOR_POSTING_HISTORY). Beides wird nur gelesen,
      jeder Wert geprueft und jeder Aufruf abgesichert. Aendert Auctionator
      sein Format, fehlen diese Angaben, mehr passiert nicht.
    - Ohne Auctionator liefert alles nil, Grindkeep rechnet dann mit
      Haendlerpreisen weiter.

    Ueblicher Abschlag: Beim Einstellen sieht Auctionator zuerst nach dem
    guenstigsten Angebot. Der hoechste davon an diesem Tag (maxSeen) ist der
    Marktpreis, bevor die eigene Auktion ihn gedrueckt hat. Eigener Preis
    geteilt durch Marktpreis, davon der mittlere Wert, ergibt den Abschlag.
]]

local DB = _G.GrindkeepDatabase

local A = {}
_G.GrindkeepAuktion = A

A.CUT = 0.05            -- Gebuehr des Auktionshauses
A.DAYS = 21             -- so alt darf ein eigener Einstellpreis hoechstens sein
A.MIN_POSTS = 5         -- so viele braucht es mindestens fuer einen Abschlag
A.MIN_RATIO = 0.3       -- darunter und darueber: Tippfehler oder kein
A.MAX_RATIO = 1.5       -- vergleichbarer Marktpreis, zaehlt nicht mit
A.OLD_DAYS = 3          -- ab so vielen Tagen steht das Alter der Preise dabei
A.UNKNOWN_AGE = 22      -- Preis ohne Verlauf: aelter als drei Wochen
A.TREND_DAYS = 5        -- so viele fruehere Tage braucht der Preisverlauf
A.TREND = 0.15          -- ab 15 % Abstand gilt ein Preis als teuer oder billig
A.LIST = "Grindkeep"    -- Name der Einkaufsliste in Auctionator

local CALLER = "Grindkeep"

local function Plain(v)
    if type(issecretvalue) == "function" then
        local ok, secret = pcall(issecretvalue, v)
        if ok and secret then return nil end
    end
    return v
end

-- Nur echte, endliche Zahlen
local function Num(v)
    v = Plain(v)
    if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
    return v
end

-- Feld lesen, ohne dass eine fremde Metatabelle stoeren kann
local function Field(t, key)
    if type(t) ~= "table" then return nil end
    local ok, v = pcall(function() return t[key] end)
    return ok and v or nil
end

local function Root() return Plain(_G.Auctionator) end

local function Api(fn, ...)
    local f = Field(Field(Field(Root(), "API"), "v1"), fn)
    if type(f) ~= "function" then return nil end
    local ok, v = pcall(f, CALLER, ...)
    if ok then return Plain(v) end
    return nil
end

function A.Has(fn)
    return type(Field(Field(Field(Root(), "API"), "v1"), fn or "GetAuctionPriceByItemID")) == "function"
end

-- ============================================================
-- Preis und Alter
-- ============================================================
-- Zuletzt gesehener guenstigster Preis, vor Gebuehr
-- link: genauer Gegenstand, bei Ausruestung mit Endung oder Gegenstandsstufe
function A.Price(id, link)
    id = tonumber(id)
    if not id then return nil end
    local price = link and Num(Api("GetAuctionPriceByItemLink", link)) or Num(Api("GetAuctionPriceByItemID", id))
    return price and price > 0 and price or nil
end

-- Tage, seit Auctionator den Gegenstand zuletzt gesehen hat
function A.Age(id)
    id = tonumber(id)
    if not id then return nil end
    local age = Num(Api("GetAuctionAgeByItemID", id))
    return age and age >= 0 and age or nil
end

-- Alter des juengsten Preises unter diesen Gegenstaenden: so lange ist der
-- letzte Scan mindestens her. nil = keine Auktionspreise dabei
function A.ScanAge(ids)
    if not A.Has() then return nil end
    local best
    for id in pairs(ids or {}) do
        if A.Price(id) then
            local age = A.Age(id) or (A.Has("GetAuctionAgeByItemID") and A.UNKNOWN_AGE)
            if age and (not best or age < best) then best = age end
            if best == 0 then break end
        end
    end
    return best
end

-- ============================================================
-- Preisverlauf (interne Daten)
-- ============================================================
local function ScanDay(t)
    local zero = Num(Field(Field(Root(), "Constants"), "SCAN_DAY_0"))
    return zero and math.floor((t - zero) / 86400) or nil
end

local function History(key)
    local db = Field(Root(), "Database")
    local fn = Field(db, "GetPriceHistory")
    if type(fn) ~= "function" then return nil end
    local ok, list = pcall(fn, db, key)
    if not ok or type(list) ~= "table" then return nil end
    local out = {}
    for i = 1, #list do
        local e = list[i]
        local day, hi = Num(Field(e, "rawDay")), Num(Field(e, "maxSeen"))
        local lo = Num(Field(e, "minSeen")) or hi
        if day and hi and hi > 0 and lo > 0 then
            out[#out + 1] = { day = day, min = math.min(lo, hi), max = math.max(lo, hi), n = Num(Field(e, "available")) }
        end
    end
    table.sort(out, function(a, b) return a.day < b.day end)
    return out
end

-- Preise je Tag, aeltester zuerst: { { day, t, ago, min, max, n }, ... }
-- nil = Auctionator gibt keinen Verlauf her
function A.History(id)
    local list = tonumber(id) and History(tostring(id))
    local today = ScanDay(time())
    if not list or not today then return nil end
    for _, e in ipairs(list) do e.ago = math.max(0, today - e.day) end
    return list
end

local function Median(list)
    table.sort(list)
    local n = #list
    if n == 0 then return nil end
    if n % 2 == 1 then return list[(n + 1) / 2] end
    return (list[n / 2] + list[n / 2 + 1]) / 2
end

-- Ist der Preis gerade teuer oder billig?
-- { state = "high", "low", "normal", "few" oder "none", now, usual, diff, days, list }
function A.Trend(id)
    local list, now = A.History(id), A.Price(id)
    if not list or not now then return { state = "none", list = list or {}, now = now, days = 0 } end
    local before = {}
    for i, e in ipairs(list) do
        if i < #list then before[#before + 1] = (e.min + e.max) / 2 end
    end
    local r = { now = now, list = list, days = #before, state = "few" }
    if #before < A.TREND_DAYS then return r end
    r.usual = Median(before)
    r.diff = now / r.usual - 1
    r.state = r.diff >= A.TREND and "high" or (r.diff <= -A.TREND and "low" or "normal")
    return r
end

-- ============================================================
-- Ueblicher Abschlag aus den eigenen Einstellpreisen (interne Daten)
-- ============================================================
local discount, discountAt

local function Learn()
    local r = { value = 0, n = 0, items = 0, need = A.MIN_POSTS }
    local store = Plain(_G.AUCTIONATOR_POSTING_HISTORY)
    if type(store) ~= "table" or not A.Has() then return r end
    -- Ein Einstellen schreibt mehrere Schluessel. Gibt es zu einem Gegenstand
    -- genaue ("g:Nummer:Stufe", "gr:Nummer:Endung"), zaehlt der einfache nicht.
    local exact = {}
    for key in pairs(store) do
        local id = type(key) == "string" and key:match("^gr?:(%d+)")
        if id then exact[id] = true end
    end
    local now, ratios = time(), {}
    for key, posts in pairs(store) do
        local id = type(key) == "string" and (key:match("^gr?:(%d+)") or key:match("^(%d+)$"))
        if id and type(posts) == "table" and not (key == id and exact[id]) then
            local market
            local used = false
            for _, p in pairs(posts) do
                local price, t = Num(Field(p, "price")), Num(Field(p, "time"))
                if price and price > 0 and t and t <= now + 3600 and now - t <= A.DAYS * 86400 then
                    if not market then
                        market = {}
                        for _, e in ipairs(History(key) or {}) do market[e.day] = e.max end
                    end
                    local day = ScanDay(t)
                    -- Auctionator merkt sich den Tag beim Anmelden. Wer ueber
                    -- Mitternacht spielt, bucht noch auf den Tag davor.
                    local seen = day and (market[day] or market[day - 1])
                    local ratio = seen and price / seen
                    if ratio and ratio >= A.MIN_RATIO and ratio <= A.MAX_RATIO then
                        ratios[#ratios + 1] = ratio
                        used = true
                        if not r.from or t < r.from then r.from = t end
                        if not r.to or t > r.to then r.to = t end
                    end
                end
            end
            if used then r.items = r.items + 1 end
        end
    end
    r.n = #ratios
    if r.n >= A.MIN_POSTS then
        r.known = true
        r.value = math.max(0, math.min(1 - A.MIN_RATIO, 1 - Median(ratios)))
    end
    return r
end

-- { value = 0 bis 0,7, known, n = Einstellungen, items = Gegenstaende, from, to, need }
function A.Discount()
    local now = GetTime and GetTime() or 0
    if not discount or now - discountAt > 60 or now < discountAt then
        local ok, r = pcall(Learn)
        discount, discountAt = ok and r or { value = 0, n = 0, items = 0, need = A.MIN_POSTS }, now
    end
    return discount
end

-- Erwarteter Erloes je Stueck: Marktpreis minus Gebuehr minus ueblicher
-- Abschlag. Haendlerpreise gelten ohne Abzug.
function A.Expected(price, source)
    if source ~= "ah" then return price end
    return price * (1 - A.CUT) * (1 - A.Discount().value)
end

-- ============================================================
-- Entzaubern
-- ============================================================
local function ItemApi(fn, ...)
    local f = type(_G.C_Item) == "table" and _G.C_Item[fn]
    if type(f) ~= "function" then return nil end
    return select(2, pcall(f, ...))
end

-- Auctionators Rechnung fuer Forever laesst Material ohne Preis stillschweigend
-- weg und nennt dann einen zu kleinen Wert. Deshalb hier nachsehen, ob jedes
-- moegliche Material einen Preis hat. nil = laesst sich nicht pruefen
local function MaterialsPriced(link, class, quality)
    local C = Field(Root(), "Constants")
    local tables = Field(C, "DisenchantingProbability")
    if type(tables) ~= "table" then return nil end
    local keys = Field(C, "DisenchantingProbabilityKeys")
    local low, high = Field(keys, "LOW"), Field(keys, "HIGH")
    local level = Num(ItemApi("GetDetailedItemLevelInfo", link))
    local entries = Field(Field(tables, class), quality)
    if not low or not high or not level or type(entries) ~= "table" then return false end
    for _, e in pairs(entries) do
        local from, to = Num(Field(e, low)), Num(Field(e, high))
        if from and to and level >= from and level <= to then
            local any = false
            for x = 3, #e, 3 do
                if (Num(e[x]) or 1) > 0 then
                    if not A.Price(e[x + 2]) then return false end
                    any = true
                end
            end
            return any
        end
    end
    return false
end

-- Mittlerer Wert des Materials nach Gebuehr und Abschlag.
-- nil, "missing" = ein Materialpreis fehlt; nil, "none" = geht nicht
function A.Disenchant(link, class, quality)
    if type(link) ~= "string" or (class ~= 2 and class ~= 4) or not quality or quality < 2 or quality > 4 then return nil, "none" end
    if not A.Has("GetDisenchantPriceByItemLink") then return nil, "none" end
    local raw = Num(Api("GetDisenchantPriceByItemLink", link))
    if MaterialsPriced(link, class, quality) == false or not raw or raw <= 0 then return nil, "missing" end
    return A.Expected(raw, "ah"), nil, raw
end

-- ============================================================
-- Einkaufsliste (nur per Klick)
-- ============================================================
-- Eine Liste gleichen Namens wird von Auctionator ersetzt. Grindkeep ersetzt
-- nur seine eigene: alles, was darin steht, stammt vom letzten Mal.
local function Mine(items, last)
    local known = {}
    for _, s in ipairs(type(last) == "table" and last or {}) do known[s] = true end
    for _, s in ipairs(items) do if not known[s] then return false end end
    return true
end

local function FreeName()
    local last = DB.GetSetting("auctionList")
    last = type(last) == "table" and last or {}
    for i = 1, 20 do
        local name = i == 1 and A.LIST or (A.LIST .. " " .. i)
        local items = Api("GetShoppingListItems", name) -- gibt es sie nicht, meldet Auctionator einen Fehler
        if type(items) ~= "table" or Mine(items, last[name]) then return name end
    end
    return nil
end

function A.CanList()
    return A.Has("CreateShoppingList") and A.Has("ConvertToSearchString") and A.Has("GetShoppingListItems")
end

-- entries: { { name, n }, ... }. Rueckgabe: Name der Liste oder nil und der
-- Grund ("combat", "missing", "empty", "failed"), Zahl der Eintraege, Ausgelassene
function A.MakeList(entries)
    if type(InCombatLockdown) == "function" and InCombatLockdown() then return nil, "combat" end
    if not A.CanList() then return nil, "missing" end
    local terms, skipped = {}, {}
    for _, e in ipairs(entries or {}) do
        local n = math.ceil(tonumber(e.n) or 0)
        if n > 0 then
            local term
            -- diese Zeichen trennen in Auctionator die Felder
            if type(e.name) == "string" and e.name ~= "" and not e.name:find('[;^"]') then
                term = Api("ConvertToSearchString", { searchString = e.name, isExact = true, categoryKey = "", quantity = n })
            end
            if type(term) == "string" and term ~= "" then terms[#terms + 1] = term
            else skipped[#skipped + 1] = tostring(e.name or e.id or "?") end
        end
    end
    if #terms == 0 then return nil, "empty", 0, skipped end
    local name = FreeName()
    if not name then return nil, "failed", 0, skipped end
    Api("CreateShoppingList", name, terms)
    -- nachsehen, ob sie wirklich da ist
    local made = Api("GetShoppingListItems", name)
    if type(made) ~= "table" or #made < #terms then return nil, "failed", 0, skipped end
    local last = DB.GetSetting("auctionList")
    last = type(last) == "table" and last or {}
    last[name] = terms
    DB.SetSetting("auctionList", last)
    return name, nil, #terms, skipped
end

-- ============================================================
-- Neuer Scan
-- ============================================================
local listeners = {}
function A.OnUpdate(fn) listeners[#listeners + 1] = fn end
local function Updated()
    discount = nil
    for _, fn in ipairs(listeners) do pcall(fn) end
end
A._Updated = Updated

function A.Drafts() return DB.GetSetting("auctionDrafts") == true end

local frame = CreateFrame("Frame")
pcall(frame.RegisterEvent, frame, "PLAYER_ENTERING_WORLD")
frame:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_ENTERING_WORLD")
    -- Auctionator laedt seine Preise beim Anmelden, kurz warten
    local function run()
        Api("RegisterForDBUpdate", Updated)
        Updated()
    end
    if C_Timer and C_Timer.After then C_Timer.After(8, run) else run() end
end)

-- Nur fuer Tests
A._Reset = function() discount = nil end
