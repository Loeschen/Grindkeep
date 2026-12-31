--[[
    Grindkeep - Farm.lua (seit 1.7.0)

    Farmrunden fuer "Meine Kasse": per Knopf starten, pausieren, beenden.
    Waehrend einer Runde zaehlt Grindkeep
    - die aktive Zeit: Sammelt man 5 Minuten lang nichts, steht die Uhr,
      bis wieder etwas kommt (Pausen in der Stadt verfaelschen sonst das
      Gold pro Stunde),
    - alles, was der eigene Charakter lootet (Kuerschnern, Kraeuter,
      Bergbau, Angeln und Beute von Gegnern), aus der Chatmeldung
      "Ihr erhaltet Beute: ...",
    - Gold aus Beute (ueber Kasse.lua, Herkunft "Beute").

    Wert: Auktionshauspreis aus Auctionator (falls installiert) minus 5 %
    Gebuehr, sonst der Haendlerpreis. Das ist eine Schaetzung.
    Echter Erloes: Wird ein gefarmter Gegenstand im Auktionshaus
    verkauft, kommt eine Rechnung per Post. Beim Abholen des Geldes ordnet
    Grindkeep Menge und Betrag den Runden und Kisten zu (aelteste zuerst,
    seit 1.15.0 in Verkauf.lua).

    Dungeonlaeufe (seit 1.8.0): Ist das Addon DungeonJournal installiert,
    startet Grindkeep beim Betreten eines Dungeons selbst eine Farmrunde,
    benennt sie nach dem Dungeon, merkt sich Datum und Gruppe und beendet
    sie mit dem Lauf in DungeonJournal. Gelesen wird nur dessen offene
    Tabelle ForeverDungeonJournal_NS.RunLog (Current, IsInside); an
    DungeonJournal selbst aendert Grindkeep nichts. Ausserhalb des Dungeons
    (z. B. nach einem Tod) steht die Uhr und es zaehlt nichts.

    Daten pro Charakter in GrindkeepKasseDB.chars[...].farm, nur auf dem
    eigenen Rechner, nichts davon geht in den Webseiten-Code.
]]

local DB = _G.GrindkeepDatabase
local Texte = _G.GrindkeepTexte
local Kasse = _G.GrindkeepKasse
local Tag = _G.GrindkeepTag

local Farm = {}
_G.GrindkeepFarm = Farm

Farm.IDLE_LIMIT = 300   -- Sekunden ohne Sammeln, danach steht die Uhr
Farm.AH_CUT = 0.05      -- Gebuehr des Auktionshauses
Farm.KEEP_RUNS = 500    -- reicht fuer mehrere Monate (bis 1.12: 50, damit fehlten der Wochenbilanz aeltere Laeufe)

local listeners = {}
function Farm.OnChange(fn) listeners[#listeners + 1] = fn end
local function Changed()
    for _, fn in ipairs(listeners) do pcall(fn) end
end

local function Now() return time() end

-- ============================================================
-- Daten
-- ============================================================
local function CharFarm()
    local c = Kasse and Kasse._CharData and Kasse._CharData()
    if not c then return nil end
    c.farm = c.farm or {}
    c.farm.runs = c.farm.runs or {}
    return c.farm
end

function Farm.Current()
    local f = CharFarm()
    return f and f.current or nil
end

function Farm.Runs()
    local f = CharFarm()
    return f and f.runs or {}
end

function Farm.IsRunning() return Farm.Current() ~= nil end
function Farm.IsPaused()
    local cur = Farm.Current()
    return cur ~= nil and cur.paused == true
end
function Farm.IsIdle()
    local cur = Farm.Current()
    if not cur or cur.paused or cur.dj then return false end
    return Now() - (cur.lastActivity or cur.start or 0) > Farm.IDLE_LIMIT
end

local function Zone()
    if GetRealZoneText then
        local ok, z = pcall(GetRealZoneText)
        if ok and type(z) == "string" and z ~= "" then return z end
    end
    return nil
end

-- ============================================================
-- Gegenstaende und Preise
-- ============================================================
local function ItemInfo(id)
    local api = C_Item and C_Item.GetItemInfo
    if not api then return nil end
    local ok, name, _, quality, _, _, _, _, _, _, icon, sellPrice = pcall(api, id)
    if not ok then return nil end
    return name, quality, icon, sellPrice
end

local function ItemIcon(id)
    if C_Item and C_Item.GetItemIconByID then
        local ok, icon = pcall(C_Item.GetItemIconByID, id)
        if ok and icon then return icon end
    end
    local _, _, icon = ItemInfo(id)
    return icon
end

-- Preise aus Auctionator, seit 1.15.0 in Auktion.lua
local Auktion = _G.GrindkeepAuktion
function Farm.HasAuctionator() return Auktion.Has() end

-- Stueckwert nach Gebuehr und woher er kommt: "ah", "vendor" oder nil
function Farm.UnitValue(id)
    local ah = Auktion.Price(id)
    if ah then return math.floor(ah * (1 - Farm.AH_CUT) + 0.5), "ah", ah, Auktion.Age(id) end
    return Farm.VendorValue(id)
end

-- Nur der Haendlerpreis, gleiche Rueckgabe
function Farm.VendorValue(id)
    local _, _, _, sell = ItemInfo(id)
    if tonumber(sell) and sell > 0 then return sell, "vendor", sell end
    return 0, nil, 0
end

-- ============================================================
-- Runde steuern
-- ============================================================
function Farm.Start()
    local f = CharFarm()
    if not f or f.current then return false end
    local t = Now()
    f.current = { start = t, lastActivity = t, active = 0, items = {}, gold = 0, zone = Zone() }
    Changed()
    return true
end

function Farm.TogglePause()
    local cur = Farm.Current()
    if not cur then return false end
    cur.paused = not cur.paused
    if not cur.paused then cur.lastActivity = Now() end -- nach der Pause laeuft die Uhr sofort
    Changed()
    return true
end

-- Wert einer Runde mit den Preisen von jetzt (laufende Runde) oder den
-- beim Beenden gemerkten Preisen (fruehere Runden)
function Farm.Evaluate(run)
    local list, total = {}, run.gold or 0
    for id, e in pairs(run.items or {}) do
        local unit, source, raw, age
        if run.prices and run.prices[id] then
            unit, source = run.prices[id].v, run.prices[id].s
        else
            unit, source, raw, age = Farm.UnitValue(id)
        end
        local sold = run.sold and run.sold[id]
        local entry = {
            id = id, name = e.name, n = e.n, unit = unit or 0, source = source, age = age,
            value = (unit or 0) * e.n, soldN = sold and sold.n or 0, soldMoney = sold and sold.money or 0,
            icon = ItemIcon(id), quality = e.q,
        }
        total = total + entry.value
        list[#list + 1] = entry
    end
    table.sort(list, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        return (a.name or "") < (b.name or "")
    end)
    local soldMoney = 0
    for _, e in ipairs(list) do soldMoney = soldMoney + e.soldMoney end
    local hours = (run.active or 0) / 3600
    return {
        items = list, value = total, gold = run.gold or 0, soldMoney = soldMoney,
        perHour = hours > 0 and total / hours or nil, active = run.active or 0,
    }
end

-- auto = true: vom Dungeonlauf beendet. Beendet man einen Dungeonlauf
-- selbst, startet er fuer denselben Lauf nicht wieder von allein.
function Farm.Stop(auto)
    local f = CharFarm()
    local cur = f and f.current
    if not cur then return nil end
    if cur.dj and not auto then f.djDismissed = cur.dj end
    cur.outside = nil
    cur.ende = Now()
    cur.paused = nil
    cur.prices = {}
    for id in pairs(cur.items) do
        local unit, source, raw = Farm.UnitValue(id)
        cur.prices[id] = { v = unit, s = source, m = source == "ah" and raw or nil } -- m = Marktpreis vor Gebuehr, seit 1.15.0
    end
    local ev = Farm.Evaluate(cur)
    cur.value = ev.value
    f.current = nil
    -- Eine Runde ohne Beute und ohne Gold (aus Versehen gestartet) wird nicht gespeichert
    if next(cur.items) == nil and (cur.gold or 0) == 0 and next(cur.cur or {}) == nil then
        Changed()
        return cur, true
    end
    table.insert(f.runs, 1, cur)
    while #f.runs > Farm.KEEP_RUNS do table.remove(f.runs) end
    f.current = nil
    Changed()
    return cur
end

-- ============================================================
-- Zeit
-- ============================================================
function Farm.Tick(elapsed)
    local cur = Farm.Current()
    if not cur or cur.paused then return end
    if cur.dj then
        -- Dungeon: die Uhr laeuft, solange man drin ist (auch lange Bosskaempfe)
        if cur.outside then return end
    elseif Now() - (cur.lastActivity or cur.start or 0) > Farm.IDLE_LIMIT then
        return
    end
    cur.active = (cur.active or 0) + (elapsed or 0)
end

local function Activity()
    local cur = Farm.Current()
    if not cur then return end
    cur.lastActivity = Now()
end

-- ============================================================
-- Beute aus dem Chat
-- ============================================================
-- Zwei Arten von Meldungen: "Ihr erhaltet Beute" und (seit 1.13.0) "Ihr
-- erhaltet Gegenstaende", so kommt ein Teil des Inhalts von Kisten an
local MESSAGES = { { "LOOT_ITEM_SELF_MULTIPLE" }, { "LOOT_ITEM_PUSHED_SELF_MULTIPLE", true }, { "LOOT_ITEM_SELF" }, { "LOOT_ITEM_PUSHED_SELF", true } }

function Farm.ParseLoot(message)
    if type(message) ~= "string" then return nil end
    local link, count, pushed
    for _, m in ipairs(MESSAGES) do
        link, count = Texte.Read(m[1], message)
        if link then pushed = m[2] break end
    end
    if not link then return nil end
    local id = tonumber(link:match("|Hitem:(%d+)")) or tonumber(link:match("item:(%d+)"))
    if not id then return nil end
    local name = link:match("|h%[(.-)%]|h")
    return id, tonumber(count) or 1, name, pushed == true
end

function Farm.AddItem(id, count, name)
    local cur = Farm.Current()
    if not cur or cur.paused or cur.outside then return end -- in der Pause zaehlt nichts
    local e = cur.items[id]
    if not e then
        e = { n = 0 }
        cur.items[id] = e
    end
    e.n = e.n + (count or 1)
    local iname, quality = ItemInfo(id)
    e.name = iname or name or e.name
    e.q = quality or e.q
    if not cur.lootZone and not cur.dj then
        cur.lootZone = Zone()
        if cur.lootZone then cur.zone = cur.lootZone end
    end
    Activity()
    Changed()
end

-- Seit 1.9.0: von Kasse.lua bei jedem Waehrungsgewinn aufgerufen (z. B. Reals je Dungeonlauf)
function Farm.OnCurrency(id, delta)
    local cur = Farm.Current()
    id, delta = tonumber(id), tonumber(delta)
    if not cur or cur.paused or cur.outside or not id or not delta or delta <= 0 then return end
    cur.cur = cur.cur or {}
    cur.cur[id] = (cur.cur[id] or 0) + delta
    Changed()
end

-- Von Kasse.lua bei jeder Goldbuchung aufgerufen
function Farm.OnMoney(delta, category)
    local cur = Farm.Current()
    if not cur or cur.paused or cur.outside or delta <= 0 or category ~= "loot" then return end
    cur.gold = (cur.gold or 0) + delta
    Activity()
    Changed()
end

-- ============================================================
-- Verkaeufe aus der Post
-- ============================================================
-- Seit 1.15.0 in Verkauf.lua, gemeinsam mit den Kisten. Ein verkaufter
-- Posten: Name, Menge (falls bekannt) und der Erloes ohne Einstellgebuehr
function Farm.RecordSale(itemName, count, money)
    local V = _G.GrindkeepVerkauf
    return V and V.Record(itemName, count, money) or 0
end
Farm._Changed = Changed -- fuer Verkauf.lua

-- ============================================================
-- Dungeonlaeufe mit DungeonJournal (seit 1.8.0)
-- ============================================================
Farm.DJ_GRACE = 15          -- so lange darf DungeonJournal nach Laden oder Ladebildschirm keinen Lauf melden
Farm.DJ_REOPEN = 90 * 60    -- derselbe Lauf innerhalb dieser Zeit wird fortgesetzt (z. B. nach /reload)

local function Plain(v)
    if type(issecretvalue) == "function" then
        local ok, secret = pcall(issecretvalue, v)
        if ok and secret then return nil end
    end
    return v
end

local function DJ()
    local ns = rawget(_G, "ForeverDungeonJournal_NS")
    local rl = type(ns) == "table" and ns.RunLog
    if type(rl) ~= "table" or type(rl.Current) ~= "function" then return nil end
    return rl
end

function Farm.HasDungeonJournal() return DJ() ~= nil end

-- Laufender Lauf in DungeonJournal und ob man gerade drin ist
local function DJState()
    local rl = DJ()
    if not rl then return nil, false end
    local ok, run = pcall(rl.Current)
    if not ok or type(run) ~= "table" or run.closed or not tonumber(run.id) then return nil, false end
    local inside = false
    if type(rl.IsInside) == "function" then
        local ok2, v = pcall(rl.IsInside)
        inside = ok2 and v == true
    end
    return run, inside
end

local function DungeonName(djRun)
    local n = Plain(djRun.instanceName)
    if type(n) == "string" and n ~= "" then return n end
    return Zone()
end

-- Wer gerade mit in der Gruppe ist (ohne einen selbst)
function Farm.GroupNow()
    local list = {}
    if not UnitName then return list end
    local units = {}
    if IsInRaid and IsInRaid() then
        for i = 1, 40 do units[#units + 1] = "raid" .. i end
    else
        for i = 1, 4 do units[#units + 1] = "party" .. i end
    end
    local okMe, me = pcall(UnitName, "player")
    me = okMe and Plain(me) or nil
    for _, u in ipairs(units) do
        local ok, name, realm = pcall(UnitName, u)
        name, realm = Plain(name), Plain(realm)
        if ok and type(name) == "string" and name ~= "" and name ~= me and name ~= UNKNOWNOBJECT then
            if type(realm) == "string" and realm ~= "" then name = name .. "-" .. realm end
            local class
            if UnitClass then
                local okC, _, file = pcall(UnitClass, u)
                file = okC and Plain(file) or nil
                if type(file) == "string" then class = file end
            end
            list[#list + 1] = { name = name, class = class }
        end
    end
    return list
end

local function AddGroup(run)
    run.group = run.group or {}
    local known = {}
    for _, m in ipairs(run.group) do known[m.name] = m end
    for _, m in ipairs(Farm.GroupNow()) do
        local k = known[m.name]
        if not k then
            run.group[#run.group + 1] = m
            known[m.name] = m
        elseif not k.class and m.class then
            k.class = m.class
        end
    end
end

local missingSince
-- Jede Sekunde: Grindkeep-Runde an den Lauf in DungeonJournal anpassen
function Farm.SyncDungeon()
    if DB and DB.GetSetting and DB.GetSetting("farmDungeonAuto") == false then return end
    local f = CharFarm()
    if not f then return end
    local now = Now()
    local djRun, inside = DJState()
    local cur = f.current
    if cur and cur.dj then
        if djRun and tonumber(djRun.id) == cur.dj then
            missingSince = nil
            local wasOutside = cur.outside
            cur.outside = (not inside) or nil
            if inside then AddGroup(cur) end
            if wasOutside ~= cur.outside then Changed() end
            return
        end
        if djRun then
            Farm.Stop(true) -- DungeonJournal hat einen neuen Lauf begonnen
            cur = nil
        else
            missingSince = missingSince or now
            if now - missingSince < Farm.DJ_GRACE then return end
            missingSince = nil
            Farm.Stop(true)
            return
        end
    end
    missingSince = nil
    if not djRun or not inside then return end
    if f.current then return end -- eine selbst gestartete Farmrunde laeuft weiter
    local id = tonumber(djRun.id)
    if f.djDismissed == id then return end
    local last = f.runs[1]
    if last and last.dj == id and now - (last.ende or 0) < Farm.DJ_REOPEN then
        table.remove(f.runs, 1)
        last.ende, last.prices, last.value = nil, nil, nil
        f.current = last
    else
        f.current = { start = now, lastActivity = now, active = 0, items = {}, gold = 0, dj = id, zone = DungeonName(djRun) }
    end
    AddGroup(f.current)
    Changed()
end

-- Seit 1.9.0: Fluegel (z. B. "Stratholme: Undead") und Zahl der Bosse des
-- laufenden Dungeonlaufs aus DungeonJournal in die Runde uebernehmen
function Farm.SyncWing()
    local cur = Farm.Current()
    if not cur or not cur.dj then return end
    local run = DJState()
    if not run or tonumber(run.id) ~= tonumber(cur.dj) then return end
    local wing = Plain(run.dungeon)
    if type(wing) == "string" and wing ~= "" then
        if cur.wing ~= wing and _G.GrindkeepCrates and _G.GrindkeepCrates.OnWing then
            pcall(_G.GrindkeepCrates.OnWing, cur.dj, wing) -- Truhen dieses Laufs
        end
        cur.wing = wing
    end
    local bosses = 0
    for _, k in ipairs(type(run.kills) == "table" and run.kills or {}) do
        if type(k) == "table" and type(Plain(k.b)) == "string" then bosses = bosses + 1 end
    end
    if bosses > (cur.bosses or 0) then cur.bosses = bosses end
end

-- ------------------------------------------------------------
-- Seit 1.13.0: Gold frueherer Dungeonlaeufe nachtragen
-- Bis 1.12 fehlte in Gruppen ein grosser Teil des Goldes (es stand unter
-- "Sonstiges"). DungeonJournal hat das Gold jedes Laufs vollstaendig. Der
-- Unterschied wird einmal nachgetragen, aber hoechstens so viel, wie an
-- den Tagen des Laufs unter "Sonstiges" steht. Kleine Unterschiede
-- zuerst, weil in grossen auch Questgold stecken kann.
-- ------------------------------------------------------------
function Farm.BackfillGold()
    local f = CharFarm()
    if not f or f.goldFix then return 0 end
    local rl = DJ()
    if not rl or type(rl.Runs) ~= "function" then return 0 end
    local ok, djRuns = pcall(rl.Runs)
    if not ok or type(djRuns) ~= "table" then return 0 end
    local byId = {}
    for _, r in pairs(djRuns) do
        if type(r) == "table" and tonumber(r.id) then byId[tonumber(r.id)] = r end
    end
    if next(byId) == nil then return 0 end
    f.goldFix = 1
    local open = {}
    for _, run in ipairs(f.runs) do
        local r = run.dj and byId[tonumber(run.dj)]
        local diff = r and (tonumber(r.money) or 0) - (run.gold or 0) or 0
        if diff > 0 then open[#open + 1] = { run = run, diff = diff } end
    end
    table.sort(open, function(a, b)
        if a.diff ~= b.diff then return a.diff < b.diff end
        return (a.run.start or 0) < (b.run.start or 0)
    end)
    local days, moved = Kasse._CharData().days or {}, 0
    for _, o in ipairs(open) do
        local first, last = Tag.BookedKey(o.run.start), Tag.BookedKey(o.run.ende or o.run.start)
        local got = 0
        for _, key in ipairs(first == last and { first } or { first, last }) do
            local inn = days[key] and days[key].inn
            local take = inn and math.min(o.diff - got, inn.other or 0) or 0
            if take > 0 then
                inn.other = inn.other - take
                if inn.other == 0 then inn.other = nil end
                inn.loot = (inn.loot or 0) + take
                got = got + take
            end
        end
        if got > 0 then
            o.run.gold = (o.run.gold or 0) + got
            if o.run.value then o.run.value = o.run.value + got end
            moved = moved + got
        end
    end
    if moved > 0 then Changed() end
    return moved
end

-- ============================================================
-- Ereignisse und Uhr
-- ============================================================
local frame = CreateFrame("Frame")
pcall(frame.RegisterEvent, frame, "CHAT_MSG_LOOT")
pcall(frame.RegisterEvent, frame, "PLAYER_ENTERING_WORLD")
Farm.NOT_LOOT = { [6265] = true } -- Seelensplitter: Zauber, keine Beute
frame:SetScript("OnEvent", function(_, event, message)
    if event == "PLAYER_ENTERING_WORLD" then
        if C_Timer and C_Timer.After then C_Timer.After(8, function() pcall(Farm.BackfillGold) end) end
        return
    end
    if event == "CHAT_MSG_LOOT" then
        local id, count, name, pushed = Farm.ParseLoot(Plain(message))
        if not id then return end
        -- "Ihr erhaltet Gegenstaende" gilt auch fuer Einkaeufe, Post und Belohnungen
        local opening = _G.GrindkeepCrates and _G.GrindkeepCrates.IsOpening and _G.GrindkeepCrates.IsOpening()
        if pushed and not opening and (Farm.NOT_LOOT[id] or (Kasse and Kasse.IsTrading and Kasse.IsTrading())) then return end
        -- Seit 1.9.0 zaehlt jede eigene Beute pro Tag (Wochenbilanz), auch ohne Farmrunde
        if Kasse and Kasse.AddItem then
            local _, quality = ItemInfo(id)
            pcall(Kasse.AddItem, id, count, name, quality)
            if _G.GrindkeepKasseUI and _G.GrindkeepKasseUI.Refresh then pcall(_G.GrindkeepKasseUI.Refresh) end
        end
        -- Der Inhalt einer Kiste zaehlt bei "Kisten", nicht zur laufenden Runde
        if opening then return end
        if Farm.IsRunning() then Farm.AddItem(id, count, name) end
    end
end)

local acc = 0
frame:SetScript("OnUpdate", function(_, elapsed)
    acc = acc + (elapsed or 0)
    if acc < 1 then return end
    local step = acc
    acc = 0
    pcall(Farm.SyncDungeon)
    pcall(Farm.SyncWing)
    if Farm.IsRunning() then
        Farm.Tick(step)
        Changed()
    end
end)

-- Nur fuer Tests
Farm._MailTaken = function(index) return _G.GrindkeepVerkauf.MailTaken(index) end
Farm._ResetPatterns = function() PATTERNS = nil end
Farm._ResetDungeon = function() missingSince = nil end
