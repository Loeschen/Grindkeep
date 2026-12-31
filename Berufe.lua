--[[
    Grindkeep - Berufe.lua (seit 1.14.0)

    Daten fuer den Bereich "Berufe", gemeinsamer Kern fuer alle Berufe.
    Die Anzeige steht in BerufeUI.lua.

    - Rezepte: werden gemerkt, sobald das eigene Berufsfenster offen war.
      Sie kommen nur dazu; ein im Berufsfenster gesetzter Filter loescht nichts.
    - Preise: nur ueber Farm.UnitValue (Auktionspreis minus 5 %, sonst
      Haendlerpreis). Fehlt ein Preis, ist der Gewinn unbekannt, nicht 0.
    - Bestand: eigene Staende von Taschen und Bank je Charakter (auch
      gebundene Sachen, getrennt gezaehlt), dazu die Lager-Twinks und die
      Gildenbank, die Grindkeep schon kennt.
    - Abklingzeiten ab 1 Stunde, mit einer Meldung, wenn etwas bereit ist.
    - Tagebuch: was hergestellt wurde, mit den Preisen von diesem Moment.
    - Ungelernte Rezepte in Taschen und Bank aller eigenen Charaktere.

    Besondere Funktionen einzelner Berufe kommen spaeter dazu und melden
    sich mit Berufe.RegisterExtra(Berufsnummer, Bauplan) an.

    Eigene gespeicherte Daten (GrindkeepBerufeDB). Nichts davon geht an
    die Gilde, in einen Export oder in den Webseiten-Code.
]]

local DB = _G.GrindkeepDatabase
local L = _G.GrindkeepLocale
local Farm = _G.GrindkeepFarm
local Texte = _G.GrindkeepTexte
local Tag = _G.GrindkeepTag

local Berufe = {}
_G.GrindkeepBerufe = Berufe

Berufe.LONG_CD = 3600         -- ab dieser Dauer steht eine Abklingzeit in der Liste
Berufe.KEEP_DIARY = 1000      -- Eintraege je Charakter
Berufe.MERGE = 600            -- gleiche Herstellung innerhalb von 10 Minuten = ein Eintrag
Berufe.PAIR = 3               -- Sekunden, in denen Zauber und Ergebnis zusammengehoeren
Berufe.CD_ITEMS = { 15846 }   -- Gegenstaende mit langer Abklingzeit: Salzstreuer
Berufe.RECIPE_CLASS = 9       -- Gegenstandsklasse "Rezept"
-- Unterklasse des Rezepts -> Nummer des Berufs
Berufe.RECIPE_PROF = { [1] = 165, [2] = 197, [3] = 202, [4] = 164, [5] = 185, [6] = 171, [7] = 129,
    [8] = 333, [9] = 356, [10] = 755, [11] = 773 }

-- Material, das Haendler verkaufen und das kaum etwas kostet: Phiolen, Faden,
-- Farben, Flussmittel, Kohle, Gewuerze, Salz, Schaefte. Nur dafuer genuegt der
-- Haendlerpreis (als "ca."). Fehlt bei anderem Material der Auktionspreis,
-- ist der Gewinn unbekannt.
Berufe.VENDOR = {}
for _, id in ipairs({ 3371, 3372, 8925, 18256, 2320, 2321, 4291, 8343, 14341, 2324, 2325, 2604, 2605, 4340, 4341, 4342,
    6260, 6261, 10290, 2880, 3466, 18567, 3857, 2678, 2692, 3713, 4289, 4399, 4400, 159 }) do Berufe.VENDOR[id] = true end
Berufe.LATE = 30              -- so lange nach einer geschaetzten Buchung gilt ein Ergebnis als deren Nachzuegler

DB.SettingDefaults.berufeCdNotice = true
DB.SettingDefaults.berufeView = "recipes"
DB.SettingDefaults.berufePeriod = "7"
DB.SettingDefaults.berufeScope = "all"
DB.SettingDefaults.berufeProf = "all"

-- ============================================================
-- Vorsichtige Aufrufe
-- ============================================================
local function Plain(v)
    if type(issecretvalue) == "function" then
        local ok, secret = pcall(issecretvalue, v)
        if not ok or secret then return nil end
    end
    return v
end
local function Num(v)
    v = Plain(v)
    return type(v) == "number" and v or nil
end
local function Str(v)
    v = Plain(v)
    return type(v) == "string" and v ~= "" and v or nil
end
local function Call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c, d, e, f, g, h, i, j, k = pcall(fn, ...)
    if not ok then return nil end
    return a, b, c, d, e, f, g, h, i, j, k
end
local function Skill(name, ...)
    local api = _G.C_TradeSkillUI
    if type(api) ~= "table" then return nil end
    return Call(api[name], ...)
end
local function ItemApi(name, ...)
    local api = _G.C_Item
    if type(api) ~= "table" then return nil end
    return Call(api[name], ...)
end
local function Field(t, key)
    if type(Plain(t)) ~= "table" then return nil end
    return Plain(t[key])
end

local function Print(msg) print("|cff2ecc71[Grindkeep]|r " .. msg) end
-- Einen Schritt ausfuehren, ohne dass sein Fehler den Rest mitreisst. Der
-- Fehler geht trotzdem an die Fehleranzeige des Spiels, jeder nur einmal.
local reported = {}
local function Try(fn, ...)
    local ok, result = pcall(fn, ...)
    if ok then return result end
    local text = tostring(result)
    if not reported[text] then
        reported[text] = true
        if type(_G.geterrorhandler) == "function" then pcall(_G.geterrorhandler(), text) end
    end
    return nil
end
local function After(sec, fn)
    if C_Timer and C_Timer.After then C_Timer.After(sec, fn) else fn() end
end

local listeners = {}
function Berufe.OnChange(fn) listeners[#listeners + 1] = fn end
local function Changed() for _, fn in ipairs(listeners) do pcall(fn) end end

-- Viele Ereignisse kommen in Schueben: nur einmal kurz danach ausfuehren
local pending = {}
local function Soon(key, sec, fn)
    if pending[key] then return end
    pending[key] = true
    After(sec, function() pending[key] = nil fn() end)
end

-- ============================================================
-- Gespeicherte Daten
-- ============================================================
local function Store()
    if type(_G.GrindkeepBerufeDB) ~= "table" then _G.GrindkeepBerufeDB = {} end
    local s = _G.GrindkeepBerufeDB
    s.version = s.version or 1
    for _, k in ipairs({ "chars", "recipes", "books", "plans", "names" }) do
        if type(s[k]) ~= "table" then s[k] = {} end
    end
    return s
end

local function CharKey() return Str((Call(_G.UnitGUID, "player"))) end
Berufe.CharKey = CharKey

local function CharData()
    local key = CharKey()
    if not key then return nil end
    local s = Store()
    if type(s.chars[key]) ~= "table" then s.chars[key] = {} end
    local c = s.chars[key]
    for _, k in ipairs({ "profs", "recipes", "bags", "bagsBound", "bank", "bankBound", "cds", "knows", "diary" }) do
        if type(c[k]) ~= "table" then c[k] = {} end
    end
    c.name = Str((Call(_G.UnitName, "player"))) or c.name
    c.dbKey = Str((Call(DB.CharKey))) or c.dbKey
    c.realm = _G.GrindkeepNames.OwnRealm() or c.realm
    c.gone = nil -- wer sich anmeldet, ist nicht geloescht
    return c, key
end

-- Liste { { key, data, me } }: der eigene Charakter zuerst, dann nach Namen.
-- Entfernte Charaktere (/gkeep berufe entfernen) nur mit withGone.
local function Chars(scope, withGone)
    local me, list = CharKey(), {}
    for key, c in pairs(Store().chars) do
        if type(c) == "table" and (scope ~= "me" or key == me) and (withGone or not c.gone or key == me) then list[#list + 1] = { key = key, data = c, me = key == me } end
    end
    table.sort(list, function(a, b)
        if a.me ~= b.me then return a.me end
        local x, y = a.data.name or "", b.data.name or ""
        if x ~= y then return x < y end
        return a.key < b.key
    end)
    return list
end
Berufe.Chars = Chars

function Berufe.CharName(c)
    local name = c and c.name
    return name and (name:match("^[^%s%-]+") or name) or "?"
end

-- Kommt man an die Sachen dieses Charakters heran? Nur auf dem eigenen oder
-- einem verbundenen Realm. Ist ein Realm nicht bekannt, zaehlt er mit. Die
-- Gilde spielt keine Rolle: Post an eigene Charaktere geht auch ohne sie.
local function Reachable(c)
    local Names = _G.GrindkeepNames
    if not Names.OwnRealm() then return true end
    local realm = c.realm
    if not realm and c.name and c.dbKey and c.dbKey:sub(1, #c.name + 1) == c.name .. "-" then
        realm = c.dbKey:sub(#c.name + 2) -- Daten von vor dieser Pruefung
    end
    return not realm or realm == "" or Names.KnownRealms()[realm:lower()] ~= nil
end

-- "/gkeep berufe [entfernen <Name>]": geloeschte Charaktere nicht mehr
-- mitzaehlen. Es wird nur ein Merker gesetzt, die Daten bleiben.
function Berufe.HandleCommand(rest)
    local sub, arg = (rest or ""):match("^%s*(%S*)%s*(.-)%s*$")
    sub = sub:lower()
    if sub == "entfernen" or sub == "remove" then
        local found = {}
        for _, e in ipairs(Chars("all")) do
            local want = Texte.Lower(arg)
            if not e.me and want ~= "" and (Texte.Lower(e.data.dbKey or "") == want or Texte.Lower(e.data.name or "") == want) then found[#found + 1] = e end
        end
        if #found == 1 then
            found[1].data.gone = true
            Print(string.format(L["BERUFE_CHARS_REMOVED"], found[1].data.dbKey or found[1].data.name))
            Changed()
        else
            Print(string.format(#found == 0 and L["BERUFE_CHARS_UNKNOWN"] or L["BERUFE_CHARS_SEVERAL"], arg))
        end
        return
    end
    Print(L["BERUFE_CHARS_HEAD"])
    for _, e in ipairs(Chars("all", true)) do
        local name = e.data.dbKey or e.data.name or "?"
        Print("  " .. (e.data.gone and string.format(L["BERUFE_CHARS_GONE"], name) or name))
    end
    Print(L["BERUFE_CHARS_HELP"])
end

-- ============================================================
-- Gegenstaende und Preise
-- ============================================================
function Berufe.Item(id)
    local name, _, quality = ItemApi("GetItemInfo", id)
    name, quality = Str(name), Num(quality)
    local names = Store().names
    if name then names[id] = { n = name, q = quality } end
    local known = names[id]
    if not name and _G.C_Item then ItemApi("RequestLoadItemDataByID", id) end
    return known and known.n or string.format(L["BERUFE_ITEM_ID"], id), known and known.q
end
function Berufe.ItemIcon(id)
    return ItemApi("GetItemIconByID", id) or "Interface\\Icons\\INV_Misc_QuestionMark"
end

local prices, pricesAt = {}, nil
-- Rueckgabe: Verkaufswert nach Gebuehr, Einkaufspreis, true = nur Haendlerpreis; nil = kein Preis bekannt
function Berufe.Price(id)
    local now = (GetTime and GetTime()) or 0
    if not pricesAt or now - pricesAt > 20 or now < pricesAt then prices, pricesAt = {}, now end
    local p = prices[id]
    if not p then
        local ok, value, source, raw = pcall(Farm.UnitValue, id)
        -- Seit 1.15.0 mit dem ueblichen Abschlag, falls Auctionator genug weiss
        if ok and source == "ah" then value = math.floor(value * (1 - _G.GrindkeepAuktion.Discount().value) + 0.5) end
        p = ok and source and { value, raw, source ~= "ah" } or {}
        prices[id] = p
    end
    return p[1], p[2], p[3]
end

-- ============================================================
-- Berufe und Rezepte merken
-- ============================================================
local function ReadProfessions()
    local c = CharData()
    if not c or type(_G.GetProfessions) ~= "function" then return end
    local slots = { pcall(_G.GetProfessions) }
    if not slots[1] then return end
    local seen, any = {}, false
    -- Bis zu sieben Werte: Blizzards Berufsfenster in Forever fragt auch den
    -- sechsten und siebten ab, frueher stand dort Erste Hilfe
    for i = 2, 8 do
        local index = Num(slots[i])
        if index then
            local name, icon, rank, max, _, _, line = Call(_G.GetProfessionInfo, index)
            line = Num(line)
            if line then
                any = true
                seen[line] = true
                local p = c.profs[line] or {}
                c.profs[line] = p
                p.name, p.icon = Str(name) or p.name, Plain(icon) or p.icon
                p.rank, p.max, p.active = Num(rank) or p.rank, Num(max) or p.max, true
            end
        end
    end
    -- Verlernte Berufe bleiben gespeichert, werden aber nicht mehr angezeigt.
    -- Ohne eine einzige Antwort war das Spiel vielleicht noch nicht so weit.
    if any then for line, p in pairs(c.profs) do if not seen[line] then p.active = false end end end
end

local function ReadSchematic(id, r)
    local s = Skill("GetRecipeSchematic", id, false)
    if type(Plain(s)) ~= "table" then return end
    r.out = Num(Field(s, "outputItemID")) or r.out
    r.min = Num(Field(s, "quantityMin")) or r.min or 1
    r.max = Num(Field(s, "quantityMax")) or r.max or r.min
    local slots = Field(s, "reagentSlotSchematics")
    if type(slots) ~= "table" then return end
    local list = {}
    for _, slot in ipairs(slots) do
        local reagents, need = Field(slot, "reagents"), Num(Field(slot, "quantityRequired"))
        if type(reagents) == "table" and need and need > 0 and Field(slot, "required") ~= false then
            local e
            for _, one in ipairs(reagents) do
                local item = Num(Field(one, "itemID"))
                if item and not e then e = { id = item, n = need }
                elseif item then e.alt = e.alt or {} e.alt[#e.alt + 1] = item end -- andere Qualitaetsstufen
            end
            if e then list[#list + 1] = e end
        end
    end
    if #list > 0 or not r.reag then r.reag = list end
end

local function ReadCooldown(c, id, r)
    local left, _, charges = Skill("GetRecipeCooldown", id)
    left, charges = Num(left), Num(charges)
    local now, old = DB.Now(), c.cds[id]
    if left and left > 0 and not (charges and charges > 0) then
        if left >= Berufe.LONG_CD or old then
            local ready = math.floor(now + left + 0.5)
            if not old or math.abs((old.ready or 0) - ready) > 60 then
                c.cds[id] = { ready = ready, len = math.max(left, r.cd or 0), told = nil }
            end
            r.cd = math.max(r.cd or 0, left)
        end
    elseif left and old and (old.ready or 0) > now then
        old.ready = now -- frueher bereit als gedacht
    end
end

-- true, wenn das Rezept gelernt und gemerkt ist
local function ReadRecipe(c, line, id)
    local ri = Skill("GetRecipeInfo", id)
    if not ri or Field(ri, "learned") ~= true then return false end
    local recipes = Store().recipes
    local r = recipes[id] or {}
    r.name, r.icon = Str(Field(ri, "name")) or r.name, Plain(Field(ri, "icon")) or r.icon
    r.prof = line
    Try(ReadSchematic, id, r)
    if not r.name then return false end
    recipes[id] = r
    c.recipes[id] = true
    Try(ReadCooldown, c, id, r)
    return true
end

function Berufe.ScanRecipes()
    local c = CharData()
    if not c or type(_G.C_TradeSkillUI) ~= "table" then return false end
    -- Verlinkte Fenster anderer Spieler, Gildenansicht und Lehrer zaehlen nicht
    for _, fn in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsTradeSkillGuildMember", "IsNPCCrafting" }) do
        if Skill(fn) == true then return false end
    end
    ReadProfessions()
    local info = Skill("GetBaseProfessionInfo")
    local line = Num(Field(info, "professionID"))
    if not line or line == 0 then return false end
    local p = c.profs[line] or {}
    c.profs[line] = p
    p.active = true
    p.name = Str(Field(info, "professionName")) or p.name
    p.rank, p.max = p.rank or Num(Field(info, "skillLevel")), p.max or Num(Field(info, "maxSkillLevel"))
    p.seen = DB.Now()

    local ids = Skill("GetAllRecipeIDs")
    if type(Plain(ids)) ~= "table" or #ids == 0 then ids = Skill("GetFilteredRecipeIDs") end
    if type(Plain(ids)) ~= "table" then return false end
    local found = 0
    for _, id in ipairs(ids) do
        id = Num(id)
        -- Jedes Rezept fuer sich: ein Fehler darf die uebrigen nicht aufhalten
        if id and Try(ReadRecipe, c, line, id) then found = found + 1 end
    end
    Changed()
    return found
end

-- { { line, name, icon } } fuer den Filter; nur Berufe, die ein Charakter gerade hat
function Berufe.Professions(scope)
    local seen, list = {}, {}
    for _, e in ipairs(Chars(scope)) do
        for line, p in pairs(e.data.profs or {}) do
            if p.active ~= false and p.name and not seen[line] then
                seen[line] = true
                list[#list + 1] = { line = line, name = p.name, icon = p.icon }
            end
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

-- ============================================================
-- Taschen, Bank, Twinks, Gildenbank
-- ============================================================
local function BagSets()
    local St = _G.GrindkeepStorage
    if St and St._BagIds then
        local ok, bags, bank = pcall(St._BagIds)
        if ok and type(bags) == "table" and type(bank) == "table" then return bags, bank end
    end
    return { [0] = true, true, true, true, true }, {}
end

local function NumSlots(bag)
    return Num((Call(type(_G.C_Container) == "table" and C_Container.GetContainerNumSlots or nil, bag))) or 0
end

-- frei = { [Nummer] = Anzahl }, gebunden = ebenso; dritter Wert: gab es ueberhaupt Faecher?
local function ReadBags(set)
    local free, bound, slots = {}, {}, 0
    for bag in pairs(set) do
        local n = NumSlots(bag)
        slots = slots + n
        for slot = 1, n do
            local info = Call(C_Container.GetContainerItemInfo, bag, slot)
            local id, count = Num(Field(info, "itemID")), Num(Field(info, "stackCount"))
            if id and count and count > 0 then
                local t = Field(info, "isBound") == true and bound or free
                t[id] = (t[id] or 0) + count
            end
        end
    end
    return free, bound, slots
end

local bankOpen = false
local function ReadItemCooldowns(c)
    for _, item in ipairs(Berufe.CD_ITEMS) do
        local key = "i" .. item
        if (c.bags[item] or 0) + (c.bagsBound[item] or 0) > 0 then
            local start, len = ItemApi("GetItemCooldown", item)
            if not Num(start) and type(_G.C_Container) == "table" then start, len = Call(C_Container.GetItemCooldown, item) end
            start, len = Num(start), Num(len)
            local clock = (GetTime and GetTime()) or 0
            if start and len and start > 0 and len >= Berufe.LONG_CD then
                local ready = math.floor(DB.Now() + start + len - clock + 0.5)
                local old = c.cds[key]
                if not old or math.abs((old.ready or 0) - ready) > 60 then c.cds[key] = { ready = ready, len = len, item = item } end
            end
        end
    end
end

function Berufe.ScanItems(part)
    local c = CharData()
    if not c then return end
    local bags, bank = BagSets()
    if part == "bank" then
        local free, bound, slots = ReadBags(bank)
        if slots == 0 then return end -- Bank nicht lesbar: alten Stand behalten
        c.bank, c.bankBound, c.bankAt = free, bound, DB.Now()
    else
        c.bags, c.bagsBound = ReadBags(bags)
        c.bagsAt = DB.Now()
        ReadItemCooldowns(c)
    end
    Berufe.CheckBooks()
    Changed()
end

local function Sum(t, r)
    local n = t and t[r.id] or 0
    for _, alt in ipairs(r.alt or {}) do n = n + (t and t[alt] or 0) end
    return n
end

-- Bestand fuer ein Material { id, alt }: Tasche und Bank des eigenen
-- Charakters, Twinks (nur nicht gebundene Sachen), Gildenbank
function Berufe.Have(r)
    local me = CharKey()
    local have, who = { bag = 0, bank = 0, alts = 0, guild = 0 }, {}
    local names = {} -- Name -> Charakter
    local line = {} -- Charakter -> Zeile in who
    local function AddAlt(key, name, n)
        if n <= 0 then return end
        have.alts = have.alts + n
        if not line[key] then line[key] = { name = name, count = 0 } who[#who + 1] = line[key] end
        line[key].count = line[key].count + n
    end
    for _, e in ipairs(Chars("all", true)) do
        local c = e.data
        local near = e.key == me or Reachable(c)
        for _, name in ipairs({ c.name or c.dbKey, c.dbKey }) do
            local k = DB.NameKey(name) or name
            if near and (not names[k] or names[k].data.gone) then names[k] = e end
        end
        if not near or c.gone then -- fremder Realm oder geloescht: unerreichbar
        elseif e.key == me then
            have.bag = Sum(c.bags, r) + Sum(c.bagsBound, r)
            have.bank = Sum(c.bank, r) + Sum(c.bankBound, r)
        else
            AddAlt(e.key, Berufe.CharName(c), Sum(c.bags, r) + Sum(c.bank, r))
        end
    end
    -- Lager-Twinks, die sich seit 1.14.0 noch nicht angemeldet haben. War ein
    -- Twink schon da, aber noch nicht an der Bank, gilt fuer die Bank weiter
    -- der Stand, den das Lager kennt.
    local ids = { r.id }
    for _, alt in ipairs(r.alt or {}) do ids[#ids + 1] = alt end
    for _, id in ipairs(ids) do
        local _, sources = DB.GetStorageCount(id)
        for _, s in ipairs(sources or {}) do
            local e = names[DB.NameKey(s.name) or s.name]
            if not e then AddAlt(s.name, s.name, s.count)
            elseif not e.data.bankAt and not e.data.gone then
                if e.key == me then have.bank = have.bank + (s.bank or 0)
                else AddAlt(e.key, Berufe.CharName(e.data), s.bank or 0) end
            end
        end
        have.guild = have.guild + (DB.GetInventoryCount(id) or 0)
    end
    have.own = have.bag + have.bank + have.alts
    have.total = have.own + have.guild
    have.who = who
    return have
end

-- ============================================================
-- Lohnt sich das?
-- ============================================================
-- { cost, approx, value, profit, unsure }: nil = kein Preis bekannt.
-- unsure = Material, von dem nur bekannt ist, was der Haendler dafuer zahlt.
-- Der Einkauf kostet meist viel mehr, also gibt es dann keinen Gewinn.
function Berufe.Calc(r)
    local cost, approx, unsure = 0, false, nil
    if not r.reag or #r.reag == 0 then cost = nil end
    for _, m in ipairs(r.reag or {}) do
        local _, raw, vendor = Berufe.Price(m.id)
        if raw and cost then
            cost = cost + raw * m.n
            approx = approx or vendor
            if vendor and not Berufe.VENDOR[m.id] then unsure = unsure or m.id end
        else
            cost = nil
        end
    end
    local res = { cost = cost, approx = approx, unsure = cost and unsure or nil }
    if r.out then
        local value, _, vendor = Berufe.Price(r.out)
        if value then res.value, res.vendor = value * ((r.min or 1) + (r.max or r.min or 1)) / 2, vendor end
    end
    if res.cost and res.value and not res.unsure then res.profit = res.value - res.cost end
    return res
end

local function LearnedBy(id, scope, prof)
    for _, e in ipairs(Chars(scope)) do
        local p = e.data.profs and e.data.profs[prof]
        if e.data.recipes and e.data.recipes[id] and not (p and p.active == false) then return e end
    end
    return nil
end

-- Liste der Rezepte, bester Gewinn zuerst, ohne Preis am Ende
function Berufe.Recipes(scope, prof)
    local list, stock = {}, {}
    for id, r in pairs(Store().recipes) do
        if prof == nil or prof == "all" or tostring(r.prof) == tostring(prof) then
            local who = LearnedBy(id, scope, r.prof)
            if who then
                local e = Berufe.Calc(r)
                e.id, e.r, e.who = id, r, who
                e.name = r.name
                if r.reag and #r.reag > 0 then
                    for _, m in ipairs(r.reag) do
                        stock[m.id] = stock[m.id] or Berufe.Have(m).own
                        local n = math.floor(stock[m.id] / m.n)
                        if not e.can or n < e.can then e.can = n end
                    end
                end
                e.cd = who.data.cds and who.data.cds[id]
                local p = who.data.profs[r.prof]
                e.profName = p and p.name or ""
                list[#list + 1] = e
            end
        end
    end
    table.sort(list, function(a, b)
        if (a.profit ~= nil) ~= (b.profit ~= nil) then return a.profit ~= nil end
        if a.profit and a.profit ~= b.profit then return a.profit > b.profit end
        if a.name ~= b.name then return a.name < b.name end
        return a.id < b.id
    end)
    return list
end

-- ============================================================
-- Was fehlt mir? und Einkaufsliste
-- ============================================================
-- plans: { [Rezept] = Anzahl der Herstellungen }
function Berufe.Need(plans)
    local need, order = {}, {}
    for id, n in pairs(plans) do
        local r = Store().recipes[id]
        for _, m in ipairs(r and r.reag or {}) do
            if not need[m.id] then
                need[m.id] = { id = m.id, alt = m.alt, n = 0 }
                order[#order + 1] = need[m.id]
            end
            need[m.id].n = need[m.id].n + m.n * n
        end
    end
    local cost, approx, unknown = 0, false, false
    for _, m in ipairs(order) do
        m.have = Berufe.Have(m)
        m.missing = math.max(0, m.n - m.have.total)
        m.name, m.q = Berufe.Item(m.id)
        if m.missing > 0 then
            local _, raw, vendor = Berufe.Price(m.id)
            if raw then
                cost = cost + raw * m.missing
                approx = approx or vendor
                if vendor and not Berufe.VENDOR[m.id] then unknown = true end
            else
                unknown = true
            end
        end
    end
    table.sort(order, function(a, b)
        if a.missing ~= b.missing then return a.missing > b.missing end
        return a.name < b.name
    end)
    return { list = order, cost = cost, approx = approx, unknown = unknown }
end

function Berufe.Plans()
    local valid = {}
    for id, n in pairs(Store().plans) do
        if Store().recipes[id] and type(n) == "number" and n > 0 then valid[id] = n end
    end
    return valid
end
function Berufe.AddPlan(id, n)
    if not Store().recipes[id] or not n or n < 1 then return end
    Store().plans[id] = math.min(9999, (Store().plans[id] or 0) + n)
    Changed()
end
function Berufe.ClearPlans()
    Store().plans = {}
    Changed()
end

function Berufe.ListText(need)
    local lines = {}
    for _, m in ipairs(need.list) do
        if m.missing > 0 then lines[#lines + 1] = m.missing .. " " .. m.name end
    end
    return table.concat(lines, "\n")
end

-- ============================================================
-- Lange Abklingzeiten
-- ============================================================
-- { { char, name, prof, ready, left, share, more = { Namen } } }, das Naechste zuerst.
-- Gleiche Bereitzeit beim selben Charakter = gemeinsame Abklingzeit, eine Zeile.
function Berufe.Cooldowns()
    local list, now = {}, DB.Now()
    for _, e in ipairs(Chars("all")) do
        local mine = {}
        for id, cd in pairs(e.data.cds or {}) do
            local r = Store().recipes[id]
            local name, prof
            if cd.item then name = Berufe.Item(cd.item)
            elseif r and e.data.recipes[id] then
                local p = e.data.profs[r.prof]
                if not (p and p.active == false) then name, prof = r.name, p and p.name end
            end
            if name and cd.ready then mine[#mine + 1] = { id = id, cd = cd, name = name, prof = prof, char = e } end
        end
        table.sort(mine, function(a, b)
            if a.cd.ready ~= b.cd.ready then return a.cd.ready < b.cd.ready end
            return a.name < b.name
        end)
        local last
        for _, m in ipairs(mine) do
            if last and last.prof == m.prof and math.abs(last.ready - m.cd.ready) <= 5 then
                last.more[#last.more + 1] = m.name
                last.cds[#last.cds + 1] = m.cd
            else
                local left = math.max(0, m.cd.ready - now)
                last = { char = m.char, name = m.name, prof = m.prof, ready = m.cd.ready, left = left,
                    share = 1 - math.min(1, left / math.max(1, m.cd.len or left)), more = {}, cds = { m.cd } }
                list[#list + 1] = last
            end
        end
    end
    table.sort(list, function(a, b)
        if a.ready ~= b.ready then return a.ready < b.ready end
        return a.name < b.name
    end)
    return list
end

-- Einmal melden, wenn etwas bereit ist
function Berufe.CheckCooldowns()
    local changed = false
    for _, e in ipairs(Berufe.Cooldowns()) do
        if e.left <= 0 and not e.cds[1].told then
            for _, cd in ipairs(e.cds) do cd.told = true end
            changed = true
            if DB.GetSetting("berufeCdNotice") ~= false then
                Print(string.format(#e.more > 0 and L["BERUFE_CD_READY_MORE"] or L["BERUFE_CD_READY"],
                    Berufe.CharName(e.char.data), e.name, #e.more))
            end
        end
    end
    if changed then Changed() end
end

-- ============================================================
-- Herstellungs-Tagebuch
-- ============================================================
local begun          -- zuletzt im Berufsfenster gestartet: { id, t }
local casts = {}     -- Zauber gelungen, Ergebnis steht noch aus
local results = {}   -- Ergebnis da, Zauber steht noch aus
local late = {}      -- geschaetzt gebucht, das Ergebnis kann noch kommen: { item, n, entry, unit, t }
local hidden         -- wann zuletzt ein Zauber mit gesperrter Nummer kam

local function Log(id, made, exact)
    local c = CharData()
    local r = Store().recipes[id]
    if not c or not r then return end
    local calc = Berufe.Calc(r)
    local now = DB.Now()
    local out = r.out and Berufe.Price(r.out)
    local value = out and out * made or nil
    local d = c.diary
    local last = d[#d]
    if not (last and last.id == id and now - (last.last or last.t) <= Berufe.MERGE and Tag.Key(last.t) == Tag.Key(now)
        and last.unsure == calc.unsure and (last.cost == nil) == (calc.cost == nil) and (last.value == nil) == (value == nil)) then
        last = { id = id, t = now, n = 0, made = 0, cost = calc.cost and 0 or nil, value = value and 0 or nil, unsure = calc.unsure }
        d[#d + 1] = last
        while #d > Berufe.KEEP_DIARY do table.remove(d, 1) end
    end
    last.last = now
    last.n, last.made = last.n + 1, last.made + made
    if calc.cost then last.cost = last.cost + calc.cost end
    if value then last.value = last.value + value end
    if calc.approx then last.approx = true end
    if not exact then last.guess = true end
    ReadCooldown(c, id, r)
    Soon("cd", 1, function() ReadCooldown(c, id, r) Changed() end)
    Changed()
    return last, out
end

local function RecipeFor(item)
    if begun and GetTime() - begun.t < 60 then
        local r = Store().recipes[begun.id]
        if r and r.out == item then return begun.id end
    end
    local c = CharData()
    for id in pairs(c and c.recipes or {}) do
        local r = Store().recipes[id]
        if r and r.out == item then return id end
    end
    return nil
end

-- Ergebnis zu einer schon geschaetzten Buchung: nur die Menge richtigstellen
local function FixLate(item, n)
    for i = #late, 1, -1 do if GetTime() - late[i].t > Berufe.LATE then table.remove(late, i) end end
    if hidden and GetTime() - hidden <= Berufe.PAIR then return false end -- gehoert zu einem anderen Zauber
    for i = #late, 1, -1 do -- die juengste zuerst: aeltere bekamen vielleicht nie ein Ergebnis
        local x = late[i]
        if x.item == item then
            table.remove(late, i)
            x.entry.made = x.entry.made + n - x.n
            if x.unit and x.entry.value then x.entry.value = x.entry.value + x.unit * (n - x.n) end
            Changed()
            return true
        end
    end
    return false
end

local function OnCast(spell)
    if spell ~= nil and Plain(spell) == nil then hidden = GetTime() end
    spell = Num(spell)
    local r = spell and Store().recipes[spell]
    if not r then return end
    for i, e in ipairs(results) do
        if r.out == nil or e.item == r.out then
            table.remove(results, i)
            e.done = true
            Log(spell, e.n, true)
            return
        end
    end
    local cast = { id = spell }
    casts[#casts + 1] = cast
    After(Berufe.PAIR, function()
        if cast.done then return end
        for i, x in ipairs(casts) do if x == cast then table.remove(casts, i) break end end
        local n = r.min or 1
        local entry, unit = Log(cast.id, n, n == (r.max or n))
        if entry and r.out then late[#late + 1] = { item = r.out, n = n, entry = entry, unit = unit, t = GetTime() } end
    end)
end

local function OnResult(data)
    local item, n = Num(Field(data, "itemID")), Num(Field(data, "quantity"))
    if not item or not n or n < 1 then return end
    for i, cast in ipairs(casts) do
        if Store().recipes[cast.id].out == item then
            table.remove(casts, i)
            cast.done = true
            Log(cast.id, n, true)
            return
        end
    end
    if FixLate(item, n) then return end
    -- Gesperrte Zaubernummer oder Ergebnis vor dem Zauber: kurz warten
    local e = { item = item, n = n }
    results[#results + 1] = e
    After(Berufe.PAIR, function()
        if e.done then return end
        for i, x in ipairs(results) do if x == e then table.remove(results, i) break end end
        local id = RecipeFor(item)
        if id then Log(id, n, true) end
    end)
end

-- { list (neueste zuerst), made, kinds, cost, value, profit, open } ; open = Eintraege ohne Preis
function Berufe.Diary(scope, period)
    local from
    local days = tonumber(period)
    if days then from = Tag.Start(days - 1) end
    local res = { list = {}, made = 0, kinds = 0, cost = 0, value = 0, profit = 0, open = 0 }
    local kinds = {}
    for _, e in ipairs(Chars(scope, true)) do
        for _, d in ipairs(e.data.diary or {}) do
            local r = Store().recipes[d.id]
            if r and (not from or d.t >= from) then
                local known = d.cost and d.value and not d.unsure
                res.list[#res.list + 1] = { d = d, r = r, char = e, profit = known and d.value - d.cost or nil }
                res.made = res.made + d.made
                if not kinds[d.id] then kinds[d.id] = true res.kinds = res.kinds + 1 end
                -- Summen nur aus Eintraegen, bei denen beide Preise bekannt sind,
                -- sonst passten Material, Wert und Gewinn nicht zusammen
                if known then
                    res.cost, res.value = res.cost + d.cost, res.value + d.value
                else
                    res.open = res.open + 1
                end
            end
        end
    end
    res.profit = res.value - res.cost
    table.sort(res.list, function(a, b) return a.d.t > b.d.t end)
    return res
end

-- ============================================================
-- Ungelernte Rezepte in Taschen und Bank
-- ============================================================
local bookProf = {} -- Nummer -> Beruf, false = kein Rezept
local function BookProf(id)
    if bookProf[id] == nil then
        local _, _, _, _, _, class, sub = ItemApi("GetItemInfoInstant", id)
        if not Num(class) then return nil end
        bookProf[id] = class == Berufe.RECIPE_CLASS and (Berufe.RECIPE_PROF[Num(sub) or -1] or 0)
    end
    return bookProf[id] or nil
end

-- Noetige Fertigkeit und "Bereits bekannt" stehen nur im Tooltip
local function ReadBook(id)
    local data = type(_G.C_TooltipInfo) == "table" and Call(C_TooltipInfo.GetItemByID, id)
    local lines = Field(data, "lines")
    if type(lines) ~= "table" then return nil, nil end
    local skill, known = nil, false
    for _, line in ipairs(lines) do
        local text = Texte.Plain(Str(Field(line, "leftText")))
        if Texte.Read("ITEM_SPELL_KNOWN", text) then known = true end
        if not skill then
            local _, need = Texte.Read("ITEM_MIN_SKILL", text) -- Beruf, Fertigkeit
            skill = Num(need)
        end
    end
    return skill, known
end

local function CheckBook(c, books, id)
    if not BookProf(id) then return end
    local skill, known = ReadBook(id)
    books[id] = books[id] or {}
    books[id].skill = skill or books[id].skill
    if known ~= nil then c.knows[id] = known end
end

-- Fuer den eigenen Charakter festhalten, welche der Rezepte er schon kann
function Berufe.CheckBooks()
    local c = CharData()
    if not c then return end
    local books = Store().books
    for _, e in ipairs(Chars("all")) do
        for _, part in ipairs({ "bags", "bagsBound", "bank", "bankBound" }) do
            for id in pairs(e.data[part] or {}) do Try(CheckBook, c, books, id) end
        end
    end
end

-- { { id, name, q, places = { { char, part, n } }, state, who = {...} } }
-- state: "can" kann es lernen, "soon" Fertigkeit reicht noch nicht,
-- "known" kann schon jeder, "nobody" kein eigener Charakter hat den Beruf
function Berufe.Books(scope)
    local map, list = {}, {}
    for _, e in ipairs(Chars(scope)) do
        for _, part in ipairs({ "bags", "bagsBound", "bank", "bankBound" }) do
            for id, n in pairs(e.data[part] or {}) do
                local prof = BookProf(id)
                if prof then
                    local b = map[id]
                    if not b then
                        b = { id = id, prof = prof, places = {}, onlyFor = {}, free = false }
                        b.name, b.q = Berufe.Item(id)
                        map[id] = b
                        list[#list + 1] = b
                    end
                    b.places[#b.places + 1] = { char = e, part = part:find("bank") and "bank" or "bags", n = n }
                    if part:find("Bound") then b.onlyFor[e.key] = true else b.free = true end
                end
            end
        end
    end
    local order = { can = 1, soon = 2, known = 3, nobody = 4 }
    for _, b in ipairs(list) do
        local need = (Store().books[b.id] or {}).skill
        b.skill, b.who, b.state = need, {}, "nobody"
        for _, e in ipairs(Chars("all")) do
            local p = e.data.profs and e.data.profs[b.prof]
            if p and p.active ~= false and (b.free or b.onlyFor[e.key]) then
                local state
                if e.data.knows and e.data.knows[b.id] then state = "known"
                elseif need and (p.rank or 0) < need then state = "soon"
                else state = "can" end
                b.who[#b.who + 1] = { char = e, state = state, rank = p.rank or 0, prof = p.name }
                if order[state] < order[b.state] then b.state = state end
            end
        end
        table.sort(b.who, function(x, y)
            if x.state ~= y.state then return order[x.state] < order[y.state] end
            return x.rank > y.rank
        end)
    end
    table.sort(list, function(a, b)
        if a.state ~= b.state then return order[a.state] < order[b.state] end
        return a.name < b.name
    end)
    return list
end

-- ============================================================
-- Platz fuer die besonderen Funktionen einzelner Berufe (kommen spaeter)
-- ============================================================
-- build(frame) wird einmal beim ersten Anzeigen aufgerufen und darf eine
-- Funktion zurueckgeben, die danach bei jedem Neuzeichnen laeuft.
Berufe.extras = {}
function Berufe.RegisterExtra(line, build, title)
    Berufe.extras[line] = { build = build, title = title }
    Changed()
end

-- ============================================================
-- Ereignisse
-- ============================================================
local BANKER = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.Banker or 8

local function ScanSoon() Soon("recipes", 0.5, Berufe.ScanRecipes) end

local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(_, event, a, b, c)
    if event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
        if a ~= BANKER then return end
        event = "BANKFRAME_OPENED"
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        if a ~= BANKER then return end
        event = "BANKFRAME_CLOSED"
    end
    if event == "PLAYER_LOGIN" then
        After(3, function()
            ReadProfessions()
            Berufe.ScanItems("bags")
            Berufe.CheckCooldowns()
        end)
        if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(30, Berufe.CheckCooldowns) end
    elseif event == "BANKFRAME_OPENED" then
        bankOpen = true
        Berufe.ScanItems("bank")
        Soon("bank", 0.6, function() if bankOpen then Berufe.ScanItems("bank") end end)
    elseif event == "BANKFRAME_CLOSED" then
        bankOpen = false
        Soon("bags", 0.6, function() Berufe.ScanItems("bags") end)
    elseif event == "BAG_UPDATE_DELAYED" or event == "PLAYERBANKSLOTS_CHANGED" then
        -- Bei offener Bank beide sofort zusammen lesen, sonst zaehlte ein
        -- verschobener Stapel doppelt oder gar nicht
        if bankOpen then
            Berufe.ScanItems("bank")
            Berufe.ScanItems("bags")
        else
            Soon("bags", 0.6, function() Berufe.ScanItems("bags") end)
        end
    elseif event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_LIST_UPDATE" then
        ScanSoon()
    elseif event == "NEW_RECIPE_LEARNED" then
        ScanSoon()
        Soon("books", 1, function() Berufe.CheckBooks() Changed() end)
    elseif event == "SKILL_LINES_CHANGED" then
        Soon("skills", 1, function() ReadProfessions() Changed() end)
    elseif event == "TRADE_SKILL_CRAFT_BEGIN" then
        local id = Num(a)
        if id then begun = { id = id, t = GetTime() } end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if Plain(a) == "player" then OnCast(c) end
    elseif event == "TRADE_SKILL_ITEM_CRAFTED_RESULT" then
        OnResult(a)
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        Soon("names", 1, Changed)
    end
end)
for _, ev in ipairs({ "PLAYER_LOGIN", "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "BAG_UPDATE_DELAYED",
    "PLAYERBANKSLOTS_CHANGED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
    "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED",
    "TRADE_SKILL_CRAFT_BEGIN", "TRADE_SKILL_ITEM_CRAFTED_RESULT", "GET_ITEM_INFO_RECEIVED" }) do
    pcall(frame.RegisterEvent, frame, ev)
end
if frame.RegisterUnitEvent then
    pcall(frame.RegisterUnitEvent, frame, "UNIT_SPELLCAST_SUCCEEDED", "player")
end

-- Nur fuer Tests
Berufe._Store = Store
Berufe._CharData = CharData
Berufe._ReadProfessions = ReadProfessions
Berufe._ClearPrices = function() pricesAt = nil end
_G.GrindkeepAuktion.OnUpdate(function() pricesAt = nil Changed() end) -- neuer Scan
Berufe._OnEvent = function(...) frame:GetScript("OnEvent")(frame, ...) end
