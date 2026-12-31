--[[
    Grindkeep - PvP.lua (seit 1.14.0)

    Daten fuer den Bereich "PvP": Schlachtfelder, Ehre, Marken, Rang,
    Kills und Tode. Die Anzeige steht in PvPUI.lua.

    So wird gezaehlt:
    - Schlachtfelder werden an der Nummer der Instanz erkannt, Marken an
      der Nummer des Gegenstands, nie am Namen. Eine unbekannte
      Schlachtfeld-Nummer wird mit ihrer Nummer gespeichert; bringt sie
      Marken eines bekannten Schlachtfelds, merkt sich Grindkeep die
      Zuordnung (learned), auch fuer schon gespeicherte Spiele.
    - Ende: PVP_MATCH_COMPLETE (wie in Emberstone). Wer das Schlachtfeld
      vorher verlaesst, bekommt das Ergebnis "left".
    - Werte koennen waehrend eines Schlachtfelds gesperrt sein ("secret").
      Plain() macht daraus nil. nil heisst ueberall "unbekannt" und wird
      weder angezeigt noch als 0 mitgerechnet.
    - Kills sind ehrenhafte Siege, im Schlachtfeld und in der Welt
      dasselbe Mass. Todesstoesse stehen zusaetzlich beim einzelnen Spiel.
    - Tode in der Welt zaehlen nur, wenn das Spiel einen Spieler als
      Ursache nennt; ist die Ursache unbekannt, zaehlen sie getrennt.

    Eigene gespeicherte Daten (GrindkeepPvPDB). Nichts davon geht an die
    Gilde, in einen Export oder in den Webseiten-Code.
]]

local DB = _G.GrindkeepDatabase
local Texte = _G.GrindkeepTexte
local L = _G.GrindkeepLocale
local Tag = _G.GrindkeepTag

local PvP = {}
_G.GrindkeepPvP = PvP

PvP.HONOR_ID = 1792       -- Waehrung Ehre
PvP.RANK_ID = 3473        -- Waehrung "Ruhm - PvP-Rang": Menge = Rang, Obergrenze = hoechster zurzeit moeglicher Rang
PvP.RANK_FACTION = 2800   -- Fraktion mit den Punkten innerhalb des Rangs, falls das Spiel sie nennt
PvP.WIN_MARKS = 3         -- so viele Marken bringt ein Sieg (fuer die Warnung)
PvP.KEEP_MATCHES = 3000
PvP.KEEP_DAYS = 400
PvP.MIN_GAMES = 3         -- darunter keine Quote, nur die Zahl der Spiele
PvP.MIN_DAYS = 3          -- so viele Tage Aufzeichnung braucht die Schaetzung

-- Reihenfolge = Anzeige. maps = Nummern der Instanz (Classic und Retail).
-- Die Nummer der Darkspear-Inseln ist nicht bekannt, sie wird gelernt.
PvP.BGS = {
    { key = "av",  mark = 20560,  maps = { 30, 2197 },              name = "PVP_BG_AV" },
    { key = "di",  mark = 274895, maps = {},                        name = "PVP_BG_DI" },
    { key = "ab",  mark = 20559,  maps = { 529, 1681, 2107, 2177 }, name = "PVP_BG_AB" },
    { key = "wsg", mark = 20558,  maps = { 489, 2106 },             name = "PVP_BG_WSG" },
}
PvP.MARK_CAP = 30         -- Ersatzwert, falls das Spiel die Grenze nicht nennt

local byKey, byMap = {}, {}
for _, b in ipairs(PvP.BGS) do
    byKey[b.key] = b
    for _, id in ipairs(b.maps) do byMap[id] = b.key end
end

DB.SettingDefaults.pvpCapWarn = true
DB.SettingDefaults.pvpView = "overview"
DB.SettingDefaults.pvpPeriod = "30"
DB.SettingDefaults.pvpScope = "me"

-- ============================================================
-- Vorsichtige Aufrufe
-- ============================================================
-- Gesperrte Werte werden zu nil
local function Plain(v)
    if type(issecretvalue) == "function" then
        local ok, secret = pcall(issecretvalue, v)
        if not ok or secret then return nil end
    end
    return v
end

local function Num(v)
    v = Plain(v)
    if type(v) == "number" then return v end
    return nil
end

-- Ruft eine Spielfunktion auf, die es vielleicht nicht gibt
local function Call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c, d, e, f, g, h = pcall(fn, ...)
    if not ok then return nil end
    return a, b, c, d, e, f, g, h
end

local function PvPCall(name, ...)
    local api = _G.C_PvP
    if type(api) ~= "table" then return nil end
    return Call(api[name], ...)
end

local function Field(t, key)
    if type(Plain(t)) ~= "table" then return nil end
    local ok, v = pcall(function() return t[key] end)
    return ok and Plain(v) or nil
end

PvP.Plain, PvP.Num, PvP.Call, PvP.Field = Plain, Num, Call, Field

local function Print(msg) print("|cff2ecc71[Grindkeep]|r " .. msg) end

local listeners = {}
function PvP.OnChange(fn) listeners[#listeners + 1] = fn end
local function Changed() for _, fn in ipairs(listeners) do pcall(fn) end end

local function After(sec, fn)
    if C_Timer and C_Timer.After then C_Timer.After(sec, fn) else fn() end
end

-- ============================================================
-- Gespeicherte Daten
-- ============================================================
local function Store()
    if type(_G.GrindkeepPvPDB) ~= "table" then _G.GrindkeepPvPDB = {} end
    local s = _G.GrindkeepPvPDB
    s.version = s.version or 1
    if type(s.chars) ~= "table" then s.chars = {} end
    if type(s.learned) ~= "table" then s.learned = {} end
    if type(s.guess) ~= "table" then s.guess = {} end -- Vermutung: { [Nummer] = { key, id des Spiels } }
    return s
end

-- Schluessel ist die feste Kennung des Charakters: Name und Realm koennen
-- sich in Forever aendern oder leer sein.
local function CharKey()
    local guid = Plain((Call(_G.UnitGUID, "player")))
    if type(guid) == "string" and guid ~= "" then return guid end
    return nil
end
PvP.CharKey = CharKey

local function CharData()
    local key = CharKey()
    if not key then return nil end
    local s = Store()
    local c = s.chars[key]
    if type(c) ~= "table" then
        c = { since = DB.Now() }
        s.chars[key] = c
    end
    c.since = c.since or DB.Now()
    for _, k in ipairs({ "matches", "days", "have", "goal" }) do
        if type(c[k]) ~= "table" then c[k] = {} end
    end
    local name = Plain((Call(_G.UnitName, "player")))
    if type(name) == "string" and name ~= "" then c.name = name end
    return c, key
end

local DayKeyAgo = Tag.Ago
PvP.DayKeyAgo = DayKeyAgo

local function Day(c)
    local key = Tag.Key()
    if type(c.days[key]) ~= "table" then c.days[key] = {} end
    return c.days[key]
end

local function Bump(t, key, n) t[key] = (t[key] or 0) + (n or 1) end

local function Prune(c)
    local limit = DayKeyAgo(PvP.KEEP_DAYS)
    for key in pairs(c.days) do if type(key) ~= "string" or key < limit then c.days[key] = nil end end
    while #c.matches > PvP.KEEP_MATCHES do table.remove(c.matches, 1) end
end

-- ============================================================
-- Stand: Ehre, Marken, Rang
-- ============================================================
local function CurrencyInfo(id)
    if type(_G.C_CurrencyInfo) ~= "table" then return nil end
    local info = Call(C_CurrencyInfo.GetCurrencyInfo, id)
    if type(Plain(info)) ~= "table" then return nil end
    return info
end

local function Positive(v) v = Num(v) if v and v > 0 then return v end return nil end

-- have = Stand, cap = Obergrenze (nil = Spiel nennt keine)
function PvP.Honor()
    local info = CurrencyInfo(PvP.HONOR_ID)
    return Num(Field(info, "quantity")), Positive(Field(info, "maxQuantity"))
end

local function MarkCount(id)
    local fn = type(_G.C_Item) == "table" and C_Item.GetItemCount or _G.GetItemCount
    return Num((Call(fn, id, true)))
end

-- "Einzigartig (30)" aus dem Tooltip des Gegenstands lesen; das Muster
-- kommt vom Spiel, erkannt wird nur die Zahl
local markCaps = {}
local function MarkCap(id)
    if markCaps[id] then return markCaps[id], true end
    local data = type(_G.C_TooltipInfo) == "table" and Call(C_TooltipInfo.GetItemByID, id)
    local lines = Field(data, "lines")
    if type(lines) == "table" then
        for _, line in ipairs(lines) do
            local n = Num(Texte.Read("ITEM_UNIQUE_MULTIPLE", Texte.Plain(Field(line, "leftText"))))
            if n and n > 0 then markCaps[id] = n return n, true end
        end
    end
    return PvP.MARK_CAP, false
end

-- { { key, id, have, cap, capKnown } } in der Reihenfolge der Anzeige
function PvP.Marks()
    local list = {}
    for _, b in ipairs(PvP.BGS) do
        local cap, known = MarkCap(b.mark)
        list[#list + 1] = { key = b.key, id = b.mark, have = MarkCount(b.mark), cap = cap, capKnown = known }
    end
    return list
end

-- { level, maxLevel, earned, need }; jedes Feld kann fehlen
function PvP.Rank()
    local r = {}
    local p = type(_G.C_MajorFactions) == "table" and Call(C_MajorFactions.GetMajorFactionProgressionInfo, PvP.RANK_FACTION)
    if type(Plain(p)) == "table" then
        r.level = Num(Field(p, "renownLevel"))
        r.maxLevel = Positive(Field(p, "currentWeekProgressiveMaxLevel"))
        r.earned = Num(Field(p, "renownReputationEarned"))
        r.need = Positive(Field(p, "renownLevelThreshold"))
    end
    -- Was das Spiel als Waehrung zeigt, gilt vor der Fraktion
    local info = CurrencyInfo(PvP.RANK_ID)
    if info then
        r.level = Num(Field(info, "quantity")) or r.level
        r.maxLevel = Positive(Field(info, "maxQuantity")) or r.maxLevel
    end
    return r
end

-- ============================================================
-- Warnung vor den Obergrenzen (einmal je Ueberschreiten)
-- ============================================================
local warned = {}
local function Warn(id, state, text)
    if warned[id] == state then return end
    local first = warned[id] == nil
    warned[id] = state
    if state == 0 or first and not PvP._warnAtLogin then return end
    if DB.GetSetting("pvpCapWarn") ~= false then Print(text) end
end

-- 0 = genug Platz, 1 = fast voll, 2 = voll
function PvP.CapState(have, cap, room)
    if not have or not cap or cap <= 0 then return 0 end
    if have >= cap then return 2 end
    if cap - have < room then return 1 end
    return 0
end
function PvP.HonorState(have, cap) return PvP.CapState(have, cap, cap and cap * 0.1 or 0) end
function PvP.MarkState(have, cap) return PvP.CapState(have, cap, PvP.WIN_MARKS) end
function PvP.RankState(r)
    if not r.level or not r.maxLevel then return 0 end
    return PvP.CapState(r.level, r.maxLevel, 0) -- nur "voll": ein Rang Abstand ist noch keine Warnung
end

local function CheckCaps()
    local honor, cap = PvP.Honor()
    if honor and cap then
        local st = PvP.HonorState(honor, cap)
        Warn("honor", st, st == 2 and L["PVP_WARN_HONOR_FULL"] or string.format(L["PVP_WARN_HONOR"], cap - honor))
    end
    for _, m in ipairs(PvP.Marks()) do
        if m.have then
            local st = PvP.MarkState(m.have, m.cap)
            local name = PvP.BGName(m.key)
            Warn("mark" .. m.id, st, st == 2 and string.format(L["PVP_WARN_MARK_FULL"], name)
                or string.format(L["PVP_WARN_MARK"], name, m.have, m.cap))
        end
    end
    local r = PvP.Rank()
    if r.level and r.maxLevel then Warn("rank", PvP.RankState(r), L["PVP_WARN_RANK_FULL"]) end
end

-- ============================================================
-- Wo bin ich?
-- ============================================================
-- "bg" (mit Nummer), "world" oder "other" (Dungeon, Schlachtzug, Arena)
local function Where()
    local inside, kind = Call(_G.IsInInstance)
    inside, kind = Plain(inside), Plain(kind)
    if kind == "pvp" then
        local name, _, _, _, _, _, _, map = Call(_G.GetInstanceInfo)
        name = Plain(name)
        return "bg", Num(map), type(name) == "string" and name or nil
    end
    if inside == false or kind == "none" then return "world" end
    return "other"
end

function PvP.KeyOf(rec)
    local map = rec.map
    return byMap[map] or Store().learned[map] or ("map" .. tostring(map or 0))
end

function PvP.BGName(key, fallback)
    if byKey[key] then return L[byKey[key].name] end
    if type(fallback) == "string" and fallback ~= "" then return fallback end
    return string.format(L["PVP_BG_UNKNOWN"], tostring(key):gsub("^map", ""))
end

-- Mit wie vielen Leuten ist man angemeldet? In Schlachtfeldern gibt es
-- zusaetzlich die Instanzgruppe, deshalb ausdruecklich die eigene Gruppe.
-- 1 = allein, nil = unbekannt
local function HomeGroup()
    if type(_G.IsInGroup) ~= "function" then return nil end
    local home = _G.LE_PARTY_CATEGORY_HOME or 1
    local ok, grouped = pcall(_G.IsInGroup, home)
    if not ok then return nil end
    grouped = Plain(grouped)
    if grouped == nil then return nil end
    if not grouped then return 1 end
    return math.max(2, Num((Call(_G.GetNumGroupMembers, home))) or 2)
end

-- ============================================================
-- Kills und Tode pro Tag
-- ============================================================
local lastHK       -- ehrenhafte Siege insgesamt, letzter lesbarer Stand
local hkPlace      -- wo man war, als der Stand zuletzt nicht lesbar war
local place = "other"
local cur          -- laufendes Schlachtfeld: c.current

local function LifetimeKills() return Num((Call(_G.GetPVPLifetimeStats))) end

local function CountKills()
    local n = LifetimeKills()
    if not n then hkPlace = hkPlace or place return end
    local where = hkPlace or place
    hkPlace = nil
    local delta = lastHK and n - lastHK or 0
    lastHK = n
    if delta <= 0 or delta > 300 then return end -- Sprung: Daten kamen erst nach
    local c = CharData()
    if not c then return end
    if where == "bg" then Bump(Day(c), "bk", delta) if cur then Bump(cur, "hk", delta) end
    elseif where == "world" then Bump(Day(c), "wk", delta) end
end

-- true = Spieler, false = etwas anderes, nil = unbekannt
local PLAYER_FLAG = 0x400
local CONTROL_FLAG = 0x100 -- von einem Spieler gesteuert: auch Begleiter, Totems, Waechter
local function KilledByPlayer()
    if type(_G.C_DeathRecap) ~= "table" then return nil end
    local events = Call(C_DeathRecap.GetRecapEvents)
    if type(Plain(events)) ~= "table" then return nil end
    local best
    for _, e in ipairs(events) do
        if Field(e, "causedDeath") == true then best = e break end
        best = best or e
    end
    if not best then return nil end
    if Field(best, "event") == "ENVIRONMENTAL_DAMAGE" then return false end
    local guid = Field(best, "sourceGUID")
    local flags = Num(Field(best, "sourceFlags"))
    local function has(bit) return math.floor(flags / bit) % 2 == 1 end
    if type(guid) ~= "string" or guid == "" then guid = nil end
    if guid and guid:sub(1, 7) == "Player-" then return true end
    -- Begleiter eines Spielers zaehlen wie der Spieler. Ohne die Merkmale vom
    -- Spiel entscheidet die Kennung: "Pet-" haben nur Begleiter.
    if flags then return has(PLAYER_FLAG) or has(CONTROL_FLAG) end
    if guid then return guid:sub(1, 4) == "Pet-" end
    return nil
end

local function CountDeath()
    local c = CharData()
    if not c then return end
    if place == "bg" then
        Bump(Day(c), "bd")
        if cur then Bump(cur, "dead") end
    elseif place == "world" then
        local d = Day(c)
        After(0.5, function() -- die Todesuebersicht entsteht einen Moment spaeter
            local byPlayer = KilledByPlayer()
            if byPlayer then Bump(d, "wd") elseif byPlayer == nil then Bump(d, "wu") end
            Changed()
        end)
    end
end

-- ============================================================
-- Schlachtfeld mitschreiben
-- ============================================================
local LATE_AFTER = 60     -- laeuft das Spiel beim Betreten schon laenger, kam man spaeter dazu
local GRACE = 10          -- Sekunden nach dem Verlassen, in denen Ehre und Marken noch zaehlen
local TEAM_HORDE, TEAM_ALLIANCE = 0, 1
local leaving             -- Zeitpunkt des Verlassens, solange GRACE laeuft

local function ReadMarks()
    local t = {}
    for _, b in ipairs(PvP.BGS) do t[b.key] = MarkCount(b.mark) end
    return t
end

local function FindRecord(c, id)
    for i = #c.matches, math.max(1, #c.matches - 20), -1 do
        if c.matches[i].id == id then return c.matches[i] end
    end
    return nil
end

local function MyTeam()
    local team = Num((Call(_G.GetBattlefieldArenaFaction)))
    if team == TEAM_HORDE or team == TEAM_ALLIANCE then return team end
    local faction = Plain((Call(_G.UnitFactionGroup, "player")))
    if faction == "Horde" then return TEAM_HORDE end
    if faction == "Alliance" then return TEAM_ALLIANCE end
    return nil
end

-- Eigene Zeile der Schlachtfeld-Tabelle, sobald sie lesbar ist
local function ReadScore(rec)
    local guid = CharKey()
    if not guid then return end
    local info = PvPCall("GetScoreInfoByPlayerGuid", guid)
    if type(Plain(info)) ~= "table" then return end
    local hk, kb, dead = Num(Field(info, "honorableKills")), Num(Field(info, "killingBlows")), Num(Field(info, "deaths"))
    if hk then rec.hk = hk end
    if kb then rec.kb = kb end
    if dead then rec.dead = dead end
end

-- Zuwachs an Ehre und Marken seit dem Betreten nachtragen. Nie nach
-- unten: ausgeben kann man erst draussen, und das zaehlt nicht mehr.
local function UpdateGains(rec)
    local honor = PvP.Honor()
    if honor and cur.honor0 then rec.honor = math.max(rec.honor or 0, honor - cur.honor0) end
    local now, key = ReadMarks(), PvP.KeyOf(rec)
    if rec.map and not byMap[rec.map] then
        -- unbekannte Nummer: welche Marken kamen dazu? Nur eindeutig uebernehmen.
        -- Im Schlachtfeld gilt das sofort und berichtigt auch eine fruehere
        -- Zuordnung. Draussen kann die Marke auch aus der Post sein: Dann muss
        -- ein zweites Spiel dasselbe zeigen.
        local found, count = nil, 0
        for _, b in ipairs(PvP.BGS) do
            local a, z = cur.marks0 and cur.marks0[b.key], now[b.key]
            if a and z and z > a then found, count = b.key, count + 1 end
        end
        local s = Store()
        if count == 1 and found ~= s.learned[rec.map] then
            local g = s.guess[rec.map]
            local me = tostring(CharKey()) .. "/" .. tostring(rec.id)
            if not leaving or (g and g.key == found and g.id ~= me) then
                s.learned[rec.map], s.guess[rec.map] = found, nil
            elseif not g or g.id ~= me or g.key ~= found then
                s.guess[rec.map] = { key = found, id = me }
            end
        end
        key = PvP.KeyOf(rec)
    end
    local a, z = cur.marks0 and cur.marks0[key], now[key]
    if a and z then rec.marks = math.max(rec.marks or 0, z - a) end
end

local function Observe()
    if not cur or cur.done then return end
    local g = HomeGroup()
    if g then cur.group = math.max(cur.group or 1, g) end
    if cur.early == nil then
        local enum = type(_G.Enum) == "table" and Enum.PvPMatchState or {}
        local state = Num((PvPCall("GetActiveMatchState")))
        local ran = Num((PvPCall("GetActiveMatchDuration")))
        if state and (state == (enum.Waiting or 1) or state == (enum.StartUp or 2)) then
            cur.early = true
        elseif state and state >= (enum.Engaged or 3) and ran then
            cur.early = ran <= LATE_AFTER
        end
    end
end

local function Record(result, matchTime)
    local c = CharData()
    if not c or not cur then return nil end
    local now = DB.Now()
    c.nextId = (c.nextId or 0) + 1
    local rec = {
        id = c.nextId, map = cur.map, name = cur.name, t = cur.start, res = result,
        mine = math.max(0, now - cur.start), dur = matchTime,
        group = cur.group, early = cur.early, hk = cur.hk, dead = cur.dead,
    }
    -- Eigene Zaehlung nur, wenn sie seit dem Betreten vollstaendig ist
    if cur.counting then
        if LifetimeKills() then rec.hk = rec.hk or 0 end
        rec.dead = rec.dead or 0
    else
        rec.hk, rec.dead = nil, nil
    end
    c.matches[#c.matches + 1] = rec
    cur.done, cur.rec, cur.ended = true, rec.id, now
    return rec
end

-- Laeuft nach dem Ende schon das naechste Spiel, ohne dass man draussen war?
-- "sure": die Spielzeit passt nur zu einem neuen Spiel. "maybe": das Spiel
-- meldet ein laufendes, aber die Zeit spricht dagegen, etwa kurz nach /reload
-- oder wenn man in ein laufendes nachrueckt. false: nein oder unbekannt.
local function NextGame(old)
    if not old.done or Plain((PvPCall("IsMatchComplete"))) == true then return false end
    local enum = type(_G.Enum) == "table" and Enum.PvPMatchState or {}
    local state = Num((PvPCall("GetActiveMatchState")))
    if not state or state < (enum.Waiting or 1) or state > (enum.Engaged or 3) then return false end
    local ran, since = Num((PvPCall("GetActiveMatchDuration"))), old.ended and DB.Now() - old.ended
    if ran and since and since >= 2 and ran <= since then return "sure" end
    return "maybe"
end

local function Update()
    local c = CharData()
    local rec = c and cur and cur.rec and FindRecord(c, cur.rec)
    if not rec then return end
    -- Die Tabelle des naechsten Spiels gehoert nicht zu diesem Eintrag
    if leaving or NextGame(cur) ~= "sure" then ReadScore(rec) end
    UpdateGains(rec)
    Changed()
end

function PvP.Complete(winner, duration)
    if not cur or cur.done then return end
    Observe()
    CountKills()
    winner = Num(winner) or Num((PvPCall("GetActiveMatchWinner")))
    local team, result = MyTeam(), "unknown"
    if winner and winner ~= TEAM_HORDE and winner ~= TEAM_ALLIANCE then result = "draw"
    elseif winner and team then result = winner == team and "win" or "loss" end
    local d = Positive(duration) or Positive((PvPCall("GetActiveMatchDuration")))
    if Record(result, d) then
        Update()
        for _, s in ipairs({ 1, 3, 8 }) do After(s, Update) end
    end
end

local function Begin(c, map, name)
    cur = {
        map = map, name = name, start = DB.Now(), counting = true,
        honor0 = (PvP.Honor()), marks0 = ReadMarks(),
    }
    c.current = cur
    Observe()
end

local function Leave()
    CountKills()
    if not cur then return end
    if not cur.done then
        cur.seen = nil
        Record("left")
    end
    Update()
    -- Belohnungen kommen manchmal erst nach dem Ladebildschirm an
    local token = cur
    leaving = DB.Now()
    After(GRACE, function()
        if cur ~= token then return end
        Update()
        local c = CharData()
        if c then c.current = nil end
        cur, leaving = nil, nil
        CheckCaps()
    end)
end

local doubt -- seit wann NextGame "maybe" sagt
local CONFIRM = 5 -- so lange muss es dabei bleiben, damit es als neues Spiel gilt
local function IsNextGame(old)
    local sure = NextGame(old)
    if sure == "sure" then doubt = nil return true end
    if not sure then doubt = nil return false end
    if doubt and DB.Now() - doubt >= CONFIRM - 1 then doubt = nil return true end
    if not doubt then
        doubt = DB.Now()
        After(CONFIRM, function() if cur == old then PvP.Check() end end)
    end
    return false
end

-- Ort neu bestimmen; startet, setzt fort oder beendet ein Spiel
function PvP.Check()
    local c = CharData()
    if not c then return end
    local where, map, name = Where()
    if where == "bg" then
        local old = cur or (type(c.current) == "table" and c.current) or nil
        -- Dieselbe Karte: dasselbe Spiel, ausser nach dem Ende beginnt schon das naechste
        local same = old and not leaving and (old.map == map or old.done and not map)
        if same and not IsNextGame(old) then
            if cur ~= old then -- nach /reload: Zaehlung hat keine Luecke, solange sie weiterlief
                cur = old
                lastHK = LifetimeKills()
            end
        else
            if cur and place == "bg" then
                CountKills()
                if not cur.done then Record("left") end
            end
            leaving = nil
            place = "bg"
            lastHK = LifetimeKills()
            Begin(c, map, name)
        end
        place = "bg"
        Observe()
        if not cur.done and Plain((PvPCall("IsMatchComplete"))) == true then PvP.Complete() end
    else
        if not cur and type(c.current) == "table" then
            -- Neu angemeldet und nicht mehr im Schlachtfeld. Kam das Ende nie an,
            -- gilt es als verlassen; Ehre und Marken sind dann nicht zuzuordnen.
            cur = c.current
            if not cur.done then
                cur.honor0, cur.marks0, cur.counting = nil, nil, false
                local rec = Record("left")
                if rec then rec.mine = nil end
            end
            c.current, cur = nil, nil
        elseif cur and not leaving then
            Leave()
        end
        place = where
    end
    Changed()
end

-- ============================================================
-- Auswertung
-- ============================================================
local function CharsFor(scope)
    local s = Store()
    if scope == "all" then return s.chars end
    local key = CharKey()
    return key and s.chars[key] and { [key] = s.chars[key] } or {}
end
PvP._CharsFor = CharsFor

-- Spiele im Zeitraum, aelteste zuerst. from/to in Sekunden, nil = offen
function PvP.Matches(scope, from, to)
    local list = {}
    for _, c in pairs(CharsFor(scope)) do
        for _, m in ipairs(c.matches or {}) do
            if type(m) == "table" and type(m.t) == "number" and (not from or m.t >= from) and (not to or m.t < to) then
                list[#list + 1] = m
            end
        end
    end
    table.sort(list, function(a, b) if a.t ~= b.t then return a.t < b.t end return (a.id or 0) < (b.id or 0) end)
    return list
end

function PvP.PeriodStart(period)
    local n = tonumber(period)
    return n and Tag.Start(n - 1) or nil
end

local function NewSum() return { n = 0, win = 0, loss = 0, draw = 0, left = 0, unknown = 0, honor = 0, honorTime = 0, dur = 0, durN = 0 } end
local function AddTo(s, m)
    s.n = s.n + 1
    if s[m.res] then s[m.res] = s[m.res] + 1 end
    -- Ehre pro Stunde nur aus Spielen, bei denen beides bekannt ist
    if m.honor and m.mine and m.mine > 0 then
        s.honor, s.honorTime = s.honor + m.honor, s.honorTime + m.mine
    end
    local d = m.res ~= "left" and (m.dur or m.mine)
    if d and d > 0 then s.dur, s.durN = s.dur + d, s.durN + 1 end
end

-- Quote aus Siegen und Niederlagen; nil bei keinem gewerteten Spiel
function PvP.Rate(s)
    local n = s.win + s.loss
    if n == 0 then return nil end
    return s.win / n, n
end
function PvP.HonorPerHour(s)
    if s.honorTime <= 0 then return nil end
    return s.honor / s.honorTime * 3600
end

-- Serien: Siege und Niederlagen; verlassene, unentschiedene und
-- unbekannte Spiele unterbrechen eine Serie nicht
function PvP.Streaks(list)
    local r = { bestWin = 0, bestLoss = 0, now = 0 }
    for _, m in ipairs(list) do
        if m.res == "win" then r.now = r.now > 0 and r.now + 1 or 1
        elseif m.res == "loss" then r.now = r.now < 0 and r.now - 1 or -1 end
        r.bestWin, r.bestLoss = math.max(r.bestWin, r.now), math.max(r.bestLoss, -r.now)
    end
    return r
end

PvP.SLOTS = { 16, 18, 20, 22 } -- Grenzen der Uhrzeiten: bis 16, 16-18, 18-20, 20-22, ab 22
function PvP.Slot(t)
    if Tag.IsNight(t) then return #PvP.SLOTS + 1 end -- nach Mitternacht gehoert zum Abend davor
    local h = tonumber(date("%H", t))
    for i, limit in ipairs(PvP.SLOTS) do if h < limit then return i end end
    return #PvP.SLOTS + 1
end
-- 1 = Montag ... 7 = Sonntag; bis zum Reset zaehlt noch der Vortag
function PvP.Weekday(t)
    local _, noon = Tag.Ago(Tag.DaysAgo(t))
    return (tonumber(date("%w", noon)) + 6) % 7 + 1
end

function PvP.Analyze(scope, period)
    local list = PvP.Matches(scope, PvP.PeriodStart(period))
    local r = { list = list, total = NewSum(), solo = NewSum(), group = NewSum(), bgs = {}, grid = {}, streak = nil }
    local map = {}
    for _, b in ipairs(PvP.BGS) do
        local s = NewSum()
        s.key, s.label = b.key, PvP.BGName(b.key)
        map[b.key] = s
        r.bgs[#r.bgs + 1] = s
    end
    for d = 1, 7 do
        r.grid[d] = {}
        for i = 1, #PvP.SLOTS + 1 do r.grid[d][i] = { win = 0, loss = 0 } end
    end
    for _, m in ipairs(list) do
        AddTo(r.total, m)
        local key = PvP.KeyOf(m)
        if not map[key] then
            map[key] = NewSum()
            map[key].key, map[key].label = key, PvP.BGName(key, m.name)
            r.bgs[#r.bgs + 1] = map[key]
        end
        AddTo(map[key], m)
        if m.group then AddTo(m.group > 1 and r.group or r.solo, m) end
        if m.res == "win" or m.res == "loss" then
            local cell = r.grid[PvP.Weekday(m.t)][PvP.Slot(m.t)]
            cell[m.res] = cell[m.res] + 1
        end
    end
    r.streak = PvP.Streaks(list)
    return r
end

-- Kills und Tode pro Tag, aeltester Tag zuerst
function PvP.Daily(scope, days, skip)
    local list = {}
    for i = days - 1 + (skip or 0), (skip or 0), -1 do
        local key, noon = DayKeyAgo(i)
        local e = { ago = i, t = noon, bk = 0, wk = 0, bd = 0, wd = 0, wu = 0 }
        for _, c in pairs(CharsFor(scope)) do
            local d = c.days and c.days[key]
            if d then for _, k in ipairs({ "bk", "wk", "bd", "wd", "wu" }) do e[k] = e[k] + (d[k] or 0) end end
        end
        list[#list + 1] = e
    end
    return list
end

-- "Diese Woche" = heute und die 6 Tage davor, wie in der Wochenbilanz
function PvP.Week(scope, back)
    local from, to = Tag.Start(back * 7 + 6), back > 0 and Tag.Start(back * 7 - 1) or nil
    local s = NewSum()
    local list = PvP.Matches(scope, from, to)
    for _, m in ipairs(list) do AddTo(s, m) end
    s.gain = 0
    for _, m in ipairs(list) do s.gain = s.gain + (m.honor or 0) end
    for _, k in ipairs({ "bk", "wk", "bd", "wd" }) do s[k] = 0 end
    for _, e in ipairs(PvP.Daily(scope, 7, back * 7)) do
        for _, k in ipairs({ "bk", "wk", "bd", "wd" }) do s[k] = s[k] + e[k] end
    end
    -- Vorwoche nur vergleichen, wenn Grindkeep damals schon mitgeschrieben hat
    s.known = false
    for _, c in pairs(CharsFor(scope)) do
        if (c.since or 0) < (to or DB.Now() + 1) then s.known = true end
    end
    return s
end

-- ============================================================
-- Sparziel
-- ============================================================
function PvP.Goal()
    local c = CharData()
    return c and c.goal or {}
end

-- goal: { honor = n, av = n, di = n, ab = n, wsg = n }, leer oder 0 = kein Ziel
function PvP.SetGoal(goal)
    local c = CharData()
    if not c then return false end
    local new = {}
    for _, k in ipairs({ "honor", "av", "di", "ab", "wsg" }) do
        local text = tostring(goal[k] or ""):gsub("[%s%.,]", "")
        local n = tonumber(text)
        if n and n > 0 and n < 1e7 then new[k] = math.floor(n) end
    end
    c.goal = new
    Changed()
    return true
end

-- { rows = { { key, need, have, rate, days, over } }, days, reason }
-- reason: "none" kein Ziel, "done", "few" zu wenig Aufzeichnung, "never" kein Zuwachs
function PvP.GoalState()
    local c = CharData()
    local r = { rows = {} }
    if not c or not next(c.goal) then r.reason = "none" return r end
    local span = Tag.DaysAgo(c.since or DB.Now()) + 1
    span = math.max(1, math.min(30, span))
    local from = Tag.Start(span - 1)
    local gained = { honor = 0 }
    for i = 0, span - 1 do
        local d = c.days[DayKeyAgo(i)]
        gained.honor = gained.honor + (d and d.honor or 0)
    end
    for _, m in ipairs(PvP.Matches("me", from)) do
        if m.marks then local k = PvP.KeyOf(m) gained[k] = (gained[k] or 0) + m.marks end
    end
    local honor, honorCap = PvP.Honor()
    local marks = {}
    for _, m in ipairs(PvP.Marks()) do marks[m.key] = m end
    local worst, open, never, unknown = 0, false, false, false
    for _, k in ipairs({ "honor", "av", "di", "ab", "wsg" }) do
        local need = c.goal[k]
        if need then
            local row = { key = k, need = need, rate = (gained[k] or 0) / span }
            if k == "honor" then row.have, row.cap = honor, honorCap else row.have, row.cap = marks[k].have, marks[k].cap end
            row.over = row.cap ~= nil and need > row.cap
            if not row.have then unknown = true
            elseif row.have < need then
                open = true
                if row.rate > 0 then
                    row.days = math.ceil((need - row.have) / row.rate)
                    if row.days >= worst then worst, r.slow = row.days, row end
                else
                    never, r.missing = true, row
                end
            end
            r.rows[#r.rows + 1] = row
        end
    end
    r.span = span
    if unknown then r.reason = "unknown"
    elseif not open then r.reason = "done"
    elseif span < PvP.MIN_DAYS then r.reason = "few"
    elseif never then r.reason = "never"
    else r.days = worst end
    return r
end

-- ============================================================
-- Ereignisse
-- ============================================================
local lastHonor
local function TrackHonor()
    local c = CharData()
    local honor, cap = PvP.Honor()
    if not c or not honor then return end
    if lastHonor and honor > lastHonor then Bump(Day(c), "honor", honor - lastHonor) end
    lastHonor = honor
    c.have.honor, c.have.honorCap = honor, cap
end

local function TrackMarks()
    local c = CharData()
    if not c then return end
    for _, b in ipairs(PvP.BGS) do
        local n = MarkCount(b.mark)
        if n then c.have[b.key] = n end
    end
end

local pending = false
local function Later()
    if pending then return end
    pending = true
    After(1, function()
        pending = false
        TrackMarks()
        if cur and cur.done then Update() end
        CheckCaps()
        Changed()
    end)
end

local ready = false
local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(_, event, a, b)
    if event == "PLAYER_ENTERING_WORLD" then
        if not ready then
            ready = true
            local c = CharData()
            if c then Prune(c) end
            -- Ausgangsstaende: was vor dem Anmelden war, zaehlt nicht
            After(3, function()
                lastHK, lastHonor = lastHK or LifetimeKills(), lastHonor or (PvP.Honor())
                TrackHonor()
                Later()
            end)
        end
        PvP.Check()
    elseif not ready then
        return
    elseif event == "PVP_MATCH_COMPLETE" then
        PvP.Check()
        PvP.Complete(a, b)
    elseif event == "PLAYER_PVP_KILLS_CHANGED" then
        CountKills()
        Changed()
    elseif event == "PLAYER_DEAD" then
        CountDeath()
        Changed()
    elseif event == "CURRENCY_DISPLAY_UPDATE" then
        TrackHonor()
        Later()
    elseif event == "BAG_UPDATE_DELAYED" then
        Later()
    elseif event == "GROUP_ROSTER_UPDATE" or event == "PVP_MATCH_STATE_CHANGED" then
        if cur and cur.done and not leaving then PvP.Check() end
        Observe()
    else
        PvP.Check()
    end
end)
for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PVP_MATCH_ACTIVE", "PVP_MATCH_COMPLETE",
    "PVP_MATCH_STATE_CHANGED", "PLAYER_JOINED_PVP_MATCH", "GROUP_ROSTER_UPDATE", "PLAYER_PVP_KILLS_CHANGED",
    "PLAYER_DEAD", "CURRENCY_DISPLAY_UPDATE", "BAG_UPDATE_DELAYED" }) do
    pcall(frame.RegisterEvent, frame, ev)
end

-- Nur fuer Tests
PvP._Store = Store
PvP._CharData = CharData
PvP._Current = function() return cur end
PvP._Reset = function()
    cur, leaving, lastHK, hkPlace, lastHonor, place, ready, pending, doubt = nil, nil, nil, nil, nil, "other", false, false, nil
    warned, markCaps = {}, {}
end
