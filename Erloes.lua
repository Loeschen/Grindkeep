--[[
    Grindkeep - Erloes.lua (seit 1.15.0)

    Schaetzung gegen echten Erloes fuer Kisten, Farmrunden und Woche:
    - Marktpreis: Auktionspreis vom Tag des Oeffnens (Kisten) oder vom Ende
      der Runde (Farmen), vor Gebuehr. Ohne Auktionspreis zaehlt der Preis
      beim Haendler.
    - Erwartet: Marktpreis minus 5 % Gebuehr minus ueblicher Abschlag.
    - Erhalten: Geld aus der Post fuer genau diese Stuecke (Verkauf.lua).
    - Offen: was davon noch nicht verkauft ist.

    Gold aus Beute ist nicht dabei, es wird ja nicht verkauft.

    Kisten, die vor 1.15.0 geoeffnet wurden, haben keinen eigenen Preis. Fuer
    sie gilt der erste danach bekannte (crates.late[id] = { p, t }), sie
    zaehlen als "nachtraeglich".
]]

local Kasse = _G.GrindkeepKasse
local Farm = _G.GrindkeepFarm
local Crates = _G.GrindkeepCrates
local Verkauf = _G.GrindkeepVerkauf
local Auktion = _G.GrindkeepAuktion

local E = {}
_G.GrindkeepErloes = E

local function Part()
    return { n = 0, market = 0, expected = 0, soldN = 0, got = 0, rawGot = 0, fee = 0, soldExpected = 0,
        openN = 0, openExpected = 0, noPrice = 0, late = 0, vendor = 0 }
end

function E.New()
    local s = Part()
    s.byId, s.ids = {}, {}
    return s
end

-- n Stueck; market = Marktwert zusammen, source = "ah", "vendor" oder nil
local function Add(s, id, n, market, source, store, late)
    n = tonumber(n) or 0
    if n <= 0 then return end
    local soldN, got, raw = Verkauf.SoldOf(store, id)
    soldN = math.min(soldN, n)
    local fee = store and store.sold and store.sold[id] and store.sold[id].fee or 0
    local expected = source and Auktion.Expected(market, source) or 0
    local mine = s.byId[id]
    if not mine then
        mine = Part()
        s.byId[id] = mine
        s.ids[id] = true
    end
    for _, t in ipairs({ s, mine }) do
        t.n = t.n + n
        t.market = t.market + (source and market or 0)
        t.expected = t.expected + expected
        t.soldN, t.got, t.rawGot, t.fee = t.soldN + soldN, t.got + got, t.rawGot + raw, t.fee + fee
        t.soldExpected = t.soldExpected + expected * soldN / n
        t.openN = t.openN + n - soldN
        t.openExpected = t.openExpected + expected * (n - soldN) / n
        if not source then t.noPrice = t.noPrice + n end
        if source == "vendor" then t.vendor = t.vendor + n end
        if late and source == "ah" then t.late = t.late + n end
    end
end

-- Preis von jetzt: Betrag und Herkunft, ohne Abzuege
local function Today(id, cache)
    local c = cache[id]
    if not c then
        local ok, _, source, raw = pcall(Farm.UnitValue, id)
        c = ok and source and { raw, source } or {}
        cache[id] = c
    end
    return c[1], c[2]
end

-- Preis fuer Stuecke ohne eigenen Kistenpreis
local function LatePrice(store, id, cache)
    local e = store.late and store.late[id]
    if e and tonumber(e.p) then return e.p, "ah" end
    return Today(id, cache)
end

local function AddRec(s, store, rec, cache)
    for id, n in pairs(rec.items or {}) do
        local p = rec.p and rec.p[id]
        if p then Add(s, id, n, p * n, "ah", rec)
        else
            local price, source = LatePrice(store, id, cache)
            Add(s, id, n, (price or 0) * n, source, rec, true)
        end
    end
end

-- Zusammengefasste alte Kisten: e.pn Stueck haben zusammen den Marktwert e.pm
local function AddOld(s, store, old, cache)
    for id, e in pairs(old.items or {}) do
        local n, pn, pm = tonumber(e.n) or 0, tonumber(e.pn) or 0, tonumber(e.pm) or 0
        if pn >= n and n > 0 then Add(s, id, n, pm, "ah", old)
        else
            local price, source = LatePrice(store, id, cache)
            if pn > 0 and source ~= "ah" then price, source = pm / pn, "ah" end
            Add(s, id, n, pm + (price or 0) * (n - pn), source, old, true)
        end
    end
end

local function AddRun(s, run, cache)
    for id, e in pairs(run.items or {}) do
        local p = run.prices and run.prices[id]
        if p then
            local v = tonumber(p.v) or 0
            -- Runden vor 1.15.0 kennen nur den Wert nach Gebuehr
            local raw = p.s == "ah" and (tonumber(p.m) or v / (1 - Farm.AH_CUT)) or v
            Add(s, id, e.n, raw * (tonumber(e.n) or 0), p.s, run)
        else
            local price, source = Today(id, cache)
            Add(s, id, e.n, (price or 0) * (tonumber(e.n) or 0), source, run)
        end
    end
end

function E.Run(run)
    local s = E.New()
    if run then AddRun(s, run, {}) end
    return s
end

-- Zeitraum und Sorte wie Crates.Summary
function E.Crates(period, scope, kind)
    local s, cache = E.New(), {}
    local days = tonumber(period)
    local from = days and Kasse.DayKeyAgo(days - 1)
    for _, c in pairs(Kasse._CharsFor(scope) or {}) do
        local store = c.crates
        if store then
            if not days and not kind and store.old then AddOld(s, store, store.old, cache) end
            for id, old in pairs(not days and store.oldKinds or {}) do
                if kind == "other" or kind == id then AddOld(s, store, old, cache) end
            end
            for _, rec in ipairs(store.list or {}) do
                if (rec.c == kind or (kind == "other" and rec.c)) and not (from and Kasse.DayKey(rec.t) < from) then
                    AddRec(s, store, rec, cache)
                end
            end
        end
    end
    return s
end

-- Truhen: ihr Inhalt wird beim Dungeonlauf verkauft, hier nur die Schaetzung
function E.Chests(period, scope, label)
    local s, cache = E.New(), {}
    local days = tonumber(period)
    local from = days and Kasse.DayKeyAgo(days - 1)
    for _, c in pairs(Kasse._CharsFor(scope) or {}) do
        for _, rec in ipairs(c.crates and c.crates.chests or {}) do
            if (not label or Crates.ChestLabel(rec) == label) and not (from and Kasse.DayKey(rec.t) < from) then
                AddRec(s, c.crates, rec, cache)
            end
        end
    end
    s.chests = true
    return s
end

-- Kisten und Farmrunden, die in diesem Zeitraum begonnen haben (Week.lua).
-- Beute ausserhalb davon ist nicht dabei, ihr Verkauf laesst sich nicht zuordnen.
function E.Week(periodKey, scope)
    local s, cache, wanted = E.New(), {}, {}
    for _, d in ipairs((_G.GrindkeepWeek.Period(periodKey))) do wanted[d.key] = true end
    for _, c in pairs(Kasse._CharsFor(scope) or {}) do
        for _, rec in ipairs(c.crates and c.crates.list or {}) do
            if wanted[Kasse.DayKey(rec.t)] then AddRec(s, c.crates, rec, cache) end
        end
        local farm = c.farm or {}
        for _, run in ipairs(farm.runs or {}) do
            if run.start and wanted[Kasse.DayKey(run.start)] then AddRun(s, run, cache) end
        end
        if farm.current and wanted[Kasse.DayKey(farm.current.start)] then AddRun(s, farm.current, cache) end
    end
    return s
end

-- ============================================================
-- Preise nachtragen
-- ============================================================
-- Nur Charaktere auf diesem Realm, denn nur dessen Preise sind gerade bekannt
function E.FillLate()
    if not Auktion.Has() then return 0 end
    local added = 0
    for _, c in ipairs(Verkauf.RealmChars()) do
        local store = c.crates
        if store then
            local miss = {}
            for _, list in ipairs({ store.list or {}, store.chests or {} }) do
                for _, rec in ipairs(list) do
                    for id in pairs(rec.items or {}) do if not (rec.p and rec.p[id]) then miss[id] = true end end
                end
            end
            local olds = { store.old }
            for _, old in pairs(store.oldKinds or {}) do olds[#olds + 1] = old end
            for _, old in pairs(olds) do
                for id, e in pairs(old.items or {}) do if (e.pn or 0) < (e.n or 0) then miss[id] = true end end
            end
            for id in pairs(miss) do
                if not (store.late and store.late[id]) then
                    local p = Auktion.Price(id)
                    if p then
                        store.late = store.late or {}
                        store.late[id] = { p = p, t = time() }
                        added = added + 1
                    end
                end
            end
        end
    end
    if added > 0 and Crates._Changed then Crates._Changed() end
    return added
end
Auktion.OnUpdate(function()
    E.FillLate()
    if _G.GrindkeepKasseUI and _G.GrindkeepKasseUI.Refresh then _G.GrindkeepKasseUI.Refresh() end
end)
