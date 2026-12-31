--[[
    Grindkeep - Kasse.lua (seit 1.6.0)

    "Meine Kasse": was der eigene Charakter pro Tag an Gold einnimmt und
    ausgibt, woher es kommt und wohin es geht, und wie sich die Waehrungen
    (Ehre, Haendlergunst, Lorenhallreal usw.) pro Tag veraendern.

    Bewusst getrennt von den Gildendaten:
    - eigene SavedVariables (GrindkeepKasseDB), nichts davon geht in den
      Webseiten-Export oder an andere Gildenmitglieder,
    - abschaltbar (Einstellung "kasseEnabled"); aus = nichts wird
      mitgeschrieben und der Reiter verschwindet.

    So wird gezaehlt:
    - Gold: Bei jedem PLAYER_MONEY die Differenz zum letzten Stand. Woher
      sie kommt, verraet der gerade offene (oder eben geschlossene)
      Spielbereich: Haendler, Post, Auktionshaus, Handel, Gildenbank,
      Lehrer, Flugmeister, Questabgabe, Beute. Passt nichts, landet es
      unter "Sonstiges". Der eigene Anteil an der Beute der Gruppe kommt
      als Geld an, bevor das Spiel sagt, woher es ist. Seit 1.13.0 wird er
      deshalb umgebucht, sobald die Meldung da ist. Was sich waehrend der Abmeldung veraendert hat,
      wird nicht gezaehlt (beim Anmelden gilt der aktuelle Stand).
    - Waehrungen: Bestand jeder bekannten Waehrung nach jedem
      CURRENCY_DISPLAY_UPDATE mit dem letzten Stand vergleichen.
    - Der Tag wechselt mit dem taeglichen Reset (seit 1.15.3, Tag.lua).
]]

local DB = _G.GrindkeepDatabase
local Texte = _G.GrindkeepTexte
local Tag = _G.GrindkeepTag

local Kasse = {}
_G.GrindkeepKasse = Kasse

-- Reihenfolge = Reihenfolge in Listen bei gleichem Betrag
Kasse.IN_CATEGORIES = { "auction", "loot", "merchant", "quest", "mail", "trade", "guildbank", "other" }
Kasse.OUT_CATEGORIES = { "repair", "auction", "merchant", "taxi", "trainer", "mail", "trade", "guildbank", "other" }

local HONOR_ID = 1792       -- Ehre ist in Forever eine Waehrung (wie in Retail)
local REAL_ID = 3469        -- Angelaufener Lorenhallreal
local KEEP_DAYS = 400       -- aeltere Tage werden beim Anmelden entfernt
local AFTER_CLOSE = 3       -- Sekunden: Geld, das kurz nach dem Schliessen kommt, gehoert noch dazu
local AFTER_TAXI = 6        -- Flug: das Geld geht erst beim Abflug, das Fenster ist dann schon zu

-- ============================================================
-- Gespeicherte Daten
-- ============================================================
local function Store()
    if type(_G.GrindkeepKasseDB) ~= "table" then _G.GrindkeepKasseDB = {} end
    local s = _G.GrindkeepKasseDB
    s.version = s.version or 1
    s.chars = s.chars or {}
    s.currencies = s.currencies or {}
    return s
end

local function Now()
    return (GetTime and GetTime()) or 0
end

local function PlayerKey()
    local name = UnitName and UnitName("player")
    if type(name) ~= "string" or name == "" then return nil end
    local realm = (GetNormalizedRealmName and GetNormalizedRealmName())
        or (GetRealmName and GetRealmName()) or ""
    return name .. "-" .. tostring(realm), name
end

local function CharData()
    local key, name = PlayerKey()
    if not key then return nil end
    local s = Store()
    local c = s.chars[key]
    if not c then
        c = { name = name, days = {}, cur = {} }
        s.chars[key] = c
    end
    c.name = name
    local _, class = UnitClass and UnitClass("player")
    if type(class) == "string" then c.class = class end
    c.days = c.days or {}
    c.cur = c.cur or {}
    return c, key
end

-- Tagesschluessel "2026-12-08"; der Tag wechselt mit dem Reset (Tag.lua)
Kasse.DayKey = Tag.Key
Kasse.DayKeyAgo = Tag.Ago

local function Day(c, key)
    key = key or Kasse.DayKey()
    local d = c.days[key]
    if not d then
        d = { inn = {}, out = {}, cur = {} }
        c.days[key] = d
    end
    d.inn = d.inn or {}
    d.out = d.out or {}
    d.cur = d.cur or {}
    return d
end

local function Prune(c)
    local limit = Kasse.DayKeyAgo(KEEP_DAYS)
    for key in pairs(c.days) do
        if type(key) ~= "string" or key < limit then c.days[key] = nil end
    end
end

local function Enabled()
    return DB and DB.GetSetting and DB.GetSetting("kasseEnabled") ~= false
end
Kasse.Enabled = Enabled

-- ============================================================
-- Woher kommt das Geld? Offene Spielbereiche
-- ============================================================
local openSince, closedAt, eventAt = {}, {}, {}

local function Open(ctx) openSince[ctx] = Now(); closedAt[ctx] = nil end
local function Close(ctx)
    if openSince[ctx] then closedAt[ctx] = Now() end
    openSince[ctx] = nil
end
local function Mark(ctx) eventAt[ctx] = Now() end

local function Active(ctx, window)
    if openSince[ctx] then return true end
    local t = closedAt[ctx]
    return t ~= nil and Now() - t <= (window or AFTER_CLOSE)
end

local function Recent(ctx, window)
    local t = eventAt[ctx]
    return t ~= nil and Now() - t <= (window or AFTER_CLOSE)
end

-- Reparatur: Blizzards Reparaturmodus (Amboss-Zeiger) oder "Alles reparieren"
local function Repairing()
    if InRepairMode then
        local ok, on = pcall(InRepairMode)
        if ok and on then return true end
    end
    return Recent("repair", 2)
end

function Kasse.Classify(delta)
    local income = delta > 0
    if Active("trade") then return "trade" end
    if Active("auction") then return "auction" end
    if Active("guildbank") then return "guildbank" end
    if Active("mail") then
        if income and Recent("mailAuction", 5) then
            eventAt.mailAuction = nil -- gilt nur fuer diese eine Buchung
            return "auction"
        end
        return "mail"
    end
    if Active("merchant") then
        if not income and Repairing() then return "repair" end
        return "merchant"
    end
    if Active("trainer") then return income and "other" or "trainer" end
    if not income and Active("taxi", AFTER_TAXI) then return "taxi" end
    if income and (Active("quest") or Recent("quest")) then return "quest" end
    if income and (Active("loot") or Recent("loot")) then return "loot" end
    return "other"
end

-- ============================================================
-- Gold
-- ============================================================
local lastMoney -- nil = noch kein Ausgangsstand in dieser Sitzung

local function ReadMoney()
    if not GetMoney then return nil end
    local ok, m = pcall(GetMoney)
    if ok and type(m) == "number" then return m end
    return nil
end

function Kasse.AddMoney(delta, category, dayKey)
    if delta == 0 then return end
    local c = CharData()
    if not c then return end
    local d = Day(c, dayKey)
    local side = delta > 0 and d.inn or d.out
    side[category] = (side[category] or 0) + math.abs(delta)
end

-- ------------------------------------------------------------
-- Einnahmen ohne erkennbare Herkunft (seit 1.13.0)
-- Das Geld kommt oft einen Augenblick vor der Meldung, woher es ist
-- (Anteil an der Gruppenbeute, Questbelohnung). Es steht erst unter
-- "Sonstiges" und wird umgebucht, wenn die passende Meldung kommt. In
-- Dungeons und Schlachtzuegen gilt der Rest als Beute der Gruppe.
-- ------------------------------------------------------------
local UNSURE = 2 -- Sekunden
local unsure = {}

local function InGroupInstance()
    if not (IsInInstance and IsInGroup) then return false end
    local ok, _, kind = pcall(IsInInstance)
    if not ok or (kind ~= "party" and kind ~= "raid") then return false end
    local ok2, grouped = pcall(IsInGroup)
    return ok2 and grouped == true
end

local function Rebook(e, category)
    if e.done then return end
    e.done = true
    local c = CharData()
    local d = c and c.days[e.day]
    if not d or not d.inn or (d.inn.other or 0) < e.amount then return end
    d.inn.other = d.inn.other - e.amount
    if d.inn.other == 0 then d.inn.other = nil end
    d.inn[category] = (d.inn[category] or 0) + e.amount
    if category == "loot" and _G.GrindkeepFarm and _G.GrindkeepFarm.OnMoney then
        pcall(_G.GrindkeepFarm.OnMoney, e.amount, "loot")
    end
    if _G.GrindkeepKasseUI then _G.GrindkeepKasseUI.Refresh() end
end

local function OpenUnsure()
    local list, now = {}, Now()
    for i = #unsure, 1, -1 do
        if unsure[i].done then table.remove(unsure, i)
        elseif now - unsure[i].at <= UNSURE then table.insert(list, 1, unsure[i]) end
    end
    return list
end

-- amount = nil: Betrag nicht lesbar. true, wenn etwas umgebucht wurde
local function ClaimUnsure(amount, category)
    local list = OpenUnsure()
    if #list == 0 then return false end
    if not amount then
        Rebook(list[#list], category)
        return true
    end
    local sum = 0
    for _, e in ipairs(list) do
        if e.amount == amount then Rebook(e, category) return true end
        sum = sum + e.amount
    end
    if sum == amount then
        for _, e in ipairs(list) do Rebook(e, category) end
        return true
    end
    return false
end

local function AddUnsure(amount)
    local e = { amount = amount, at = Now(), day = Kasse.DayKey(), group = InGroupInstance() }
    unsure[#unsure + 1] = e
    if C_Timer and C_Timer.After then
        C_Timer.After(UNSURE + 0.5, function()
            if e.group and not e.done then Rebook(e, "loot") end
            e.done = true
        end)
    end
end

-- "Euer Anteil an der Beute betraegt 12 Silber, 5 Kupfer." -> 1205
local COIN_FORMATS = { { "GOLD_AMOUNT", 10000 }, { "SILVER_AMOUNT", 100 }, { "COPPER_AMOUNT", 1 } }
function Kasse.ParseMoney(text)
    if type(issecretvalue) == "function" then
        local ok, secret = pcall(issecretvalue, text)
        if ok and secret then return nil end
    end
    if type(text) ~= "string" then return nil end
    local sum, found = 0, false
    for _, f in ipairs(COIN_FORMATS) do
        local n = Texte.Read(f[1], text, true)
        if type(n) == "number" then sum, found = sum + n * f[2], true end
    end
    return found and sum or nil
end

local function OnMoney()
    local m = ReadMoney()
    if not m then return end
    local c = CharData()
    if c then c.money = m end
    if lastMoney == nil then lastMoney = m return end
    local delta = m - lastMoney
    lastMoney = m
    if delta == 0 or not Enabled() then return end
    local category = Kasse.Classify(delta)
    Kasse.AddMoney(delta, category)
    -- Farmrunde (seit 1.7.0): Gold aus Beute zaehlt zur Runde
    if _G.GrindkeepFarm and _G.GrindkeepFarm.OnMoney then pcall(_G.GrindkeepFarm.OnMoney, delta, category) end
    -- Kisten (seit 1.11.0): Gold direkt aus einer Kiste
    local crateMoney
    if _G.GrindkeepCrates then
        local ok, taken = pcall(_G.GrindkeepCrates.OnMoney, delta, category)
        crateMoney = ok and taken == true
    end
    if delta > 0 and category == "other" and not crateMoney then AddUnsure(delta) end
    if _G.GrindkeepKasseUI then _G.GrindkeepKasseUI.Refresh() end
end

-- ============================================================
-- Waehrungen
-- ============================================================
local currencyReady = false -- erster Durchlauf nach dem Anmelden = nur Ausgangsstand
local scanning = false      -- waehrend des Durchlaufs ausgeloeste Ereignisse nicht erneut auswerten
local lastListWalk          -- Zeitpunkt des letzten Gangs durch die ganze Waehrungsliste
local LIST_WALK_EVERY = 60  -- Sekunden; dazwischen reichen die bekannten Waehrungen

local function CurrencyAPI()
    return type(C_CurrencyInfo) == "table" and C_CurrencyInfo.GetCurrencyInfo and C_CurrencyInfo or nil
end

local function CurrencyInfo(id)
    local api = CurrencyAPI()
    if not api then return nil end
    local ok, info = pcall(api.GetCurrencyInfo, id)
    if ok and type(info) == "table" and type(info.name) == "string" and info.name ~= "" then return info end
    return nil
end

local function IdFromLink(api, index)
    if not api.GetCurrencyListLink then return nil end
    local ok, link = pcall(api.GetCurrencyListLink, index)
    if not ok or type(link) ~= "string" then return nil end
    if api.GetCurrencyIDFromLink then
        local ok2, id = pcall(api.GetCurrencyIDFromLink, link)
        if ok2 and tonumber(id) then return tonumber(id) end
    end
    return tonumber(link:match("currency:(%d+)"))
end

-- Alle Waehrungen aus der Waehrungsliste des Spiels. Eingeklappte
-- Abschnitte werden kurz aufgeklappt und danach wieder eingeklappt,
-- damit nichts uebersehen wird und die Liste so bleibt, wie der Spieler
-- sie eingestellt hat.
local function ListCurrencyIDs()
    local api = CurrencyAPI()
    local ids = {}
    if not (api and api.GetCurrencyListSize and api.GetCurrencyListInfo) then return ids end
    local collapsed = {}
    local i, guard = 1, 0
    while guard < 500 do
        guard = guard + 1
        local okSize, size = pcall(api.GetCurrencyListSize)
        if not okSize or type(size) ~= "number" or i > size then break end
        local ok, info = pcall(api.GetCurrencyListInfo, i)
        if ok and type(info) == "table" then
            if info.isHeader then
                if info.isHeaderExpanded == false and api.ExpandCurrencyList then
                    if pcall(api.ExpandCurrencyList, i, true) then table.insert(collapsed, i) end
                end
            else
                local id = IdFromLink(api, i)
                if id then ids[#ids + 1] = id end
            end
        end
        i = i + 1
    end
    if api.ExpandCurrencyList then
        for k = #collapsed, 1, -1 do pcall(api.ExpandCurrencyList, collapsed[k], false) end
    end
    return ids
end

local function RememberCurrency(id, info)
    local meta = Store().currencies
    meta[id] = meta[id] or {}
    meta[id].name = info.name
    if info.iconFileID then meta[id].icon = info.iconFileID end
    if tonumber(info.maxQuantity) and info.maxQuantity > 0 then meta[id].max = info.maxQuantity else meta[id].max = nil end
end

-- changedID/change: Angaben aus CURRENCY_DISPLAY_UPDATE (falls vorhanden),
-- damit auch die allererste Menge einer ganz neuen Waehrung zaehlt.
function Kasse.ScanCurrencies(changedID, change, walkList)
    if scanning then return end
    local c = CharData()
    if not c or not CurrencyAPI() then return end
    scanning = true
    local seen, ids = {}, {}
    local function add(id)
        id = tonumber(id)
        if id and not seen[id] then seen[id] = true ids[#ids + 1] = id end
    end
    for id in pairs(c.cur) do add(id) end
    -- Die ganze Liste (mit Auf- und Zuklappen) nur beim Anmelden und
    -- hoechstens einmal pro Minute; sonst reichen die bekannten Waehrungen
    -- und die, die das Ereignis selbst nennt.
    if walkList or not currencyReady or not lastListWalk or Now() - lastListWalk >= LIST_WALK_EVERY then
        lastListWalk = Now()
        local ok, list = pcall(ListCurrencyIDs)
        if ok then for _, id in ipairs(list) do add(id) end end
    end
    add(HONOR_ID)
    if changedID then add(changedID) end

    local changed = false
    local okLoop, err = pcall(function()
        for _, id in ipairs(ids) do
            local info = CurrencyInfo(id)
            local qty = info and tonumber(info.quantity)
            if info and qty then
                RememberCurrency(id, info)
                local before = c.cur[id]
                local delta
                if before ~= nil then
                    delta = qty - before
                elseif currencyReady and id == tonumber(changedID) and tonumber(change) then
                    delta = tonumber(change)
                end
                c.cur[id] = qty
                if currencyReady and delta and delta ~= 0 and Enabled() then
                    local cd = Day(c).cur
                    cd[id] = cd[id] or { g = 0, l = 0 }
                    if delta > 0 then cd[id].g = cd[id].g + delta else cd[id].l = cd[id].l - delta end
                    changed = true
                    -- Seit 1.9.0: Gewinne auch der laufenden Farmrunde zuordnen (Reals je Dungeonlauf)
                    if delta > 0 and _G.GrindkeepFarm and _G.GrindkeepFarm.OnCurrency then
                        pcall(_G.GrindkeepFarm.OnCurrency, id, delta)
                    end
                    -- Seit 1.11.0: Warnung vor der Obergrenze der Reals
                    if _G.GrindkeepCrates then pcall(_G.GrindkeepCrates.OnCurrency, id, delta, qty) end
                end
            end
        end
    end)
    currencyReady = true
    scanning = false
    if not okLoop then error(err, 0) end
    if changed and _G.GrindkeepKasseUI then _G.GrindkeepKasseUI.Refresh() end
end

-- ============================================================
-- Auswertung fuer die Anzeige
-- ============================================================
-- range: "today", "yesterday" oder Anzahl Tage (7, 30) inkl. heute
local function DayKeys(range)
    local keys = {}
    if range == "today" then
        keys[Kasse.DayKeyAgo(0)] = true
    elseif range == "yesterday" then
        keys[Kasse.DayKeyAgo(1)] = true
    else
        for i = 0, (tonumber(range) or 1) - 1 do keys[Kasse.DayKeyAgo(i)] = true end
    end
    return keys
end

local function CharsFor(scope)
    local s = Store()
    if scope == "all" then return s.chars end
    local key = PlayerKey()
    local out = {}
    if key and s.chars[key] then out[key] = s.chars[key] end
    return out
end

-- Summen fuer Zeitraum und Charaktere ("me" oder "all")
function Kasse.Summary(range, scope)
    local r = { inn = {}, out = {}, totalIn = 0, totalOut = 0, cur = {}, money = 0, chars = 0 }
    local keys = DayKeys(range)
    local mine = PlayerKey()
    for key, c in pairs(CharsFor(scope)) do
        r.chars = r.chars + 1
        if key == mine then
            r.money = r.money + (ReadMoney() or c.money or 0)
        else
            r.money = r.money + (tonumber(c.money) or 0)
        end
        for id, qty in pairs(c.cur or {}) do
            r.cur[id] = r.cur[id] or { g = 0, l = 0, have = 0 }
            r.cur[id].have = r.cur[id].have + (tonumber(qty) or 0)
        end
        for dayKey, d in pairs(c.days or {}) do
            if keys[dayKey] then
                for cat, v in pairs(d.inn or {}) do
                    r.inn[cat] = (r.inn[cat] or 0) + v
                    r.totalIn = r.totalIn + v
                end
                for cat, v in pairs(d.out or {}) do
                    r.out[cat] = (r.out[cat] or 0) + v
                    r.totalOut = r.totalOut + v
                end
                for id, e in pairs(d.cur or {}) do
                    r.cur[id] = r.cur[id] or { g = 0, l = 0, have = 0 }
                    r.cur[id].g = r.cur[id].g + (e.g or 0)
                    r.cur[id].l = r.cur[id].l + (e.l or 0)
                end
            end
        end
    end
    r.net = r.totalIn - r.totalOut
    return r
end

-- Gewinn pro Tag, aeltester Tag zuerst: { { key, time, net }, ... }
function Kasse.Daily(days, scope)
    local list = {}
    local chars = CharsFor(scope)
    for i = days - 1, 0, -1 do
        local key, t = Kasse.DayKeyAgo(i)
        local net = 0
        for _, c in pairs(chars) do
            local d = c.days and c.days[key]
            if d then
                for _, v in pairs(d.inn or {}) do net = net + v end
                for _, v in pairs(d.out or {}) do net = net - v end
            end
        end
        list[#list + 1] = { key = key, time = t, net = net, today = i == 0 }
    end
    return list
end

function Kasse.CurrencyMeta(id)
    return Store().currencies[id]
end

function Kasse.PlayerName()
    local _, name = PlayerKey()
    return name
end

-- ============================================================
-- Ereignisse
-- ============================================================
-- Seit 1.15.3: einmalig die Reals der letzten Tage dem richtigen Tag zuordnen
local function FixOldDays()
    if not Tag.FixOld(Store(), REAL_ID) and C_Timer and C_Timer.After then
        C_Timer.After(5, function()
            Tag.FixOld(Store(), REAL_ID, true)
            if _G.GrindkeepKasseUI then _G.GrindkeepKasseUI.Refresh() end
        end)
    end
end

local frame = CreateFrame("Frame")
local function Reg(ev) return pcall(frame.RegisterEvent, frame, ev) end

local SIMPLE = {
    MERCHANT_SHOW = { "merchant", true }, MERCHANT_CLOSED = { "merchant", false },
    MAIL_SHOW = { "mail", true }, MAIL_CLOSED = { "mail", false },
    AUCTION_HOUSE_SHOW = { "auction", true }, AUCTION_HOUSE_CLOSED = { "auction", false },
    TRADE_SHOW = { "trade", true }, TRADE_CLOSED = { "trade", false },
    TRAINER_SHOW = { "trainer", true }, TRAINER_CLOSED = { "trainer", false },
    TAXIMAP_OPENED = { "taxi", true }, TAXIMAP_CLOSED = { "taxi", false },
    GUILDBANKFRAME_OPENED = { "guildbank", true }, GUILDBANKFRAME_CLOSED = { "guildbank", false },
    LOOT_OPENED = { "loot", true }, LOOT_CLOSED = { "loot", false },
    QUEST_COMPLETE = { "quest", true }, QUEST_FINISHED = { "quest", false },
}

-- Neuere Clients melden die meisten Fenster ueber den Interaktions-
-- Manager. Die Nummern kommen aus Enum, nicht fest im Code.
local INTERACTION = {
    Merchant = "merchant", MailInfo = "mail", Auctioneer = "auction", TradePartner = "trade",
    Trainer = "trainer", TaxiNode = "taxi", GuildBanker = "guildbank", ProfessionsTrainer = "trainer",
}
local function InteractionContext(kind)
    local enum = type(Enum) == "table" and Enum.PlayerInteractionType
    if type(enum) ~= "table" then return nil end
    for name, ctx in pairs(INTERACTION) do
        if enum[name] ~= nil and enum[name] == kind then return ctx end
    end
    return nil
end

frame:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        if ... == "Grindkeep" then Store() end
        return
    end
    if event == "PLAYER_ENTERING_WORLD" then
        FixOldDays()
        local c = CharData()
        if c then Prune(c) end
        lastMoney = ReadMoney()
        if c and lastMoney then c.money = lastMoney end
        if C_Timer and C_Timer.After then
            C_Timer.After(3, function() Kasse.ScanCurrencies(nil, nil, true) end)
        else
            Kasse.ScanCurrencies(nil, nil, true)
        end
        return
    end
    if event == "PLAYER_MONEY" then OnMoney() return end
    if event == "CURRENCY_DISPLAY_UPDATE" then
        local id, _, change = ...
        if currencyReady then Kasse.ScanCurrencies(tonumber(id), tonumber(change)) end
        return
    end
    if event == "CHAT_MSG_MONEY" then
        if not ClaimUnsure(Kasse.ParseMoney((...)), "loot") then Mark("loot") end
        return
    end
    if event == "QUEST_TURNED_IN" then
        local _, _, reward = ...
        reward = tonumber(reward)
        if not (reward and reward > 0 and ClaimUnsure(reward, "quest")) then Mark("quest") end
        return
    end
    local s = SIMPLE[event]
    if s then
        if s[2] then Open(s[1]) else Close(s[1]) end
        return
    end
    if event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" or event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        local ctx = InteractionContext(...)
        if ctx then
            if event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then Open(ctx) else Close(ctx) end
        end
    end
end)

Reg("ADDON_LOADED")
Reg("PLAYER_ENTERING_WORLD")
Reg("PLAYER_MONEY")
Reg("CURRENCY_DISPLAY_UPDATE")
Reg("CHAT_MSG_MONEY")
Reg("QUEST_TURNED_IN")
Reg("PLAYER_INTERACTION_MANAGER_FRAME_SHOW")
Reg("PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
for ev in pairs(SIMPLE) do Reg(ev) end

-- "Alles reparieren" und Geld aus Auktionshaus-Post erkennen
if hooksecurefunc then
    if RepairAllItems then pcall(hooksecurefunc, "RepairAllItems", function() Mark("repair") end) end
    local function MailTaken(index)
        if GetInboxInvoiceInfo and index then
            local ok, invoiceType = pcall(GetInboxInvoiceInfo, index)
            -- "seller" = Verkaufserloes; "buyer" (gekaufte Ware) bringt kein Geld
            if ok and invoiceType and invoiceType ~= "buyer" then Mark("mailAuction") end
        end
    end
    if TakeInboxMoney then pcall(hooksecurefunc, "TakeInboxMoney", MailTaken) end
    if AutoLootMailItem then pcall(hooksecurefunc, "AutoLootMailItem", MailTaken) end
end

-- Ist gerade (oder war eben) ein Haendler, die Post, das Auktionshaus, ein
-- Handel, die Gildenbank oder eine Questabgabe offen? Dann sind neue
-- Gegenstaende gekauft, geschickt oder Belohnung, keine Beute.
-- onlyOpen = true: nur, solange das Fenster wirklich offen ist
function Kasse.IsTrading(onlyOpen)
    for _, ctx in ipairs({ "merchant", "mail", "auction", "trade", "guildbank", "quest" }) do
        if openSince[ctx] or (not onlyOpen and Active(ctx)) then return true end
    end
    return not onlyOpen and Recent("quest") or false
end

-- Seit 1.9.0: alles, was der eigene Charakter lootet, pro Tag zaehlen
-- (auch ausserhalb von Farmrunden), fuer die Wochenbilanz
function Kasse.AddItem(id, count, name, quality)
    id = tonumber(id)
    if not id or not Enabled() then return end
    local c = CharData()
    if not c then return end
    -- Ab hier zaehlt Beute pro Tag; aeltere Farmrunden ergaenzt Week.lua
    if not c.itemsSince then c.itemsSince = time() end
    local d = Day(c)
    d.items = d.items or {}
    local e = d.items[id]
    if not e then
        e = { n = 0 }
        d.items[id] = e
    end
    e.n = e.n + (tonumber(count) or 1)
    if type(name) == "string" and name ~= "" then e.name = name end
    if quality then e.q = quality end
end

-- Fuer Farm.lua: Daten des eigenen Charakters
Kasse._CharData = function() return (CharData()) end
-- Fuer Week.lua (seit 1.9.0): Charaktere fuer "me" oder "all"
Kasse._CharsFor = function(scope) return CharsFor(scope) end

-- Nur fuer Tests
Kasse._Reset = function()
    lastMoney, currencyReady, scanning, lastListWalk = nil, false, false, nil
    openSince, closedAt, eventAt = {}, {}, {}
    unsure = {}
end
Kasse._Open, Kasse._Close, Kasse._Mark = Open, Close, Mark
