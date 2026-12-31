--[[
    Grindkeep - Tag.lua (seit 1.15.3)

    Die eine Stelle, an der entschieden wird, zu welchem Tag etwas gehoert:
    Gold, Waehrungen, Wochenbilanz, Kisten, Erloes, Farmrunden, PvP und das
    Tagebuch der Berufe.

    Ein Tag geht von einem taeglichen Reset zum naechsten, nicht von
    Mitternacht zu Mitternacht. Wer nachts um 2 Uhr einen Dungeon laeuft,
    sieht ihn also beim Abend davor.

    - Wann der Reset ist, sagt das Spiel (C_DateAndTime). Antwortet es
      nicht, gilt 04:00 UTC (Europa: 5 Uhr MEZ, 6 Uhr MESZ).
    - Der Reset liegt das ganze Jahr auf derselben Uhrzeit in UTC. Darum
      wird in UTC gezaehlt: jeder Tag hat genau 24 Stunden, und bei der
      Zeitumstellung fehlt keiner und kommt keiner doppelt vor.
    - Der Schluessel bleibt "2026-12-08". Ein Tag heisst nach dem Datum, an
      dem er beginnt; beginnt er erst ab 16 Uhr (fremde Region), nach dem
      naechsten.

    Uhrzeit und Datum einzelner Eintraege haben damit nichts zu tun, die
    zeigt die Ansicht weiter so, wie sie waren. Die Statistik der Gildenbank
    und alles fuer die Webseite rechnen weiter mit dem Kalender.
]]

local DB = _G.GrindkeepDatabase

local Tag = {}
_G.GrindkeepTag = Tag

Tag.RESET_UTC_HOUR = 4
Tag.KEEP_FIX_DAYS = 7 -- so viele Tage ordnet die einmalige Umstellung neu

local DAY = 86400
local NAME_SHIFT = 8 * 3600 -- 16 Uhr + 8 Stunden = naechstes Datum
local SNAP = 5              -- Sekunden: Uhr und Antwort des Spiels sind auf ganze Sekunden gerundet

-- Sekunde des UTC-Tages, in der der Reset ist, und die Quelle "game" oder "fallback"
local function Reset()
    local api = _G.C_DateAndTime
    if type(api) == "table" and type(api.GetSecondsUntilDailyReset) == "function" then
        local ok, secs = pcall(api.GetSecondsUntilDailyReset)
        secs = ok and tonumber(secs)
        if secs and secs > 0 and secs <= DAY then
            local at = math.floor(DB.Now() + secs + 0.5)
            local minute = math.floor(at / 60 + 0.5) * 60
            if math.abs(at - minute) <= SNAP then at = minute end
            return at % DAY, "game"
        end
    end
    return Tag.RESET_UTC_HOUR * 3600, "fallback"
end

-- Abstand der Ortszeit zu UTC ohne Sommerzeit. Nur fuer den Namen des Tages:
-- mit dem wechselnden Abstand koennte ein Datum doppelt vorkommen.
local offset
local function StandardOffset()
    if offset then return offset end
    local now = DB.Now()
    local newYear = now - (date("!*t", now).yday - 1) * DAY
    for _, days in ipairs({ 14, 195 }) do -- Mitte Januar, Mitte Juli
        local t = newYear + days * DAY
        local l, u = date("*t", t), date("!*t", t)
        local o = (l.yday - u.yday) * DAY + (l.hour - u.hour) * 3600 + (l.min - u.min) * 60
        if not offset or o < offset then offset = o end
    end
    return offset
end

local function Index(t, reset) return math.floor((t - reset) / DAY) end
local function NameTime(index, reset) return index * DAY + reset + StandardOffset() + NAME_SHIFT end

-- Tagesschluessel fuer einen Zeitpunkt (nil = jetzt)
function Tag.Key(t)
    local reset = Reset()
    return date("!%Y-%m-%d", NameTime(Index(t or DB.Now(), reset), reset))
end

-- Heute (0), gestern (1), ...: Schluessel und 12 Uhr mittags an diesem Datum
-- (fuer Wochentag und Datum in der Anzeige)
function Tag.Ago(n)
    local reset = Reset()
    local at = NameTime(Index(DB.Now(), reset) - (n or 0), reset)
    local d = date("!*t", at)
    return date("!%Y-%m-%d", at), time({ year = d.year, month = d.month, day = d.day, hour = 12 })
end

-- Beginn des Tages vor n Tagen
function Tag.Start(n)
    local reset = Reset()
    return (Index(DB.Now(), reset) - (n or 0)) * DAY + reset
end

-- Vor wie vielen Tagen war das? 0 = heute
function Tag.DaysAgo(t)
    local reset = Reset()
    return Index(DB.Now(), reset) - Index(t, reset)
end

-- Letzter Reset und die Quelle "game" oder "fallback"
function Tag.LastReset(now)
    now = now or DB.Now()
    local reset, source = Reset()
    return Index(now, reset) * DAY + reset, source
end

-- Uhrzeit des naechsten Resets in Ortszeit, zum Beispiel "05:00"
function Tag.Clock() return date("%H:%M", Tag.Start(-1)) end

-- Datum nach dem Kalender, so wurde bis 1.15.2 gebucht
local function Calendar(t) return date("%Y-%m-%d", t) end

-- Liegt der Zeitpunkt zwischen Mitternacht und Reset, also noch im Tag davor?
function Tag.IsNight(t) return Calendar(t) > Tag.Key(t) end

-- Fuer "Heute 20:15" und "Gestern 20:15": 0, 1, ... oder nil, wenn das Datum
-- ein anderes ist als das des Tages. Dann muss das echte Datum dastehen,
-- sonst laese sich "Gestern 02:00" wie eine Nacht zu frueh.
function Tag.Word(t)
    if Calendar(t) ~= Tag.Key(t) then return nil end
    return Tag.DaysAgo(t)
end

-- ============================================================
-- Einmalige Umstellung alter Tageswerte (Lorenhallreals)
-- ============================================================
--[[
    Bis 1.15.2 wurde nach dem Kalender gebucht. Gespeichert sind nur die
    Summe je Tag und die Summe je Lauf, nicht der Zeitpunkt jedes Reals.
    Verschoben wird deshalb nur, was sich daraus beweisen laesst:
    - Lauf ganz zwischen Mitternacht und Reset: alle seine Reals.
    - Lauf ueber Mitternacht: so viele, wie im Tag davor keinen Platz haben.
      Beispiel: Der Lauf brachte 7, am Donnerstag stehen 7, davon gehoeren 6
      zu einem anderen Lauf. Vor Mitternacht war also hoechstens 1 Real,
      mindestens 6 kamen danach.
    - Lauf ueber den Reset, Reals ohne Lauf, Widersprueche: bleiben stehen.
    Beide Tage muessen zu den letzten 7 gehoeren, damit die Summe der Woche
    gleich bleibt. Vorher kommt eine Kopie dieser Tage in den Speicher.
]]
local function Copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = Copy(x) end
    return out
end

local function Gained(days, key, id)
    local d = type(days[key]) == "table" and days[key].cur
    local e = type(d) == "table" and d[id]
    return type(e) == "table" and tonumber(e.g) or 0
end

-- Was laesst sich verschieben? { { from, to, n, start } }
local function Plan(c, id, window, since, now)
    local farm = type(c.farm) == "table" and c.farm or {}
    local full, over, sure = {}, {}, {}
    local function add(run)
        local n = type(run) == "table" and type(run.cur) == "table" and tonumber(run.cur[id]) or 0
        local from = type(run) == "table" and tonumber(run.start)
        if not from or n <= 0 then return end
        local to = tonumber(run.ende) or now
        if to > since or to < from then return end -- schon mit der neuen Zaehlung gebucht
        local r = { n = n, start = from, a = Calendar(from), z = Calendar(to), least = {} }
        local first, last = Tag.Key(from), Tag.Key(to)
        r.day = first == last and first or nil
        if r.a == r.z then
            full[#full + 1] = r
            sure[r.a] = (sure[r.a] or 0) + n
        elseif to - from < DAY - 3600 then -- genau eine Mitternacht dazwischen
            over[#over + 1] = r
        end
    end
    for _, run in ipairs(farm.runs or {}) do add(run) end
    add(farm.current)

    local has = {}
    for key in pairs(sure) do has[key] = Gained(c.days, key, id) end
    local broken = {} -- Laeufe mit mehr Reals als der ganze Tag: Daten passen nicht zusammen
    for key, n in pairs(sure) do broken[key] = n > has[key] end

    -- Mindestens so viele kamen auf der einen Seite von Mitternacht an, weil
    -- auf der anderen kein Platz ist. Jedes Ergebnis kann ein weiteres schaerfen.
    local function Least(r, here, there)
        local taken = sure[there] or 0
        for _, o in ipairs(over) do if o ~= r then taken = taken + (o.least[there] or 0) end end
        local v = math.max(0, r.n - math.max(0, Gained(c.days, there, id) - taken))
        if v > (r.least[here] or 0) then r.least[here] = v return true end
    end
    for _ = 1, 2 * #over do
        local more = false
        for _, r in ipairs(over) do
            if Least(r, r.a, r.z) then more = true end
            if Least(r, r.z, r.a) then more = true end
        end
        if not more then break end
    end

    local moves, out = {}, {}
    local function move(r, from, n)
        if r.day and n > 0 and from ~= r.day and window[from] and window[r.day] and not broken[from] then
            moves[#moves + 1] = { from = from, to = r.day, n = n, start = r.start }
            out[from] = (out[from] or 0) + n
        end
    end
    for _, r in ipairs(full) do move(r, r.a, r.n) end
    for _, r in ipairs(over) do
        if (r.day == r.a or r.day == r.z) and not broken[r.day] then
            local from = r.day == r.a and r.z or r.a
            local n = r.least[from] or 0
            if n + (r.least[r.day] or 0) <= r.n then move(r, from, n) end
        end
    end
    -- Nie mehr wegnehmen, als an dem Tag steht
    for i = #moves, 1, -1 do
        if out[moves[i].from] > Gained(c.days, moves[i].from, id) then table.remove(moves, i) end
    end
    return moves
end

-- store = GrindkeepKasseDB, id = Nummer der Waehrung. Laeuft genau einmal;
-- true, wenn die Umstellung erledigt ist. Nennt das Spiel den Reset noch
-- nicht, wird gewartet, ausser mit force.
function Tag.FixOld(store, id, force)
    if store.dayFix then return true end
    local now = time()
    store.daySince = store.daySince or now -- ab hier wird mit dem Reset gebucht
    local _, source = Reset()
    local api = _G.C_DateAndTime
    if source == "fallback" and not force and type(api) == "table" and api.GetSecondsUntilDailyReset then return false end

    local window = { [Calendar(now)] = true }
    for i = 0, Tag.KEEP_FIX_DAYS - 1 do window[(Tag.Ago(i))] = true end
    local fix = { at = now, source = source, currency = id, chars = {} }
    for key, c in pairs(store.chars or {}) do
        if type(c) == "table" and type(c.days) == "table" then
            local old = {}
            for day in pairs(window) do old[day] = Copy(c.days[day]) end
            local moves = Plan(c, id, window, store.daySince, now)
            if #moves > 0 then fix.chars[key] = { days = old, moved = moves } end
            for _, m in ipairs(moves) do
                local from = c.days[m.from].cur[id]
                local d = c.days[m.to] or { inn = {}, out = {}, cur = {} }
                c.days[m.to] = d
                d.cur = d.cur or {}
                d.cur[id] = d.cur[id] or { g = 0, l = 0 }
                from.g = from.g - m.n
                d.cur[id].g = (tonumber(d.cur[id].g) or 0) + m.n
            end
        end
    end
    store.dayFix = fix
    return true
end

-- Unter welchem Tag wurde damals gebucht? Bis zur Umstellung nach dem Kalender.
function Tag.BookedKey(t)
    local since = type(_G.GrindkeepKasseDB) == "table" and tonumber(_G.GrindkeepKasseDB.daySince)
    if since and t < since then return Calendar(t) end
    return Tag.Key(t)
end
