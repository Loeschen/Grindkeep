--[[
    Tests fuer den Bereich Berufe (seit 1.14.0): Berufe.lua, BerufeUI.lua.

    Aufruf (aus dem Hauptordner des Addons):
        lua5.1 tests/berufe.lua forever
        lua5.1 tests/berufe.lua retail
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
local profile = arg[1] or "forever"
Stub.locale = profile == "forever" and "deDE" or "enUS"
Stub.Install(profile)

local SECRET = setmetatable({}, { __index = function() error("gesperrter Wert benutzt") end, __lt = function() error("verglichen") end })
_G.issecretvalue = function(v) return rawequal(v, SECRET) end
_G.GetMoney = function() return 0 end
local G = { guid = "Player-1-A", prof = 171, learned = {}, cd = {}, filtered = nil, known = {} }
_G.UnitGUID = function() return G.guid end

local function I(id, name, class, sub, ah, sell) Stub.items[id] = { name = name, quality = 1, type = "x", class = class or 7, subclass = sub or 0, ah = ah, sell = sell or 0 } end
I(501, "Kraut", 7, 9, 1000) I(502, "Phiole", 7, 9, nil, 40) I(503, "Trank", 0, 1, 5000) I(504, "Unverkäuflich", 0, 1) I(505, "Barren", 7, 7, 100000)
I(601, "Rezept: Trank", 9, 6) I(602, "Muster: Tasche", 9, 2) I(603, "Pläne: Gurt", 9, 4) I(15846, "Salzstreuer", 7, 0)
C_Item.GetItemInfo = function(q)
    local it = Stub.items[tonumber(q) or 0]
    if it then return it.name, Stub.Link(tonumber(q)), it.quality, 1, 1, it.type, "", 20, "", 134400, it.sell end
end
_G.Auctionator = { API = { v1 = { GetAuctionPriceByItemID = function(_, id) return Stub.items[id] and Stub.items[id].ah end } } }

local RECIPES = {
    [1001] = { name = "Trank brauen", out = 503, n = 1, m = 1, reag = { { 501, 2 }, { 502, 1 } } },
    [1002] = { name = "Transmutieren", out = 505, n = 1, m = 1, reag = { { 501, 1 } } },
    [1003] = { name = "Verzaubern", reag = { { 501, 3 } } },
    [1004] = { name = "Transmutieren 2", out = 504, n = 1, m = 3, reag = { { 501, 1 } } },
}
local function schematic(id)
    local r, slots = RECIPES[id], {}
    for i, m in ipairs(r.reag) do slots[i] = { reagents = { { itemID = m[1] } }, quantityRequired = m[2], required = true } end
    slots[#slots + 1] = { reagents = { { itemID = 777 } }, quantityRequired = 1, required = false } -- freiwilliges Material
    return { outputItemID = r.out, quantityMin = r.n or 1, quantityMax = r.m or 1, reagentSlotSchematics = slots }
end
_G.C_TradeSkillUI = {
    IsTradeSkillLinked = function() return G.linked or false end, IsTradeSkillGuild = function() return false end, IsNPCCrafting = function() return false end,
    GetBaseProfessionInfo = function() return { professionID = G.prof, professionName = "Alchemie", skillLevel = 285, maxSkillLevel = 300 } end,
    GetFilteredRecipeIDs = function() return G.filtered or { 1001, 1002, 1003, 1004 } end,
    GetRecipeInfo = function(id) return { learned = G.learned[id] ~= false, name = RECIPES[id].name, icon = 1 } end,
    GetRecipeSchematic = schematic,
    GetRecipeCooldown = function(id) return G.cd[id] end,
}
G.profs = { { "Alchemie", 285, 171 }, { "Kochkunst", 10, 185 } }
_G.GetProfessions = function() return 1, nil, nil, nil, 2 end
_G.GetProfessionInfo = function(i) local p = G.profs[i] if p then return p[1], 1, p[2], 300, 0, 0, p[3] end end
_G.ITEM_MIN_SKILL, _G.ITEM_SPELL_KNOWN = "Benötigt %s (%d)", "Bereits bekannt"
_G.C_TooltipInfo = { GetItemByID = function(id)
    local l = { { leftText = "Name" } }
    if id == 601 then l[2] = { leftText = "Benötigt Alchemie (300)" } end
    if G.known[id] then l[#l + 1] = { leftText = "Bereits bekannt" } end
    return { lines = l }
end }
G.itemCd = { 0, 0 }
C_Item.GetItemCooldown = function() return G.itemCd[1], G.itemCd[2] end

Stub.LoadAddon(".")
Stub.Fire("ADDON_LOADED", "Grindkeep")
Stub.Fire("PLAYER_LOGIN")
Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
Stub.Advance(5, 0.5)

local B, UI, BUI, DB, L = GrindkeepBerufe, GrindkeepUI, GrindkeepBerufeUI, GrindkeepDatabase, GrindkeepLocale
local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1 else
        failed = failed + 1
        io.stdout:write(("FAIL [berufe %s] %s\n    %s\n"):format(profile, name, tostring(err)))
    end
end
local function eq(a, e, what)
    if a ~= e then error(("%s: erwartet %s, bekommen %s"):format(what or "Wert", tostring(e), tostring(a)), 2) end
end
local function truthy(v, what) if not v then error((what or "Bedingung") .. " nicht erfuellt", 2) end end
local function pass(sec) Stub.now = Stub.now + sec Stub.Advance(math.min(sec, 12), 0.5) end
local function db() return GrindkeepBerufeDB end
local function me() return db().chars["Player-1-A"] end
B.VENDOR[502] = true -- die Phiole im Beispiel ist billige Haendlerware
local function find(list, id) for _, e in ipairs(list) do if e.id == id then return e end end end

test("Rezepte werden gemerkt, nur gelernte", function()
    G.learned[1003] = false
    Stub.Fire("TRADE_SKILL_SHOW") pass(1)
    truthy(me().recipes[1001] and me().recipes[1002]) eq(me().recipes[1003], nil, "ungelernt")
    eq(#db().recipes[1001].reag, 2, "freiwilliges Material zaehlt nicht") eq(db().recipes[1001].out, 503) eq(me().profs[171].rank, 285)
end)

test("Filter im Berufsfenster loescht nichts", function()
    G.filtered = { 1001 }
    Stub.Fire("TRADE_SKILL_LIST_UPDATE") pass(1)
    truthy(me().recipes[1002], "bleibt gemerkt")
    G.filtered = nil
end)

test("Fremde Berufsfenster zaehlen nicht", function()
    G.linked, G.learned[1003] = true, true
    Stub.Fire("TRADE_SKILL_SHOW") pass(1)
    eq(me().recipes[1003], nil)
    G.linked = false
    Stub.Fire("TRADE_SKILL_SHOW") pass(1)
    truthy(me().recipes[1003])
end)

test("Lohnt sich das: Auktionspreis minus 5 %, Sortierung", function()
    local list = B.Recipes("me", "all")
    eq(list[1].id, 1002, "bester Gewinn zuerst")
    eq(list[1].profit, 95000 - 1000) eq(list[1].approx, false)
    local t = find(list, 1001)
    eq(t.value, 4750) eq(t.cost, 2040) eq(t.approx, true, "Phiole nur mit Haendlerpreis")
    eq(find(list, 1003).value, nil, "Verzauberung ohne Ergebnis") eq(find(list, 1003).profit, nil)
    eq(find(list, 1004).profit, nil, "kein Preis = unbekannt, nicht 0")
    eq(#B.Recipes("me", "185"), 0, "anderer Beruf")
end)

test("Bestand: Tasche, Bank, Twinks, Gildenbank", function()
    Stub.bags = { [0] = { { id = 501, count = 3 }, { id = 501, count = 2, bound = true } }, [-1] = { { id = 501, count = 4 } } }
    Stub.Fire("BAG_UPDATE_DELAYED") pass(2)
    local h = B.Have({ id = 501 })
    eq(h.bag, 5, "Tasche mit gebundenen") eq(h.bank, 0, "Bank noch nie offen")
    Stub.Fire("BANKFRAME_OPENED") pass(2)
    eq(B.Have({ id = 501 }).bank, 4)
    Stub.Fire("BANKFRAME_CLOSED")
    Stub.bags[-1] = nil
    Stub.Fire("BAG_UPDATE_DELAYED") pass(2)
    eq(B.Have({ id = 501 }).bank, 4, "geschlossene Bank behaelt den Stand")
    db().chars["Player-2-B"] = { name = "Merle", dbKey = "Merle-Testrealm", profs = { [197] = { name = "Schneiderei", rank = 300 } }, recipes = {}, bags = { [501] = 7 }, bagsBound = { [501] = 9 }, bank = {}, bankBound = {}, cds = {}, knows = {}, diary = {} }
    local count, inv = DB.GetStorageCount, DB.GetInventoryCount
    DB.GetStorageCount = function(id) if id == 501 then return 18, { { name = "Merle", count = 7 }, { name = "Lagerix", count = 11 } } end return 0, {} end
    DB.GetInventoryCount = function(id) return id == 501 and 20 or 0 end
    h = B.Have({ id = 501 })
    eq(h.alts, 18, "Twink nur einmal, gebundenes nicht, Lager-Twink dazu") eq(h.guild, 20) eq(h.own, 27) eq(h.total, 47)
    -- Was fehlt mir
    local need = B.Need({ [1001] = 30 })
    eq(need.list[1].id, 502, "das meiste zuerst") eq(need.list[1].missing, 30) eq(need.list[2].missing, 13)
    eq(need.cost, 30 * 40 + 13 * 1000) eq(need.approx, true)
    eq(B.ListText(need), "30 Phiole\n13 Kraut")
    B.AddPlan(1001, 10) B.AddPlan(1001, 5) B.AddPlan(1002, 40)
    eq(B.Plans()[1001], 15)
    eq(find(B.Need(B.Plans()).list, 501).n, 70, "Vorhaben zusammengezaehlt")
    B.ClearPlans() eq(next(B.Plans()), nil)
    eq(find(B.Recipes("me", "all"), 1002).can, 27, "Machbar ohne Gildenbank")
    DB.GetStorageCount, DB.GetInventoryCount = count, inv
end)

local function alt(name, realm, more)
    local c = { name = name, dbKey = name .. "-" .. realm, profs = {}, recipes = {}, bags = {}, bagsBound = {}, bank = {}, bankBound = {}, cds = {}, knows = {}, diary = {} }
    for k, v in pairs(more) do c[k] = v end
    return c
end

test("Nr. 1: Bankbestand des Lager-Twinks bleibt nach dem Anmelden", function()
    GrindkeepDB.storage["Lagerix-Testrealm"] = { enabled = true, name = "Lagerix", realm = "Testrealm",
        bags = { [505] = { count = 2 } }, bank = { [505] = { count = 11 } } }
    eq(B.Have({ id = 505 }).alts, 13, "vor dem Anmelden")
    db().chars["Player-3-C"] = alt("Lagerix", "Testrealm", { bags = { [505] = 3 }, bagsAt = 1 })
    local h = B.Have({ id = 505 })
    eq(h.alts, 14, "neue Tasche, bekannte Bank") eq(#h.who, 1) eq(h.who[1].count, 14)
    G.guid = "Player-3-C"
    local name = Stub.playerName
    Stub.playerName = "Lagerix"
    eq(B.Have({ id = 505 }).bank, 11, "er selbst")
    G.guid, Stub.playerName = "Player-1-A", name
    db().chars["Player-3-C"].bankAt = 1
    eq(B.Have({ id = 505 }).alts, 3, "Bank gelesen: nur noch der eigene Stand")
    GrindkeepDB.storage["Lagerix-Testrealm"], db().chars["Player-3-C"] = nil, nil
end)

test("Nr. 3: unerreichbare Charaktere zaehlen nicht mit", function()
    db().chars["Player-3-C"] = alt("Nah", "Testrealm", { realm = "Testrealm", bags = { [505] = 1 } })
    db().chars["Player-3-D"] = alt("Fern", "Fremdrealm", { realm = "Fremdrealm", bags = { [505] = 10 } })
    db().chars["Player-3-E"] = alt("Altfern", "Fremdrealm", { bags = { [505] = 100 } })
    db().chars["Player-3-F"] = alt("Unklar", "", { dbKey = "Unklar", bags = { [505] = 1000 } })
    eq(B.Have({ id = 505 }).alts, 1001, "nur eigener oder unbekannter Realm")
    local realm = Stub.realm
    Stub.realm = nil
    eq(B.Have({ id = 505 }).alts, 1111, "ohne Realm im Spiel zaehlt jeder")
    Stub.realm = realm
    SlashCmdList["GRINDKEEP"]("berufe entfernen Unklar")
    eq(B.Have({ id = 505 }).alts, 1, "entfernt") truthy(db().chars["Player-3-F"].bags[505], "nichts geloescht")
    SlashCmdList["GRINDKEEP"]("berufe entfernen " .. Stub.playerName) SlashCmdList["GRINDKEEP"]("berufe entfernen") SlashCmdList["GRINDKEEP"]("berufe")
    eq(me().gone, nil, "der eigene geht nicht")
    G.guid = "Player-3-F" B._CharData() G.guid = "Player-1-A"
    eq(db().chars["Player-3-F"].gone, nil, "Anmelden holt ihn zurueck")
    for _, k in ipairs({ "C", "D", "E", "F" }) do db().chars["Player-3-" .. k] = nil end
end)

test("Nr. 6: ohne Auktionspreis kein genauer Gewinn und nicht oben", function()
    I(506, "Seltenes Kraut", 7, 9, nil, 100) B._ClearPrices()
    db().recipes[1010] = { name = "Aus seltenem Kraut", prof = 171, out = 505, min = 1, max = 1, reag = { { id = 506, n = 1 }, { id = 502, n = 1 } } }
    me().recipes[1010] = true
    local list = B.Recipes("me", "all")
    local e = find(list, 1010)
    eq(e.profit, nil, "Gewinn") eq(e.unsure, 506) eq(e.cost, 140, "Material bleibt als ca. sichtbar") eq(e.approx, true)
    eq(list[1].id, 1002, "oben steht ein Rezept mit bekanntem Preis")
    for i, x in ipairs(list) do if x.id == 1010 then truthy(list[i - 1].id ~= 1010 and i > 2, "hinter allen bekannten") end end
    truthy(find(list, 1001).profit, "billige Haendlerware stoert nicht")
    eq(B.Need({ [1010] = 1 }).unknown, true, "Einkauf: mindestens")
    me().diary = {}
    B._OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "x", 1010) pass(5)
    local r = B.Diary("me", "7")
    eq(r.list[1].profit, nil, "Tagebuch") eq(r.open, 1) eq(r.profit, 0)
    UI.ShowTab("berufe") BUI._SetView("recipes") BUI._SetView("diary") BUI._SetView("recipes")
    Stub.items[506].ah = 2000 B._ClearPrices()
    eq(find(B.Recipes("me", "all"), 1010).profit, 95000 - 2040, "mit Auktionspreis wieder genau")
    db().recipes[1010], me().recipes[1010], me().diary = nil, nil, {}
end)

test("Nr. 7: auch der sechste und siebte Beruf", function()
    local old = _G.GetProfessions
    G.profs[3], G.profs[4] = { "Erste Hilfe", 150, 129 }, { "Angeln", 20, 356 }
    _G.GetProfessions = function() return 1, nil, nil, nil, 2, 3, 4 end
    db().recipes[1011] = { name = "Verband", prof = 129, out = 504, min = 1, max = 1, reag = { { id = 501, n = 1 } } }
    me().recipes[1011] = true
    Stub.Fire("SKILL_LINES_CHANGED") pass(2)
    eq(me().profs[129] and me().profs[129].active, true, "Erste Hilfe") eq(me().profs[356] and me().profs[356].rank, 20)
    truthy(find(B.Recipes("me", "all"), 1011), "Rezept sichtbar")
    _G.GetProfessions = old
    Stub.Fire("SKILL_LINES_CHANGED") pass(2)
    G.profs[3], G.profs[4] = nil, nil
    db().recipes[1011], me().recipes[1011], me().profs[129], me().profs[356] = nil, nil, nil, nil
end)

test("Abklingzeiten: merken, gemeinsam, einmal melden", function()
    G.cd = { [1002] = 169200, [1004] = 169200, [1001] = 60 }
    Stub.Fire("TRADE_SKILL_LIST_UPDATE") pass(1)
    local list = B.Cooldowns()
    eq(#list, 1, "gemeinsame Abklingzeit = eine Zeile, kurze fehlt") eq(#list[1].more, 1)
    truthy(math.abs(list[1].left - 169200) < 5) truthy(list[1].share < 0.01)
    local n = #Stub.printed
    B.CheckCooldowns() eq(#Stub.printed, n)
    G.cd = {}
    pass(169300)
    B.CheckCooldowns() eq(#Stub.printed, n + 1, "Meldung") B.CheckCooldowns() eq(#Stub.printed, n + 1, "nur einmal")
    eq(B.Cooldowns()[1].left, 0)
    -- neue Abklingzeit meldet sich wieder; abgeschaltet bleibt sie still
    G.cd = { [1002] = 7200 }
    Stub.Fire("TRADE_SKILL_LIST_UPDATE") pass(1)
    DB.SetSetting("berufeCdNotice", false)
    pass(7300) B.CheckCooldowns() eq(#Stub.printed, n + 1, "abgeschaltet")
    DB.SetSetting("berufeCdNotice", true)
    B.CheckCooldowns() eq(#Stub.printed, n + 1, "wird nicht nachgeholt")
    -- anderer Charakter
    db().chars["Player-2-B"].cds["i15846"] = { ready = DB.Now() - 5, len = 255600, item = 15846 }
    B.CheckCooldowns() eq(#Stub.printed, n + 2) truthy(Stub.printed[#Stub.printed]:find("Merle"), "Name des Charakters")
    G.cd = {}
end)

test("Salzstreuer: Abklingzeit eines Gegenstands", function()
    Stub.bags = { [0] = { { id = 15846, count = 1 } } }
    G.itemCd = { GetTime() - 100, 255600 }
    Stub.Fire("BAG_UPDATE_DELAYED") pass(2)
    local cd = me().cds["i15846"]
    truthy(cd and math.abs(cd.ready - DB.Now() - 255500) < 10, "bereit in 71 Stunden")
    me().cds["i15846"], G.itemCd = nil, { 0, 0 }
end)

local function cast(id) B._OnEvent("TRADE_SKILL_CRAFT_BEGIN", id) B._OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "x", id) end
local function result(item, n) B._OnEvent("TRADE_SKILL_ITEM_CRAFTED_RESULT", { itemID = item, quantity = n }) end

test("Tagebuch: kein doppeltes Zaehlen, beide Reihenfolgen", function()
    me().diary = {}
    cast(1001) result(503, 1) pass(5)
    result(503, 2) cast(1001) pass(5)
    local d = me().diary
    eq(#d, 1, "gleiche Herstellung zusammengefasst") eq(d[1].n, 2) eq(d[1].made, 3)
    eq(d[1].cost, 2 * 2040) eq(d[1].value, 3 * 4750)
    cast(1001) pass(5)
    eq(d[1].made, 4, "ohne Meldung: uebliche Menge") 
    B._OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "x", 999) pass(5)
    eq(d[1].n, 3, "andere Zauber zaehlen nicht")
    B._OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "x", SECRET) result(503, 1) pass(5)
    eq(d[1].n, 4, "gesperrte Zaubernummer: Ergebnis reicht")
    B._OnEvent("TRADE_SKILL_ITEM_CRAFTED_RESULT", { itemID = SECRET, quantity = SECRET }) B._OnEvent("TRADE_SKILL_ITEM_CRAFTED_RESULT", nil) pass(5)
    eq(d[1].n, 4)
end)

test("Nr. 8: spaetes Ergebnis wird nicht noch einmal gebucht", function()
    local keep = me().diary
    me().diary = {}
    cast(1001) pass(4) result(503, 3) pass(5)
    local d = me().diary[1]
    eq(#me().diary, 1) eq(d.n, 1, "eine Herstellung") eq(d.made, 3, "Menge berichtigt") eq(d.value, 3 * 4750) eq(d.cost, 2040)
    -- zwei Herstellungen, beide Ergebnisse spaet
    cast(1001) pass(2) cast(1001) pass(4) result(503, 1) result(503, 1) pass(5)
    eq(d.n, 3) eq(d.made, 5)
    -- viel spaeter ist es kein Nachzuegler mehr
    cast(1001) pass(5) Stub.Advance(40, 1) result(503, 1) pass(5)
    eq(d.n, 5)
    me().diary = keep
end)

test("Tagebuch: Preise bleiben stehen, unbekannte zaehlen nicht als 0", function()
    Stub.items[503].ah = 9999999
    B._ClearPrices()
    eq(me().diary[1].value, 5 * 4750, "alter Wert")
    Stub.items[503].ah = 5000 B._ClearPrices()
    cast(1003) pass(5)
    local r = B.Diary("me", "7")
    eq(#r.list, 2) eq(r.open, 1, "ohne Preis") eq(r.cost, 4 * 2040, "nur bekannte Eintraege") eq(r.profit, r.value - r.cost) eq(r.kinds, 2)
    pass(9 * 86400)
    eq(#B.Diary("me", "7").list, 0) eq(#B.Diary("me", "all").list, 2)
end)

test("Ungelernte Rezepte: wer kann sie brauchen", function()
    Stub.bags = { [0] = { { id = 601, count = 1 }, { id = 602, count = 1 }, { id = 603, count = 1 }, { id = 501, count = 1 } } }
    Stub.Fire("BAG_UPDATE_DELAYED") pass(2)
    local list = B.Books("me")
    eq(#list, 3)
    eq(find(list, 602).state, "can") eq(find(list, 602).who[1].char.data.name, "Merle")
    eq(find(list, 601).state, "soon", "285 von 300") eq(find(list, 601).skill, 300)
    eq(find(list, 603).state, "nobody")
    G.known[601] = true B.CheckBooks()
    eq(find(B.Books("me"), 601).state, "known")
    G.known[601] = nil B.CheckBooks()
    G.profs[1][2] = 300
    Stub.Fire("SKILL_LINES_CHANGED") pass(2)
    eq(find(B.Books("me"), 601).state, "can", "Fertigkeit gestiegen")
    -- gebunden: nur fuer den Besitzer
    Stub.bags = { [0] = { { id = 602, count = 1, bound = true } } }
    Stub.Fire("BAG_UPDATE_DELAYED") pass(2)
    eq(find(B.Books("me"), 602).state, "nobody", "gebundenes Muster hilft Merle nicht")
end)

test("1.15.2: der Fehler aus dem deutschen Spiel, Benötigt %1$s (%2$d)", function()
    local bags, fmt = Stub.bags, _G.ITEM_MIN_SKILL
    _G.ITEM_MIN_SKILL = "Benötigt %1$s (%2$d)"
    Stub.bags = { [0] = { { id = 601, count = 1 }, { id = 501, count = 9 } } }
    db().books[601] = nil
    local ok, err = pcall(B.ScanItems, "bags")
    _G.ITEM_MIN_SKILL = fmt
    if not ok then error(err, 0) end
    eq(db().books[601].skill, 300, "Fertigkeit gelesen") eq(me().bags[501], 9, "Taschen gelesen")
    Stub.bags = bags
    B.ScanItems("bags")
end)

test("1.15.2: ein fehlerhaftes Rezept bricht den Scan nicht ab", function()
    local api, learned, saved = C_TradeSkillUI, G.learned, {}
    for k, v in pairs(api) do saved[k] = v end
    local shown = {}
    _G.geterrorhandler = function() return function(e) shown[#shown + 1] = tostring(e) end end
    local function broken(text) return setmetatable({}, { __index = function() error(text) end }) end
    local function scan(what)
        for id in pairs(RECIPES) do me().recipes[id] = nil end
        G.learned = {}
        local ok, found = pcall(B.ScanRecipes)
        if not ok then error(what .. ": " .. tostring(found), 0) end
        eq(me().recipes[1002], true, what .. ": danach geht es weiter") eq(me().recipes[1004], true, what)
        return found
    end
    local ok, err = pcall(function()
        local before = db().recipes[1001].reag
        api.GetRecipeInfo = function(id) if id == 1001 then return broken("Info kaputt") end return saved.GetRecipeInfo(id) end
        eq(scan("Rezept"), 3, "gefunden") eq(me().recipes[1001], nil)
        api.GetRecipeInfo = saved.GetRecipeInfo
        api.GetRecipeSchematic = function(id) if id == 1001 then return broken("Material kaputt") end return saved.GetRecipeSchematic(id) end
        eq(scan("Material"), 4, "gefunden") eq(me().recipes[1001], true, "das Rezept selbst bleibt") eq(db().recipes[1001].reag, before, "altes Material bleibt")
        api.GetRecipeSchematic = saved.GetRecipeSchematic
        eq(#shown, 2, "jeder Fehler wird einmal gemeldet")
        scan("ohne Fehler") api.GetRecipeInfo = function(id) if id == 1001 then return broken("Info kaputt") end return saved.GetRecipeInfo(id) end scan("noch einmal")
        eq(#shown, 2, "derselbe Fehler nicht noch einmal")
    end)
    for k in pairs(api) do api[k] = saved[k] end
    G.learned, _G.geterrorhandler = learned, nil
    B.ScanRecipes()
    if not ok then error(err, 0) end
end)

test("1.15.2: ein fehlerhafter Tooltip haelt die uebrigen Rezepte nicht auf", function()
    local bags, get = Stub.bags, C_TooltipInfo.GetItemByID
    for _, bad in ipairs({ 601, 602, 603 }) do
        C_TooltipInfo.GetItemByID = function(id)
            if id == bad then return { lines = { setmetatable({}, { __index = function() error("Tooltip kaputt") end }) } } end
            return get(id)
        end
        for _, id in ipairs({ 601, 602, 603 }) do db().books[id], me().knows[id] = nil, nil end
        Stub.bags = { [0] = { { id = 601, count = 1 }, { id = 602, count = 1 }, { id = 603, count = 1 } } }
        local ok, err = pcall(B.ScanItems, "bags")
        if not ok then C_TooltipInfo.GetItemByID, Stub.bags = get, bags error(err, 0) end
        for _, id in ipairs({ 601, 602, 603 }) do if id ~= bad then eq(me().knows[id], false, id .. " gelesen") end end
    end
    C_TooltipInfo.GetItemByID, Stub.bags = get, bags
    B.ScanItems("bags")
end)

test("Verlernter Beruf verschwindet aus der Anzeige, Daten bleiben", function()
    G.profs[1] = { "Bergbau", 1, 186 }
    Stub.Fire("SKILL_LINES_CHANGED") pass(2)
    eq(#B.Recipes("me", "all"), 0) truthy(me().recipes[1001], "gespeichert")
    G.profs[1] = { "Alchemie", 300, 171 }
    Stub.Fire("SKILL_LINES_CHANGED") pass(2)
    truthy(#B.Recipes("me", "all") > 0)
end)

test("Ansichten zeichnen, auswaehlen, Platz fuer besondere Funktionen", function()
    UI.ShowTab("berufe")
    eq(UI.ActiveTab(), "berufe")
    BUI._SetView("recipes") BUI._SetScope("me") BUI._SetScope("all")
    BUI._Select(1001, 10)
    eq(#BUI._Missing.list, 2) eq(#BUI._Shop.list > 0, true)
    eq(BUI._Extra:IsShown(), false, "unsichtbar ohne Funktion")
    local built, drawn = 0, 0
    B.RegisterExtra(171, function() built = built + 1 return function() drawn = drawn + 1 end end)
    BUI._SetProf("all") eq(BUI._Extra:IsShown(), false)
    BUI._SetProf("171") eq(BUI._Extra:IsShown(), true) eq(built, 1)
    BUI.Refresh() eq(built, 1) truthy(drawn >= 2)
    B.extras[171] = nil BUI._SetProf("all")
    BUI._SetView("diary") for _, p in ipairs({ "7", "30", "all" }) do BUI._SetPeriod(p) end
    truthy(BUI._Page.need > 100)
    DB.SetSetting("berufeView", "recipes")
end)

test("Sehr viele Eintraege", function()
    for i = 1, 400 do db().recipes[5000 + i] = { name = "Rezept " .. i, prof = 171, out = 503, min = 1, max = 1, reag = { { id = 501, n = i } } } me().recipes[5000 + i] = true end
    BUI._SetView("recipes")
    local t = os.clock()
    BUI.Refresh()
    truthy(os.clock() - t < 1, "schnell genug")
    for _ = 1, 500 do BUI._Worth:Scroll(-1) end
    eq(BUI._Worth.offset, #BUI._Worth.list - BUI._Worth.fits, "bis zum Ende blaettern")
    for i = 1, 400 do db().recipes[5000 + i], me().recipes[5000 + i] = nil, nil end
    BUI.Refresh()
    for i = 1, 1100 do me().diary[i] = { id = 1001, t = DB.Now() - 5000, n = 1, made = 1 } end
    cast(1001) result(503, 1) pass(5)
    eq(#me().diary, B.KEEP_DIARY, "begrenzt")
end)

test("Ohne die Berufs-Funktionen des Spiels laeuft alles weiter", function()
    for _, n in ipairs({ "C_TradeSkillUI", "C_TooltipInfo", "GetProfessions", "GetProfessionInfo", "issecretvalue", "Auctionator" }) do _G[n] = nil end
    C_Item.GetItemCooldown, C_Item.GetItemInfoInstant = nil, nil
    B._ClearPrices()
    for _, ev in ipairs({ "PLAYER_LOGIN", "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED", "BANKFRAME_OPENED", "BAG_UPDATE_DELAYED", "BANKFRAME_CLOSED", "GET_ITEM_INFO_RECEIVED" }) do
        B._OnEvent(ev) pass(4)
    end
    BUI._SetView("recipes") BUI._SetView("diary")
    _G.C_Container = nil
    B.ScanItems("bags") BUI.Refresh()
    _G.UnitGUID = nil
    B._OnEvent("PLAYER_LOGIN") pass(4)
    BUI._SetView("recipes") BUI._SetView("diary")
end)

io.stdout:write(("[berufe %s] %d bestanden, %d fehlgeschlagen\n"):format(profile, passed, failed))
os.exit(failed == 0 and 0 or 1)
