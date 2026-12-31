--[[
    Grindkeep - Stats.lua (seit 1.10.0)

    Rechenteil des Reiters "Statistik" (Anzeige: StatsUI.lua). Alles stammt
    aus den gespeicherten Gildenbank-Vorgaengen, dem Bestand und dem
    Bankgold der aktuellen Gilde:
    - Kacheln: Bankgold, Gold rein/raus, Gegenstaende rein/raus, knapp/leer
    - Reichweite: wie lange der Bestand beim Verbrauch des Zeitraums reicht
    - Bankgold-Verlauf pro Kalenderwoche. Seit 1.10.0 merkt sich Grindkeep
      das Bankgold bei jedem Bankbesuch (Database.RecordBankMoney); fuer
      Wochen davor wird es rueckwaerts aus den Gold-Vorgaengen berechnet
      und als "ungefaehr" markiert.
    - Bestenliste (Gold eingezahlt, Gegenstaende eingezahlt, Geben minus
      Nehmen), Twinks beim Main
    - Aktivitaet nach Wochentag und Uhrzeit

    Wichtig: Grindkeep kennt nur Vorgaenge, die jemand mit Grindkeep aus dem
    Bank-Log gelesen hat. Das Spiel zeigt nur die letzten Eintraege je Fach,
    Luecken sind also moeglich.
]]

local DB = _G.GrindkeepDatabase

local Stats = {}
_G.GrindkeepStats = Stats

Stats.PERIODS = { ["4w"] = 28, ["12w"] = 84, all = nil }
Stats.SHORT_DAYS = 7        -- reicht weniger als so viele Tage = knapp
Stats.MIN_WITHDRAWALS = 2   -- so viele Entnahmen braucht ein Gegenstand fuer die Reichweite
Stats.MAX_WEEKS = 16        -- hoechstens so viele Wochen im Bankgold-Verlauf

local DAY = 86400

-- Entnahme von Gold: alles ausser Einzahlung (Abheben, Reparatur, Fachkauf)
local GOLD_OUT = { withdraw = true, withdrawal = true, repair = true, withdrawForTab = true, buyTab = true }

local function Now() return DB.Now() end

local function IsDeposit(tx) return tx.action == "deposit" end
local function IsItemOut(tx) return tx.action == "withdraw" or tx.action == "withdrawal" end

local function Main(name)
    if not name then return "?" end
    if DB.GetMain then
        local ok, m = pcall(DB.GetMain, name)
        if ok and m then return m end
    end
    return name
end

-- Montag 00:00 (Ortszeit) der Woche von t
function Stats.WeekStart(t)
    local d = date("*t", t)
    local wd = (d.wday + 5) % 7 -- Montag = 0 ... Sonntag = 6
    return time({ year = d.year, month = d.month, day = d.day - wd, hour = 0, min = 0, sec = 0 })
end

-- Kalenderwoche nach ISO 8601 (Woche mit dem Donnerstag zaehlt)
function Stats.IsoWeek(t)
    local d = date("*t", t)
    local wd = (d.wday + 5) % 7 -- Montag = 0
    local thursday = time({ year = d.year, month = d.month, day = d.day - wd + 3, hour = 12 })
    local th = date("*t", thursday)
    return math.floor((th.yday - 1) / 7) + 1, th.year
end

-- Wochentag 1 = Montag ... 7 = Sonntag
function Stats.Weekday(t)
    local d = date("*t", t)
    return (d.wday + 5) % 7 + 1, d.hour
end

-- Beginn des Zeitraums und seine Laenge in Tagen. Die Laenge endet nie vor
-- den ersten Daten, sonst waere der Verbrauch pro Woche zu niedrig.
local function Since(periodKey, txs)
    local first
    for _, tx in ipairs(txs) do
        if tx.ts and (not first or tx.ts < first) then first = tx.ts end
    end
    local days = Stats.PERIODS[periodKey]
    local dataDays = first and math.max(1, (Now() - first) / DAY) or 1
    if days then return Now() - days * DAY, math.min(days, dataDays) end
    if not first then return Now(), 1 end
    return first, dataDays
end

-- Bankgold zum Zeitpunkt t: gemerkter Stand aus derselben Woche, sonst
-- rueckwaerts aus den Gold-Vorgaengen nach t gerechnet (ungefaehr).
local function MoneyAt(g, txs, t, weekStart)
    local best
    for _, e in pairs(g.bankMoneyHist or {}) do
        if type(e) == "table" and e.at and e.at <= t and e.at >= weekStart and (not best or e.at > best.at) then
            best = e
        end
    end
    if g.bankMoneyAt and g.bankMoney and g.bankMoneyAt <= t and g.bankMoneyAt >= weekStart
        and (not best or g.bankMoneyAt > best.at) then
        best = { m = g.bankMoney, at = g.bankMoneyAt }
    end
    if best then return best.m, false end
    if not (g.bankMoney and g.bankMoneyAt) then return nil end
    -- vom letzten bekannten Stand rueckwaerts bis t
    local m = g.bankMoney
    for _, tx in ipairs(txs) do
        if tx.kind == "gold" and tx.ts and tx.ts > t and tx.ts <= g.bankMoneyAt then
            local a = tonumber(tx.amount) or 0
            if IsDeposit(tx) then m = m - a elseif GOLD_OUT[tx.action] then m = m + a end
        end
    end
    -- Stand nach t, aber vor dem gemerkten Stand: vorwaerts ist nichts zu tun
    if t > g.bankMoneyAt then
        for _, tx in ipairs(txs) do
            if tx.kind == "gold" and tx.ts and tx.ts > g.bankMoneyAt and tx.ts <= t then
                local a = tonumber(tx.amount) or 0
                if IsDeposit(tx) then m = m + a elseif GOLD_OUT[tx.action] then m = m - a end
            end
        end
    end
    return math.max(0, m), true
end

local function BankHistory(g, txs, since, periodKey)
    local now = Now()
    local firstTs
    for _, tx in ipairs(txs) do
        if tx.ts and (not firstTs or tx.ts < firstTs) then firstTs = tx.ts end
    end
    local thisWeek = Stats.WeekStart(now)
    local weeks
    if periodKey == "4w" then weeks = 6
    elseif periodKey == "12w" then weeks = 12
    else weeks = math.floor((thisWeek - Stats.WeekStart(since)) / (7 * DAY) + 0.5) + 1 end
    weeks = math.max(1, math.min(Stats.MAX_WEEKS, weeks))
    local list = {}
    for i = weeks - 1, 0, -1 do
        local ws = Stats.WeekStart(thisWeek - i * 7 * DAY + DAY) -- +1 Tag gegen Sommerzeit-Versatz
        local we = (i == 0) and now or (Stats.WeekStart(ws + 8 * DAY) - 1)
        local m, approx = MoneyAt(g, txs, we, ws)
        -- Wochen vor den ersten Daten: unbekannt statt geraten
        if approx and firstTs and we < firstTs then m = nil end
        local kw = Stats.IsoWeek(ws + 3 * DAY)
        list[#list + 1] = { start = ws, stop = we, money = m, approx = approx, kw = kw, current = i == 0 }
    end
    return list
end

local function Reach(txs, since, windowDays)
    local out = {}
    for _, tx in ipairs(txs) do
        if tx.kind == "item" and tx.itemID and IsItemOut(tx) and (tx.ts or 0) >= since then
            local e = out[tx.itemID]
            if not e then
                e = { id = tx.itemID, name = tx.itemName, link = tx.itemLink, q = tx.itemQuality, taken = 0, count = 0, last = 0 }
                out[tx.itemID] = e
            end
            e.taken = e.taken + (tonumber(tx.count) or 1)
            e.count = e.count + 1
            if (tx.ts or 0) > e.last then e.last = tx.ts end
            e.name = e.name or tx.itemName
        end
    end
    local list, short = {}, 0
    for id, e in pairs(out) do
        if e.count >= Stats.MIN_WITHDRAWALS then
            local total, bank, storage = 0, 0, 0
            if DB.GetTotalCount then
                local ok, t, b, s = pcall(DB.GetTotalCount, id)
                if ok then total, bank, storage = t or 0, b or 0, s or 0 end
            end
            e.stock, e.bank, e.storage = total, bank, storage
            e.perDay = e.taken / windowDays
            e.perWeek = e.perDay * 7
            e.days = e.perDay > 0 and (total / e.perDay) or nil
            e.empty = total <= 0
            if e.empty or (e.days and e.days < Stats.SHORT_DAYS) then short = short + 1 end
            list[#list + 1] = e
        end
    end
    -- Knappe und leere zuerst, darunter das, was am meisten verbraucht wird
    -- (Gromsblut fuer 2 Tage ist wichtiger als eine leere Kassette, die
    -- einmal pro Woche genommen wird). Danach nach Reichweite.
    for _, e in ipairs(list) do e.short = e.empty or (e.days or 0) < Stats.SHORT_DAYS end
    table.sort(list, function(a, b)
        if a.short ~= b.short then return a.short end
        if a.short then
            if a.perDay ~= b.perDay then return a.perDay > b.perDay end
        elseif (a.days or 0) ~= (b.days or 0) then
            return (a.days or 0) < (b.days or 0)
        end
        return (a.name or "") < (b.name or "")
    end)
    return list, short
end

local function Board(txs, since)
    local per = {}
    local tg, ti = 0, 0
    for _, tx in ipairs(txs) do
        if (tx.ts or 0) >= since and tx.player then
            local m = Main(tx.player)
            local e = per[m]
            if not e then
                e = { name = m, goldIn = 0, goldOut = 0, itemsIn = 0, itemsOut = 0 }
                per[m] = e
            end
            if tx.kind == "gold" then
                local a = tonumber(tx.amount) or 0
                if IsDeposit(tx) then e.goldIn = e.goldIn + a tg = tg + a
                elseif GOLD_OUT[tx.action] then e.goldOut = e.goldOut + a end
            elseif tx.kind == "item" then
                local c = tonumber(tx.count) or 1
                if IsDeposit(tx) then e.itemsIn = e.itemsIn + c ti = ti + c
                elseif IsItemOut(tx) then e.itemsOut = e.itemsOut + c end
            end
        end
    end
    local all = {}
    for _, e in pairs(per) do
        e.goldNet = e.goldIn - e.goldOut
        e.itemsNet = e.itemsIn - e.itemsOut
        all[#all + 1] = e
    end
    local function sorted(field, keep)
        local l = {}
        for _, e in ipairs(all) do if keep(e) then l[#l + 1] = e end end
        table.sort(l, function(a, b)
            if a[field] ~= b[field] then return a[field] > b[field] end
            return a.name < b.name
        end)
        return l
    end
    return {
        gold = sorted("goldIn", function(e) return e.goldIn > 0 end),
        items = sorted("itemsIn", function(e) return e.itemsIn > 0 end),
        net = (function()
            local l = {}
            for _, e in ipairs(all) do
                if e.goldIn + e.goldOut + e.itemsIn + e.itemsOut > 0 then l[#l + 1] = e end
            end
            table.sort(l, function(a, b)
                if a.goldNet ~= b.goldNet then return a.goldNet > b.goldNet end
                if a.itemsNet ~= b.itemsNet then return a.itemsNet > b.itemsNet end
                return a.name < b.name
            end)
            return l
        end)(),
        totalGold = tg, totalItems = ti,
    }
end

local function Activity(txs, since)
    local days, hours = {}, {}
    for i = 1, 7 do days[i] = 0 hours[i] = {} end
    local hourTotal = {}
    for _, tx in ipairs(txs) do
        if tx.ts and tx.ts >= since and tx.action ~= "move" then
            local wd, h = Stats.Weekday(tx.ts)
            days[wd] = days[wd] + 1
            hours[wd][h] = (hours[wd][h] or 0) + 1
            hourTotal[h] = (hourTotal[h] or 0) + 1
        end
    end
    local peakDay, peakHour
    for i = 1, 7 do if days[i] > 0 and (not peakDay or days[i] > days[peakDay]) then peakDay = i end end
    for h, n in pairs(hourTotal) do
        if not peakHour or n > hourTotal[peakHour] or (n == hourTotal[peakHour] and h < peakHour) then peakHour = h end
    end
    -- die drei staerksten Stunden je Tag (fuer den Tooltip)
    local top = {}
    for i = 1, 7 do
        local l = {}
        for h, n in pairs(hours[i]) do l[#l + 1] = { h = h, n = n } end
        table.sort(l, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.h < b.h end)
        top[i] = { l[1], l[2], l[3] }
    end
    return { days = days, top = top, peakDay = peakDay, peakHour = peakHour }
end

-- Alles fuer die Ansicht. periodKey: "4w", "12w" oder "all"
function Stats.Summary(periodKey)
    if not Stats.PERIODS[periodKey] and periodKey ~= "all" then periodKey = "4w" end
    local g = DB.GetGuildData and DB.GetGuildData()
    if not g then return nil end
    local txs = g.transactions or {}
    local since, windowDays = Since(periodKey, txs)
    local s = { period = periodKey, since = since, days = windowDays, txCount = 0,
        goldIn = 0, goldOut = 0, itemsIn = 0, itemsOut = 0 }
    local first, takenBy = nil, {}
    for _, tx in ipairs(txs) do
        if tx.ts and (not first or tx.ts < first) then first = tx.ts end
        if (tx.ts or 0) >= since then
            s.txCount = s.txCount + 1
            if tx.kind == "gold" then
                local a = tonumber(tx.amount) or 0
                if IsDeposit(tx) then s.goldIn = s.goldIn + a elseif GOLD_OUT[tx.action] then s.goldOut = s.goldOut + a end
            elseif tx.kind == "item" then
                local c = tonumber(tx.count) or 1
                if IsDeposit(tx) then s.itemsIn = s.itemsIn + c
                elseif IsItemOut(tx) then
                    s.itemsOut = s.itemsOut + c
                    if tx.itemID then
                        local e = takenBy[tx.itemID] or { name = tx.itemName, n = 0 }
                        e.n = e.n + c
                        takenBy[tx.itemID] = e
                    end
                end
            end
        end
    end
    s.firstData = first
    for _, e in pairs(takenBy) do
        if not s.mostTaken or e.n > s.mostTaken.n or (e.n == s.mostTaken.n and (e.name or "") < (s.mostTaken.name or "")) then
            s.mostTaken = e
        end
    end
    s.bankMoney, s.bankMoneyAt = g.bankMoney, g.bankMoneyAt
    s.weeks = BankHistory(g, txs, since, periodKey)
    -- Veraenderung der letzten 7 Tage und Stand zum Beginn des Zeitraums
    if g.bankMoney then
        local weekAgo = MoneyAt(g, txs, Now() - 7 * DAY, Now() - 7 * DAY + 1)
        if weekAgo then s.weekChange = g.bankMoney - weekAgo end
        local atStart = MoneyAt(g, txs, since, since + 1)
        s.moneyAtStart = atStart
    end
    s.reach, s.short = Reach(txs, since, windowDays)
    s.board = Board(txs, since)
    s.activity = Activity(txs, since)
    local scan = DB.GetLastLogScan and DB.GetLastLogScan()
    s.lastScan = scan and scan.at or g.bankMoneyAt
    return s
end
