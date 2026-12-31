--[[
    Grindkeep - Week.lua (seit 1.9.0)

    Daten fuer die Ansicht "Wochenbilanz" im Reiter "Meine Kasse":
    - Lorenhallreals (oder eine andere Waehrung) im Zeitraum, pro Tag und
      gegen ein Wochenziel,
    - Reals je Dungeon aus den Dungeonlaeufen (Farm.lua): ab 1.9.0 merkt
      sich jede Runde ihre Waehrungsgewinne (run.cur) und bei
      DungeonJournal den Fluegel (run.wing, z. B. "Stratholme: Undead"),
    - alles Gesammelte pro Tag (Kasse.AddItem, auch ausserhalb von
      Farmrunden), nach Beruf sortierbar, mit Vergleich zum Zeitraum davor,
    - Gold eingenommen/ausgegeben im Zeitraum.

    Zeitraeume: "week" = heute und die 6 Tage davor, "last" = die 7 Tage
    davor, "4w" = heute und die 27 Tage davor. Verglichen wird immer mit
    dem gleich langen Zeitraum direkt davor.

    Nur Auswertung, hier wird nichts gespeichert.
]]

local DB = _G.GrindkeepDatabase
local Texte = _G.GrindkeepTexte
local Kasse = _G.GrindkeepKasse
local Farm = _G.GrindkeepFarm

local Week = {}
_G.GrindkeepWeek = Week

Week.REAL_ID = 3469          -- Angelaufener Lorenhallreal (Tarnished Undermine Real)
Week.MAX_DUNGEONS = 5        -- so viele Dungeons stehen in der Liste, der Rest wird zusammengefasst
Week.DEFAULT_GOAL = 110

-- DungeonJournal-Fluegel -> Schluessel in Locale.lua
Week.WING_KEYS = {
    ["Stratholme: Living"] = "WEEK_WING_STRAT_LIVE",
    ["Stratholme: Undead"] = "WEEK_WING_STRAT_UD",
    ["Lower Blackrock Spire"] = "WEEK_WING_LBRS",
    ["Upper Blackrock Spire"] = "WEEK_WING_UBRS",
    ["Dire Maul: East"] = "WEEK_WING_DM_EAST",
    ["Dire Maul: West"] = "WEEK_WING_DM_WEST",
    ["Dire Maul: North"] = "WEEK_WING_DM_NORTH",
}

local PERIODS = {
    week = { from = 0, len = 7 },
    last = { from = 7, len = 7 },
    ["4w"] = { from = 0, len = 28 },
}

function Week.Goal()
    local g = tonumber(DB.GetSetting("realGoal"))
    if not g or g < 1 then g = Week.DEFAULT_GOAL end
    return math.floor(g)
end

function Week.SetGoal(n)
    n = Texte.Number(n)
    if not n or n < 1 or n > 100000 then return false end
    DB.SetSetting("realGoal", math.floor(n))
    return true
end

-- Tagesschluessel eines Zeitraums, aeltester zuerst: { { key, time, ago }, ... }
local function DaysOf(from, len)
    local list = {}
    for i = from + len - 1, from, -1 do
        local key, t = Kasse.DayKeyAgo(i)
        list[#list + 1] = { key = key, time = t, ago = i }
    end
    return list
end

function Week.Period(periodKey)
    local p = PERIODS[periodKey] or PERIODS.week
    return DaysOf(p.from, p.len), DaysOf(p.from + p.len, p.len), p
end

-- Beruf eines Gegenstands: "skin" (Leder, Baelge, Schuppen), "herb", "cloth" oder "other"
local CATEGORY_CACHE = {}
function Week.Category(id)
    id = tonumber(id)
    if not id then return "other" end
    if CATEGORY_CACHE[id] then return CATEGORY_CACHE[id] end
    local cat = "other"
    local api = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if api then
        local ok, _, _, _, _, _, classID, subclassID = pcall(api, id)
        if ok and classID == 7 then
            if subclassID == 6 then cat = "skin"
            elseif subclassID == 9 then cat = "herb"
            elseif subclassID == 5 then cat = "cloth" end
        end
        if ok and classID ~= nil then CATEGORY_CACHE[id] = cat end
    end
    return cat
end

-- Anzeigename eines Laufs: Fluegel (DungeonJournal) oder Zone
function Week.RunLabel(run, L)
    local key = run and run.wing and Week.WING_KEYS[run.wing]
    if key and L then return L[key] end
    if run and type(run.wing) == "string" and run.wing ~= "" then return run.wing end
    return (run and run.zone) or "?"
end

local function Chars(scope)
    if Kasse._CharsFor then return Kasse._CharsFor(scope) or {} end
    local c = Kasse._CharData and Kasse._CharData()
    return c and { me = c } or {}
end

local function SumDays(chars, days)
    local r = { reals = 0, perDay = {}, inn = 0, out = 0, items = {}, cur = {} }
    local wanted = {}
    for i, d in ipairs(days) do
        wanted[d.key] = i
        r.perDay[i] = { key = d.key, time = d.time, ago = d.ago, reals = 0, net = 0, items = {} }
    end
    for _, c in pairs(chars) do
        for key, d in pairs(c.days or {}) do
            local idx = wanted[key]
            if idx then
                local e = d.cur and d.cur[Week.REAL_ID]
                local g = e and tonumber(e.g) or 0
                r.reals = r.reals + g
                r.perDay[idx].reals = r.perDay[idx].reals + g
                for id, ce in pairs(d.cur or {}) do
                    r.cur[id] = (r.cur[id] or 0) + (tonumber(ce.g) or 0)
                end
                local day = r.perDay[idx]
                for _, v in pairs(d.inn or {}) do r.inn = r.inn + v day.net = day.net + v end
                for _, v in pairs(d.out or {}) do r.out = r.out + v day.net = day.net - v end
                for id, it in pairs(d.items or {}) do
                    day.items[id] = (day.items[id] or 0) + (tonumber(it.n) or 0)
                    local t = r.items[id]
                    if not t then
                        t = { n = 0 }
                        r.items[id] = t
                    end
                    t.n = t.n + (tonumber(it.n) or 0)
                    t.name = t.name or it.name
                    t.q = t.q or it.q
                end
            end
        end
    end
    -- Beute vor 1.9.0 gab es nur in Farmrunden: diese Runden ergaenzen,
    -- solange sie vor dem Beginn der Tageszaehlung liegen (sonst doppelt)
    for _, c in pairs(chars) do
        local since = tonumber(c.itemsSince)
        local f = c.farm
        local runs = {}
        if f then
            for _, run in ipairs(f.runs or {}) do runs[#runs + 1] = run end
            if f.current then runs[#runs + 1] = f.current end
        end
        for _, run in ipairs(runs) do
            local st = tonumber(run.start)
            if st and (not since or st < since) and wanted[Kasse.DayKey(st)] then
                for id, it in pairs(run.items or {}) do
                    local t = r.items[id]
                    if not t then
                        t = { n = 0 }
                        r.items[id] = t
                    end
                    t.n = t.n + (tonumber(it.n) or 0)
                    t.name = t.name or it.name
                    t.q = t.q or it.q
                end
            end
        end
    end
    r.net = r.inn - r.out
    return r
end

-- Letzter taeglicher Reset (Epoch) und die Quelle "game" oder "fallback"
Week.LastDailyReset = _G.GrindkeepTag.LastReset

-- Dungeonlaeufe im Zeitraum, gruppiert nach Dungeon/Fluegel, zuletzt gelaufen zuerst
local function Dungeons(chars, days, L)
    local wanted = {}
    for _, d in ipairs(days) do wanted[d.key] = true end
    local resetAt = Week.LastDailyReset()
    local groups, order = {}, {}
    local function add(run)
        if type(run) ~= "table" or not run.dj or not run.start then return end
        local key = Kasse.DayKey(run.start)
        if not wanted[key] then return end
        local label = Week.RunLabel(run, L)
        local g = groups[label]
        if not g then
            g = { label = label, runs = 0, known = 0, reals = 0, last = 0, today = false, bosses = 0 }
            groups[label] = g
            order[#order + 1] = g
        end
        g.runs = g.runs + 1
        local r = run.cur and tonumber(run.cur[Week.REAL_ID])
        if run.cur then
            g.known = g.known + 1
            g.reals = g.reals + (r or 0)
        end
        if run.start > g.last then g.last = run.start end
        if run.start >= resetAt then g.today = true end
        g.bosses = g.bosses + (tonumber(run.bosses) or 0)
    end
    for _, c in pairs(chars) do
        local f = c.farm
        if f then
            if f.current then add(f.current) end
            for _, run in ipairs(f.runs or {}) do add(run) end
        end
    end
    table.sort(order, function(a, b)
        if a.last ~= b.last then return a.last > b.last end
        return a.label < b.label
    end)
    local shown, rest = {}, { count = 0, runs = 0, reals = 0, known = 0 }
    for i, g in ipairs(order) do
        g.avg = g.known > 0 and (g.reals / g.known) or nil
        if i <= Week.MAX_DUNGEONS then
            shown[#shown + 1] = g
        else
            rest.count = rest.count + 1
            rest.runs = rest.runs + g.runs
            rest.reals = rest.reals + g.reals
            rest.known = rest.known + g.known
        end
    end
    return shown, rest
end

-- Alles fuer die Ansicht. periodKey: "week", "last", "4w"; scope: "me", "all"
function Week.Summary(periodKey, scope, L)
    local days, prevDays, p = Week.Period(periodKey)
    local chars = Chars(scope)
    local cur = SumDays(chars, days)
    local prev = SumDays(chars, prevDays)
    local weeks = p.len / 7
    local goal = Week.Goal() * weeks
    local best
    for _, d in ipairs(cur.perDay) do
        if not best or d.reals > best.reals then best = d end
    end
    -- Gesammelt mit Wert und Vergleich
    local items = {}
    local valueTotal = 0
    for id, it in pairs(cur.items) do
        local unit = 0
        if Farm and Farm.UnitValue then
            local ok, u = pcall(Farm.UnitValue, id)
            if ok and tonumber(u) then unit = u end
        end
        local prevN = prev.items[id] and prev.items[id].n or 0
        local e = { id = id, name = it.name, q = it.q, n = it.n, prev = prevN, diff = it.n - prevN,
            unit = unit, value = unit * it.n, cat = Week.Category(id) }
        valueTotal = valueTotal + e.value
        items[#items + 1] = e
    end
    table.sort(items, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        if a.n ~= b.n then return a.n > b.n end
        return (a.name or "") < (b.name or "")
    end)
    -- Verlauf fuer die kleinen Linien in den Kacheln (seit 1.12.0): bis zu
    -- diesem Tag aufgelaufenes Gold und aufgelaufener Wert
    local units, lineReals, lineGold, lineValue = {}, {}, {}, {}
    for _, e in ipairs(items) do units[e.id] = e.unit end
    local sumGold, sumValue = 0, 0
    for i, d in ipairs(cur.perDay) do
        sumGold = sumGold + d.net
        for id, n in pairs(d.items) do sumValue = sumValue + n * (units[id] or 0) end
        lineReals[i], lineGold[i], lineValue[i] = d.reals, sumGold, sumValue
    end
    -- Bester Fund: der einzelne Gegenstand mit dem hoechsten Stueckwert
    local find
    for _, e in ipairs(items) do
        if e.unit > 0 and (not find or e.unit > find.unit) then find = e end
    end
    local dungeons, rest = Dungeons(chars, days, L)
    return {
        lineReals = lineReals, lineGold = lineGold, lineValue = lineValue, find = find,
        period = periodKey, days = #days, weeks = weeks,
        firstTime = days[1] and days[1].time, lastTime = days[#days] and days[#days].time,
        reals = cur.reals, realsPrev = prev.reals, goal = goal, perDay = cur.perDay,
        avgPerDay = #days > 0 and cur.reals / #days or 0, best = best,
        inn = cur.inn, out = cur.out, net = cur.net,
        items = items, itemValue = valueTotal,
        dungeons = dungeons, rest = rest,
    }
end

-- Gegenstaende nach Filter ("all", "skin", "herb", "cloth", "other")
function Week.Filter(items, filter)
    if not filter or filter == "all" then return items end
    local out = {}
    for _, e in ipairs(items) do
        if e.cat == filter then out[#out + 1] = e end
    end
    return out
end
